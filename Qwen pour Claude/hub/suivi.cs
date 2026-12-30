// Membres de QwenUi.Natif : suivi des modifications. Une photo du dossier avant et apres chaque reponse de Qwen, dans un
// magasin git a part (Donnees\Suivi) : rien n'est ecrit dans le dossier du projet ni dans son propre depot.
// Une photo = l'arbre git du dossier, puis ceux des depots git qu'il contient : "arbre|sous-dossier>arbre|...".
public sealed class FichierModifie {
    public string Chemin { get; set; }      // relatif au dossier de la discussion
    public string Ancien { get; set; }      // nom d'avant (fichier renomme ou deplace), sinon null
    public string Etat { get; set; }        // A cree, M modifie, D supprime, R renomme
    public int Plus { get; set; }
    public int Moins { get; set; }
    public bool Binaire { get; set; }
    public bool Lourd { get; set; }         // trop gros : signale, contenu non garde
    internal string Racine = "";            // sous-depot, "" pour le dossier lui-meme
    public string Nom { get { return System.IO.Path.GetFileName(Chemin); } }
    public string Dossier { get { return (System.IO.Path.GetDirectoryName(Chemin) ?? "").Replace('/', '\\'); } }
    public string Libelle { get { return Etat == "A" ? "Nouveau" : Etat == "D" ? "Supprimé" : Etat == "R" ? (Ancien != null && System.IO.Path.GetFileName(Ancien) == Nom ? "Déplacé" : "Renommé") : "Modifié"; } }
    public string Detail { get { return Etat == "R" ? "avant : " + (Ancien ?? "").Replace('/', '\\') : Dossier; } }
    public string TextePlus { get { return Plus > 0 ? "+" + Plus : ""; } }
    public string TexteMoins { get { return Moins > 0 ? "\u2212" + Moins : ""; } }
}
public sealed class LigneDiff {
    public string Genre { get; set; }       // " " inchangee, "+", "-", "@" saut
    public string NumAvant { get; set; }
    public string NumApres { get; set; }
    public string Debut { get; set; }
    public string Milieu { get; set; }      // partie qui change dans la ligne
    public string Fin { get; set; }
}
public sealed class ComparaisonDossier {
    public string Avant { get; set; }
    public string Apres { get; set; }
    public System.Collections.Generic.List<FichierModifie> Fichiers { get; set; }
    public int EnPlus { get; set; }         // fichiers non listes, au-dela de la limite
    public int Plus { get { int n = 0; foreach (var f in Fichiers) n += f.Plus; return n; } }
    public int Moins { get { int n = 0; foreach (var f in Fichiers) n += f.Moins; return n; } }
}
public sealed class VueFichier {
    public string Genre { get; set; }       // texte, image, message
    public string Message { get; set; }
    public bool Extrait { get; set; }       // texte tire d'un document (Word, Excel, PDF...)
    public System.Collections.Generic.List<LigneDiff> Lignes { get; set; }
    public string TexteAvant { get; set; }
    public string TexteApres { get; set; }
    public string ImageAvant { get; set; }
    public string ImageApres { get; set; }
}
// Ce que Qwen propose de changer dans un fichier, avant l'accord : rien n'est ecrit.
public sealed class Proposition {
    public bool Nouveau { get; set; }
    public int Plus { get; set; }
    public int Moins { get; set; }
    public string Message { get; set; }
    public System.Collections.Generic.List<LigneDiff> Lignes { get; set; }
}
public sealed class SuiviDossier {
    const int MaxMo = 10, MaxFichiers = 30000, MaxNouveauxMo = 1000, MaxListe = 300, MaxLignes = 6000;
    const string Lourds = ".hub-suivi-lourds";
    const string Exclus = "node_modules/\n__pycache__/\n.venv/\nvenv/\n*.git/\n.vs/\n.godot/\n.import/\nLibrary/\n*.tmp\n~$*\ndesktop.ini\nThumbs.db\n";
    static readonly System.Text.RegularExpressions.Regex
        ReImage = new System.Text.RegularExpressions.Regex(@"\.(png|jpe?g|gif|bmp|webp|tiff?|ico)$", System.Text.RegularExpressions.RegexOptions.IgnoreCase),
        ReDocument = new System.Text.RegularExpressions.Regex(@"\.(pdf|docx?|dotx?|xlsx?|xlsm|pptx?|ppsx?|od[tsp]|rtf|epub|eml|msg|zip|rar|7z)$", System.Text.RegularExpressions.RegexOptions.IgnoreCase),
        ReBloc = new System.Text.RegularExpressions.Regex(@"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@");
    readonly string dossier, magasins, git, python, lecteur;
    readonly object file = new object();
    System.Threading.Tasks.Task derniere = System.Threading.Tasks.Task.FromResult(0);
    public string Dossier { get { return dossier; } }
    public bool DejaVu { get { return System.IO.File.Exists(System.IO.Path.Combine(Magasin(dossier), "index")); } }   // sinon, la premiere photo peut durer (50 s pour 14 000 fichiers)

