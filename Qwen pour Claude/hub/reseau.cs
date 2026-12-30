// Membres de QwenUi.Natif : appels au moteur et au Labo sur ce PC, arrets et petits programmes, sans jamais bloquer la fenetre.
// La connexion reste ouverte d'un releve a l'autre ; ni proxy, ni recherche automatique de proxy : tout est sur 127.0.0.1.
public static string HttpLire(string url, string corps, int ms) {
    var q = (System.Net.HttpWebRequest)System.Net.WebRequest.Create(url);
    q.Proxy = null; q.KeepAlive = true; q.Timeout = ms; q.ReadWriteTimeout = ms; q.ServicePoint.Expect100Continue = false; q.ServicePoint.UseNagleAlgorithm = false;
    try {
        if (!string.IsNullOrEmpty(corps)) {      // PowerShell passe $null comme un texte vide
            byte[] b = System.Text.Encoding.UTF8.GetBytes(corps);
            q.Method = "POST"; q.ContentType = "application/json; charset=utf-8"; q.ContentLength = b.Length;
            using (var s = q.GetRequestStream()) s.Write(b, 0, b.Length);
        }
        using (var r = q.GetResponse()) using (var s = new System.IO.StreamReader(r.GetResponseStream(), System.Text.Encoding.UTF8)) return s.ReadToEnd();
    } catch (System.Net.WebException e) {
        if (e.Response == null) throw;
        string t; using (var r = e.Response) using (var s = new System.IO.StreamReader(r.GetResponseStream(), System.Text.Encoding.UTF8)) t = s.ReadToEnd();
        // le Labo explique ses refus : { "error": "..." }
        var m = System.Text.RegularExpressions.Regex.Match(t, "\"error\"\\s*:\\s*(\"(?:[^\"\\\\]|\\\\.)*\")");
        if (m.Success) throw new Exception(new System.Web.Script.Serialization.JavaScriptSerializer().Deserialize<string>(m.Groups[1].Value));
        throw;
    }
}
public static System.Threading.Tasks.Task<string> Http(string url, string corps, int ms) {
    return System.Threading.Tasks.Task.Run(() => HttpLire(url, corps, ms));
}
// Laisse au programme le temps de finir seul, puis l'arrete avec ceux qu'il a lances.
public static System.Threading.Tasks.Task<bool> Fermer(System.Diagnostics.Process p, int ms) {
    return System.Threading.Tasks.Task.Run(() => {
        try {
            if (p.WaitForExit(ms)) return true;
            var i = new System.Diagnostics.ProcessStartInfo("taskkill.exe", "/PID " + p.Id + " /T /F") { UseShellExecute = false, CreateNoWindow = true };
            using (var k = System.Diagnostics.Process.Start(i)) k.WaitForExit(5000);
            p.WaitForExit(2000);
        } catch { }
        return false;
    });
}
// Sortie d'un petit programme ; entree lui est donnee au depart.
public static System.Threading.Tasks.Task<string> Lancer(string programme, string arguments, string entree, int ms) {
    return System.Threading.Tasks.Task.Run(() => {
        var i = new System.Diagnostics.ProcessStartInfo(programme, arguments) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true };
        using (var p = System.Diagnostics.Process.Start(i)) {
            p.StandardInput.Write(entree); p.StandardInput.Close();
            var t = p.StandardOutput.ReadToEndAsync();
            if (!p.WaitForExit(ms)) { p.Kill(); throw new TimeoutException("Pas de reponse"); }
            if (p.ExitCode != 0) throw new Exception("Code " + p.ExitCode);
            return t.Result;
        }
    });
}
