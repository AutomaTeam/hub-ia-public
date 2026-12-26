using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

sealed class MobileAccess : IDisposable
{
    const string Chat = "http://127.0.0.1:8080", Monitor = "http://127.0.0.1:18391", Port = "18080";
    readonly HttpListener listener = new HttpListener();
    volatile string snapshot = "{}";
    volatile string projects = "{}";
    volatile string ownerLogin;
    public Func<string, string, Task<int>> SelectProject;
    public Func<string, Task<int>> ResetConversation;

    sealed class ConversationData
    {
        public string Project, History, OpenCodeSession;
        public bool Busy;
        public long Revision;
    }

    volatile ConversationData conversation = new ConversationData { Project = "none", History = "" };
    long revision;

    public void SetConversation(string project, string history, string openCodeSession, bool busy)
    {
        const int chars = 90000;
        if (history.Length > chars) history = "…\n\n" + history.Substring(history.Length - chars);
        conversation = new ConversationData { Project = project, History = history, OpenCodeSession = openCodeSession,
            Busy = busy, Revision = System.Threading.Interlocked.Increment(ref revision) };
    }

    public bool RegisterRun(MobileAgentRun run)
    {
        lock (agentRuns) {
            MobileAgentRun current;
            if (agentRuns.TryGetValue(run.Project, out current) && !current.CanReplace) return false;
            agentRuns[run.Project] = run;
            return true;
        }
    }

    public void ClearFinishedRun(string project)
    {
        lock (agentRuns) {
            MobileAgentRun current;
            if (agentRuns.TryGetValue(project, out current) && current.CanReplace) agentRuns.Remove(project);
        }
    }
    public Func<MobileAgentRun, Task<int>> StartAgent, ApplyAgent;
    readonly Dictionary<string, MobileAgentRun> agentRuns = new Dictionary<string, MobileAgentRun>();
    readonly System.Threading.SemaphoreSlim agentStarts = new System.Threading.SemaphoreSlim(1);
    bool ownsListener;
    readonly object routeLock=new object();
    readonly System.Threading.SemaphoreSlim documentSlot = new System.Threading.SemaphoreSlim(1);
    public void Start()
    {
        if (listener.IsListening) return;
        if (listener.Prefixes.Count == 0) listener.Prefixes.Add(Monitor + "/");
        listener.Start();
        ownsListener=true;
        Task.Run((Func<Task>)Listen);
        Task.Run(()=>{lock(routeLock){if(!ownsListener)return;try{var s=Read();ownerLogin=s.OwnerLogin;if(s.ChatOn&&s.MonitorOn&&!s.Conflict&&!s.RightsOn)SetRights(true);}catch(InvalidOperationException){}}});
    }
    public void SetProjects(object value) { projects = new JavaScriptSerializer().Serialize(value); }

    bool IsOwner(HttpListenerRequest request)
    {
        string owner = ownerLogin;
        return !string.IsNullOrEmpty(owner) &&
            string.Equals(owner, request.Headers["Tailscale-User-Login"], StringComparison.OrdinalIgnoreCase);
    }