    public SuiviDossier(string dossier, string magasins, string git, string python, string lecteur) {
        this.dossier = System.IO.Path.GetFullPath(dossier).TrimEnd('\\'); if (this.dossier.EndsWith(":")) this.dossier += "\\";
        this.magasins = magasins; this.git = git; this.python = python; this.lecteur = lecteur;
    }
    // tout passe a la suite, dans l'ordre des demandes, hors du fil de la fenetre
    System.Threading.Tasks.Task<T> Suite<T>(System.Func<T> travail) {
        lock (file) {
            var t = derniere.ContinueWith(x => { var vu = x.Exception; return travail(); }, System.Threading.Tasks.TaskScheduler.Default);
            derniere = t; return t;
        }
    }
    public System.Threading.Tasks.Task<string> Photo() { return Suite(() => Prendre()); }
    // compare la photo "avant" (peut-etre encore en cours : elle passe la premiere) avec l'etat actuel du dossier
    public System.Threading.Tasks.Task<ComparaisonDossier> ComparerActuel(System.Threading.Tasks.Task<string> avant) { return Suite(() => Comparer(avant.Result, Prendre())); }
    public System.Threading.Tasks.Task<ComparaisonDossier> ComparerPhotos(string avant, string apres) { return Suite(() => Comparer(avant, apres)); }
    public System.Threading.Tasks.Task<VueFichier> Voir(string avant, string apres, FichierModifie f) { return Suite(() => Montrer(avant, apres, f)); }
    // remet un fichier dans l'etat de cette photo ; renvoie la photo prise juste avant, pour pouvoir annuler
    public System.Threading.Tasks.Task<string> Etablir(string photo, FichierModifie f) { return Suite(() => Remettre(photo, f)); }

    // ---------- git ----------
    sealed class Sortie { public int Code; public byte[] Octets; public string Erreur; public string Texte { get { return System.Text.Encoding.UTF8.GetString(Octets); } } }
    static string Citer(string a) {
        if (a.Length > 0 && a.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return a;
        return "\"" + System.Text.RegularExpressions.Regex.Replace(System.Text.RegularExpressions.Regex.Replace(a, "(\\\\*)\"", "$1$1\\\""), "(\\\\+)$", "$1$1") + "\"";
    }
    static Sortie Lancer(string exe, string rep, byte[] entree, int limite, System.Collections.Generic.IEnumerable<string> args) {
        var l = new System.Collections.Generic.List<string>(); foreach (var a in args) l.Add(Citer(a));
        var psi = new System.Diagnostics.ProcessStartInfo(exe, string.Join(" ", l.ToArray())) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true, WorkingDirectory = rep };
        var noms = new System.Collections.Generic.List<string>(); foreach (string k in psi.EnvironmentVariables.Keys) if (k.StartsWith("GIT_", System.StringComparison.OrdinalIgnoreCase)) noms.Add(k);
        foreach (var k in noms) psi.EnvironmentVariables.Remove(k);
        using (var p = System.Diagnostics.Process.Start(psi)) {
            try { p.PriorityClass = System.Diagnostics.ProcessPriorityClass.BelowNormal; } catch { }
            var err = p.StandardError.ReadToEndAsync(); var ms = new System.IO.MemoryStream(); var lu = p.StandardOutput.BaseStream.CopyToAsync(ms);
            try { if (entree != null) p.StandardInput.BaseStream.Write(entree, 0, entree.Length); p.StandardInput.Close(); } catch (System.IO.IOException) { }
            if (!p.WaitForExit(limite)) { try { p.Kill(); } catch { } throw new System.TimeoutException("Suivi trop long pour ce dossier."); }
            lu.Wait(5000); err.Wait(5000);
            return new Sortie { Code = p.ExitCode, Octets = ms.ToArray(), Erreur = err.IsCompleted ? err.Result : "" };
        }
    }
    Sortie Git(string racine, byte[] entree, params string[] args) {
        var a = new System.Collections.Generic.List<string> { "--git-dir=" + Magasin(racine), "--work-tree=" + racine, "-c", "core.quotepath=off", "-c", "core.autocrlf=false", "-c", "core.safecrlf=false", "-c", "core.longpaths=true",
            "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=true", "-c", "core.fileMode=false", "-c", "gc.auto=0", "-c", "advice.addEmbeddedRepo=false" };
        a.AddRange(args); return Lancer(git, racine, entree, 180000, a);
    }
    string Magasin(string racine) {
        using (var h = System.Security.Cryptography.SHA256.Create())
            return System.IO.Path.Combine(magasins, System.BitConverter.ToString(h.ComputeHash(System.Text.Encoding.UTF8.GetBytes(racine.ToLowerInvariant()))).Replace("-", "").Substring(0, 20).ToLowerInvariant() + ".git");
    }
    void Preparer(string racine) {
        string m = Magasin(racine), marque = System.IO.Path.Combine(m, "dossier.txt");
        if (!System.IO.File.Exists(marque)) {
            System.IO.Directory.CreateDirectory(magasins);
            var r = Lancer(git, magasins, null, 30000, new[] { "init", "-q", "--bare", m }); if (r.Code != 0) throw new System.InvalidOperationException("Git : " + r.Erreur.Trim());
            System.IO.Directory.CreateDirectory(System.IO.Path.Combine(m, "info")); System.IO.File.WriteAllText(System.IO.Path.Combine(m, "info", "exclude"), Exclus);
            // aucune conversion ni filtre (fins de ligne, LFS) : la copie gardee est l'original, octet pour octet
            System.IO.File.WriteAllText(System.IO.Path.Combine(m, "info", "attributes"), "* -text -filter -ident -working-tree-encoding !eol !diff\n");
        }
        System.IO.File.WriteAllText(marque, racine);   // sa date sert au menage
        // verrou reste d'une photo coupee net (Hub ferme) : a retirer, sauf si son git travaille encore ; on lui laisse alors le temps de finir
        string verrou = System.IO.Path.Combine(m, "index.lock");
        for (int i = 0; System.IO.File.Exists(verrou); i++) {
            try { System.IO.File.Delete(verrou); }
            catch (System.Exception) { if (i > 180) throw new System.InvalidOperationException("Une photo de ce dossier est déjà en cours."); System.Threading.Thread.Sleep(500); }
        }
    }
    static string[] Zeros(string t) { return t.Split(new[] { '\0' }, System.StringSplitOptions.RemoveEmptyEntries); }

