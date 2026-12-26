using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

sealed class MobileAgentRun
{
    readonly object gate = new object();
    readonly CancellationTokenSource cancel = new CancellationTokenSource();
    readonly string request;
    string state = "running", progress = "Préparation du dossier…", answer, preview, patch;
    string approvalId, approvalKind, approvalText;
    string[] files = new string[0];
    TaskCompletionSource<bool> approval;
    IsolatedTask isolation;

    public readonly string Id = Guid.NewGuid().ToString("N");
    public readonly string Project;
    public readonly bool UseOpenCode, Discussion, FromMobile;
    public Action<string, string> ApprovalRequested;
    public Action SessionChanged;
    string openCodeSession;
    public string Request { get { return request; } }
    public string Outcome { get { lock (gate) return answer; } }
    public CancellationTokenSource Cancellation { get { return cancel; } }
    public bool CanReplace { get { lock (gate) return state != "running" && state != "review" && state != "applying"; } }

    public MobileAgentRun(string project, string request, bool useOpenCode = false, bool discussion = false, bool fromMobile = true)
    {
        Project = project;
        this.request = request;
        UseOpenCode = useOpenCode;
        Discussion = discussion;
        FromMobile = fromMobile;
    }

    public object Snapshot()
    {
        lock (gate)
            return new { id = Id, project = Project, state, progress, answer, files, preview, useOpenCode = UseOpenCode, openCodeSession,
                approval = approvalId == null ? null : new { id = approvalId, kind = approvalKind, text = approvalText } };
    }

    public void Cancel()
    {
        lock (gate) if (state != "running") return;
        cancel.Cancel();
    }

    public bool Reply(string id, bool allowed)
    {
        lock (gate) return approval != null && id == approvalId && approval.TrySetResult(allowed);
    }

    public bool HasApproval { get { lock (gate) return approval != null; } }

    public void ReplyCurrent(bool allowed)
    {
        lock (gate) if (approval != null) approval.TrySetResult(allowed);
    }

    bool Confirm(string kind, string text)
    {
        var response = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (gate) {
            if (cancel.IsCancellationRequested) return false;
            approval = response;
            approvalId = Guid.NewGuid().ToString("N");
            approvalKind = kind;
            approvalText = text;
        }
        try {
            var notify = ApprovalRequested;
            if (notify != null) notify(kind, text);
            return response.Task.Wait(300000, cancel.Token) && response.Task.Result;
        }
        finally {
            lock (gate) {
                approval = null;
                approvalId = approvalKind = approvalText = null;
            }
        }
    }

    void Report(string message)
    {
        lock (gate) progress = AgentEngine.Clip(message, 800);
    }

    void Finish(string status, string text)
    {
        lock (gate) {
            state = status;
            answer = text;
        }
    }

    public async Task Run(string folder, string history, bool web)
    {
        TaskNotebook notebook = null;
        try {
            var token = cancel.Token;
            bool audit = AgentEngine.RequestsAudit(request);
            string mode = audit ? AgentEngine.AuditMode : "Agent";
            notebook = new TaskNotebook(folder, request, mode, Report);
            if (!audit) {
                isolation = IsolatedTask.Start(folder);
                notebook.SetIsolation(isolation.DirectoryPath);
            }
            token.ThrowIfCancellationRequested();
            string work = isolation == null ? folder : isolation.Work;
            using (var engine = new AgentEngine(work, command => Confirm("Commande PowerShell", command), Report,
                notebook: notebook, approveWeb: web ? new Func<string, bool>(action => Confirm("Accès web", action)) : null)) {
                engine.FolderApproval = (command, location) =>
                    Confirm("Commande PowerShell", "Dossier : " + location + Environment.NewLine + Environment.NewLine + command);
                Report("Agent en cours sur le dossier sélectionné…");
                string model = await engine.Model(token).ConfigureAwait(false);
                string result = await engine.Run(model, mode, request, history, token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                string[] changed = new string[0];
                string diff = isolation == null ? null : isolation.Prepare(out changed);
                string excerpt = null;
                if (changed.Length > 0) {
                    using (var reader = new StreamReader(diff)) {
                        var buffer = new char[32000];
                        int count = reader.ReadBlock(buffer, 0, buffer.Length);
                        excerpt = new string(buffer, 0, count) + (reader.Peek() < 0 ? "" : "\nAperçu tronqué.");
                    }
                }
                notebook.Finish(engine.ProjectState ?? "Conclue", result);
                lock (gate) {
                    answer = result;
                    patch = diff;
                    files = changed;
                    preview = excerpt;
                    state = changed.Length > 0 ? "review" : "done";
                }
            }
        } catch (OperationCanceledException) {
            Finish("canceled", "Tâche arrêtée. Les éventuels changements restent dans la copie de travail.");
            if (notebook != null) notebook.Finish("Interrompue");
        } catch (Exception error) {
            Finish("failed", error.Message);
            if (notebook != null) notebook.Finish("Erreur", error.Message);
        }
    }

    public async Task RunDiscussion(string folder, string history)
    {
        try {
            using (var engine = new AgentEngine(folder, null, Report)) {
                string model = await engine.Model(cancel.Token).ConfigureAwait(false);
                var partial = new System.Text.StringBuilder();
                string reply = await engine.Run(model, "Discussion", request, history, cancel.Token, piece => {
                    partial.Append(piece);
                    lock (gate) answer = partial.ToString();
                }).ConfigureAwait(false);
                Finish("done", reply);
            }
        } catch (OperationCanceledException) { Finish("canceled", "Discussion arrêtée."); }
        catch (Exception error) { Finish("failed", error.Message); }
    }

    public async Task RunOpenCode(string folder, OpenCodeBridge bridge)
    {
        try {
            Report("Transmission à OpenCode…");
            string reply = await bridge.Send(folder, request,
                id => {
                    lock (gate) openCodeSession = id;
                    var changed = SessionChanged;
                    if (changed != null) changed();
                },
                (status, partial) => { lock (gate) { progress = status; answer = partial; } },
                (kind, detail) => Task.Run(() => Confirm("OpenCode · " + kind, detail)), cancel.Token).ConfigureAwait(false);
            Finish("done", reply);
        } catch (OperationCanceledException) {
            Finish("canceled", "Arrêt demandé à OpenCode. La session contient l’état de la tâche.");
        } catch (Exception error) {
            Finish("failed", error.Message);
        }
    }

    public bool Archive()
    {
        lock (gate) {
            if (state != "review") return false;
            state = "archived";
            return true;
        }
    }

    public bool Apply()
    {
        lock (gate) {
            if (state != "review") return false;
            if (File.Exists(Path.Combine(isolation.DirectoryPath, "integrated"))) {
                state = "applied";
                return true;
            }
            state = "applying";
        }
        try {
            isolation.Apply(patch, files);
            lock (gate) state = "applied";
        } catch {
            lock (gate) state = "review";
            throw;
        }
        return true;
    }
}
