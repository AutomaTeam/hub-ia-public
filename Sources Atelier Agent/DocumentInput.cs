using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

// Lecture de tous les formats par le lecteur commun du Hub IA (Qwen pour Claude\lecture).
static class DocumentInput
{
    public const string Formats = "*.pdf;*.docx;*.docm;*.xlsx;*.xlsm;*.pptx;*.pptm;*.ppsx;*.doc;*.xls;*.ppt;*.pps;*.msg;*.eml;*.rtf;*.epub;*.odt;*.ods;*.odp;" +
        "*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.gif;*.tif;*.tiff;*.zip;*.rar;*.7z;*.tar;*.tgz;*.gz;" +
        "*.mp3;*.wav;*.m4a;*.aac;*.flac;*.ogg;*.opus;*.wma;*.mp4;*.mkv;*.mov;*.avi;*.webm;*.wmv;*.m4v;*.mpg;*.mpeg;*.3gp";
    // Composant absent : clé pour l'installateur, puis phrase à montrer.
    public static event Action<string,string> Missing;
    static string Reader { get {
        return Path.Combine(Path.GetDirectoryName(Path.GetDirectoryName(typeof(DocumentInput).Assembly.Location)), "Qwen pour Claude", "lecture");
    } }
    public static bool Formatted(string file)
    {
        return Formats.Split(';').Any(p=>string.Equals(p.Substring(1),Path.GetExtension(file),StringComparison.OrdinalIgnoreCase));
    }
    static string Python()
    {
        string local=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Python");
        string hub=Path.GetDirectoryName(Path.GetDirectoryName(typeof(DocumentInput).Assembly.Location));
        string found=new[]{Path.Combine(hub,"Données","Python","python.exe"),Path.Combine(local,"Python312","python.exe"),Path.Combine(local,"Python313","python.exe")}.FirstOrDefault(File.Exists);
        if(found==null) throw new IOException("Python est requis pour lire ce fichier. Dans le Hub IA : Réglages, Modèles et logiciels, Ajouter.");
        return found;
    }
    // Un chemin Windows ne contient jamais de guillemet. « inside » vient du modèle : guillemets et fin en \ neutralisés.
    static string Quote(string value) { return "\""+value.Replace("\"","").TrimEnd('\\')+"\""; }
    public static string Read(string file,int start,int budget,int lines,string inside=null)
    {
        if(!Formatted(file)) {
            if(new FileInfo(file).Length>32L*1024*1024)throw new IOException("Limite par texte : 32 Mio.");
            using(var reader=new StreamReader(file,new UTF8Encoding(false,true),true)){
                var buffer=new char[budget];
                int n=reader.ReadBlock(buffer,0,buffer.Length);
                string text=new string(buffer,0,n);
                if(text.Any(c=>char.IsControl(c)&&!char.IsWhiteSpace(c)))throw new IOException("Format binaire non pris en charge.");
                return text+(reader.EndOfStream?"":"\n[Extrait limité]");
            }
        }
        var answer=Call(file,start,budget,lines,false,inside);
        return (string)answer["texte"]+(answer["suite"]==null?"":"\n[Suite disponible · start_line="+answer["suite"]+"]");
    }
    // Image réduite, prête pour un modèle qui voit.
    public static string Picture(string file)
    {
        var images=(System.Collections.ArrayList)Call(file,1,1000,10,true,null)["images"];
        if(images.Count==0)throw new IOException("Image illisible.");
        return "data:image/jpeg;base64,"+images[0];
    }
    static Dictionary<string,object> Call(string file,int start,int budget,int lines,bool pictures,string inside)
    {
        string script=Path.Combine(Reader,"lecture.py");
        if(!File.Exists(script))throw new IOException("Lecteur de fichiers introuvable : "+script);
        var r=Machine.Execute(Python(),"-I -B "+Quote(script)+" "+Quote(Path.GetFullPath(file))+" "+start+" "+budget+" "+lines+(pictures?" 1":" 0")
            +(string.IsNullOrWhiteSpace(inside)?"":" "+Quote(inside)),null,1800000);
        Dictionary<string,object> answer;
        try { answer=new JavaScriptSerializer{MaxJsonLength=64*1024*1024}.Deserialize<Dictionary<string,object>>(r.Output.Trim().Split((char)10)[0]); }
        catch(ArgumentException){answer=null;}
        catch(InvalidOperationException){answer=null;}
        if(answer==null || !answer.ContainsKey("ok"))throw new IOException("Lecture impossible : "+AgentEngine.Clip(r.Output,260));
        if(Equals(answer["ok"],true))return answer;
        string message=(string)answer["texte"], missing=answer["manque"] as string;
        if(missing!=null){
            var signal=Missing; if(signal!=null)signal(missing,message);
            message+=" Son installation est proposée dans la fenêtre de l’Atelier : ne tente pas un autre moyen.";
        }
        throw new IOException(message);
    }
    // Avancement lisible dans Données\Lecture\installation.json ; ici, seul le résultat compte.
    public static string Install(string part)
    {
        var r=Machine.Execute(Python(),"-I -B "+Quote(Path.Combine(Reader,"installer.py"))+" "+part,null,3600000);
        return r.ExitCode==0?null:AgentEngine.Clip(r.Output.Trim(),400);
    }
}