    // ---------- photo ----------
    string Prendre() {
        var inclus = new System.Collections.Generic.List<string>(); var t = new System.Text.StringBuilder(PrendreRacine(dossier, inclus));
        foreach (var d in inclus) {
            string a; try { a = PrendreRacine(System.IO.Path.Combine(dossier, d.Replace('/', '\\')), null); } catch (System.Exception) { continue; }   // un depot inclus illisible ne bloque pas les autres
            t.Append('|').Append(d).Append('>').Append(a);
        }
        return t.ToString();
    }
    string PrendreRacine(string racine, System.Collections.Generic.List<string> inclus) {
        using (var verrou = new System.Threading.Mutex(false, "Local\\HubSuivi" + System.IO.Path.GetFileNameWithoutExtension(Magasin(racine)))) {
            bool pris = false;
            try {
                try { pris = verrou.WaitOne(120000); } catch (System.Threading.AbandonedMutexException) { pris = true; }
                Preparer(racine);
                Git(racine, null, "add", "-u", "--ignore-errors", "--", ".");
                var nouveaux = new System.Text.StringBuilder(); var gros = new System.Collections.Generic.SortedDictionary<string, string>(System.StringComparer.Ordinal); long total = 0; int n = 0;
                foreach (var f in Zeros(Git(racine, null, "ls-files", "-o", "--exclude-standard", "-z").Texte)) {
                    if (f.EndsWith("/")) { if (inclus != null) inclus.Add(f.TrimEnd('/')); continue; }
                    long taille; System.DateTime date;
                    try { var i = new System.IO.FileInfo(System.IO.Path.Combine(racine, f.Replace('/', '\\'))); taille = i.Length; date = i.LastWriteTimeUtc; } catch (System.Exception) { continue; }
                    if (taille > MaxMo * 1048576L) { gros[f] = taille + " " + date.Ticks; continue; }
                    total += taille; if (++n > MaxFichiers || total > MaxNouveauxMo * 1048576L) throw new System.InvalidOperationException("Dossier trop grand pour suivre ses modifications.");
                    nouveaux.Append(f).Append('\0');
                }
                if (n > 0) Git(racine, System.Text.Encoding.UTF8.GetBytes(nouveaux.ToString()), "add", "--ignore-errors", "--pathspec-from-file=-", "--pathspec-file-nul");
                if (gros.Count > 0) {   // les gros fichiers : nom, taille et date seulement
                    var liste = new System.Text.StringBuilder(); foreach (var g in gros) liste.Append(g.Key).Append('\t').Append(g.Value).Append('\n');
                    string id = Git(racine, System.Text.Encoding.UTF8.GetBytes(liste.ToString()), "hash-object", "-w", "--stdin").Texte.Trim();
                    Git(racine, null, "update-index", "--add", "--cacheinfo", "100644," + id + "," + Lourds);
                }
                var arbre = Git(racine, null, "write-tree"); if (arbre.Code != 0) throw new System.InvalidOperationException("Git : " + arbre.Erreur.Trim());
                return arbre.Texte.Trim();
            } finally { if (pris) verrou.ReleaseMutex(); }
        }
    }
    static System.Collections.Generic.Dictionary<string, string> Arbres(string photo) {
        var r = new System.Collections.Generic.Dictionary<string, string>(System.StringComparer.OrdinalIgnoreCase);
        foreach (var p in (photo ?? "").Split('|')) { int k = p.IndexOf('>'); if (k < 0) r[""] = p; else r[p.Substring(0, k)] = p.Substring(k + 1); }
        return r;
    }
    string Racine(string rel) { return rel == "" ? dossier : System.IO.Path.Combine(dossier, rel.Replace('/', '\\')); }

    // Relecture locale : seulement les deux arbres conserves, jamais l'index ni le dossier de travail.
    public string DiffRelecture(string avant, string apres, int maxCar) {
        var a = Arbres(avant); var b = Arbres(apres);
        var texte = new System.Text.StringBuilder();
        foreach (var x in b) {
            string old;
            if (!a.TryGetValue(x.Key, out old) || old == x.Value) continue;
            if (!System.Text.RegularExpressions.Regex.IsMatch(old, @"\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z") ||
                !System.Text.RegularExpressions.Regex.IsMatch(x.Value, @"\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z") ||
                System.IO.Path.IsPathRooted(x.Key) || x.Key.Contains(":") ||
                System.Array.IndexOf(x.Key.Replace('\\', '/').Split('/'), "..") >= 0)
                throw new System.InvalidOperationException("Identifiant de capture invalide.");
            string racine = Racine(x.Key);
            string prefixe = x.Key == "" ? "" : x.Key + "/";
            var d = Git(racine, null, "diff-tree", "-r", "-p", "-M", "-l2000", "-U5", "--no-color",
                "--no-ext-diff", "--no-textconv", "--src-prefix=a/" + prefixe, "--dst-prefix=b/" + prefixe,
                old, x.Value, "--", ".", ":(exclude)" + Lourds);
            if (d.Code != 0) throw new System.InvalidOperationException("Capture du Hub indisponible pour la relecture. " + d.Erreur.Trim());
            string extrait = d.Texte;
            texte.Append(extrait, 0, System.Math.Min(extrait.Length, maxCar + 1 - texte.Length));
            if (texte.Length > maxCar) break;
        }
        return texte.ToString();
    }

