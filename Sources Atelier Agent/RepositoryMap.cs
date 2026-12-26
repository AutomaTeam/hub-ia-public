using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

static class RepositoryMap
{
    static readonly HashSet<string> Extensions=new HashSet<string>(".gd .tscn .tres .cs .cpp .hpp .h .ts .tsx .js .py".Split(' '),StringComparer.OrdinalIgnoreCase);
    static readonly HashSet<string> Excluded=new HashSet<string>(".git .godot .venv .atelier build bin obj node_modules Intermediate Saved Binaries DerivedDataCache .next graphify-out gdUnit4".Split(' '),StringComparer.OrdinalIgnoreCase);
    static readonly Regex Symbol=new Regex(@"\b(?:func|def|function|class_name|class|struct|interface|enum|signal|void)\s+(\w+)",RegexOptions.Compiled);
    static readonly Regex Resource=new Regex(@"res://([^""'\s)]+)",RegexOptions.Compiled);
    sealed class Entry { public string Path;public string[] Symbols,Links;public int Score,Neighbors; }

    internal static string Query(string root,string query,int maxChars,CancellationToken token)
    {
        var terms=Regex.Matches(query??"",@"[\w]{3,}").Cast<Match>().Select(m=>m.Value).Distinct(StringComparer.OrdinalIgnoreCase).Take(18).ToArray();
        var files=new Dictionary<string,Entry>(StringComparer.OrdinalIgnoreCase);
        var pending=new Queue<string>();pending.Enqueue(root);
        var clock=Stopwatch.StartNew();long bytes=0;int skipped=0;
        while(pending.Count>0 && files.Count<5000 && bytes<32*1024*1024 && clock.ElapsedMilliseconds<4000) {
            token.ThrowIfCancellationRequested();
            string dir=pending.Dequeue();
            try {
                foreach(string path in Directory.EnumerateFileSystemEntries(dir).OrderBy(p=>p,StringComparer.OrdinalIgnoreCase)){
                    token.ThrowIfCancellationRequested();
                    if(files.Count>=5000 || bytes>=32*1024*1024 || clock.ElapsedMilliseconds>=4000){skipped++;break;}
                    try {
                        var attr=File.GetAttributes(path);
                        if((attr&FileAttributes.ReparsePoint)!=0)continue;
                        if((attr&FileAttributes.Directory)!=0){if(!Excluded.Contains(Path.GetFileName(path)))pending.Enqueue(path);continue;}
                        if(!Extensions.Contains(Path.GetExtension(path)))continue;
                        long size=new FileInfo(path).Length;
                        if(size>512*1024){skipped++;continue;}
                        bytes+=size;
                        string body=File.ReadAllText(path);
                        string relative=path.Substring(root.TrimEnd('\\','/').Length+1).Replace('\\','/');
                        var e=new Entry{Path=relative, Symbols=Symbol.Matches(body).Cast<Match>().Select(m=>m.Groups[1].Value).Distinct().Take(90).ToArray(),
                            Links=Resource.Matches(body).Cast<Match>().Select(m=>m.Groups[1].Value).Distinct().Take(90).ToArray()};
                        e.Score=terms.Sum(q=>(relative.IndexOf(q,StringComparison.OrdinalIgnoreCase)>=0?6:0)+
                            (e.Symbols.Any(n=>n.IndexOf(q,StringComparison.OrdinalIgnoreCase)>=0)?5:0)+(body.IndexOf(q,StringComparison.OrdinalIgnoreCase)>=0?1:0));
                        files[relative]=e;
                    }catch(IOException){skipped++;}catch(UnauthorizedAccessException){skipped++;}
                }
            }catch(IOException){skipped++;}catch(UnauthorizedAccessException){skipped++;}
        }
        foreach(var e in files.Values)foreach(var link in e.Links){
            Entry dep;if(files.TryGetValue(link,out dep)){dep.Neighbors+=1+Math.Min(10,e.Score);e.Neighbors+=Math.Min(10,dep.Score);}
        }
        var report=new StringBuilder(files.Count+" fichiers analysés"+(skipped>0||pending.Count>0?" · couverture partielle":"")+"\n");
        foreach(var e in files.Values.OrderByDescending(x=>x.Score*4+Math.Min(25,x.Neighbors)).ThenBy(x=>x.Path,StringComparer.OrdinalIgnoreCase).Take(65)){
            report.AppendLine(e.Path+" · "+string.Join(", ",e.Symbols.Take(9))+(e.Links.Length>0?" → "+string.Join(", ",e.Links.Take(3)):""));
            if(report.Length>=maxChars)break;
        }
        return report.ToString(0,Math.Min(maxChars,report.Length));
    }
}
