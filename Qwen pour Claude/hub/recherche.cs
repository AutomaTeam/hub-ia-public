// Membres de QwenUi.Natif : liste de toutes les discussions et recherche dans leur texte, hors du fil d'affichage.
// Une recherche = quelques fils discrets qui lisent les fichiers du plus recent au plus ancien ; la fenetre retire les
// resultats dans l'ordre avec Prendre(). Les textes lus restent en memoire : la recherche suivante est immediate.
public sealed class DiscussionTrouvee {
    public string Fichier, Id, Dossier = "", Titre = "", Extrait = "";
    public DateTime Date;
    public int Passages;
}
public sealed class RechercheDiscussions {
    sealed class Fiche {
        public long Date, Taille;
        public bool Complete;                 // tout le texte est lu ; sinon seulement le titre et le dossier
        public string Dossier = "", Titre = "";
        public System.Collections.Generic.List<string> Textes = new System.Collections.Generic.List<string>();
    }
    static readonly System.Collections.Concurrent.ConcurrentDictionary<string, Fiche> fiches =
        new System.Collections.Concurrent.ConcurrentDictionary<string, Fiche>(StringComparer.OrdinalIgnoreCase);
    readonly string racine, q, exclu;
    readonly int max;
    System.IO.FileInfo[] fichiers = new System.IO.FileInfo[0];
    DiscussionTrouvee[] trouvees; bool[] lues;
    int suivant = -1, rendu, donnees;
    volatile bool arret, liste;

    // texte vide : la liste, sans lire les fichiers en entier. exclu : dossier des essais (temporaire), jamais montre.
    public RechercheDiscussions(string racine, string texte, string exclu, int max) {
        this.racine = racine; q = texte ?? ""; this.exclu = (exclu ?? "").TrimEnd('\\'); this.max = max;
        new System.Threading.Thread(Lister) { IsBackground = true, Priority = System.Threading.ThreadPriority.BelowNormal }.Start();
    }
    public int Total { get { return fichiers.Length; } }
    public int Vus { get { return rendu; } }
    public bool Finie { get { return arret || (liste && rendu >= fichiers.Length); } }
    public void Arreter() { arret = true; }

    // resultats prets, dans l'ordre des dates ; appelee par la fenetre
    public DiscussionTrouvee[] Prendre(int combien) {
        var r = new System.Collections.Generic.List<DiscussionTrouvee>();
        if (!liste || arret) return r.ToArray();
        while (r.Count < combien && rendu < fichiers.Length && System.Threading.Volatile.Read(ref lues[rendu])) {
            var d = trouvees[rendu++];
            if (d == null) continue;
            r.Add(d);
            if (++donnees >= max) { arret = true; break; }
        }
        return r.ToArray();
    }