    // ---------- comparaison ----------
    ComparaisonDossier Comparer(string avant, string apres) {
        var r = new ComparaisonDossier { Avant = avant, Apres = apres, Fichiers = new System.Collections.Generic.List<FichierModifie>() };
        var a = Arbres(avant); var b = Arbres(apres);
        foreach (var x in b) {
            string old; if (!a.TryGetValue(x.Key, out old) || old == x.Value) continue;
            string racine = Racine(x.Key), pre = x.Key == "" ? "" : x.Key + "/"; var l = new System.Collections.Generic.Dictionary<string, FichierModifie>(System.StringComparer.Ordinal);
            var s = Zeros(Git(racine, null, "diff-tree", "-r", "-M", "-l2000", "--no-ext-diff", "--name-status", "-z", old, x.Value).Texte); bool lourds = false;
            for (int i = 0; i + 1 < s.Length; i++) {
                string e = s[i].Substring(0, 1), ancien = null, nom = s[++i]; if (e == "R" || e == "C") { ancien = nom; nom = s[++i]; if (e == "C") { e = "A"; ancien = null; } }
                if (nom == Lourds || ancien == Lourds) { lourds = true; continue; }
                l[nom] = new FichierModifie { Chemin = pre + nom, Ancien = ancien == null ? null : pre + ancien, Etat = e == "T" ? "M" : e, Racine = x.Key };
            }
            var c = Git(racine, null, "diff-tree", "-r", "-M", "-l2000", "--no-ext-diff", "--no-textconv", "--numstat", "-z", old, x.Value).Texte.Split('\0');
            for (int i = 0; i < c.Length; i++) {
                var p = c[i].Split('\t'); if (p.Length < 3) continue; string nom = p[2]; if (nom == "") { if (i + 2 >= c.Length) break; nom = c[i + 2]; i += 2; }
                FichierModifie f; if (!l.TryGetValue(nom, out f)) continue; int v; f.Binaire = p[0] == "-"; if (int.TryParse(p[0], out v)) f.Plus = v; if (int.TryParse(p[1], out v)) f.Moins = v;
            }
            if (lourds) Gros(racine, pre, x.Key, old, x.Value, l);
            r.Fichiers.AddRange(l.Values);
        }
        r.Fichiers.Sort((f, g) => string.Compare(f.Chemin, g.Chemin, System.StringComparison.CurrentCultureIgnoreCase));
        if (r.Fichiers.Count > MaxListe) { r.EnPlus = r.Fichiers.Count - MaxListe; r.Fichiers.RemoveRange(MaxListe, r.EnPlus); }
        return r;
    }
    System.Collections.Generic.Dictionary<string, string> ListeGros(string racine, string arbre) {
        var r = new System.Collections.Generic.Dictionary<string, string>(System.StringComparer.Ordinal); var o = Blob(racine, arbre, Lourds); if (o == null) return r;
        foreach (var l in System.Text.Encoding.UTF8.GetString(o).Split('\n')) { int k = l.IndexOf('\t'); if (k > 0) r[l.Substring(0, k)] = l.Substring(k + 1); }
        return r;
    }
    void Gros(string racine, string pre, string cle, string avant, string apres, System.Collections.Generic.Dictionary<string, FichierModifie> l) {
        var a = ListeGros(racine, avant); var b = ListeGros(racine, apres); var partis = new System.Collections.Generic.Dictionary<string, string>();
        foreach (var x in a) if (!b.ContainsKey(x.Key) && !l.ContainsKey(x.Key)) partis[x.Value] = x.Key;
        foreach (var x in b) {
            string v, k = null; if (a.TryGetValue(x.Key, out v)) { if (v != x.Value) l[x.Key] = new FichierModifie { Chemin = pre + x.Key, Etat = "M", Lourd = true, Binaire = true, Racine = cle }; continue; }
            if (partis.TryGetValue(x.Value, out k)) partis.Remove(x.Value);   // meme taille, meme date : deplace
            if (!l.ContainsKey(x.Key)) l[x.Key] = new FichierModifie { Chemin = pre + x.Key, Ancien = k == null ? null : pre + k, Etat = k == null ? "A" : "R", Lourd = true, Binaire = true, Racine = cle };
        }
        foreach (var x in partis.Values) l[x] = new FichierModifie { Chemin = pre + x, Etat = "D", Lourd = true, Binaire = true, Racine = cle };
    }
    byte[] Blob(string racine, string arbre, string chemin) {
        var r = Git(racine, null, "cat-file", "blob", arbre + ":" + chemin); return r.Code == 0 ? r.Octets : null;
    }
    byte[] Contenu(string photo, FichierModifie f, string chemin) {
        string arbre; if (chemin == null || !Arbres(photo).TryGetValue(f.Racine, out arbre)) return null;
        return Blob(Racine(f.Racine), arbre, f.Racine == "" ? chemin : chemin.Substring(f.Racine.Length + 1));
    }

