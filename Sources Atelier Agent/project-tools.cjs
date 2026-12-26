'use strict';
const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const os = require('node:os');
const { pathToFileURL } = require('node:url');
const { spawn } = require('node:child_process');
const { createRequire } = require('node:module');
const req = JSON.parse(fs.readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, ''));
const { root, original, base, args } = req;
const read = p => JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, ''));
const emit = value => process.stdout.write(JSON.stringify(value, null, 2) + '\n');
const dataDir = path.join(process.env.LOCALAPPDATA, 'AtelierAgent');
const clean = text => String(text || '').slice(0, 800);
function artifact(kind) {
    const dir = path.join(dataDir, 'Rapports', kind);
    fs.mkdirSync(dir, { recursive:true });
    return fs.mkdtempSync(path.join(dir, 'run-'));
}
function exec(file, argv, extra = {}) {
    return new Promise((resolve,reject) => {
        const proc = spawn(file,argv,{cwd:root,windowsHide:true,stdio:'ignore',...extra});
        proc.once('error',reject);
        proc.once('exit',code=>resolve(code));
    });
}

function memory() {
    const {DatabaseSync} = require('node:sqlite');
    const terms = [...new Set((args.query || '').match(/[\p{L}\p{N}_]{2,}/gu)||[])].slice(0,12);
    if (!terms.length) return [];
    const dir=path.join(dataDir,'Tasks');
    if(!fs.existsSync(dir)) return [];
    const db=new DatabaseSync(path.join(dataDir,'project-memory.sqlite'));
    try {
        db.exec("PRAGMA busy_timeout=4000; CREATE VIRTUAL TABLE IF NOT EXISTS notes USING fts5(project UNINDEXED, file UNINDEXED, title, body); CREATE TABLE IF NOT EXISTS files(name TEXT PRIMARY KEY,stamp TEXT)");
        const stamp=db.prepare('SELECT stamp FROM files WHERE name=?');
        const mark=db.prepare('INSERT OR REPLACE INTO files VALUES(?,?)');
        const insert=db.prepare('INSERT INTO notes VALUES(?,?,?,?)');
        const remove=db.prepare('DELETE FROM notes WHERE file=?');
        const files=new Set(fs.readdirSync(dir).filter(f=>f.endsWith('.json')));
        db.exec('BEGIN IMMEDIATE');
        try{
            for(const {name} of db.prepare('SELECT name FROM files').all()) {
                if(!files.has(name)){remove.run(name);db.prepare('DELETE FROM files WHERE name=?').run(name);}
            }
            for(const name of files) {
                const file=path.join(dir,name), stat=fs.statSync(file), key=stat.mtimeMs+'/'+stat.size;
                if(stat.size>8e6 || stamp.get(name)?.stamp===key)continue;
                let task; try{task=read(file);}catch{continue;}
                remove.run(name);
                if(task && typeof task.Project==='string'){
                    const project=path.resolve(task.Project).toLowerCase();
                    for(const lot of task.Lots||[]) if(lot)insert.run(project,name,clean(task.Goal)+' '+clean(lot.Title),
                        [lot.State,lot.Test,Object.keys(lot.Files||{}).join(' '),lot.Review,lot.TestLog].map(x=>String(x||'').slice(0,4500)).join('\n'));
                    insert.run(project,name,clean(task.Goal),[task.State,task.Review,task.Conclusion].map(clean).join('\n'));
                }
                mark.run(name,key);
            }
            db.exec('COMMIT');
        }catch(e){db.exec('ROLLBACK');throw e;}
        return db.prepare("SELECT title,file,snippet(notes,3,'[',']','…',36) AS extrait FROM notes WHERE notes MATCH ? AND project=? ORDER BY rank LIMIT 7").all(
            terms.map(w=>'"'+w+'"').join(' OR '),path.resolve(original).toLowerCase());
    }finally{db.close();}
}
function servers(){
    const catalog=Object.create(null);
    const cfg=path.join(dataDir,'mcp-servers.json');
    if(fs.existsSync(cfg)){
        for(const [name,entry] of Object.entries(read(cfg).mcpServers||{})){
            if(typeof entry.command==='string' && path.isAbsolute(entry.command) && fs.existsSync(entry.command) &&
                (!entry.args || Array.isArray(entry.args) && entry.args.every(x=>typeof x==='string')))catalog[name]=entry;
        }
    }
    if(req.godot && fs.existsSync(path.join(root,'project.godot')))catalog.godot={
        command:process.execPath,args:[path.join(base,'node_modules','@coding-solo','godot-mcp','build','index.js')],env:{GODOT_PATH:req.godot}};
    return catalog;
}
async function mcp(){
    const catalog=servers();
    if(!args.server)return Object.keys(catalog);
    const entry=catalog[args.server];if(!entry)throw Error('Serveur local inconnu.');
    const pkg=createRequire(path.join(base,'node_modules','@coding-solo','godot-mcp','package.json'));
    const {Client}=pkg('@modelcontextprotocol/sdk/client/index.js');
    const {StdioClientTransport}=pkg('@modelcontextprotocol/sdk/client/stdio.js');
    const client=new Client({name:'atelier',version:'2.0'},{capabilities:{}});
    const transport=new StdioClientTransport({command:entry.command,args:entry.args||[],env:{...process.env,...entry.env},stderr:'ignore'});
    try{
        await client.connect(transport);
        if(!args.tool){
            const result=await client.listTools();
            return result.tools.slice(0,60).map(t=>({name:t.name,description:clean(t.description).slice(0,120),arguments:t.inputSchema?.properties?Object.keys(t.inputSchema.properties):[]}));
        }
        const payload=JSON.parse(args.arguments||'{}');
        const result=await client.callTool({name:args.tool,arguments:payload});
        if(result.isError)throw Error(clean(result.content?.[0]?.text));
        return (result.content||[]).filter(c=>c.type==='text').map(c=>String(c.text).slice(0,3200)).slice(0,2);
    }finally{await client.close();}
}
async function lsp(){
    const file=args.path, uri=pathToFileURL(file).href;
    if(!file.toLowerCase().endsWith('.gd')||fs.statSync(file).size>1e6)throw Error('Un script GDScript de moins de 1 Mo est requis.');
    const reserve=net.createServer();
    await new Promise((ok,fail)=>reserve.once('error',fail).listen(0,'127.0.0.1',ok));
    const port=reserve.address().port;await new Promise(ok=>reserve.close(ok));
    const proc=spawn(req.godot,['--headless','--editor','--path',root,'--lsp-port',String(port)],{cwd:root,windowsHide:true,stdio:'ignore'});
    let socket, spawnError;
    proc.once('error',e=>{spawnError=e;});
    try{
        const deadline=Date.now()+40000;
        while(!socket && Date.now()<deadline){
            if(spawnError||proc.exitCode!==null)throw spawnError||Error('Éditeur fermé.');
            try{socket=await new Promise((ok,fail)=>{const s=net.connect(port,'127.0.0.1');s.once('error',fail);s.once('connect',()=>ok(s));});}
            catch{await new Promise(ok=>setTimeout(ok,180));}
        }
        if(!socket)throw Error('Serveur de langage indisponible.');
        return await new Promise((ok,fail)=>{
            let buffer=Buffer.alloc(0),diagnostics=null,symbols=null;
            const timer=setTimeout(()=>fail(Error('Réponse LSP incomplète.')),15000);
            const send=msg=>{const body=Buffer.from(JSON.stringify({jsonrpc:'2.0',...msg}));socket.write('Content-Length: '+body.length+'\r\n\r\n');socket.write(body);};
            socket.on('error',fail);socket.on('close',()=>{clearTimeout(timer);fail(Error('Connexion LSP fermée.'));});
            function receive(msg){
                if(msg.id===1 && msg.error)throw Error(clean(msg.error.message));
                if(msg.id===1 && msg.result){
                    send({method:'initialized',params:{}});
                    send({method:'textDocument/didOpen',params:{textDocument:{uri,languageId:'gdscript',version:1,text:fs.readFileSync(file,'utf8')}}});
                    send({id:2,method:'textDocument/documentSymbol',params:{textDocument:{uri}}});
                }
                if(msg.method==='textDocument/publishDiagnostics' && decodeURIComponent(msg.params.uri).toLowerCase()===decodeURIComponent(uri).toLowerCase()) diagnostics=msg.params.diagnostics.map(d=>({ligne:d.range.start.line+1,message:clean(d.message)})).slice(0,30);
                if(msg.id===2 && msg.result) symbols=msg.result.flatMap(s=>[s,...(s.children||[])]).slice(0,35).map(s=>({nom:s.name,ligne:(s.range||s.location?.range)?.start.line+1}));
                if(diagnostics!==null && symbols!==null){clearTimeout(timer);ok({diagnostics,symboles:symbols});}
            }
            socket.on('data',chunk=>{try{
                buffer=Buffer.concat([buffer,chunk]);
                if(buffer.length>12e6)throw Error('Réponse trop volumineuse.');
                for(;;){const sep=buffer.indexOf('\r\n\r\n');if(sep<0)return;
                    const m=/Content-Length:\s*(\d+)/i.exec(buffer.subarray(0,sep).toString());if(!m)throw Error('Entête LSP invalide.');
                    const end=sep+4+Number(m[1]);if(buffer.length<end)return;
                    receive(JSON.parse(buffer.subarray(sep+4,end)));buffer=buffer.subarray(end);
                }
            }catch(e){clearTimeout(timer);fail(e);}});
            send({id:1,method:'initialize',params:{processId:process.pid,rootUri:pathToFileURL(root).href,rootPath:root,capabilities:{textDocument:{documentSymbol:{hierarchicalDocumentSymbolSupport:true}}}}});
        });
    }finally{socket?.destroy();proc.kill();}
}
async function playwright(){
    const dir=artifact('Playwright'), report=path.join(dir,'results.json');
    const shared=path.join(dataDir,'Tools','Playwright');
    const cli=[root,original,shared].map(r=>path.join(r,'node_modules','@playwright','test','cli.js')).find(p=>fs.existsSync(p));
    if(!cli)throw Error('Playwright Test absent du projet.');
    const code=await exec(process.execPath,[cli,'test','--reporter=json','--trace=retain-on-failure','--output='+path.join(dir,'tests')],{
        env:{...process.env,NODE_PATH:[path.join(original,'node_modules'),path.join(shared,'node_modules')].join(path.delimiter),PLAYWRIGHT_JSON_OUTPUT_FILE:report}});
    if(!fs.existsSync(report))throw Error('Rapport Playwright absent · sortie '+code);
    const r=read(report),stats=r.stats||{};
    return {passed:code===0 && stats.expected>0 && stats.unexpected===0 && !stats.flaky && !r.errors?.length,code,stats,rapport:report,traces:dir};
}
async function assets(){
    if(!/^\/Game\/[\p{L}\p{N}_/.-]+$/u.test(args.package)||args.package.includes('..'))throw Error('Package Unreal /Game/ attendu.');
    const dir=artifact('Unreal'),script=path.join(dir,'registry.py'),out=path.join(dir,'assets.json');
    fs.writeFileSync(script,[
        'import unreal, os, json','reg=unreal.AssetRegistryHelpers.get_asset_registry()','reg.search_all_assets(True)',
        'p=os.environ["ATELIER_ASSET"]','opts=unreal.AssetRegistryDependencyOptions(include_soft_package_references=True, include_hard_package_references=True)',
        'result={"package":p,"dependencies":[str(x) for x in (reg.get_dependencies(p,opts) or [])],"referencers":[str(x) for x in (reg.get_referencers(p,opts) or [])]}',
        'with open(os.environ["ATELIER_ASSET_OUTPUT"],"w",encoding="utf8") as f: json.dump(result,f)'].join('\n'));
    const code=await exec(req.editor,[args.project,'-run=pythonscript','-script='+script,'-unattended','-nop4','-nullrhi'],{env:{...process.env,ATELIER_ASSET:args.package,ATELIER_ASSET_OUTPUT:out}});
    if(code!==0||!fs.existsSync(out))throw Error('Registre indisponible. Vérifier le plugin Python de cet éditeur.');
    return read(out);
}
function automation(){
    if(fs.statSync(args.path).size>16e6)throw Error('Rapport trop volumineux.');
    const r=read(args.path);
    if(!Array.isArray(r.tests))throw Error('Rapport Unreal Automation attendu.');
    return {type:'Rapport antérieur',nombre:r.tests.length,tests:r.tests.slice(0,45).map(t=>({test:t.fullTestPath||t.testDisplayName,etat:t.state}))};
}
async function symbols(){
    const directory=path.join(__dirname,'syntax','wasm');
    const languages={'.cs':'c-sharp','.h':'cpp','.hpp':'cpp','.cpp':'cpp','.cc':'cpp','.py':'python','.js':'javascript','.ts':'typescript','.tsx':'tsx'};
    const lang=languages[path.extname(args.path).toLowerCase()];
    if(!lang||fs.statSync(args.path).size>1e6)throw Error('Format non pris en charge ou fichier supérieur à 1 Mo.');
    const {Parser,Language}=require(path.join(directory,'tree-sitter.js'));
    await Parser.init({locateFile:f=>path.join(directory,f)});
    const parser=new Parser();
    parser.setLanguage(await Language.load(path.join(directory,'tree-sitter-'+lang+'.wasm')));
    const tree=parser.parse(fs.readFileSync(args.path,'utf8')), queue=[tree.rootNode], found=[];
    try{
        while(queue.length && found.length<80){
            const n=queue.pop();
            if(/^(?:class|method|struct|enum|interface|function|type_alias)_(?:declaration|specifier|definition)$/.test(n.type)){
                const name=n.childForFieldName('name')||n.childForFieldName('declarator');
                if(name)found.push({nom:name.text.slice(0,100),type:n.type,ligne:n.startPosition.row+1});
            }
            for(let i=n.namedChildCount-1;i>=0;i--)queue.push(n.namedChild(i));
        }
        return {langage:lang,erreurs:tree.rootNode.hasError,symboles:found};
    }finally{tree.delete();parser.delete();}
}
function graph(){
    if(fs.statSync(args.path).size>48e6)throw Error('Graphe trop volumineux pour cette lecture.');
    const g=read(args.path),terms=String(args.query||'').toLowerCase().split(/\s+/).filter(Boolean).slice(0,12);
    const nodes=(g.nodes||[]).map(n=>({n,score:terms.filter(t=>[n.id,n.label,n.source_file].join(' ').toLowerCase().includes(t)).length})).filter(x=>x.score).sort((a,b)=>b.score-a.score).slice(0,12).map(x=>x.n);
    const ids=new Set(nodes.map(n=>n.id));
    return {nodes:nodes.map(n=>({id:n.id,label:n.label,path:n.source_file})),links:(g.links||g.edges||[]).filter(e=>ids.has(e.source)||ids.has(e.target)).slice(0,20).map(e=>({from:e.source,to:e.target,relation:e.relation,confidence:e.confidence}))};
}
const actions={memory,mcp,lsp,playwright,assets,automation,graph,symbols};
Promise.resolve().then(()=>actions[req.action]()).then(emit).catch(e=>{console.error(e.message);process.exitCode=1;});
