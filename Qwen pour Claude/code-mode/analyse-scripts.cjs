// Ne charge que le parseur installé dans le Hub. Le code du projet reste une donnée.
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const babel = require(path.resolve(__dirname, '../../Données/MiniAgents/AnalyseJS/node_modules/@babel/parser/lib/index.js'));
const {ext, text, rule} = JSON.parse(fs.readFileSync(0,'utf8'));
const plugins = [];
if (['.jsx','.tsx','.js'].includes(ext)) plugins.push('jsx');
if (['.ts','.tsx','.mts','.cts'].includes(ext)) plugins.push('typescript');
const options = {plugins, sourceType:ext === '.mjs' ? 'module' : 'unambiguous',
                 allowReturnOutsideFunction:['.cjs','.cts'].includes(ext)};
const parse = source => babel.parse(source, options);
const id = (n,k) => n.type==='Identifier' && n.name===k;
function inspect(source) {
    const ast = parse(source);
    const stack=[ast.program], edits=[];
    const bound=new Set();
    function binding(n) {
        if (!n) return;
        if(n.type==='Identifier') bound.add(n.name);
        if(n.type==='ObjectPattern') n.properties.forEach(p=>binding(p.value || p.argument));
        if(n.type==='ArrayPattern') n.elements.forEach(binding);
        if(n.type==='AssignmentPattern') binding(n.left);
        if(n.type==='RestElement') binding(n.argument);
        if(n.type==='TSParameterProperty') binding(n.parameter);
    }
    let dynamic=false;
    while(stack.length) {
        const n=stack.pop();
        if (n.id) binding(n.id);
        if (n.local) binding(n.local);
        if (n.param) binding(n.param);
        if (Array.isArray(n.params)) n.params.forEach(binding);
        if(n.type==='WithStatement' || (n.type==='CallExpression' && id(n.callee,'eval'))) dynamic=true;
        if (n.type==='AssignmentExpression' || n.type==='UpdateExpression') binding(n.left || n.argument);
        if(n.type==='ForInStatement' || n.type==='ForOfStatement') binding(n.left);
        for (const val of Object.values(n)) {
            if (Array.isArray(val)) { for(const child of val) if(child?.type) stack.push(child); }
            else if(val?.type) stack.push(val);
        }
        if(n.type!=='BinaryExpression' || !['===','!==','==','!='].includes(n.operator)) continue;
        const {left:a,right:b}=n;
        if (id(a,'NaN') !== id(b,'NaN')) {
            const operand=id(a,'NaN')?b:a;
            let root=operand;
            while (['MemberExpression','OptionalMemberExpression'].includes(root.type) && !root.computed)
                root=root.object;
            const safe = ['Identifier','ThisExpression'].includes(root.type)
                && !/\/[/*]/.test(source.slice(n.start,n.end))
                && n.loc.start.line===n.loc.end.line;
            const expr=source.slice(operand.start,operand.end);
            const value=(n.operator.startsWith('!')?'!':'')+'Number.isNaN('+expr+')';
            edits.push({key:'nan',node:n,value,safe});
        }
        const target = a.operator==='typeof'? b : b.operator==='typeof'? a : null;
        if(!target) continue;
        if(id(target,'undefined')) edits.push({key:'js_type',node:target,value:'"undefined"',safe:true});
        if(target.type==='StringLiteral' && /^(Boolean|Number|String|Undefined|Function|Object|Symbol|BigInt)$/.test(target.value)) {
            const q=source[target.start];
            edits.push({key:'js_type',node:target,value:q+target.value.toLowerCase()+q,safe:true});
        }
    }
    return edits.filter(e=>!dynamic && !(e.key==='nan' ? bound.has('NaN') || bound.has('Number') : bound.has('undefined')));
}

try {
    const edits=inspect(text);
    const findings=edits.map(e=>[e.key,e.node.loc.start.line]);
    const changes=edits.filter(e=>e.key===rule).sort((a,b)=>b.node.start-a.node.start);
    let result=null;
    if(changes.length && changes.every(e=>e.safe)) {
        let changed=text, end=text.length;
        for(const e of changes) {
            if(e.node.end>end) throw new Error('overlap');
            changed=changed.slice(0,e.node.start)+e.value+changed.slice(e.node.end);
            end=e.node.start;
        }
        const after=inspect(changed);
        const other=arr=>arr.filter(e=>e.key!==rule).map(e=>e.key+':'+e.node.loc.start.line).sort().join(',');
        if(!after.some(e=>e.key===rule) && other(edits)===other(after)) result=changed;
    }
    process.stdout.write(JSON.stringify({ok:true,findings,result}));
} catch {
    process.stdout.write(JSON.stringify({ok:false,findings:[],result:null}));
}
