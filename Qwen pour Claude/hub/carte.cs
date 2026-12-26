// Membres de QwenUi.Natif compilés avec le lanceur.
[StructLayout(LayoutKind.Sequential)]
private struct DerniereEntree { public uint taille, instant; }
[DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref DerniereEntree info);
public static uint Repos() {
    var info = new DerniereEntree { taille = 8 };
    return GetLastInputInfo(ref info) ? unchecked((uint)Environment.TickCount - info.instant) / 1000 : 0;
}

// Chargement dans la surveillance, puis publication immuable dans le Hub.
public sealed class Carte {
    public readonly string Dossier, Resume;
    public readonly int Fichiers, Definitions, Imports;
    public readonly DateTime Date;
    private readonly string[] lignes;
    private readonly System.Collections.Generic.Dictionary<string,string> noms =
        new System.Collections.Generic.Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
    public readonly long OctetsIndex;
    public readonly int Liens;
    public int Mots { get { return termes.Count; } }
    private readonly System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>> termes =
        new System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>>(StringComparer.OrdinalIgnoreCase);
    private readonly System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>> imports =
        new System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>>(StringComparer.OrdinalIgnoreCase);
    private readonly System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>> appelants =
        new System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>>(StringComparer.OrdinalIgnoreCase);
    private readonly System.Collections.Generic.List<string> chemins = new System.Collections.Generic.List<string>();
    private static void Ajouter(System.Collections.Generic.Dictionary<string,System.Collections.Generic.List<string>> table, string cle, string val) {
        System.Collections.Generic.List<string> valeurs;
        if (!table.TryGetValue(cle, out valeurs)) table[cle] = valeurs = new System.Collections.Generic.List<string>();
        valeurs.Add(val);
    }
    private void Indexer(string nom, string lieu) {
        // Séparer les mots de chargerInventaire, charger_inventaire et charger-inventaire.
        string mots = System.Text.RegularExpressions.Regex.Replace(nom, @"(?<=[\p{Ll}\d])(?=\p{Lu})", " ");
        foreach (System.Text.RegularExpressions.Match part in System.Text.RegularExpressions.Regex.Matches(mots,@"[\p{L}\d]{3,48}")) {
            string mot = part.Value;
            System.Collections.Generic.List<string> liste;
            if (termes.TryGetValue(mot,out liste)) {
                if (liste.Count <= 20 && !liste.Contains(lieu)) liste.Add(lieu);
            } else if (termes.Count < 32000) Ajouter(termes, mot, lieu);
        }
    }
    private string Pertinent(string texte) {
        var votes = new System.Collections.Generic.Dictionary<string,int>();
        var vus = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase);
        int n = 0;
        foreach (System.Text.RegularExpressions.Match part in System.Text.RegularExpressions.Regex.Matches(texte,@"[\p{L}\d]{3,48}")) {
            if (++n > 48 || vus.Count >= 12) break;
            System.Collections.Generic.List<string> liste;
            if (!termes.TryGetValue(part.Value,out liste) || liste.Count > 20 || !vus.Add(part.Value)) continue;
            foreach(string lieu in liste) {
                int v;
                votes.TryGetValue(lieu,out v);
                votes[lieu] = v+1;
            }
        }
        int maximum = 1;
        string resultat = "";
        foreach (var vote in votes) {
            if (vote.Value > maximum) { resultat = vote.Key; maximum = vote.Value; }
            else if (vote.Value == maximum) resultat = "";
        }
        return resultat;
    }
    public string Impact(string filtre) {
        string choix = filtre.Trim().Replace('/','\\');
        var lignesImpact = new System.Text.StringBuilder();
        if (choix.Length == 0) {
            lignesImpact.AppendLine("DÉPENDANCES LOCALES    /    Fichiers avec le plus de dépendants directs\r\n");
            var liste = new System.Collections.Generic.List<string>(appelants.Keys);
            liste.Sort(delegate(string a, string b) { return appelants[b].Count.CompareTo(appelants[a].Count); });
            for(int i=0;i<Math.Min(40,liste.Count);i++)
                lignesImpact.AppendLine(String.Format("{0,4}    {1}",appelants[liste[i]].Count,liste[i]));
            if (liste.Count == 0) lignesImpact.AppendLine("Aucun lien local résolu dans cet index.");
            return lignesImpact.ToString();
        }
        var options = chemins.FindAll(delegate(string x) { return x.IndexOf(choix,StringComparison.OrdinalIgnoreCase)>=0; });
        var cible = options.Find(delegate(string x) { return x.Equals(choix,StringComparison.OrdinalIgnoreCase); });
        if (cible == null && options.Count == 1) cible = options[0];
        if (cible == null) {
            if (options.Count == 0) return "Fichier absent de cet index.";
            lignesImpact.AppendLine("Précise le chemin du fichier.\r\n");
            for(int i=0;i<Math.Min(40,options.Count);i++) lignesImpact.AppendLine(options[i]);
            return lignesImpact.ToString();
        }
        lignesImpact.AppendLine(cible + "\r\n");
        System.Collections.Generic.List<string> deps;
        if (imports.TryGetValue(cible,out deps)) {
            lignesImpact.AppendLine("UTILISE    /    " + deps.Count);
            for(int i=0;i<Math.Min(40,deps.Count);i++) lignesImpact.AppendLine("  →  " + deps[i]);
            if (deps.Count>40) lignesImpact.AppendLine("  …");
        } else lignesImpact.AppendLine("Aucune dépendance locale détectée.");
        var visites = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase);
        visites.Add(cible);
        var niveau = new System.Collections.Generic.List<string> { cible };
        for (int profondeur=1; profondeur<=3; profondeur++) {
            var suite = new System.Collections.Generic.List<string>();
            foreach(string fichier in niveau) if (appelants.TryGetValue(fichier,out deps))
                foreach (string d in deps) if(visites.Add(d)) suite.Add(d);
            if (suite.Count==0) break;
            lignesImpact.AppendLine("\r\n" + (profondeur==1 ? "DÉPENDANTS DIRECTS" : "INDIRECTS   /   NIVEAU " + profondeur) + "    ·    " + suite.Count);
            for(int i=0;i<Math.Min(40,suite.Count);i++) lignesImpact.AppendLine("  ←  " + suite[i]);
            if (suite.Count>40) lignesImpact.AppendLine("  …");
            niveau = suite;
        }
        if (visites.Count==1) lignesImpact.AppendLine("Aucun fichier dépendant détecté.");
        return lignesImpact.ToString();
    }
    public Carte(string dossier, string fichier) {
        Dossier = dossier;
        var source = new System.IO.FileInfo(fichier);
        if (source.Length > 12*1024*1024) throw new System.IO.InvalidDataException();
        OctetsIndex = source.Length;
        Date = source.LastWriteTime;
        lignes = System.IO.File.ReadAllLines(fichier);
        var entete = lignes[0].Split('\t');
        Fichiers = int.Parse(entete[0]);
        Definitions = int.Parse(entete[1]);
        Imports = int.Parse(entete[2]);
        Resume = entete[3];
        for (int i = 1; i < lignes.Length; i++) {
            var a = lignes[i].Split('\t');
            if (a.Length != 4 || a[0] == "import") continue;
            if (a[0] == "lien") {
                if (Liens < 12000) {
                    Ajouter(imports,a[2],a[1]);
                    Ajouter(appelants,a[1],a[2]);
                    Liens++;
                }
                continue;
            }
            if (a[0] == "fichier") chemins.Add(a[2]);
            if (a[1].Length < 4) continue;
            if (a[2].Length > 120 || a[2].Contains("<") || a[2].Contains(">")) continue;
            Indexer(a[0]=="fichier" ? System.IO.Path.GetFileNameWithoutExtension(a[1]) : a[1],a[2] + ":" + a[3]);
            // Une correspondance ambiguë reste consultable dans la recherche.
            if (noms.ContainsKey(a[1])) noms[a[1]] = null;
            else noms[a[1]] = a[2] + ":" + a[3];
        }
    }
    public string Architecture() {
        var folders = new System.Collections.Generic.List<string>();
        var types = new System.Collections.Generic.List<string>();
        for (int i = 1; i < lignes.Length; i++) {
            var a = lignes[i].Split('\t');
            if (a[0] == "fichier" && folders.Count < 8) {
                var name = a[2].Split('\\')[0];
                if (name.Length <= 40 && !folders.Contains(name)) folders.Add(name);
            }
            if (a[0] == "classe" && types.Count < 6 && a[1].Length <= 48) types.Add(a[1]);
            if (folders.Count >= 8 && types.Count >= 6) break;
        }
        var result = "Architecture au " + Date.ToString("dd/MM/yyyy") + " · " + Resume;
        if (folders.Count > 0) result += "\r\nRacine · " + String.Join(", ", folders.ToArray());
        if (types.Count > 0) result += "\r\nClasses et types · " + String.Join(", ", types.ToArray());
        return result;
    }
    public string Recherche(string query) {
        var resultat = new System.Text.StringBuilder();
        int n = 0;
        for (int i = 1; i < lignes.Length; i++) {
            if (lignes[i].StartsWith("lien\t",StringComparison.Ordinal)) continue;
            if (lignes[i].IndexOf(query, StringComparison.OrdinalIgnoreCase) < 0) continue;
            if (++n > 50) { resultat.Append("… Affine ta recherche pour voir la suite."); break; }
            var a = lignes[i].Split('\t');
            resultat.AppendLine(String.Format("{0,-10}  {1}    ·    {2}:{3}",a[0],a[1],a[2],a[3]));
        }
        if (n > 0) return resultat.ToString();
        string proche = Pertinent(query);
        return proche.Length > 0 ? "Termes associés    ·    " + proche : "Aucune correspondance.";
    }
    public string Indices(string texte) {
        if (String.IsNullOrEmpty(texte) || texte.Length > 4096) return "";
        var refs = new System.Collections.Generic.List<string>();
        foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(texte,@"[\w.-]+")) {
            string token = m.Value.Trim('.'), loc;
            if (token.Length < 4 || !noms.TryGetValue(token,out loc) || loc == null || refs.Contains(loc)) continue;
            refs.Add(loc);
            if (refs.Count == 3) break;
        }
        if (refs.Count == 0 && texte.Length <= 800) return Pertinent(texte);
        string extrait = String.Join(", ",refs.ToArray());
        return extrait.Length <= 220 ? extrait : refs[0];
    }
}