    void Lister() {
        try {
            var l = new System.Collections.Generic.List<System.IO.FileInfo>();
            var d = new System.IO.DirectoryInfo(racine);
            if (d.Exists)
                foreach (var p in d.GetDirectories())
                    try { l.AddRange(p.GetFiles("*.jsonl")); } catch (System.IO.IOException) { } catch (UnauthorizedAccessException) { }
            l.Sort((a, b) => b.LastWriteTimeUtc.CompareTo(a.LastWriteTimeUtc));
            trouvees = new DiscussionTrouvee[l.Count]; lues = new bool[l.Count];
            fichiers = l.ToArray();
        } catch (System.IO.IOException) { } catch (UnauthorizedAccessException) { }
        liste = true;
        // la moitie des coeurs au plus, 4 fils au plus : Qwen peut etre en train d'ecrire
        int n = Math.Min(fichiers.Length, Math.Min(4, Math.Max(1, Environment.ProcessorCount / 2)));
        for (int i = 0; i < n; i++)
            new System.Threading.Thread(Lire) { IsBackground = true, Priority = System.Threading.ThreadPriority.BelowNormal }.Start();
    }
    void Lire() {
        int i;
        while (!arret && (i = System.Threading.Interlocked.Increment(ref suivant)) < fichiers.Length) {
            try { trouvees[i] = Examiner(fichiers[i]); } catch (Exception) { }     // fichier illisible : ignore
            System.Threading.Volatile.Write(ref lues[i], true);
        }
    }
    DiscussionTrouvee Examiner(System.IO.FileInfo f) {
        var x = Ouvrir(f);
        if (x == null || x.Dossier.Length == 0) return null;
        if (exclu.Length > 0 && x.Dossier.StartsWith(exclu, StringComparison.OrdinalIgnoreCase)) return null;
        var d = new DiscussionTrouvee { Fichier = f.FullName, Id = System.IO.Path.GetFileNameWithoutExtension(f.Name), Dossier = x.Dossier, Titre = x.Titre, Date = f.LastWriteTime };
        if (q.Length == 0) return d;
        foreach (var t in x.Textes) {
            int i = t.IndexOf(q, StringComparison.OrdinalIgnoreCase);
            if (i < 0) continue;
            if (d.Passages++ > 0) continue;
            int a = Math.Max(0, i - 50), n = Math.Min(t.Length - a, 150);
            d.Extrait = (a > 0 ? "…" : "") + EnLigne(t.Substring(a, n)) + (a + n < t.Length ? "…" : "");
        }
        return d.Passages > 0 ? d : null;
    }
    // apercu : le dernier message de l'utilisateur et la derniere reponse, lus par la fin du fichier
    public static string[] DernierEchange(string fichier, int max) {
        var r = new string[] { "", "" };
        try {
            var json = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 200 };
            var j = new FinDiscussion(fichier);
            for (int tour = 0; tour < 4 && !j.Termine && (r[0].Length == 0 || r[1].Length == 0); tour++) {
                var lignes = j.Precedent(1 << 18);
                for (int i = lignes.Length - 1; i >= 0 && (r[0].Length == 0 || r[1].Length == 0); i--) {
                    bool moi = lignes[i].IndexOf("\"type\":\"user\"", StringComparison.Ordinal) >= 0;
                    if (r[moi ? 0 : 1].Length > 0 || lignes[i].Length > 2000000 || moi && lignes[i].IndexOf("\"type\":\"tool_result\"", StringComparison.Ordinal) >= 0) continue;
                    System.Collections.Generic.IDictionary<string, object> o;
                    try { o = json.DeserializeObject(lignes[i]) as System.Collections.Generic.IDictionary<string, object>; } catch (Exception) { continue; }
                    if (o == null || true.Equals(Champ(o, "isMeta")) || true.Equals(Champ(o, "isSidechain")) || true.Equals(Champ(o, "isCompactSummary"))) continue;
                    var m = Champ(o, "message") as System.Collections.Generic.IDictionary<string, object>;
                    if (m == null) continue;
                    var x = new Fiche(); object c = Champ(m, "content");
                    if (c is string) Ajouter(x, (string)c);
                    else if (c is object[]) foreach (object e in (object[])c) { var b = e as System.Collections.Generic.IDictionary<string, object>; if (b != null && Champ(b, "type") as string == "text") Ajouter(x, Champ(b, "text") as string); }
                    string t = EnLigne(string.Join(" ", x.Textes));
                    r[moi ? 0 : 1] = t.Length > max ? t.Substring(0, max - 1) + "…" : t;
                }
            }
        } catch (System.IO.IOException) { } catch (UnauthorizedAccessException) { }
        return r;
    }
    static string EnLigne(string t) { return System.Text.RegularExpressions.Regex.Replace(t, @"\s+", " ").Trim(); }

    Fiche Ouvrir(System.IO.FileInfo f) {
        Fiche x;
        bool tout = q.Length > 0;
        if (fiches.TryGetValue(f.FullName, out x) && x.Date == f.LastWriteTimeUtc.Ticks && x.Taille == f.Length && (x.Complete || !tout)) return x;
        x = new Fiche { Date = f.LastWriteTimeUtc.Ticks, Taille = f.Length, Complete = tout };
        var json = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 200 };
        int n = 0;
        // Claude Code peut ecrire dans ce fichier pendant la lecture
        using (var s = new System.IO.FileStream(f.FullName, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete, 1 << 16))
        using (var r = new System.IO.StreamReader(s, System.Text.Encoding.UTF8)) {
            string l;
            while ((l = r.ReadLine()) != null) {
                if (arret) return null;
                if (!tout && (x.Titre.Length > 0 && x.Dossier.Length > 0 || ++n > 400)) break;
                bool moi = l.IndexOf("\"type\":\"user\"", StringComparison.Ordinal) >= 0;
                if (!moi && l.IndexOf("\"type\":\"assistant\"", StringComparison.Ordinal) < 0) continue;
                // les resultats d'outils (l'essentiel du poids) ne sont pas decodes
                bool texte = l.IndexOf("\"type\":\"text\"", StringComparison.Ordinal) >= 0 || (moi && l.IndexOf("\"type\":\"tool_result\"", StringComparison.Ordinal) < 0);
                if (!texte && x.Dossier.Length > 0) continue;
                System.Collections.Generic.IDictionary<string, object> o;
                try { o = json.DeserializeObject(l) as System.Collections.Generic.IDictionary<string, object>; } catch (Exception) { continue; }
                if (o == null) continue;
                string type = Champ(o, "type") as string;
                if (type != "user" && type != "assistant") continue;
                if (x.Dossier.Length == 0) x.Dossier = Champ(o, "cwd") as string ?? "";
                if (true.Equals(Champ(o, "isMeta")) || true.Equals(Champ(o, "isSidechain"))) continue;
                var m = Champ(o, "message") as System.Collections.Generic.IDictionary<string, object>;
                if (m == null) continue;
                object c = Champ(m, "content");
                int avant = x.Textes.Count;
                if (c is string) Ajouter(x, (string)c);
                else if (c is object[])
                    foreach (object e in (object[])c) {
                        var b = e as System.Collections.Generic.IDictionary<string, object>;
                        if (b != null && Champ(b, "type") as string == "text") Ajouter(x, Champ(b, "text") as string);
                    }
                if (type == "user" && x.Titre.Length == 0 && x.Textes.Count > avant) {
                    string t = EnLigne(string.Join(" ", x.Textes.GetRange(avant, x.Textes.Count - avant)));
                    x.Titre = t.Length > 300 ? t.Substring(0, 299) + "…" : t;
                }
            }
        }
        if (x.Titre.Length == 0) x.Titre = "(sans texte)";
        fiches[f.FullName] = x;
        return x;
    }
    static object Champ(System.Collections.Generic.IDictionary<string, object> o, string nom) { object v; return o.TryGetValue(nom, out v) ? v : null; }
    static void Ajouter(Fiche x, string t) { if (!string.IsNullOrWhiteSpace(t) && t.TrimStart()[0] != '<') x.Textes.Add(t); }
}
