using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

static class DocumentInput
{
    public const string Formats = "*.pdf;*.docx;*.xlsx;*.pptx;*.odt;*.ods;*.odp;*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.gif;*.tif;*.tiff";
    static string python;
    public static bool Formatted(string file)
    {
        return Formats.Split(';').Any(p=>string.Equals(p.Substring(1),Path.GetExtension(file),StringComparison.OrdinalIgnoreCase));
    }
    static string Python()
    {
        if(File.Exists(python)) return python;
        var r=Machine.Execute("powershell.exe","-NoProfile -NonInteractive -Command \"(Get-AppxPackage '*CodexPrimaryRuntime*' | Sort-Object Version -Descending | Select-Object -First 1).InstallLocation\"",null,12000);
        string path=Path.Combine(r.Output.Trim(),@"dependencies\python\python.exe");
        if(r.ExitCode!=0 || !File.Exists(path)) throw new IOException("Le lecteur local de documents est indisponible.");
        python=path;
        return path;
    }
    public static string Read(string file,int start,int budget,int lines)
    {
        if(new FileInfo(file).Length>32L*1024*1024)throw new IOException("Limite par document : 32 Mio.");
        if(new[]{".doc",".xls",".ppt"}.Contains(Path.GetExtension(file),StringComparer.OrdinalIgnoreCase))
            throw new IOException("Ancien format Office : enregistre une copie en DOCX, XLSX, PPTX ou PDF.");
        if(!Formatted(file)) {
            using(var reader=new StreamReader(file,new UTF8Encoding(false,true),true)){
                var buffer=new char[budget];
                int n=reader.ReadBlock(buffer,0,buffer.Length);
                string text=new string(buffer,0,n);
                if(text.Any(c=>char.IsControl(c)&&!char.IsWhiteSpace(c)))throw new IOException("Format binaire non pris en charge.");
                return text+(reader.EndOfStream?"":"\n[Extrait limité]");
            }
        }
        string script=Path.Combine(Path.GetDirectoryName(typeof(DocumentInput).Assembly.Location),"lecture-document.py");
        var r=Machine.Execute(Python(),"-I \""+script+"\" \""+Path.GetFullPath(file)+"\" "+start+" "+budget+" "+lines,null,90000);
        string textResult;
        try { textResult=new JavaScriptSerializer().Deserialize<string>(r.Output.Trim().Split((char)10)[0]); }
        catch(ArgumentException){throw new IOException("Lecture impossible : "+AgentEngine.Clip(r.Output,260));}
        if(r.ExitCode!=0)throw new IOException("Lecture impossible : "+textResult);
        return textResult;
    }
}