    // ---------- contenu d'un fichier ----------
    string Garder(byte[] o, string ext) {   // copie de travail, effacee par le menage
        string d = System.IO.Path.Combine(magasins, "vues"); System.IO.Directory.CreateDirectory(d);
        using (var h = System.Security.Cryptography.SHA256.Create()) {
            string p = System.IO.Path.Combine(d, System.BitConverter.ToString(h.ComputeHash(o)).Replace("-", "").Substring(0, 24).ToLowerInvariant() + ext);
            if (!System.IO.File.Exists(p)) System.IO.File.WriteAllBytes(p, o); return p;
        }
    }
    static string Decoder(byte[] o) {   // null : ce n'est pas du texte
        if (o == null) return "";
        if (o.Length > 2 && o[0] == 0xEF && o[1] == 0xBB && o[2] == 0xBF) return System.Text.Encoding.UTF8.GetString(o, 3, o.Length - 3);
        if (o.Length > 1 && o[0] == 0xFF && o[1] == 0xFE) return System.Text.Encoding.Unicode.GetString(o, 2, o.Length - 2);
        if (o.Length > 1 && o[0] == 0xFE && o[1] == 0xFF) return System.Text.Encoding.BigEndianUnicode.GetString(o, 2, o.Length - 2);
        if (System.Array.IndexOf(o, (byte)0, 0, System.Math.Min(o.Length, 65536)) >= 0) return null;
        try { return new System.Text.UTF8Encoding(false, true).GetString(o); } catch (System.ArgumentException) { return System.Text.Encoding.GetEncoding(1252).GetString(o); }
    }
    string Extraire(byte[] o, string ext) {   // texte d'un document ; null : illisible
        if (o == null) return "";
        if (string.IsNullOrEmpty(python) || string.IsNullOrEmpty(lecteur) || !System.IO.File.Exists(lecteur)) return null;
        var r = Lancer(python, System.IO.Path.GetDirectoryName(lecteur), null, 90000, new[] { "-I", "-B", lecteur, Garder(o, ext), "1", "300000", "8000", "0" });
        var m = System.Text.RegularExpressions.Regex.Match(r.Texte, "\"texte\": \"((?:[^\"\\\\]|\\\\.)*)\"");
        if (!m.Success || !r.Texte.Contains("\"ok\": true")) return null;
        return System.Text.RegularExpressions.Regex.Replace(m.Groups[1].Value, @"\\(u[0-9a-fA-F]{4}|.)", x => { string e = x.Groups[1].Value; return e[0] == 'u' && e.Length == 5 ? ((char)System.Convert.ToInt32(e.Substring(1), 16)).ToString() : e == "n" ? "\n" : e == "t" ? "\t" : e == "r" ? "" : e; });
    }
    VueFichier Montrer(string avant, string apres, FichierModifie f) {
        if (f.Lourd) return new VueFichier { Genre = "message", Message = "Fichier de plus de " + MaxMo + " Mo : le Hub signale son changement, mais n'en garde pas de copie." };
        byte[] a = f.Etat == "A" ? null : Contenu(avant, f, f.Ancien ?? f.Chemin), b = f.Etat == "D" ? null : Contenu(apres, f, f.Chemin); string ext = System.IO.Path.GetExtension(f.Chemin).ToLowerInvariant();
        if (a == null && b == null) return new VueFichier { Genre = "message", Message = "Cette version n'est plus disponible." };
        if (ReImage.IsMatch(f.Chemin)) return new VueFichier { Genre = "image", ImageAvant = a == null ? null : Garder(a, ext), ImageApres = b == null ? null : Garder(b, ext) };
        bool doc = ReDocument.IsMatch(f.Chemin); string ta = doc ? Extraire(a, System.IO.Path.GetExtension(f.Ancien ?? f.Chemin).ToLowerInvariant()) : Decoder(a), tb = doc ? Extraire(b, ext) : Decoder(b);
        if (ta == null || tb == null) return new VueFichier { Genre = "message", Message = doc ? "Le texte de ce document n'a pas pu être lu ici. Ouvre-le pour le voir." : "Ce fichier n'est pas du texte. Ouvre-le pour le voir." };
        ta = ta.Replace("\r\n", "\n").Replace('\r', '\n'); tb = tb.Replace("\r\n", "\n").Replace('\r', '\n');
        var v = new VueFichier { Genre = "texte", Extrait = doc, TexteAvant = a == null ? null : Couper(ta), TexteApres = b == null ? null : Couper(tb), Lignes = new System.Collections.Generic.List<LigneDiff>() };
        if (ta == tb) { v.Message = f.Etat == "R" ? "Même contenu : seul le nom ou le dossier a changé." : a == null || b == null ? "Fichier vide." : doc ? "Le texte est le même : seule la mise en forme a changé." : "Le texte est le même : seuls l'encodage ou les fins de ligne ont changé."; return v; }
        // un saut de ligne en plus ou en moins a la fin du fichier ne fait pas une ligne changee
        if (ta != "" && !ta.EndsWith("\n")) ta += "\n"; if (tb != "" && !tb.EndsWith("\n")) tb += "\n";
        var u = new System.Text.UTF8Encoding(false); string pa = Garder(u.GetBytes(ta), ".txt"), pb = Garder(u.GetBytes(tb), ".txt");
        v.Lignes = Lignes(Lancer(git, magasins, null, 60000, new[] { "-c", "core.quotepath=off", "-c", "core.autocrlf=false", "diff", "--no-index", "--no-color", "--no-ext-diff", "--text", "--histogram", "-U3", pa, pb }).Texte);
        if (v.Lignes.Count == 0) v.Message = "Le texte est le même : seule la toute fin du fichier a changé.";
        if (v.Lignes.Count >= MaxLignes) v.Message = "Seul le début des changements est affiché.";
        return v;
    }
    // ---------- avant l'accord ----------
    const int MaxPropose = 8 * 1024 * 1024;
    // ecrire : contenu remplace tout le fichier. Sinon chaque avants[i] devient apres[i] (partout si tout[i]), dans l'ordre.
    public static System.Threading.Tasks.Task<Proposition> Proposer(string chemin, bool ecrire, string contenu, string[] avants, string[] apres, bool[] tout) {
        return System.Threading.Tasks.Task.Run(() => Propose(chemin, ecrire, contenu, avants, apres, tout));
    }
    static string Unix(string t) { return (t ?? "").Replace("\r\n", "\n").Replace('\r', '\n'); }
    static Proposition Propose(string chemin, bool ecrire, string contenu, string[] avants, string[] apres, bool[] tout) {
        var p = new Proposition { Message = "", Lignes = new System.Collections.Generic.List<LigneDiff>() }; string actuel = null, pourquoi = null;
        // un chemin reseau n'est pas ouvert avant l'accord : le simple fait de le lire contacte l'autre ordinateur
        if (chemin.StartsWith("\\\\") || chemin.StartsWith("//")) pourquoi = "Fichier sur le réseau : le Hub ne l'ouvre pas avant ton accord.";
        else try {
            var f = new System.IO.FileInfo(chemin);
            if (!f.Exists) p.Nouveau = true;
            else if (f.Length > MaxPropose) pourquoi = "Fichier de plus de 8 Mo : il n'est pas relu ici.";
            else using (var s = new System.IO.FileStream(chemin, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete)) {
                var o = new byte[s.Length]; int n = 0, k; while (n < o.Length && (k = s.Read(o, n, o.Length - n)) > 0) n += k;
                actuel = Decoder(o); if (actuel == null) pourquoi = "Le fichier actuel n'est pas du texte."; else actuel = Unix(actuel);
            }
        } catch (System.Exception e) { pourquoi = "Le fichier actuel n'a pas pu être lu (" + e.Message.Trim() + ")."; }
        if (ecrire) {
            if (pourquoi != null) p.Message = pourquoi + " Il sera remplacé en entier par ceci :";
            else if (!p.Nouveau && actuel == Unix(contenu)) { p.Message = "Le contenu est déjà celui-là : rien ne changera."; return p; }
            else if (p.Nouveau && Unix(contenu) == "") { p.Message = "Fichier vide."; return p; }
            Comparer(p, actuel ?? "", Unix(contenu)); return p;
        }
        string texte = actuel ?? ""; int rates = 0;
        if (pourquoi == null) for (int i = 0; i < avants.Length; i++) {
            string a = Unix(avants[i]), b = Unix(apres[i]);
            if (a == "") { if (texte.Trim() == "") texte = b; else rates++; continue; }   // creation d'un fichier
            int ou = texte.IndexOf(a, System.StringComparison.Ordinal);
            if (ou < 0) rates++;
            else texte = tout[i] ? texte.Replace(a, b) : texte.Substring(0, ou) + b + texte.Substring(ou + a.Length);
        }
        if (pourquoi == null && rates == 0) {
            if (texte == (actuel ?? "")) { p.Message = "Rien ne changera dans ce fichier."; return p; }
            Comparer(p, actuel ?? "", texte); return p;
        }
        // impossible de situer le changement : les passages demandes, tels quels, sans numero de ligne
        p.Message = (pourquoi ?? "Un passage à remplacer est introuvable dans le fichier actuel : la modification risque d'échouer.") + " Voici ce que Qwen demande" + (System.Array.IndexOf(tout, true) >= 0 ? ", partout où le passage apparaît :" : " :");
        for (int i = 0; i < avants.Length; i++) {
            var q = new Proposition { Message = "", Lignes = new System.Collections.Generic.List<LigneDiff>() }; Comparer(q, Unix(avants[i]), Unix(apres[i]));
            if (i > 0) p.Lignes.Add(new LigneDiff { Genre = "@", NumAvant = "", NumApres = "", Debut = "⋯" });
            foreach (var l in q.Lignes) { l.NumAvant = l.NumApres = ""; p.Lignes.Add(l); }
            p.Plus += q.Plus; p.Moins += q.Moins;
        }
        return p;
    }
    static void Comparer(Proposition p, string ta, string tb) {
        if (ta.TrimEnd('\n') == tb.TrimEnd('\n') && System.Math.Abs(ta.Length - tb.Length) <= 1) { p.Message += (p.Message == "" ? "" : " ") + "Seule la toute fin du fichier change."; return; }
        if (ta != "" && !ta.EndsWith("\n")) ta += "\n"; if (tb != "" && !tb.EndsWith("\n")) tb += "\n";
        string[] a = ta == "" ? new string[0] : ta.Substring(0, ta.Length - 1).Split('\n'), b = tb == "" ? new string[0] : tb.Substring(0, tb.Length - 1).Split('\n');
        bool[] moins = new bool[a.Length], plus = new bool[b.Length]; Differences(a, b, moins, plus);
        foreach (bool x in moins) if (x) p.Moins++; foreach (bool x in plus) if (x) p.Plus++;
        const int autour = 3; var r = p.Lignes; int i = 0, j = 0, vus = 0; bool coupe = false;
        while (i < a.Length || j < b.Length) {
            if ((i < a.Length && moins[i]) || (j < b.Length && plus[j])) {
                int bloc = r.Count;
                for (; i < a.Length && moins[i]; i++) if (r.Count < MaxLignes) r.Add(new LigneDiff { Genre = "-", NumAvant = (i + 1).ToString(), NumApres = "", Debut = Ligne(a[i]) }); else coupe = true;
                for (; j < b.Length && plus[j]; j++) if (r.Count < MaxLignes) r.Add(new LigneDiff { Genre = "+", NumAvant = "", NumApres = (j + 1).ToString(), Debut = Ligne(b[j]) }); else coupe = true;
                if (!coupe) Rapprocher(r, bloc); vus = 1; continue;
            }
            int n = 0; while (i + n < a.Length && j + n < b.Length && !moins[i + n] && !plus[j + n]) n++;   // lignes communes : seulement celles d'a cote
            bool fin = i + n >= a.Length && j + n >= b.Length; int tete = vus == 0 ? 0 : System.Math.Min(n, autour), queue = fin ? 0 : System.Math.Min(n - tete, autour);
            if (r.Count + n < MaxLignes || r.Count + tete + queue < MaxLignes) {
                for (int k = 0; k < n; k++) {
                    if (k == tete && n > tete + queue) { if (!fin) r.Add(new LigneDiff { Genre = "@", NumAvant = "", NumApres = "", Debut = "⋯" }); k = n - queue; if (k >= n) break; }
                    r.Add(new LigneDiff { Genre = " ", NumAvant = (i + k + 1).ToString(), NumApres = (j + k + 1).ToString(), Debut = Ligne(a[i + k]) });
                }
            } else coupe = true;
            i += n; j += n;
        }
        if (coupe) p.Message += (p.Message == "" ? "" : " ") + "Seul le début est montré : il y a plus de " + MaxLignes + " lignes.";
    }
    // Myers : le moins de lignes changees. Au-dela de 2000, tout le milieu est montre comme remplace : exact aussi, moins fin.
    static void Differences(string[] a, string[] b, bool[] moins, bool[] plus) {
        int d = 0; while (d < a.Length && d < b.Length && a[d] == b[d]) d++;
        int f = 0; while (f < a.Length - d && f < b.Length - d && a[a.Length - 1 - f] == b[b.Length - 1 - f]) f++;
        int n = a.Length - d - f, m = b.Length - d - f, max = System.Math.Min(n + m, 2000);
        var v = new int[2 * max + 3]; int c = max + 1; var traces = new System.Collections.Generic.List<int[]>(); int trouve = -1;
        for (int e = 0; e <= max && trouve < 0; e++) {
            for (int k = -e; k <= e; k += 2) {
                int x = k == -e || (k != e && v[c + k - 1] < v[c + k + 1]) ? v[c + k + 1] : v[c + k - 1] + 1, y = x - k;
                while (x < n && y < m && x >= 0 && y >= 0 && a[d + x] == b[d + y]) { x++; y++; }
                v[c + k] = x; if (x >= n && y >= m) { trouve = e; break; }
            }
            var garde = new int[2 * e + 1]; System.Array.Copy(v, c - e, garde, 0, garde.Length); traces.Add(garde);
        }
        if (trouve < 0) { for (int i = 0; i < n; i++) moins[d + i] = true; for (int i = 0; i < m; i++) plus[d + i] = true; return; }
        int px = n, py = m;
        for (int e = trouve; e > 0; e--) {
            int[] t = traces[e - 1]; int k = px - py; System.Func<int, int> lire = q => q < -(e - 1) || q > e - 1 ? -1 : t[q + e - 1];
            bool bas = k == -e || (k != e && lire(k - 1) < lire(k + 1)); int kk = bas ? k + 1 : k - 1, x = lire(kk), y = x - kk;
            if (bas) plus[d + y] = true; else moins[d + x] = true;
            px = x; py = y;
        }
    }
    public static System.Collections.Generic.List<LigneDiff> EnLignes(string t) {
        var r = new System.Collections.Generic.List<LigneDiff>(); var l = (t ?? "").Split('\n'); int n = l.Length > 1 && l[l.Length - 1] == "" ? l.Length - 1 : l.Length;
        for (int i = 0; i < n; i++) r.Add(new LigneDiff { Genre = " ", NumAvant = "", NumApres = (i + 1).ToString(), Debut = Ligne(l[i]) });
        return r;
    }
    static string Couper(string t) { return t.Length <= 400000 ? t : t.Substring(0, 400000) + "\n… (suite non affichée)"; }
    static string Ligne(string t) { t = t.Replace("\t", "    "); return t.Length > 1500 ? t.Substring(0, 1500) + " …" : t; }
    public static System.Collections.Generic.List<LigneDiff> Lignes(string diff) {
        var r = new System.Collections.Generic.List<LigneDiff>(); int a = 0, b = 0, bloc = 0; bool dedans = false;
        foreach (var l in diff.Split('\n')) {
            var m = ReBloc.Match(l);
            if (m.Success) { Rapprocher(r, bloc); a = int.Parse(m.Groups[1].Value); b = int.Parse(m.Groups[2].Value); if (dedans || a > 1 || b > 1) r.Add(new LigneDiff { Genre = "@", NumAvant = "", NumApres = "", Debut = "⋯" }); dedans = true; bloc = r.Count; continue; }
            if (!dedans || l.Length == 0 || l[0] == '\\') continue; if (r.Count >= MaxLignes) break;
            string g = l.Substring(0, 1), t = Ligne(l.Substring(1));
            if (g == " ") { Rapprocher(r, bloc); r.Add(new LigneDiff { Genre = " ", NumAvant = (a++).ToString(), NumApres = (b++).ToString(), Debut = t }); bloc = r.Count; }
            else if (g == "-") { if (r.Count > bloc && r[r.Count - 1].Genre == "+") { Rapprocher(r, bloc); bloc = r.Count; } r.Add(new LigneDiff { Genre = "-", NumAvant = (a++).ToString(), NumApres = "", Debut = t }); }
            else if (g == "+") r.Add(new LigneDiff { Genre = "+", NumAvant = "", NumApres = (b++).ToString(), Debut = t });
        }
        Rapprocher(r, bloc); return r;
    }
    // lignes remplacees une pour une : seule la partie qui change est soulignee
    static void Rapprocher(System.Collections.Generic.List<LigneDiff> r, int debut) {
        int moins = 0; while (debut + moins < r.Count && r[debut + moins].Genre == "-") moins++;
        int plus = r.Count - debut - moins; if (moins == 0 || moins != plus) return;
        for (int k = 0; k < moins; k++) {
            LigneDiff x = r[debut + k], y = r[debut + moins + k]; if (x.Milieu != null || y.Milieu != null) return; string s = x.Debut, t = y.Debut; int d = 0, f = 0, n = System.Math.Min(s.Length, t.Length);
            while (d < n && s[d] == t[d]) d++; while (f < n - d && s[s.Length - 1 - f] == t[t.Length - 1 - f]) f++;
            if (s.Trim().Length == 0 || (d + f) * 3 < System.Math.Max(s.Length, t.Length)) continue;
            x.Milieu = s.Substring(d, s.Length - d - f); x.Fin = s.Substring(s.Length - f); x.Debut = s.Substring(0, d); y.Milieu = t.Substring(d, t.Length - d - f); y.Fin = t.Substring(t.Length - f); y.Debut = t.Substring(0, d);
        }
    }

