using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Threading;
using System.Web.Script.Serialization;

static class GodotMap
{
    public sealed class Entry { public long Stamp, Length; public string[] Links; }
    public static string Query(string root, string query, CancellationToken token, string extension="", bool sensitive=false, int limit=40)
    {
        if (string.IsNullOrWhiteSpace(query)) return "Indique un fichier, signal ou UID à chercher.";
        string cache = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AtelierAgent", "Maps");
        Directory.CreateDirectory(cache);
        string id;
        using (var hash = SHA256.Create()) id = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(Path.GetFullPath(root).ToUpperInvariant()))).Replace("-", "");
        string path = Path.Combine(cache, id + ".json");
        var json = new JavaScriptSerializer { MaxJsonLength = 64000000 };
        var previous = new Dictionary<string, Entry>();
        try { if (File.Exists(path)) previous = json.Deserialize<Dictionary<string, Entry>>(File.ReadAllText(path)) ?? previous; }
        catch (ArgumentException) {} catch (IOException) {} catch (InvalidOperationException) {}
        var next = new Dictionary<string, Entry>();
        var pending = new Stack<string>();
        pending.Push(root);
        int skipped = 0;
        while (pending.Count > 0) {
            token.ThrowIfCancellationRequested();
            string[] entries;
            try { entries = Directory.GetFileSystemEntries(pending.Pop()); }
            catch (IOException) { skipped++; continue; }
            catch (UnauthorizedAccessException) { skipped++; continue; }
            foreach (string file in entries) {
                try {
                token.ThrowIfCancellationRequested();
                var attr = File.GetAttributes(file);
                if ((attr & FileAttributes.ReparsePoint) != 0) continue;
                if ((attr & FileAttributes.Directory) != 0) {
                    if (!new[] { ".git", ".godot", ".venv", "node_modules" }.Contains(Path.GetFileName(file),StringComparer.OrdinalIgnoreCase)) pending.Push(file);
                    continue;
                }
                if (!new[] { ".gd", ".tscn", ".tres", ".godot", ".uid" }.Contains(Path.GetExtension(file).ToLowerInvariant())) continue;
                var info = new FileInfo(file);
                if (info.Length > 16 * 1024 * 1024) continue;
                string relative = file.Substring(root.TrimEnd(Path.DirectorySeparatorChar).Length + 1).Replace(Path.DirectorySeparatorChar,'/');
                Entry e;
                if (!previous.TryGetValue(relative,out e) || e==null || e.Links==null || e.Stamp != info.LastWriteTimeUtc.Ticks || e.Length != info.Length) {
                    var lines = new List<string>();
                    int n = 0;
                    foreach (string line in File.ReadLines(file)) {
                        token.ThrowIfCancellationRequested(); n++;
                        if (new[] { "res://","uid://","signal ",".connect(",".emit(","[connection","class_name ","ExtResource(" }.Any(line.Contains))
                            lines.Add(n + " " + AgentEngine.Clip(line.Trim(), 400));
                    }
                    e = new Entry { Stamp = info.LastWriteTimeUtc.Ticks, Length = info.Length, Links = lines.ToArray() };
                }
                next[relative] = e;
                } catch (IOException) { skipped++; }
                catch (UnauthorizedAccessException) { skipped++; }
            }
        }
        if (!File.Exists(path) || previous.Count != next.Count || next.Any(p => !previous.ContainsKey(p.Key) || previous[p.Key] != p.Value)) {
            string temp = path + "." + Guid.NewGuid().ToString("N");
            try {
                File.WriteAllText(temp,json.Serialize(next));
                if (File.Exists(path)) File.Replace(temp,path,null);
                else {
                    try { File.Move(temp,path); }
                    catch (IOException) { if (!File.Exists(path)) throw; File.Replace(temp,path,null); }
                }
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        query=query.Trim();
        var mode=sensitive?StringComparison.Ordinal:StringComparison.OrdinalIgnoreCase;
        var terms=new HashSet<string>{query};
        foreach(var pair in next.Where(p=>p.Key.EndsWith(".uid",StringComparison.OrdinalIgnoreCase) && p.Key.IndexOf(query,mode)>=0))
            foreach(var line in pair.Value.Links.Select(l=>l.Substring(l.IndexOf(' ')+1)).Where(l=>l.StartsWith("uid://"))) terms.Add(line);
        var hits=new List<string>();int total=0, files=0;
        foreach(var pair in next.OrderBy(p=>p.Key,StringComparer.OrdinalIgnoreCase)) {
            token.ThrowIfCancellationRequested();
            if(extension.Length>0 && !pair.Key.EndsWith(extension,StringComparison.OrdinalIgnoreCase))continue;
            int before=total;
            bool filename=pair.Key.IndexOf(query,mode)>=0;
            foreach(string line in pair.Value.Links) {
                if(!filename && !terms.Any(t=>line.IndexOf(t,mode)>=0))continue;
                total++;
                if(hits.Count<limit)hits.Add(pair.Key+":"+line);
            }
            if(filename && total==before){total++;if(hits.Count<limit)hits.Add(pair.Key);}
            if(before!=total)files++;
        }
        return next.Count+" fichiers indexés"+(skipped>0?" · "+skipped+" entrée(s) inaccessible(s)":"")+" · "+total+" résultat(s) dans "+files+" fichier(s).\n"+
            (total==0?"Aucun résultat.":string.Join("\n",hits))+(total>hits.Count?"\n"+(total-hits.Count)+" résultat(s) supplémentaire(s).":"");
    }
}