    static async Task SendJson(HttpListenerResponse reply, object data)
    {
        byte[] bytes = Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(data));
        reply.Headers["Cache-Control"] = "no-store";
        reply.ContentType = "application/json; charset=utf-8";
        reply.ContentLength64 = bytes.Length;
        await reply.OutputStream.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
    }

    async Task ServeConversation(HttpListenerContext context)
    {
        try {
            using (var reply = context.Response) {
                var request = context.Request;
                if (!IsOwner(request)) { reply.StatusCode = 403; return; }
                var current = conversation;
                if (request.QueryString["project"] != current.Project) { reply.StatusCode = 409; return; }
                if (request.HttpMethod == "GET") {
                    await SendJson(reply, new { project = current.Project, history = current.History,
                        openCodeSession = current.OpenCodeSession, busy = current.Busy, revision = current.Revision }).ConfigureAwait(false);
                } else if (request.HttpMethod == "POST" && request.Headers["X-Atelier-Agent"] == "1") {
                    var reset = ResetConversation;
                    reply.StatusCode = reset == null ? 503 : await reset(current.Project).ConfigureAwait(false);
                } else { reply.StatusCode = 405; }
            }
        } catch (HttpListenerException) { }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
    }

    async Task ServeAgent(HttpListenerContext context)
    {
        try {
            using (var reply = context.Response) {
                var request = context.Request;
                if (!IsOwner(request)) { reply.StatusCode = 403; return; }
                string project = request.QueryString["project"];
                if (project != "none" && (string.IsNullOrEmpty(project) || project.Length != 43)) { reply.StatusCode = 400; return; }
                MobileAgentRun run;
                lock (agentRuns) agentRuns.TryGetValue(project, out run);
                if (request.HttpMethod == "GET") {
                    await SendJson(reply, run == null ? null : run.Snapshot()).ConfigureAwait(false);
                    return;
                }
                if (request.HttpMethod != "POST" || request.Headers["X-Atelier-Agent"] != "1") {
                    reply.StatusCode = 405; return;
                }
                string action = request.QueryString["action"];
                if (action == "start") {
                    if (!agentStarts.Wait(0)) { reply.StatusCode = 423; return; }
                    try {
                        lock (agentRuns) agentRuns.TryGetValue(project, out run);
                        if (run != null && !run.CanReplace) {
                            reply.StatusCode = 409;
                            await SendJson(reply, new { error = "Termine la tâche ou traite l’aperçu précédent." }).ConfigureAwait(false);
                            return;
                        }
                        if (request.ContentLength64 > 160000) { reply.StatusCode = 413; return; }
                        var buffer = new char[65001];
                        int count;
                        using (var reader = new StreamReader(request.InputStream, Encoding.UTF8))
                            count = await reader.ReadBlockAsync(buffer, 0, buffer.Length).ConfigureAwait(false);
                        string message = new string(buffer, 0, count).Trim();
                        if (count == buffer.Length || string.IsNullOrWhiteSpace(message)) { reply.StatusCode = 400; return; }
                        string backend = request.QueryString["backend"];
                        if (backend != null && backend != "opencode" && backend != "discussion") { reply.StatusCode = 400; return; }
                        if (project == "none" && backend != "discussion") { reply.StatusCode = 400; return; }
                        run = new MobileAgentRun(project, message, backend == "opencode", backend == "discussion");
                        var start = StartAgent;
                        reply.StatusCode = start == null ? 503 : await start(run).ConfigureAwait(false);
                        if (reply.StatusCode != 202) return;
                    } finally { agentStarts.Release(); }
                } else {
                    if (run == null || run.Id != request.QueryString["id"]) { reply.StatusCode = 404; return; }
                    if (action == "approve") {
                        string decision = request.QueryString["allow"];
                        if ((decision != "yes" && decision != "no") ||
                            !run.Reply(request.QueryString["approval"], decision == "yes")) { reply.StatusCode = 409; return; }
                    } else if (action == "cancel") run.Cancel();
                    else if (action == "archive") {
                        if (!run.Archive()) { reply.StatusCode = 409; return; }
                    } else if (action == "apply") {
                        string failure = null;
                        try {
                            var apply = ApplyAgent;
                            reply.StatusCode = apply == null ? 503 : await apply(run).ConfigureAwait(false);
                        } catch (Exception error) {
                            reply.StatusCode = 409;
                            failure = error.Message;
                        }
                        if (failure != null) await SendJson(reply, new { error = failure }).ConfigureAwait(false);
                        if (reply.StatusCode != 200) return;
                    } else { reply.StatusCode = 400; return; }
                }
                await SendJson(reply, run.Snapshot()).ConfigureAwait(false);
            }
        } catch (HttpListenerException) { }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
    }

    async Task ServeProjects(HttpListenerContext request)
    {
        try {
            using (var reply = request.Response) {
                if (!IsOwner(request.Request)) {
                    reply.StatusCode = 403; return;
                }
                if (request.Request.HttpMethod == "POST") {
                    string id = request.Request.Headers["X-Atelier-Project"];
                    string expected = request.Request.Headers["X-Atelier-Expected-Project"];
                    if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(expected) || id.Length > 43 || expected.Length > 43) {
                        reply.StatusCode = 400; return;
                    }
                    var select = SelectProject;
                    reply.StatusCode = select == null ? 503 : await select(id, expected).ConfigureAwait(false);
                    if (reply.StatusCode != 200) return;
                } else if (request.Request.HttpMethod != "GET") {
                    reply.StatusCode = 405; return;
                }
                byte[] bytes = Encoding.UTF8.GetBytes(projects);
                reply.Headers["Cache-Control"] = "no-store";
                reply.ContentType = "application/json; charset=utf-8";
                reply.ContentLength64 = bytes.Length;
                await reply.OutputStream.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
            }
        } catch (HttpListenerException) { }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
    }
    public void Sample(Machine.Sample s, string model, object contextCard, string inference, LiveContext.Reading reading, string serverRate, object cards)
    {
        Func<double,string> fmt=v=>double.IsNaN(v)?"—":v.ToString("0.#");
        snapshot=new JavaScriptSerializer().Serialize(new { timestamp=DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", System.Globalization.CultureInfo.InvariantCulture),
            model=model??"IA hors ligne", cpu=fmt(s.Cpu)+" %", gpu=fmt(s.Gpu)+" %",
            ram=fmt(s.RamFree)+" Gio libres", vram=fmt(s.VramUsed)+" / "+fmt(s.VramCapacity)+" Gio", context=reading.Value,
            cards, contextCard, inference, modelState=reading.Phase, serverRate=reading.Online?serverRate:null,
            cachedTokens=reading.BusySlots>0?reading.Cached:null });
    }
    async Task Listen()
    {
        while(listener.IsListening) {
            try {
                var req=await listener.GetContextAsync().ConfigureAwait(false);
                if (req.Request.Url.AbsolutePath.TrimEnd('/') == "/conversation") {
                    var pending = ServeConversation(req);
                    continue;
                }
                if (req.Request.Url.AbsolutePath.TrimEnd('/') == "/agent") {
                    var pending = ServeAgent(req);
                    continue;
                }
                if (req.Request.Url.AbsolutePath.TrimEnd('/') == "/projects") {
                    var pending = ServeProjects(req);
                    continue;
                }
                if(req.Request.Url.AbsolutePath.TrimEnd('/')=="/completion" && req.Request.HttpMethod=="POST"){
                    var pending=MobileCompletions.Serve(req);
                    continue;
                }
                if(req.Request.Url.AbsolutePath=="/document" && req.Request.HttpMethod=="POST"){
                    if(!documentSlot.Wait(0)){req.Response.StatusCode=429;req.Response.Close();continue;}
                    ReceiveDocument(req);
                    continue;
                }
                using(var reply=req.Response) {
                    string path=req.Request.Url.AbsolutePath;
                    if(req.Request.HttpMethod!="GET"){reply.StatusCode=405;continue;}
                    if(path!="/" && path!="/status"){reply.StatusCode=404;continue;}
                    byte[] bytes=Encoding.UTF8.GetBytes(path=="/"?Page:snapshot);
                    reply.Headers["Cache-Control"]="no-store";
                    reply.ContentType=path=="/"?"text/html; charset=utf-8":"application/json; charset=utf-8";
                    reply.ContentLength64=bytes.Length;
                    await reply.OutputStream.WriteAsync(bytes,0,bytes.Length).ConfigureAwait(false);
                }
            } catch(HttpListenerException){if(!listener.IsListening)return;}
              catch(IOException){}
              catch(ObjectDisposedException){return;}
        }
    }
    static void SetRights(bool on){Run("serve "+(on?"--bg ":"")+"--http="+Port+" --set-path="+MobileCompletions.Route+" "+(on?Monitor+"/completion":"off"));}
    public void Dispose(){
        lock(routeLock){if(ownsListener){ownsListener=false;try{var s=Read();if(s.RightsOn&&!s.Conflict)SetRights(false);}catch(InvalidOperationException){}}}
        listener.Close();
    }
    async void ReceiveDocument(HttpListenerContext req)
    {
        string file=null;
        try{
            using(var response=req.Response){
                string ext=req.Request.Headers["X-Atelier-Format"]??"";
                if(!System.Text.RegularExpressions.Regex.IsMatch(ext,@"^\.[a-z0-9]{1,10}$") ||
                    (!DocumentInput.Formatted("file"+ext) && Array.IndexOf(new[]{".txt",".md",".csv",".tsv",".json",".xml",".html",".yaml",".yml",".py",".js",".cs",".gd"},ext)<0)){
                    response.StatusCode=415;return;
                }
                const int limit=256*1024*1024;
                if(req.Request.ContentLength64<1 || req.Request.ContentLength64>limit){response.StatusCode=413;return;}
                file=Path.Combine(Path.GetTempPath(),"Atelier-Joint-"+Guid.NewGuid().ToString("N")+ext);
                using(var output=new FileStream(file,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                    byte[] block=new byte[65536];
                    int n;long total=0;
                    while((n=await req.Request.InputStream.ReadAsync(block,0,block.Length).ConfigureAwait(false))>0){
                        total+=n;if(total>limit){response.StatusCode=413;return;}
                        await output.WriteAsync(block,0,n).ConfigureAwait(false);
                    }
                }
                string text;
                try{text=await Task.Run(()=>DocumentInput.Read(file,1,48000,2400)).ConfigureAwait(false);}
                catch(Exception ex){response.StatusCode=422;text=ex.Message;}
                var bytes=Encoding.UTF8.GetBytes(text);response.ContentType="text/plain; charset=utf-8";
                response.Headers["Cache-Control"]="no-store";response.ContentLength64=bytes.Length;
                await response.OutputStream.WriteAsync(bytes,0,bytes.Length).ConfigureAwait(false);
            }
        }catch(HttpListenerException){}catch(IOException){}catch(ObjectDisposedException){}
        finally{try{if(file!=null)File.Delete(file);}catch(IOException){}finally{documentSlot.Release();}}
    }

    const string Page=@"<!doctype html>
<html lang='fr'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1,viewport-fit=cover'><meta name='color-scheme' content='dark'><meta name='theme-color' content='#101922'><title>Atelier mobile</title>
<style>
 :root{color-scheme:dark;--base:#0d141c;--panel:#131e29;--raised:#1b2a37;--rule:#314451;--ink:#eef5f5;--light:#b8c5d0;--accent:#8ef2d3;--warning:#ffd595}
 *{box-sizing:border-box}
 [hidden]{display:none!important}
 body{margin:0;background:var(--base);color:var(--ink);font:16px/1.45 system-ui,-apple-system,sans-serif}
 button,input,select,textarea{font:inherit}
 button,a,summary,label[for='file']{-webkit-tap-highlight-color:transparent}
 button,a,summary{touch-action:manipulation}
 button,a.control,select,label[for='file']{min-height:44px}
 button,a.control,select{border:1px solid var(--rule);border-radius:11px;background:var(--raised);color:var(--ink)}
 button,a.control,label[for='file']{display:inline-flex;align-items:center;justify-content:center;gap:7px;padding:8px 12px;font-weight:650;font-size:.84rem;text-decoration:none}
 button{cursor:pointer}
 button:disabled,select:disabled{opacity:.52;cursor:default}
 a{color:var(--accent)}
 :focus-visible{outline:2px solid var(--accent);outline-offset:3px}
 #app{width:min(100%,760px);height:100vh;height:var(--viewport-height,100dvh);margin:auto;display:grid;grid-template-rows:auto auto minmax(0,1fr) auto;overflow:hidden;background:var(--panel);border-inline:1px solid var(--rule);padding-top:env(safe-area-inset-top,0px)}
 .masthead{padding:10px 14px;display:flex;align-items:center;justify-content:space-between;gap:8px}
 .brand{min-width:0;display:grid;grid-template-columns:31px minmax(0,1fr);align-items:center;gap:9px}
 .emblem{display:grid;place-items:center;width:31px;height:31px;border:1px solid #47746b;border-radius:10px;color:var(--accent);background:#193631;font-weight:750}
 .brand h1{font-size:1.12rem;line-height:1.1;margin:0;font-weight:750;letter-spacing:-.035em}
 #model{margin:2px 0 0;color:var(--light);font-size:.67rem;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
 .nav-actions{display:flex;gap:6px;flex-shrink:0}
 #metrics-open{gap:6px}
 .signal{width:7px;height:7px;border-radius:50%;background:#687e89;flex:none}
 #metrics-open[data-live='true'] .signal{background:var(--accent)}
 #open-opencode{color:var(--accent)}
 #projects{display:grid;grid-template-columns:max-content minmax(0,1fr);align-items:center;gap:2px 10px;padding:1px 14px 9px;border-bottom:1px solid var(--rule)}
 #projects label{font-size:.78rem;color:var(--light);font-weight:650}
 #project,#chat-mode{width:100%;padding:5px 8px;min-width:0;text-overflow:ellipsis;font-size:1rem}
 #project-state{grid-column:1/-1;font-size:.72rem;color:var(--warning);overflow-wrap:anywhere}
 #project-state:empty{display:none}
 .conversation{display:grid;min-height:0;grid-template-rows:auto minmax(0,1fr);background:var(--base)}
 .conversation-head{display:flex;gap:5px;align-items:center;justify-content:space-between;padding:1px 14px;border-bottom:1px solid #22323f}
 h2{margin:0;font-size:.95rem;letter-spacing:-.015em}
 .head-actions{display:flex;gap:4px}
 .head-actions button{background:transparent;border-color:transparent;color:var(--light);padding-inline:7px}
 #latest{color:var(--accent)}
 #thread{overflow-y:auto;overscroll-behavior:contain;min-width:0;min-height:0;padding:13px 13px 15px;scroll-padding-bottom:16px}
 #shared-history{display:grid;gap:12px}
 #empty-chat{display:grid;place-items:center;min-height:min(190px,32vh);text-align:center;color:var(--light);font-size:.9rem}
 .message{min-width:0;max-width:min(91%,625px);justify-self:start;padding:9px 12px 10px;border:1px solid var(--rule);border-radius:5px 15px 15px 15px;background:var(--panel)}
 .message.user{justify-self:end;background:#183830;border-color:#3a6053;border-radius:15px 5px 15px 15px}
 .message-meta{display:block;color:var(--accent);font-size:.68rem;letter-spacing:.045em;font-weight:750;margin:0 0 4px}
 .message-meta small{color:var(--light);margin-left:7px;letter-spacing:normal}
 .message-text,.message pre,#agent-run p,#agent-run pre{white-space:pre-wrap;overflow-wrap:anywhere;margin:0;line-height:1.55}
 .message pre,#agent-run pre{background:#0b141a;border:1px solid var(--rule);border-radius:8px;color:#d9e8ed;padding:9px;white-space:pre;overflow:auto;font:13px/1.55 ui-monospace,monospace;max-height:46vh;margin:7px 0}
 .message.context{background:transparent;border:none;padding:0 3px;color:var(--light);font-size:.77rem}
 .message.context summary{min-height:35px;display:list-item;padding:6px 0}
 #agent-run{margin:14px 0 0;padding:11px;border:1px solid var(--rule);border-radius:13px;background:var(--panel)}
 #agent-state{font-size:.82rem;color:var(--accent)}
 #agent-run p:empty{display:none}
 #agent-run p,#agent-opencode,#agent-review{display:block;margin-top:8px;font-size:.82rem}
 #agent-run button{margin:6px 4px 0 0}
 #agent-approval{margin-top:8px;padding-left:9px;border-left:3px solid var(--warning)}
 #agent-error{color:var(--warning)}
 #chat{display:grid;gap:5px;padding:7px 12px max(9px,env(safe-area-inset-bottom,0px));border-top:1px solid var(--rule);background:var(--panel);min-width:0}
 .route-bar,.entry{display:grid;grid-template-columns:minmax(0,1fr) max-content;gap:6px;align-items:stretch}
 .route-bar label[for='chat-mode']{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
 #opencode-route{min-width:0}
 #opencode-route label{display:flex;align-items:center;gap:6px;min-height:44px;padding:5px 8px;border:1px solid var(--rule);border-radius:11px;font-size:.77rem;font-weight:650;cursor:pointer;white-space:nowrap}
 #opencode-route label:has(input:checked){background:#193b33;border-color:#548b77;color:var(--accent)}
 #opencode-route input{width:17px;height:17px;margin:0;accent-color:var(--accent);flex:none}
 #question{display:block;width:100%;min-height:50px;max-height:132px;padding:8px 9px;border:1px solid var(--rule);border-radius:12px;background:#0d1720;color:var(--ink);resize:vertical;font-size:16px}
 #send{background:var(--accent);border-color:transparent;color:#0b2720;padding-inline:12px}
 .attachments{display:flex;gap:6px;align-items:center;min-width:0}
 label[for='file']{border-radius:10px;border:1px solid transparent;justify-content:flex-start;padding:3px 6px;color:var(--light);min-height:44px;cursor:pointer}
 #file:focus-visible+label{outline:2px solid var(--accent)}
 #file{position:absolute;width:1px;height:1px;opacity:0}
 #selected-file,#send-state{color:var(--light);margin:0;font-size:.75rem;min-width:0;overflow-wrap:anywhere}
 #send-state:empty,#selected-file:empty{display:none}
 #pc-stats{position:fixed;inset:auto 0 0;width:min(100%,660px);max-width:100%;max-height:min(86dvh,720px);margin:0 auto;border:1px solid var(--rule);border-radius:21px 21px 0 0;padding:12px 14px max(16px,env(safe-area-inset-bottom,0px));background:var(--panel);color:var(--ink);overflow:auto}
 #pc-stats::backdrop{background:#0009}
 .sheet-head{display:flex;justify-content:space-between;align-items:center;gap:7px}
 .sheet-head h2{font-size:1.1rem}
 #state{display:block;color:var(--light);font-size:.73rem;margin:4px 0 8px}
 #grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:7px}
 .metric{--accent:#8ef2d3;background:#152430;border:1px solid var(--rule);border-radius:12px;padding:8px 9px;min-width:0}
 .metric[data-key='ram'],.metric[data-key='disk']{--accent:#a8c8ff}
 .metric[data-key='vram']{--accent:#ccb0ff}.metric[data-key='context']{--accent:#f9cb84}
 .metric h2{font-size:.70rem;font-weight:650;margin:0 0 4px;color:var(--light)}
 .metric strong{display:block;color:var(--accent);font-size:clamp(.88rem,4vw,1.3rem);line-height:1.2;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
 .card-detail{margin:4px 0 0;font-size:.7rem;line-height:1.35;color:var(--light);overflow-wrap:anywhere}
 .spark{display:block;width:100%;height:14px;margin-top:5px;border-bottom:1px solid var(--rule)}
 .meter{height:3px;background:var(--rule);border-radius:4px;margin-top:7px;overflow:hidden}
 .meter i{display:block;height:100%;width:0;background:var(--accent)}
 .metric[data-key='context'],.metric[data-key='disk'],.inference{grid-column:1/-1}
 .inference strong{font-size:.9rem;color:var(--ink)}
 #pc-stats details{margin-top:11px;color:var(--light);font-size:.79rem}
 #pc-stats details summary{min-height:38px;cursor:pointer}
 #pc-stats footer{font-size:.8rem;margin-top:6px}
 @media(max-width:345px){
  .masthead{padding-inline:9px}.brand{grid-template-columns:minmax(0,1fr)}.emblem{display:none}
  #projects,.conversation-head{padding-inline:9px}.head-actions button{padding-inline:3px}
  .route-bar label{font-size:.73rem}#chat{padding-inline:8px}
  .message{max-width:97%}
 }
 @media(min-width:650px){#grid{grid-template-columns:repeat(3,minmax(0,1fr))}}
 #app[data-typing='compact'] #projects,#app[data-typing='compact'] .conversation-head,#app[data-typing='compact'] .attachments{display:none}
 #app[data-typing='compact']{grid-template-rows:auto minmax(0,1fr) auto}
</style></head>
<body><main id='app'>
<header class='masthead'>
 <div class='brand'><span class='emblem' aria-hidden='true'>A</span><div><h1>Atelier</h1><p id='model'>Connexion au PC…</p></div></div>
 <nav class='nav-actions' aria-label='Atelier et OpenCode'><button type='button' id='metrics-open' aria-haspopup='dialog'><span class='signal' aria-hidden='true'></span>Stats</button><a class='control' id='open-opencode' target='_blank' rel='noopener noreferrer'>OpenCode ↗</a></nav>
</header>
<section id='projects'><label for='project'>Dossier</label><select id='project' disabled aria-describedby='project-state'><option>Chargement…</option></select><small id='project-state' role='status'></small></section>
<section class='conversation' aria-label='Conversation partagée'>
 <div class='conversation-head'><h2>Conversation</h2><div class='head-actions'><button type='button' id='latest' hidden>↓ Dernier message</button><button type='button' id='clear' disabled>Nouveau chat</button></div></div>
 <div id='thread'><div id='shared-history'></div><p id='empty-chat' hidden>Écris un message pour commencer.</p>
 <section id='agent-run' aria-label='Suivi de l’agent' hidden>
  <strong id='agent-state' role='status'></strong><p id='agent-progress'></p>
  <div id='agent-approval' hidden><strong id='approval-kind'></strong><pre id='approval-text'></pre><button type='button' id='approve'>Autoriser</button><button type='button' id='deny'>Refuser</button></div>
  <p id='agent-answer'></p><a id='agent-opencode' target='_blank' rel='noopener noreferrer' hidden>Ouvrir cette session dans OpenCode</a>
  <details id='agent-review' hidden><summary>Voir les changements</summary><pre id='agent-files'></pre><pre id='agent-diff'></pre></details>
  <button id='agent-cancel' type='button' hidden>Arrêter la tâche</button>
  <button id='agent-apply' type='button' hidden>Appliquer au projet</button><button id='agent-archive' type='button' hidden>Garder la copie</button>
  <p id='agent-error' role='status' hidden></p>
 </section></div>
</section>
<form id='chat'>
 <p id='send-state' role='status'></p>
 <div class='route-bar'><label for='chat-mode'>Mode Atelier</label><select id='chat-mode'><option value='chat'>Discussion</option><option value='agent' disabled>Agent projet</option></select>
 <div id='opencode-route'><label><input id='use-opencode' type='checkbox' disabled> Envoyer à OpenCode</label></div></div>
 <div class='entry'><textarea required id='question' rows='2' aria-label='Message' placeholder='Ton message…'></textarea><button id='send' disabled>Envoyer</button></div>
 <div class='attachments'><input id='file' type='file' aria-label='Joindre un document, une image, une archive, un son ou une vidéo'><label for='file'>＋ Joindre</label><span id='selected-file'></span></div>
</form>
<dialog id='pc-stats' aria-labelledby='stats-title'>
 <header class='sheet-head'><h2 id='stats-title'>Statistiques du PC</h2><button id='metrics-close' type='button'>Fermer</button></header>
 <small id='state' role='status'></small><section id='grid' aria-label='Mesures du PC'></section>
 <details><summary>Droits et dossiers</summary><p>En mode Agent projet, Atelier travaille dans une copie du dossier sélectionné. Les commandes et le web peuvent demander ton accord.</p><p>Avec OpenCode, la session travaille sur le dossier sélectionné selon ses autorisations.</p></details>
 <footer><a href='/'>Interface de llama.cpp</a></footer>
</dialog>
</main>
<script>
const atelierPath=location.pathname.startsWith('/atelier')?'/atelier':'';
const statusPath=atelierPath+'/status';
(()=>{
 const by=id=>document.getElementById(id),sessions=new Map(),picker=by('project');
 const projectsPath=atelierPath+'/projects';
 const viewport=window.visualViewport;
 function resizeViewport(){
  const app=by('app');
  if(!viewport||viewport.scale!==1)return;
  app.style.setProperty('--viewport-height',Math.round(viewport.height)+'px');
  app.dataset.typing=viewport.height<470&&document.activeElement===by('question')?'compact':'';
 }
 viewport?.addEventListener('resize',resizeViewport);
 by('question').addEventListener('focus',resizeViewport);
 by('question').addEventListener('blur',resizeViewport);
 resizeViewport();
 by('metrics-open').onclick=()=>by('pc-stats').showModal();
 by('metrics-close').onclick=()=>by('pc-stats').close();
 const thread=by('thread');
 function nearLatest(){return thread.scrollHeight-thread.scrollTop-thread.clientHeight<130}
 function followLatest(){thread.scrollTop=thread.scrollHeight;by('latest').hidden=true}
 thread.addEventListener('scroll',()=>{by('latest').hidden=nearLatest()},{passive:true});
 by('latest').onclick=followLatest;
 function messageBody(node,text){
  for(const [index,part] of text.split(/(?:^|\n)[\x60]{3}[^\n]*\n([\s\S]*?)\n[\x60]{3}(?=\n|$)/g).entries()){
   if(!part.trim())continue;
   const box=document.createElement(index%2?'pre':'p');
   if(index%2){const code=document.createElement('code');code.textContent=part;box.append(code)}
   else{box.className='message-text';box.textContent=part.trim()}
   node.append(box);
  }
 }
 function renderConversation(text,force){
  const follow=force||nearLatest(),before=thread.scrollTop;
  const destination=by('shared-history');
  const parts=text.replace(/\r\n/g,'\n').split(/(?:^|\n\n)(TOI|ATELIER|OPENCODE|CONTEXTE)( · IPHONE)?\n/g);
  const items=document.createDocumentFragment();
  function add(owner,from,text){
   if(!text.trim())return;
   const extra=owner==='CONTEXTE';
   const message=document.createElement(extra?'details':'article');
   message.className='message'+(extra?' context':owner==='TOI'?' user':'');
   const label=document.createElement(extra?'summary':'div');
   label.className='message-meta';
   label.textContent={TOI:'Toi',ATELIER:'Atelier',OPENCODE:'OpenCode',CONTEXTE:'Contexte'}[owner]||'Historique';
   if(from){const small=document.createElement('small');small.textContent='iPhone';label.append(small)}
   message.append(label);messageBody(message,text);items.append(message);
  }
  if(parts[0])add('',false,parts[0]);
  for(let n=1;n<parts.length;n+=3)add(parts[n],parts[n+1],parts[n+2]||'');
  destination.replaceChildren(items);
  by('empty-chat').hidden=destination.childElementCount>0;
  if(follow)followLatest();else thread.scrollTop=before;
 }
 function showFile(){
  by('selected-file').textContent=by('file').files[0]?.name||'';
 }
 by('file').addEventListener('change',showFile);
 const openCodeOrigin=new URL(location.href);
 openCodeOrigin.port=['localhost','127.0.0.1'].includes(openCodeOrigin.hostname)?'28894':'18084';
 const openCodeBase=openCodeOrigin.origin;
 const openCodeKey=btoa(openCodeBase).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
 const nativeRoot=openCodeBase+'/';
 by('open-opencode').href=nativeRoot;
 const openCodeLink=id=>openCodeBase+'/server/'+openCodeKey+'/session/'+encodeURIComponent(id);
 function renderRoute(){
  const selected=by('use-opencode');
  const unavailable=remoteBusy||sending||changing||!ready||listFailed;
  by('send').disabled=by('clear').disabled=unavailable;
  selected.disabled=active==='none'||unavailable;
  by('chat-mode').disabled=selected.checked||unavailable;
  picker.disabled=unavailable||available.length===0;
  if(active==='none')selected.checked=false;
 }
 by('use-opencode').onchange=renderRoute;
 let active='none',available=[],changing=false,listFailed=false,version=0;
 let sending=false,remoteBusy=false,ready=false,conversationRevision=-1;
 let run=null,agentAction=false,agentVersion=0;
 const agentPath=project=>atelierPath+'/agent?project='+encodeURIComponent(project);
 const agentLabels={running:'Agent en cours',review:'Changements prêts à vérifier',applying:'Intégration en cours',applied:'Projet mis à jour',done:'Tâche terminée',failed:'Tâche en erreur',canceled:'Tâche arrêtée',archived:'Copie conservée'};
 function renderAgent(data){
  const follow=nearLatest();
  run=data;
  by('agent-run').hidden=!data||!['running','failed','review','applying'].includes(data.state);
  if(!data)return;
  by('agent-state').textContent=(data.useOpenCode?'OpenCode · ':'')+(agentLabels[data.state]||'État de la tâche');
  const nativeLink=by('agent-opencode');
  nativeLink.hidden=!data.openCodeSession;
  if(data.openCodeSession)nativeLink.href=openCodeLink(data.openCodeSession);
  by('agent-progress').textContent=data.state==='running'&&!data.approval?data.progress:'';
  by('agent-answer').textContent=data.state==='running'||data.state==='failed'?data.answer||'':'';
  by('agent-approval').hidden=!data.approval;
  if(data.approval){
   by('approval-kind').textContent=data.approval.kind;
   by('approval-text').textContent=data.approval.text;
  }
  by('agent-review').hidden=!data.files.length;
  by('agent-files').textContent=data.files.join('\n');
  by('agent-diff').textContent=data.preview||'';
  by('agent-cancel').hidden=data.state!=='running';
  by('agent-apply').hidden=by('agent-archive').hidden=data.state!=='review';
  for(const key of ['approve','deny','agent-cancel','agent-apply','agent-archive'])by(key).disabled=agentAction;
  if(follow)followLatest();
 }
 async function pollAgent(){
  if(!ready||agentAction)return;
  const project=active,stamp=agentVersion;
  try{
   const response=await fetch(agentPath(project),{cache:'no-store'});
   if(!response.ok)return;
   const data=await response.json();
   if(project===active&&stamp===agentVersion&&!agentAction)renderAgent(data);
  }catch(ignore){}
 }
 async function sendAgent(project,action,body,query=''){
  const response=await fetch(agentPath(project)+'&action='+action+query,{method:'POST',
   headers:{'X-Atelier-Agent':'1','Content-Type':'text/plain; charset=utf-8'},body});
  const data=await response.json().catch(()=>null);
  if(!response.ok){
   const message=response.status===423?'Atelier est occupé par une autre tâche.':response.status===403?
    'Connecte l’iPhone au même compte Tailscale que le PC.':response.status===409?'Le projet ou la tâche a changé.':'Action impossible ('+response.status+').';
   throw Error(data?.error||message);
  }
  return data;
 }
 function agentError(text){by('agent-error').textContent=text;by('agent-error').hidden=!text}
 async function actionAgent(action,extra=''){
  if(!run||agentAction)return;
  const job=run;agentVersion++;agentAction=true;agentError('');renderAgent(job);
  try{
   const data=await sendAgent(job.project,action,undefined,'&id='+job.id+extra);
   if(active===job.project)renderAgent(data);
  }catch(error){agentError(error.message)}
  finally{agentAction=false;renderAgent(run);pollAgent()}
 }
 by('approve').onclick=()=>run?.approval&&actionAgent('approve','&approval='+run.approval.id+'&allow=yes');
 by('deny').onclick=()=>run?.approval&&actionAgent('approve','&approval='+run.approval.id+'&allow=no');
 by('agent-cancel').onclick=()=>actionAgent('cancel');
 by('agent-apply').onclick=()=>actionAgent('apply');
 by('agent-archive').onclick=()=>actionAgent('archive');
 setInterval(pollAgent,1600);
 function session(id){
  if(!sessions.has(id))sessions.set(id,{draft:''});
  return sessions.get(id);
 }
 const conversationPath=id=>atelierPath+'/conversation?project='+encodeURIComponent(id);
 async function pollConversation(){
  if(!ready)return;
  const project=active;
  try{
   const response=await fetch(conversationPath(project),{cache:'no-store'});
   if(!response.ok)return;
   const data=await response.json();
   if(project!==active||data.revision<conversationRevision)return;
   if(data.revision!==conversationRevision){
    const first=conversationRevision<0;
    conversationRevision=data.revision;
    remoteBusy=data.busy;
    renderConversation(data.history,first);
    by('open-opencode').href=data.openCodeSession?openCodeLink(data.openCodeSession):nativeRoot;
    renderRoute();
   }
  }catch(ignore){}
 }
 setInterval(pollConversation,1300);
 function showProjects(data){
  const switched=active!==data.active,hadFile=switched&&by('file').files.length;
  if(switched){
   session(active).draft=by('question').value;
   active=data.active;
   const current=session(active);
   renderConversation('',true);
   conversationRevision=-1;remoteBusy=false;
   by('question').value=current.draft;by('file').value='';showFile();
   by('chat-mode').options[1].disabled=active==='none';
   by('chat-mode').value=active==='none'?'chat':'agent';
   renderRoute();
   agentVersion++;agentError('');renderAgent(null);pollAgent();
  }
  const previous=available;
  available=data.projects;
  if(picker.options.length===1||JSON.stringify(previous)!==JSON.stringify(available)){
   picker.replaceChildren(new Option('Sans dossier','none'),...available.map(item=>new Option(item.name+(item.location?' · '+item.location:''),item.id)));
  }
  picker.value=active;
  ready=true;
  renderRoute();pollConversation();pollAgent();
  if(hadFile)by('project-state').textContent='Projet changé. Sélectionne de nouveau le fichier si nécessaire.';
  else if(!available.length&&!by('project-state').textContent)by('project-state').textContent='Ouvre un dossier dans Atelier Windows.';
 }
 async function loadProjects(){
  const current=version;
  try{
   const response=await fetch(projectsPath,{cache:'no-store'});
   if(current!==version||changing)return;
   if(response.status===403){
    listFailed=true;renderRoute();by('project-state').textContent='Connecte l’iPhone au même compte Tailscale que le PC.';return;
   }
   if(!response.ok)throw Error();
   const data=await response.json();
   if(current===version&&!changing){
    if(listFailed)by('project-state').textContent='';
    listFailed=false;showProjects(data);
   }
  }catch(error){if(current===version&&!changing){listFailed=true;renderRoute();by('project-state').textContent='Liste des projets indisponible.'}}
 }
 picker.onchange=async()=>{
  if(changing||picker.value===active)return;
  changing=true;version++;renderRoute();
  by('project-state').textContent='Ouverture du dossier…';
  try{
   const response=await fetch(projectsPath,{method:'POST',headers:{'X-Atelier-Project':picker.value,'X-Atelier-Expected-Project':active}});
   if(response.status===423)throw Error('Atelier Windows a une tâche ou un brouillon en cours.');
   if(response.status===409)throw Error('Le projet actif a changé sur le PC. La liste a été resynchronisée.');
   if(!response.ok)throw Error('Impossible d’ouvrir ce dossier.');
   by('project-state').textContent='';
   showProjects(await response.json());
  }catch(error){picker.value=active;by('project-state').textContent=error.message}
  finally{changing=false;renderRoute();loadProjects()}
 };
 loadProjects();setInterval(loadProjects,4000);
 by('clear').onclick=async()=>{
  if(sending||remoteBusy)return;
  const project=active;
  sending=true;renderRoute();
  try{
   const response=await fetch(conversationPath(project),{method:'POST',headers:{'X-Atelier-Agent':'1'}});
   if(!response.ok)throw Error('La conversation est occupée ou le dossier a changé.');
   session(project).draft='';
   if(project===active){by('question').value='';by('file').value='';showFile();renderAgent(null)}
   by('send-state').textContent='';
   await pollConversation();pollAgent();
  }catch(error){by('send-state').textContent=error.message}
  finally{sending=false;renderRoute()}
 };
 async function attachment(file){
  if(!file)return '';
  if(file.size>256*1024*1024)throw Error('Limite par fichier : 256 Mio.');
  const ext=file.name.match(/\.[a-z0-9]+$/i);
  const response=await fetch(atelierPath+'/document',{method:'POST',headers:{'X-Atelier-Format':ext?ext[0].toLowerCase():''},body:file});
  if(!response.ok)throw Error('Lecture impossible ('+response.status+'). '+(await response.text()).slice(0,240));
  return '\n[Fichier joint : '+file.name+']\n'+await response.text()+'\n[Fin du fichier joint]';
 }
 by('chat').onsubmit=async e=>{
  e.preventDefault();
  const question=by('question'),q=question.value.trim();
  if(!q||by('send').disabled)return;
  const project=active,file=by('file').files[0];
  const backend=by('use-opencode').checked?'opencode':by('chat-mode').value==='chat'?'discussion':'';
  sending=true;renderRoute();
  by('send-state').textContent='Envoi…';
  try{
   const extra=await attachment(file);
   agentVersion++;agentAction=true;agentError('');
   try{
    const data=await sendAgent(project,'start',q+extra,backend?'&backend='+backend:'');
    remoteBusy=!data||data.state==='running';
    session(project).draft='';
    if(active===project){
     if(question.value.trim()===q)question.value='';
     if(file===by('file').files[0]){by('file').value='';showFile()}
     renderAgent(data);
    }
    by('send-state').textContent='';
   }finally{agentAction=false;pollAgent();pollConversation()}
  }catch(error){by('send-state').textContent=error.message}
  finally{sending=false;renderRoute();loadProjects()}
 };
})();</script>
<script>
(()=>{
 const el=id=>document.getElementById(id);
 const titles={context:'Contexte LLM · tokens',inference:'Inférence locale',cpu:'CPU',ram:'RAM',gpu:'GPU',vram:'VRAM',disk:'Stockage'};
 const cards={};
 for(const [key,title] of Object.entries(titles)){
  const card=document.createElement('article'),label=document.createElement('h2'),value=document.createElement('strong');
  card.className='metric';card.dataset.key=key;
  label.textContent=title;value.textContent='—';card.append(label,value);
  const chart=document.createElement('canvas'),meter=document.createElement('div'),bar=document.createElement('i');
  chart.className='spark';chart.width=256;chart.height=32;chart.hidden=true;chart.setAttribute('aria-hidden','true');
  meter.className='meter';meter.hidden=true;meter.setAttribute('aria-hidden','true');meter.append(bar);
  const detail=document.createElement('div');
  if(key==='inference'){card.classList.add('inference');card.append(detail)}
  else card.append(chart,meter,detail);
  cards[key]={value,chart,meter,bar,detail};el('grid').append(card);
 }
 function render(key,data){
  const card=cards[key];
  card.value.textContent=data.value||'—';
  card.detail.replaceChildren();
  for(const text of [data.detail,...(data.details||[])].filter(Boolean)){
   const line=document.createElement('p');line.className='card-detail';line.textContent=text;card.detail.append(line);
  }
  const history=Array.isArray(data.history)?data.history:[];
  const showChart=history.filter(Number.isFinite).length>1;
  card.chart.hidden=!showChart;
  card.meter.hidden=showChart||!Number.isFinite(data.percent);
  card.bar.style.width=(Number.isFinite(data.percent)?Math.max(0,Math.min(data.percent,100)):0)+'%';
  if(!showChart)return;
  const canvas=card.chart,plot=canvas.getContext('2d');
  if(!plot)return;
  plot.clearRect(0,0,canvas.width,canvas.height);
  plot.strokeStyle=getComputedStyle(canvas).getPropertyValue('--accent').trim();
  plot.lineWidth=2;plot.beginPath();
  let continuing=false;
  history.forEach((point,index)=>{
   if(!Number.isFinite(point)){continuing=false;return}
   const x=canvas.width*index/(history.length-1),y=canvas.height-2-(canvas.height-4)*point/100;
   if(continuing)plot.lineTo(x,y);else plot.moveTo(x,y);
   continuing=true;
  });
  plot.stroke();
 }
 let lastUpdate=null,desktopInference='',modelState='',serverRate='';
 function renderInference(){
  const details=[];
  if(serverRate)details.push('Dernière génération llama.cpp · '+serverRate);
  if(desktopInference&&!serverRate)details.push(desktopInference);
  render('inference',{value:modelState,details});
 }
 async function poll(){
  try{
   const response=await fetch(statusPath,{cache:'no-store'});
   if(!response.ok)throw Error();
   const state=await response.json(),timestamp=Date.parse(state.timestamp);
   if(!Number.isFinite(timestamp))throw Error();
   lastUpdate=new Date(timestamp);
   el('metrics-open').dataset.live=String(Date.now()-timestamp<=20000);
   for(const key of ['cpu','ram','gpu','vram','disk']) render(key,state.cards?.[key]||{value:state[key]});
   const context=state.contextCard||{value:state.context};
   if(Number.isFinite(state.cachedTokens))context.details=[...(context.details||[]),state.cachedTokens.toLocaleString('fr-FR')+' tokens réutilisés pour la requête en cours'];
   render('context',context);
   modelState=state.modelState||'';
   serverRate=state.serverRate||'';
   desktopInference=state.inference==='Inférence —'?'':state.inference;
   renderInference();
   el('model').textContent=state.model;
   el('state').textContent=(Date.now()-timestamp>20000?'Dernière mesure à ':'Mis à jour à ')+lastUpdate.toLocaleTimeString();
  }catch(e){
   el('metrics-open').dataset.live='false';
   el('state').textContent=lastUpdate?'Connexion perdue · dernière mesure à '+lastUpdate.toLocaleTimeString():'Mesures indisponibles · vérifie que l’Atelier est ouvert sur le PC.';
  }finally{setTimeout(poll,4000)}
 }
 poll();
})();</script></body></html>";

    static string Run(string args)
    {
        string cli=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"Tailscale\tailscale.exe");
        var r=Machine.Execute(cli,args,null,7000);
        if(r.ExitCode!=0)throw new InvalidOperationException(r.Output.Trim());
        return r.Output;
    }
    static Dictionary<string,object> Dict(object data){return data as Dictionary<string,object>??new Dictionary<string,object>();}
    static object Get(object data,string key){object v;return Dict(data).TryGetValue(key,out v)?v:null;}
    sealed class State{public string Url,Message,OwnerLogin;public bool ChatOn,MonitorOn,RightsOn,Conflict;}
    static State Read()
    {
        var s=new State();
        var json=new JavaScriptSerializer{MaxJsonLength=4000000};
        var status=json.DeserializeObject(Run("status --json"));
        string ownerId=Convert.ToString(Get(Get(status,"Self"),"UserID"));
        s.OwnerLogin=Convert.ToString(Get(Get(Get(status,"User"),ownerId),"LoginName"));
        string host=Convert.ToString(Get(Get(status,"Self"),"DNSName")).TrimEnd('.');
        if(!Equals(Get(status,"BackendState"),"Running")||host.Length==0){s.Message="Tailscale · "+Get(status,"BackendState");return s;}
        string key=host+":"+Port;
        s.Url="http://"+key+"/atelier/";
        var cfg=json.DeserializeObject(Run("serve status --json"));
        var handlers=Dict(Get(Get(Get(cfg,"Web"),key),"Handlers"));
        s.ChatOn=Equals(Get(Get(handlers,"/"),"Proxy"),Chat);
        s.MonitorOn=Equals(Get(Get(handlers,"/atelier"),"Proxy"),Monitor);
        s.RightsOn=Equals(Get(Get(handlers,MobileCompletions.Route),"Proxy"),Monitor+"/completion");
        var tcp=Get(Get(cfg,"TCP"),Port);
        s.Conflict=Equals(Get(Get(cfg,"AllowFunnel"),key),true) || (tcp!=null && (handlers.Count==0 || !Equals(Get(tcp,"HTTP"),true))) ||
            handlers.Count!=(s.ChatOn?1:0)+(s.MonitorOn?1:0)+(s.RightsOn?1:0);
        s.Message=s.Conflict?"Port utilisé par une autre configuration.":s.ChatOn&&s.MonitorOn?"Connecté · chat et suivi matériel partagés":s.ChatOn||s.MonitorOn?"Partage partiellement actif":"Connecté · partage arrêté";
        return s;
    }
    static void Change(bool enable)
    {
        var s=Read();
        if(s.Url==null||s.Conflict)throw new InvalidOperationException(s.Message);
        if(enable){
            if(!s.ChatOn)Run("serve --bg --http="+Port+" "+Chat);
            if(!s.MonitorOn)Run("serve --bg --http="+Port+" --set-path=/atelier "+Monitor);
            if(!s.RightsOn)SetRights(true);
        }else{
            if(s.RightsOn)SetRights(false);
            if(s.MonitorOn)Run("serve --http="+Port+" --set-path=/atelier off");
            if(s.ChatOn)Run("serve --http="+Port+" --set-path=/ off");
        }
    }
    public void Show(Form owner)
    {
        using(var f=new Form{Text="Atelier · Accès iPhone",Width=560,Height=245,StartPosition=FormStartPosition.CenterParent})
        using(var flow=new FlowLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(12),FlowDirection=FlowDirection.TopDown,WrapContents=false}){
            f.Controls.Add(flow);
            var state=new Label{AutoSize=true,Text="Vérification de Tailscale…"};
            var url=new TextBox{ReadOnly=true,Width=500};
            var hint=new Label{AutoSize=true,Text="Sur l’iPhone, active Tailscale avec le même compte, puis ouvre le lien dans Safari."};
            var row=new FlowLayoutPanel{Width=500,Height=45};
            var toggle=new Button{Text="Partage",AutoSize=true,Enabled=false};
            var copy=new Button{Text="Copier le lien",AutoSize=true,Enabled=false};
            var refresh=new Button{Text="Actualiser",AutoSize=true};
            row.Controls.AddRange(new Control[]{toggle,copy,refresh});flow.Controls.AddRange(new Control[]{state,url,hint,row});
            bool enable=true;
            Func<Task> read=async delegate{
                toggle.Enabled=copy.Enabled=refresh.Enabled=false;
                try{var s=await Task.Run((Func<State>)Read);if(f.IsDisposed)return;ownerLogin=s.OwnerLogin;
                    state.Text=s.Message;url.Text=s.Url??"";enable=!(s.ChatOn&&s.MonitorOn);
                    toggle.Text=enable?"Activer le partage":"Arrêter le partage";toggle.Enabled=s.Url!=null&&!s.Conflict;copy.Enabled=!enable&&!s.Conflict;
                }catch(Exception e){if(!f.IsDisposed)state.Text=e.Message;}
                finally{if(!f.IsDisposed)refresh.Enabled=true;}
            };
            copy.Click+=delegate{Clipboard.SetText(url.Text);state.Text="Lien copié.";};
            toggle.Click+=async delegate{toggle.Enabled=refresh.Enabled=copy.Enabled=false;
                string error=null;try{if(enable)Start();await Task.Run(()=>Change(enable));}catch(Exception e){error=e.Message;}
                if(!f.IsDisposed){await read();if(error!=null&&!f.IsDisposed)state.Text=error;}};
            refresh.Click+=async delegate{await read();};f.Shown+=async delegate{await read();};f.ShowDialog(owner);
        }
    }
}
