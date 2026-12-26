using System;
using System.IO;
using System.Linq;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Xml;

static class ProjectTools
{
    static readonly string Base=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),@"Programs\GodotMCP");
    static readonly string Script=Path.Combine(Path.GetDirectoryName(typeof(ProjectTools).Assembly.Location),"project-tools.cjs");
    static readonly string Node=Directory.Exists(Base)?Directory.GetDirectories(Base,"node-*-win-x64").Select(p=>Path.Combine(p,"node.exe")).FirstOrDefault(File.Exists):null;
    public static bool Available {get{return Node!=null && File.Exists(Script);}}
    public static bool Playwright(string root,string original) {
        return Directory.Exists(root) && Directory.GetFiles(root,"playwright.config.*").Length>0 &&
            new[]{root,original,Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),@"AtelierAgent\Tools\Playwright")}.Any(r=>Directory.Exists(r) && File.Exists(Path.Combine(r,@"node_modules\@playwright\test\cli.js")));
    }
    public static bool GdUnit(string root) {return File.Exists(Path.Combine(root,@"addons\gdUnit4\bin\GdUnitCmdTool.gd"));}
    public static Task<string> Invoke(string action,string root,string original,object args,string editor,CancellationToken token) {
        return Task.Run(()=>{
            if(!Available)throw new IOException("Passerelle locale indisponible.");
            string temp=Path.Combine(Path.GetTempPath(),"atelier-tool-"+Guid.NewGuid().ToString("N")+".json");
            try{
                File.WriteAllText(temp,new JavaScriptSerializer().Serialize(new {action,root,original,args,@base=Base,godot=AgentWindow.FindGodot(),editor}));
                var start=new ProcessStartInfo(Node,"\""+Script+"\" \""+temp+"\""){WorkingDirectory=root,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true,
                    StandardOutputEncoding=System.Text.Encoding.UTF8,StandardErrorEncoding=System.Text.Encoding.UTF8};
                start.EnvironmentVariables["NODE_NO_WARNINGS"]="1";
                var result=AgentEngine.Capture(start,token,action=="playwright"?420:action=="assets"?120:70);
                if(result.Code!=0)throw new IOException(result.Output);
                return result.Output;
            }finally{if(File.Exists(temp))File.Delete(temp);}
        },token);
    }
    public static string RunGdUnit(string root,CancellationToken token) {
        string godot=AgentWindow.FindGodot();
        string test=new[]{"test","tests"}.FirstOrDefault(x=>Directory.Exists(Path.Combine(root,x)));
        if(godot==null || !GdUnit(root) || test==null)return "GdUnit4 ou dossier test(s) indisponible.";
        string report=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AtelierAgent","Rapports","GdUnit",Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(report);
        foreach(string cmd in new[]{"--headless --editor --import", "--rendering-method gl_compatibility --position -3000,0 -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd -a res://"+test+" -rd \""+report+"\""}){
            var start=new ProcessStartInfo(godot,cmd){WorkingDirectory=root,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
            var run=AgentEngine.Capture(start,token,300);
            if(run.Code!=0)return "GdUnit4 · code "+run.Code+" · "+run.Output+"\nRapports : "+report;
        }
        var xml=Directory.GetFiles(report,"results.xml",SearchOption.AllDirectories).FirstOrDefault();
        if(xml==null)return "GdUnit4 · rapport absent.";
        var doc=new XmlDocument{XmlResolver=null};
        using(var reader=XmlReader.Create(xml,new XmlReaderSettings{DtdProcessing=DtdProcessing.Prohibit,MaxCharactersInDocument=16000000}))doc.Load(reader);
        int passed=doc.SelectNodes("//testcase[not(skipped) and not(error) and not(failure)]").Count;
        int failed=doc.SelectNodes("//testcase[failure or error]").Count;
        return (passed>0 && failed==0?"GdUnit4 OK":"GdUnit4 non validé")+" · "+passed+" réussi(s), "+failed+" en échec · "+xml;
    }
}
