using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

static class MobileCompletions
{
    internal const string Route = "/v1/chat/completions";
    static readonly HttpClient Local = new HttpClient(new HttpClientHandler { UseProxy=false, AllowAutoRedirect=false }) { Timeout=TimeSpan.FromMinutes(10) };
    static string Normalize(string s)
    {
        var plain=new string(s.Normalize(NormalizationForm.FormD).Where(c=>CharUnicodeInfo.GetUnicodeCategory(c)!=UnicodeCategory.NonSpacingMark).ToArray());
        return Regex.Replace(plain.ToLowerInvariant(),@"[^a-z0-9/]+"," ").Trim();
    }
    internal static bool AboutRights(string question)
    {
        string q=Normalize(question);
        if(q=="/droits")return true;
        if(q.Length>280 || Regex.IsMatch(q,@"\b(explique comment|installe|modifie|cree|configure|donne moi la ram|combien|resume|analyse|recherche|traduis|calcule|redige|lis le)\b"))return false;
        if(Regex.IsMatch(q,@"\b(tu peux|peux tu|pouvez vous) (voir|parcourir|acceder a|ouvrir) (mon|ma|mes|le|la) (pc|machine|ordinateur|fichiers|dossiers)\b"))return true;
        return Regex.IsMatch(q,@"\b(tes|vos|ton|votre) (?:droits|permissions|autorisations|acces|outils)\b|\b(quels?|quelles?|quoi|liste|dis moi|montre moi|tu as|as tu|avez vous|peux tu|tu peux|as tu des)\b.{0,50}\b(acces|permissions|autorisations|droits)\b.{0,55}\b(pc|machine|ordinateur|fichiers|dossier|ici|tu|vous)\b|\b(a quoi|tu as quoi|as tu|tu as|avez vous)\b.{0,32}\bacces\b|\b(?:tes acces|des acces|les acces) (?:sur|a) (?:la|ma|mon|ton|le) (machine|pc|ordinateur)\b|\b(tu tournes ou|ou tournes tu|ou es tu execute|tu es en local|tu es sur un serveur distant)\b");
    }
    static string LastQuestion(Dictionary<string,object> body)
    {
        object value;
        if(!body.TryGetValue("messages",out value) || !(value is IList))return "";
        var last=((IList)value).Cast<object>().LastOrDefault() as Dictionary<string,object>;
        if(last==null || !last.ContainsKey("role") || !Equals(last["role"],"user") || !last.TryGetValue("content",out value))return "";
        if(value is string)return (string)value;
        if(!(value is IList))return "";
        return string.Join(" ",((IList)value).OfType<Dictionary<string,object>>().Where(v=>v.ContainsKey("type")&&Equals(v["type"],"text")&&v.ContainsKey("text")).Select(v=>Convert.ToString(v["text"])));
    }
    internal static async Task Serve(HttpListenerContext context)
    {
        var response=context.Response;
        try{
            var request=context.Request;
            const int limit=48*1024*1024;
            if(request.ContentLength64>limit){response.StatusCode=413;return;}
            string raw;
            using(var memory=new MemoryStream()){
                var block=new byte[32768];int count;
                while((count=await request.InputStream.ReadAsync(block,0,block.Length).ConfigureAwait(false))>0){
                    if(memory.Length+count>limit){response.StatusCode=413;return;}memory.Write(block,0,count);
                }
                raw=Encoding.UTF8.GetString(memory.GetBuffer(),0,(int)memory.Length);
            }
            var json=new JavaScriptSerializer{MaxJsonLength=limit};
            Dictionary<string,object> body;
            try{body=json.Deserialize<Dictionary<string,object>>(raw);}catch(ArgumentException){response.StatusCode=400;return;}
            if(body==null){response.StatusCode=400;return;}
            object flag;
            bool portal=request.Headers["X-Atelier-Chat"]=="mobile";
            if(!body.ContainsKey("tools") && AboutRights(LastQuestion(body))){
                string answer="Atelier exécute le modèle sur ton PC Windows avec llama.cpp. L’iPhone se connecte au PC par le réseau privé Tailscale.\n\n"+
                    (portal?"Dans Atelier mobile, je reçois tes messages, le contenu extrait des documents que tu joins et les dernières mesures disponibles du PC (CPU, GPU, RAM, VRAM et contexte).":"Dans l’interface llama.cpp, je reçois cette conversation et les pièces jointes que l’interface transmet. Les mesures de la machine sont disponibles dans Atelier mobile, à /atelier/.")+
                    "\n\nPour agir sur les fichiers, ouvre Atelier mobile à /atelier/, sélectionne un dossier et choisis Agent projet. Les commandes demandent ton accord.";
                bool stream=body.TryGetValue("stream",out flag)&&Equals(flag,true);
                string id="chatcmpl-"+Guid.NewGuid().ToString("N"),model=body.ContainsKey("model")?Convert.ToString(body["model"]):"local";
                long created=(long)(DateTime.UtcNow-new DateTime(1970,1,1)).TotalSeconds;
                Func<object,string,object> chunk=(delta,reason)=>new {id, @object="chat.completion.chunk",created,model,choices=new[]{new {index=0,delta,finish_reason=reason}}};
                string data=stream?"data: "+json.Serialize(chunk(new {role="assistant",content=answer},null))+"\n\ndata: "+json.Serialize(chunk(new {}, "stop"))+"\n\ndata: [DONE]\n\n":
                    json.Serialize(new {id,@object="chat.completion",created,model,choices=new[]{new{index=0,message=new{role="assistant",content=answer},finish_reason="stop"}}});
                var bytes=Encoding.UTF8.GetBytes(data);response.ContentType=stream?"text/event-stream":"application/json; charset=utf-8";response.ContentLength64=bytes.Length;
                await response.OutputStream.WriteAsync(bytes,0,bytes.Length).ConfigureAwait(false);return;
            }
            if(!portal && !body.ContainsKey("tools") && body.TryGetValue("messages",out flag) && flag is IList){
                var messages=((IList)flag).Cast<object>().ToList();
                const string facts="Contexte fourni par Atelier : l’inférence s’exécute sur le PC Windows du propriétaire avec llama.cpp. Ce chat web est accessible par Tailscale. Tu reçois la conversation et les pièces jointes transmises. Pour le suivi matériel en direct, la personne peut ouvrir /atelier/. Ton interface actuelle ne fournit ni terminal ni explorateur de fichiers du PC.";
                var first=messages.FirstOrDefault() as Dictionary<string,object>;
                if(first!=null && first.ContainsKey("role") && Equals(first["role"],"system") && first.ContainsKey("content") && first["content"] is string)
                    first["content"]=facts+"\n"+first["content"];
                else if(first==null || !first.ContainsKey("role") || !Equals(first["role"],"system"))
                    messages.Insert(0,new {role="system",content=facts});
                body["messages"]=messages;raw=json.Serialize(body);
            }
            using(var forward=new HttpRequestMessage(HttpMethod.Post,"http://127.0.0.1:8080"+Route)){
                forward.Content=new StringContent(raw,Encoding.UTF8,"application/json");
                if(request.Headers["Authorization"]!=null)forward.Headers.TryAddWithoutValidation("Authorization",request.Headers["Authorization"]);
                using(var upstream=await Local.SendAsync(forward,HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false)){
                    response.StatusCode=(int)upstream.StatusCode;
                    response.ContentType=Convert.ToString(upstream.Content.Headers.ContentType);
                    response.SendChunked=true;
                    using(var source=await upstream.Content.ReadAsStreamAsync().ConfigureAwait(false)){
                        byte[] buffer=new byte[16384];int n;
                        while((n=await source.ReadAsync(buffer,0,buffer.Length).ConfigureAwait(false))>0){
                            await response.OutputStream.WriteAsync(buffer,0,n).ConfigureAwait(false);await response.OutputStream.FlushAsync().ConfigureAwait(false);
                        }
                    }
                }
            }
        }catch(Exception){try{response.StatusCode=502;}catch(InvalidOperationException){}}
        finally{response.Close();}
    }
}