    // ---------- remettre un fichier ----------
    string Remettre(string photo, FichierModifie f) {
        if (f.Lourd) throw new System.InvalidOperationException("Le Hub ne garde pas de copie des fichiers de plus de " + MaxMo + " Mo.");
        string sauvegarde = Prendre(); var chemins = new System.Collections.Generic.List<string> { f.Chemin }; if (f.Ancien != null) chemins.Insert(0, f.Ancien); int faits = 0;
        foreach (var c in chemins) {
            string p = System.IO.Path.GetFullPath(System.IO.Path.Combine(dossier, c.Replace('/', '\\'))); if (!p.StartsWith(dossier.TrimEnd('\\') + "\\", System.StringComparison.OrdinalIgnoreCase)) throw new System.InvalidOperationException("Chemin hors du dossier.");
            byte[] o = Contenu(photo, f, c), actuel = Contenu(sauvegarde, f, c);
            if (o != null) { System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(p)); System.IO.File.WriteAllBytes(p, o); faits++; }
            else if (System.IO.File.Exists(p)) {
                if (actuel == null) throw new System.InvalidOperationException("Ce fichier n'a pas pu être copié avant : il n'est pas retiré.");
                Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(p, Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin); faits++;   // vers la corbeille
            }
        }
        if (faits == 0) throw new System.InvalidOperationException("Cette version n'est plus disponible.");
        return sauvegarde;
    }

    // ---------- menage : dossiers plus suivis depuis longtemps, copies de travail ----------
    public static void Menage(string magasins, int jours, int maxMo) {
        System.Threading.Tasks.Task.Factory.StartNew(() => {
            try {
                var limite = System.DateTime.UtcNow.AddDays(-jours); if (!System.IO.Directory.Exists(magasins)) return;
                var liste = new System.Collections.Generic.List<string>(); foreach (var m in System.IO.Directory.GetDirectories(magasins, "*.git")) if (System.IO.File.Exists(System.IO.Path.Combine(m, "dossier.txt"))) liste.Add(m);
                System.Func<string, System.DateTime> date = m => System.IO.File.GetLastWriteTimeUtc(System.IO.Path.Combine(m, "dossier.txt"));
                liste.Sort((x, y) => date(y).CompareTo(date(x))); long total = 0;   // du plus recent au plus ancien : au-dela de maxMo, les plus anciens partent (jamais ceux du jour)
                foreach (var m in liste) {
                    foreach (var x in new System.IO.DirectoryInfo(m).GetFiles("*", System.IO.SearchOption.AllDirectories)) total += x.Length;
                    if (date(m) > limite && (total <= maxMo * 1048576L || date(m) > System.DateTime.UtcNow.AddDays(-1))) continue;
                    foreach (var x in System.IO.Directory.GetFiles(m, "*", System.IO.SearchOption.AllDirectories)) System.IO.File.SetAttributes(x, System.IO.FileAttributes.Normal);   // git met ses objets en lecture seule
                    System.IO.Directory.Delete(m, true);
                }
                foreach (var d in new[] { "vues", "tours" }) { string p = System.IO.Path.Combine(magasins, d); if (System.IO.Directory.Exists(p)) foreach (var x in System.IO.Directory.GetFiles(p)) if (System.IO.File.GetLastWriteTimeUtc(x) < (d == "vues" ? System.DateTime.UtcNow.AddDays(-2) : limite)) System.IO.File.Delete(x); }
            } catch (System.Exception) { }
        });
    }
}
