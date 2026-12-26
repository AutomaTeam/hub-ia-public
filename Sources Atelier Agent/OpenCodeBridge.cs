using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class OpenCodeBridge
{
    internal const string Origin = "http://127.0.0.1:28894";
    static readonly HttpClient Http = new HttpClient(new HttpClientHandler {
        UseProxy = false, AllowAutoRedirect = false
    }) { Timeout = TimeSpan.FromSeconds(15) };
    readonly Dictionary<string, string> sessions = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    readonly string config = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
        ".config", "opencode", "service.json");

    readonly string sessionIndex;

    public OpenCodeBridge(string sessionIndex)
    {
        this.sessionIndex = sessionIndex;
        try {
            if (!File.Exists(sessionIndex)) return;
            var saved = Json().Deserialize<Dictionary<string, string>>(File.ReadAllText(sessionIndex));
            if (saved != null)
                foreach (var entry in saved)
                    if (IsId(entry.Value, "ses")) sessions[entry.Key] = entry.Value;
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
    }

    void SaveSessions()
    {
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(sessionIndex));
            string temp = sessionIndex + ".tmp";
            File.WriteAllText(temp, Json().Serialize(sessions));
            if (File.Exists(sessionIndex)) File.Replace(temp, sessionIndex, null);
            else File.Move(temp, sessionIndex);
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    static JavaScriptSerializer Json()
    {
        return new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
    }

    public string Current(string folder)
    {
        if (folder == null) return null;
        lock (sessions) { string id; return sessions.TryGetValue(folder, out id) ? id : null; }
    }

    public void NewChat(string folder)
    {
        if (folder == null) return;
        lock (sessions) { if (sessions.Remove(folder)) SaveSessions(); }
    }

    public static string SessionUrl(string origin, string id)
    {
        if (string.IsNullOrEmpty(id)) return origin + "/";
        string key = Convert.ToBase64String(Encoding.UTF8.GetBytes(origin)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
        return origin + "/server/" + key + "/session/" + id;
    }

    static object Value(object value, string key)
    {
        var row = value as IDictionary<string, object>;
        object field;
        return row != null && row.TryGetValue(key, out field) ? field : null;
    }

    static string Text(object value, string key) { return Value(value, key) as string; }

    static object[] Rows(object value) { return value as object[] ?? new object[0]; }

    string Credentials()
    {
        if (!File.Exists(config))
            throw new InvalidOperationException("Démarre le service OpenCode sur le PC.");
        var password = Text(Json().DeserializeObject(File.ReadAllText(config)), "password");
        if (string.IsNullOrEmpty(password))
            throw new InvalidOperationException("Le service OpenCode doit disposer d’un mot de passe local.");
        return Convert.ToBase64String(Encoding.UTF8.GetBytes("opencode:" + password));
    }

    static async Task<object> Request(string credentials, HttpMethod method, string path, object payload,
        CancellationToken token, bool missingOkay = false)
    {
        using (var request = new HttpRequestMessage(method, Origin + "/api/" + path)) {
            request.Headers.Authorization = new AuthenticationHeaderValue("Basic", credentials);
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
            if (payload != null) request.Content = new StringContent(Json().Serialize(payload), Encoding.UTF8, "application/json");
            using (var response = await Http.SendAsync(request, token).ConfigureAwait(false)) {
                if (missingOkay && (response.StatusCode == HttpStatusCode.NotFound || response.StatusCode == HttpStatusCode.Conflict))
                    return null;
                if (!response.IsSuccessStatusCode)
                    throw new InvalidOperationException("OpenCode a répondu HTTP " + (int)response.StatusCode + ".");
                var body = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                return body.Length == 0 ? null : Value(Json().DeserializeObject(body), "data");
            }
        }
    }

    static bool IsId(string id, string prefix)
    {
        return id != null && id.Length <= 80 && Regex.IsMatch(id, "^" + prefix + "_[a-zA-Z0-9]+$");
    }

    static long Timestamp(object row)
    {
        return Convert.ToInt64(Value(Value(row, "time"), "created") ?? 0L);
    }

    public async Task<string> Send(string folder, string prompt, Action<string> sessionChanged,
        Action<string, string> update, Func<string, string, Task<bool>> confirm, CancellationToken token)
    {
        if (!Directory.Exists(folder)) throw new InvalidOperationException("Choisis un dossier pour la demande OpenCode.");
        string credentials = Credentials();
        string id = Current(folder);
        if (IsId(id, "ses")) {
            var existing = await Request(credentials, HttpMethod.Get, "session/" + id, null, token, true).ConfigureAwait(false);
            if (!string.Equals(Text(Value(existing, "location"), "directory"), folder, StringComparison.OrdinalIgnoreCase)) id = null;
        }
        if (id == null) {
            var session = await Request(credentials, HttpMethod.Post, "session",
                new { title = "Atelier · " + new DirectoryInfo(folder).Name, location = new { directory = folder } }, token).ConfigureAwait(false);
            id = Text(session, "id");
            if (!IsId(id, "ses")) throw new InvalidOperationException("OpenCode n’a pas créé de session.");
            lock (sessions) { sessions[folder] = id; SaveSessions(); }
        }
        if (sessionChanged != null) sessionChanged(id);

        string path = "session/" + id;
        var active = await Request(credentials, HttpMethod.Get, "session/active", null, token).ConfigureAwait(false);
        if (Value(active, id) != null)
            throw new InvalidOperationException("Cette session travaille déjà dans OpenCode. Attends sa réponse ou ouvre un nouveau chat.");
        token.ThrowIfCancellationRequested();
        var sent = await Request(credentials, HttpMethod.Post, path + "/prompt",
            new { text = prompt, delivery = "queue" }, CancellationToken.None).ConfigureAwait(false);
        string messageId = Text(sent, "id");
        long sentAt = Timestamp(sent);
        if (!IsId(messageId, "msg") || sentAt == 0)
            throw new InvalidOperationException("OpenCode n’a pas confirmé la réception du message.");

        var handled = new HashSet<string>();
        string answer = "";
        bool ownsTurn = true;
        OperationCanceledException stopped;
        try {
            while (true) {
                token.ThrowIfCancellationRequested();
                var log = Rows(await Request(credentials, HttpMethod.Get, path + "/message?limit=64", null, token).ConfigureAwait(false));
                var turn = log.TakeWhile(row => Text(row, "id") != messageId)
                    .Where(row => Timestamp(row) >= sentAt).Reverse().ToArray();
                var otherUser = turn.FirstOrDefault(row => Text(row, "type") == "user");
                if (otherUser != null) { ownsTurn = false; turn = turn.TakeWhile(row => !ReferenceEquals(row, otherUser)).ToArray(); }
                var lastAnswer = turn.Where(row => Text(row, "type") == "assistant")
                    .SelectMany(row => Rows(Value(row, "content")))
                    .Where(part => Text(part, "type") == "text")
                    .Select(part => Text(part, "text")).Where(text => !string.IsNullOrWhiteSpace(text)).ToArray();
                var final = turn.LastOrDefault(row => Text(row, "type") == "idle");
                var liveTool = turn.Reverse().Where(row => Text(row, "type") == "assistant")
                    .SelectMany(row => Rows(Value(row, "content")).Reverse())
                    .FirstOrDefault(part => Text(part, "type") == "tool" &&
                        (Text(Value(part, "state"), "status") == "running" || Text(Value(part, "state"), "status") == "streaming"));
                answer = string.Join(Environment.NewLine + Environment.NewLine, lastAnswer);
                if (update != null) update(liveTool == null ? "OpenCode traite la demande…" : "OpenCode · " + Text(liveTool, "name"), answer);
                if (final != null || !ownsTurn) {
                    var outcome = Text(final, "outcome");
                    if (outcome == "interrupted") throw new OperationCanceledException();
                    if (outcome == "failed")
                        throw new InvalidOperationException(Text(Value(final, "error"), "message") ?? "La tâche OpenCode a échoué.");
                    return string.IsNullOrWhiteSpace(answer) ? "OpenCode a terminé. Consulte la session pour le détail des outils." : answer;
                }

                if (confirm != null) {
                    var permissions = Rows(await Request(credentials, HttpMethod.Get, path + "/permission", null, token).ConfigureAwait(false));
                    foreach (var permission in permissions) {
                        var approval = Text(permission, "id");
                        if (!IsId(approval, "per") || !handled.Add(approval)) continue;
                        string kind = Text(permission, "action") ?? "Autorisation";
                        var resources = Rows(Value(permission, "resources")).OfType<string>();
                        string detail = (Text(permission, "message") ?? "") + Environment.NewLine + string.Join(Environment.NewLine, resources);
                        bool allow = await confirm(kind, AgentEngine.Clip(detail.Trim(), 4500)).ConfigureAwait(false);
                        token.ThrowIfCancellationRequested();
                        await Request(credentials, HttpMethod.Post, path + "/permission/" + approval + "/reply",
                            new { decision = allow ? "once" : "reject" }, token, true).ConfigureAwait(false);
                    }
                }
                await Task.Delay(1300, token).ConfigureAwait(false);
            }
        } catch (OperationCanceledException error) { stopped = error; }

        if (token.IsCancellationRequested && ownsTurn) {
            try { await Request(credentials, HttpMethod.Post, path + "/interrupt", null, CancellationToken.None, true).ConfigureAwait(false); }
            catch (HttpRequestException) { }
            catch (TaskCanceledException) { }
            catch (InvalidOperationException) { }
        }
        throw stopped;
    }
}
