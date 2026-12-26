// Membres de QwenUi.Natif : texte des reponses (titres, listes, gras, `code`, blocs ```) et lecture de fin de journal.
// Le document se remplit par morceaux : pendant une reponse, seules les lignes nouvelles sont ajoutees.
public sealed class EtatDocument {
    public readonly System.Windows.Documents.FlowDocument Document = new System.Windows.Documents.FlowDocument();
    internal System.Collections.Generic.List<string> code, tableau;
    internal bool ecart;
    internal int pos, queue;
    internal EtatDocument() {
        Document.PagePadding = new System.Windows.Thickness(0); Document.FontFamily = PoliceTexte; Document.FontSize = 14.5;
        Document.Foreground = Encre("#E9EDF0"); Document.LineHeight = 21;
    }
}
private static readonly System.Windows.Media.FontFamily PoliceTexte = new System.Windows.Media.FontFamily("Segoe UI Variable Text, Segoe UI");
private static readonly System.Windows.Media.FontFamily PoliceCode = new System.Windows.Media.FontFamily("Cascadia Mono, Consolas");
private static readonly System.Collections.Generic.Dictionary<string, System.Windows.Media.Brush> encres = new System.Collections.Generic.Dictionary<string, System.Windows.Media.Brush>();
private static System.Windows.Media.Brush Encre(string hex) {
    System.Windows.Media.Brush b;
    if (encres.TryGetValue(hex, out b)) return b;
    b = new System.Windows.Media.SolidColorBrush((System.Windows.Media.Color)System.Windows.Media.ColorConverter.ConvertFromString(hex));
    b.Freeze(); encres[hex] = b;
    return b;
}
private static readonly System.Text.RegularExpressions.Regex
    ReEnLigne = new System.Text.RegularExpressions.Regex(@"(`[^`]+`|\*\*[^*]+\*\*|(?<![\w*])\*[^*\s][^*]*?\*(?![\w*]))"),
    ReBarriere = new System.Text.RegularExpressions.Regex(@"^\s*```"),
    ReTitre = new System.Text.RegularExpressions.Regex(@"^(#{1,4})\s+(.*)$"),
    RePuce = new System.Text.RegularExpressions.Regex(@"^(\s*)[-*+]\s+(.*)$"),
    ReNumero = new System.Text.RegularExpressions.Regex(@"^(\s*)(\d+[.)])\s+(.*)$"),
    ReTableau = new System.Text.RegularExpressions.Regex(@"^\s*\|"),
    ReTrait = new System.Text.RegularExpressions.Regex(@"^\s*\|[\s:|-]*-[\s:|-]*$"),
    ReSaut = new System.Text.RegularExpressions.Regex(@"<br\s*/?>", System.Text.RegularExpressions.RegexOptions.IgnoreCase),
    ReCitation = new System.Text.RegularExpressions.Regex(@"^\s*>\s?(.*)$"),
    ReLigne = new System.Text.RegularExpressions.Regex("\r?\n");
private static void EnLigne(System.Windows.Documents.Paragraph p, string t, bool gras = false) {
    foreach (string m in ReEnLigne.Split(t)) {
        if (m.Length == 0) continue;
        System.Windows.Documents.Run r;
        if (m.Length > 2 && m[0] == '`' && m[m.Length - 1] == '`') {
            r = new System.Windows.Documents.Run(m.Trim('`')); r.FontFamily = PoliceCode; r.FontSize = 13;
            r.Background = Encre("#20252A"); r.Foreground = Encre("#6FD6BB");
        } else if (m.Length > 4 && m.StartsWith("**", StringComparison.Ordinal) && m.EndsWith("**", StringComparison.Ordinal)) {
            EnLigne(p, m.Substring(2, m.Length - 4), true); continue;   // **du gras avec du `code` dedans**
        } else if (m.Length > 2 && m[0] == '*' && m[m.Length - 1] == '*') {
            r = new System.Windows.Documents.Run(m.Substring(1, m.Length - 2)); r.FontStyle = System.Windows.FontStyles.Italic;
        } else { r = new System.Windows.Documents.Run(m); if (gras) r.Foreground = Encre("#FFFFFF"); }
        if (gras) r.FontWeight = System.Windows.FontWeights.SemiBold;
        p.Inlines.Add(r);
    }
}
private static void BlocCode(EtatDocument e) {
    var p = new System.Windows.Documents.Paragraph();
    p.FontFamily = PoliceCode; p.FontSize = 13; p.LineHeight = 19; p.Background = Encre("#101316"); p.Foreground = Encre("#C6CED4");
    p.Padding = new System.Windows.Thickness(12, 9, 12, 9); p.Margin = new System.Windows.Thickness(0, 4, 0, 10);
    p.BorderBrush = Encre("#262C31"); p.BorderThickness = new System.Windows.Thickness(1);
    p.Inlines.Add(new System.Windows.Documents.Run(string.Join("\n", e.code).TrimEnd()));
    e.Document.Blocks.Add(p);
}
// ---------- tableaux ----------
// "| a | b |" -> cellules ; \| et un | entre deux ` ne separent pas
private static System.Collections.Generic.List<string> Cellules(string l) {
    var r = new System.Collections.Generic.List<string>(); var c = new System.Text.StringBuilder(); bool code = false; l = l.Trim();
    for (int i = l.StartsWith("|", StringComparison.Ordinal) ? 1 : 0; i < l.Length; i++) {
        if (l[i] == '\\' && i + 1 < l.Length && l[i + 1] == '|') { c.Append('|'); i++; continue; }
        if (l[i] == '`') code = !code && l.IndexOf('`', i + 1) > 0;
        if (l[i] == '|' && !code) { r.Add(c.ToString().Trim()); c.Clear(); } else c.Append(l[i]);
    }
    if (c.ToString().Trim().Length > 0) r.Add(c.ToString().Trim());
    return r;
}
private static void Cellule(System.Windows.Documents.TableRow rang, string t, System.Windows.TextAlignment cote, bool tete, bool derniere) {
    var p = new System.Windows.Documents.Paragraph(); p.Margin = new System.Windows.Thickness(0); p.TextAlignment = cote; p.FontSize = 13.5; p.LineHeight = 19;
    string[] lignes = ReSaut.Split(t);
    for (int i = 0; i < lignes.Length; i++) { if (i > 0) p.Inlines.Add(new System.Windows.Documents.LineBreak()); EnLigne(p, lignes[i].Trim(), tete); }
    var c = new System.Windows.Documents.TableCell(p); c.Padding = new System.Windows.Thickness(10, 5, 10, 5);
    if (tete) c.Background = Encre("#1A1E22");
    if (!derniere) { c.BorderBrush = Encre("#262C31"); c.BorderThickness = new System.Windows.Thickness(0, 0, 0, 1); }
    rang.Cells.Add(c);
}
private static void BlocTableau(EtatDocument e) {
    var l = e.tableau;
    if (l.Count < 2 || !ReTrait.IsMatch(l[1])) {   // des barres, mais pas un tableau (ou sa 1re ligne, le temps que la suite arrive)
        foreach (string x in l) {
            if (ReTrait.IsMatch(x)) continue;
            var p = new System.Windows.Documents.Paragraph(); p.FontFamily = PoliceCode; p.FontSize = 12.5; p.LineHeight = 17; p.Margin = new System.Windows.Thickness(0);
            p.Inlines.Add(new System.Windows.Documents.Run(x.Trim())); e.Document.Blocks.Add(p);
        }
        return;
    }
    var rangs = new System.Collections.Generic.List<System.Collections.Generic.List<string>>(); int n = Math.Max(1, Cellules(l[0]).Count);
    for (int i = 0; i < l.Count; i++) {
        if (i == 1 || (i > 1 && ReTrait.IsMatch(l[i]))) continue;
        var c = Cellules(l[i]);
        while (c.Count < n) c.Add("");
        for (; c.Count > n; c.RemoveAt(n)) c[n - 1] += " | " + c[n];   // une barre de trop : rien n'est perdu
        rangs.Add(c);
    }
    var t = new System.Windows.Documents.Table(); t.CellSpacing = 0; t.Margin = new System.Windows.Thickness(0, 8, 0, 10); t.BorderBrush = Encre("#262C31"); t.BorderThickness = new System.Windows.Thickness(1);
    // WPF donne la meme largeur a toutes les colonnes : on la regle sur le texte. Petit tableau : a sa taille ;
    // grand : les colonnes courtes (dates, montants) gardent la leur, les autres se partagent le reste.
    var poids = new double[n]; double total = 0, courtes = 0, longues = 0;
    for (int k = 0; k < n; k++) {
        int large = 3, mot = 3;
        foreach (var r in rangs) foreach (string x in ReSaut.Split(r[k].Replace("**", "").Replace("`", ""))) { large = Math.Max(large, x.Trim().Length); foreach (string m in x.Split(' ')) mot = Math.Max(mot, m.Length); }
        poids[k] = Math.Max(Math.Min(mot, 30), Math.Min(large, 45)) * 7.8 + 24; total += poids[k];
        if (poids[k] <= 150) courtes += poids[k]; else longues += poids[k];
    }
    bool fixer = longues > 0 && courtes <= 240;
    foreach (double x in poids) {   // la somme des parts doit faire 100 : sinon WPF ecrase les autres colonnes
        var c = new System.Windows.Documents.TableColumn(); t.Columns.Add(c);
        c.Width = total <= 400 || (fixer && x <= 150) ? new System.Windows.GridLength(x) : new System.Windows.GridLength(100 * x / (fixer ? longues : total), System.Windows.GridUnitType.Star);
    }
    if (total <= 400) t.Columns.Add(new System.Windows.Documents.TableColumn());
    var cotes = Cellules(l[1]); var groupe = new System.Windows.Documents.TableRowGroup(); t.RowGroups.Add(groupe);
    for (int i = 0; i < rangs.Count; i++) {
        var rang = new System.Windows.Documents.TableRow(); groupe.Rows.Add(rang);
        for (int k = 0; k < n; k++) {
            string s = k < cotes.Count ? cotes[k] : ""; bool g = s.StartsWith(":", StringComparison.Ordinal), d = s.Length > 1 && s.EndsWith(":", StringComparison.Ordinal);
            Cellule(rang, rangs[i][k], d ? (g ? System.Windows.TextAlignment.Center : System.Windows.TextAlignment.Right) : System.Windows.TextAlignment.Left, i == 0, i == rangs.Count - 1);
        }
    }
    e.Document.Blocks.Add(t);
}
private static void Ligne(EtatDocument e, string l) {
    if (e.code == null) {
        if (ReTableau.IsMatch(l)) { if (e.tableau == null) e.tableau = new System.Collections.Generic.List<string>(); e.tableau.Add(l); e.ecart = false; return; }
        if (e.tableau != null) { BlocTableau(e); e.tableau = null; }
    }
    if (ReBarriere.IsMatch(l)) {
        if (e.code != null) { BlocCode(e); e.code = null; } else e.code = new System.Collections.Generic.List<string>();
        return;
    }
    if (e.code != null) { e.code.Add(l); return; }
    if (l.Trim().Length == 0) { e.ecart = true; return; }
    var p = new System.Windows.Documents.Paragraph();
    bool espace = e.ecart && e.Document.Blocks.Count > 0;
    e.ecart = false;
    p.Margin = new System.Windows.Thickness(0, espace ? 8 : 0, 0, 0);
    System.Text.RegularExpressions.Match m;
    if ((m = ReTitre.Match(l)).Success) {
        p.FontSize = new[] { 19, 17, 15.5, 14.5 }[m.Groups[1].Length - 1]; p.FontWeight = System.Windows.FontWeights.SemiBold; p.Foreground = Encre("#FFFFFF");
        p.Margin = new System.Windows.Thickness(0, 10, 0, 2); EnLigne(p, m.Groups[2].Value);
    } else if ((m = RePuce.Match(l)).Success) {
        p.Margin = new System.Windows.Thickness(14 + 2 * m.Groups[1].Length, espace ? 6 : 1, 0, 1); p.TextIndent = -13;
        p.Inlines.Add(new System.Windows.Documents.Run("\u2022  ")); EnLigne(p, m.Groups[2].Value);
    } else if ((m = ReNumero.Match(l)).Success) {
        p.Margin = new System.Windows.Thickness(14 + 2 * m.Groups[1].Length, espace ? 6 : 1, 0, 1); p.TextIndent = -18;
        var r = new System.Windows.Documents.Run(m.Groups[2].Value + "  "); r.Foreground = Encre("#C6CED4"); p.Inlines.Add(r); EnLigne(p, m.Groups[3].Value);
    } else if ((m = ReCitation.Match(l)).Success) {
        p.BorderBrush = Encre("#3A4249"); p.BorderThickness = new System.Windows.Thickness(3, 0, 0, 0); p.Padding = new System.Windows.Thickness(10, 0, 0, 0);
        p.Foreground = Encre("#98A3AC"); EnLigne(p, m.Groups[1].Value);
    } else EnLigne(p, l);
    e.Document.Blocks.Add(p);
}
public static System.Windows.Documents.FlowDocument Markdown(string md) {
    var e = new EtatDocument();
    foreach (string l in ReLigne.Split(md ?? "")) Ligne(e, l);
    if (e.code != null) BlocCode(e);
    if (e.tableau != null) BlocTableau(e);
    return e.Document;
}
public static EtatDocument NouveauDocument() { return new EtatDocument(); }
public static void Completer(EtatDocument e, System.Text.StringBuilder texte) {
    // la derniere ligne, peut-etre incomplete, est provisoire : retiree puis refaite
    for (; e.queue > 0; e.queue--) e.Document.Blocks.Remove(e.Document.Blocks.LastBlock);
    string reste = texte.ToString(e.pos, texte.Length - e.pos);
    int fin = reste.LastIndexOf('\n') + 1;
    if (fin > 0) {
        string[] lignes = ReLigne.Split(reste.Substring(0, fin));
        for (int i = 0; i < lignes.Length - 1; i++) Ligne(e, lignes[i]);
        e.pos += fin; reste = reste.Substring(fin);
    }
    int n = e.Document.Blocks.Count; bool ecart = e.ecart; var code = e.code; var tableau = e.tableau;
    if (code != null) e.code = new System.Collections.Generic.List<string>(code);
    if (tableau != null) e.tableau = new System.Collections.Generic.List<string>(tableau);
    Ligne(e, reste);
    if (e.code != null) BlocCode(e);
    if (e.tableau != null) BlocTableau(e);
    e.queue = e.Document.Blocks.Count - n; e.ecart = ecart; e.code = code; e.tableau = tableau;
}

// Journal de discussion lu depuis la fin, par morceaux de lignes entieres : messages et compactages seulement.
public sealed class FinDiscussion {
    private readonly string chemin;
    private long fin;
    public bool Termine { get { return fin <= 0; } }
    public FinDiscussion(string fichier) { chemin = fichier; fin = new System.IO.FileInfo(fichier).Length; }
    public string[] Precedent(int octets) {
        using (var f = new System.IO.FileStream(chemin, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete)) {
            for (long taille = octets; ; taille *= 4) {
                long debut = Math.Max(0, fin - taille);
                var brut = new byte[fin - debut];
                f.Seek(debut, System.IO.SeekOrigin.Begin);
                int lu = 0;
                for (int n; lu < brut.Length && (n = f.Read(brut, lu, brut.Length - lu)) > 0; lu += n) { }
                int depart = debut == 0 ? 0 : Array.IndexOf(brut, (byte)10, 0, lu) + 1;
                if (debut > 0 && (depart == 0 || depart >= lu)) continue;   // une seule ligne plus longue que le morceau
                fin = debut + depart;
                var lignes = new System.Collections.Generic.List<string>();
                foreach (string l in System.Text.Encoding.UTF8.GetString(brut, depart, lu - depart).Split('\n'))
                    if (l.IndexOf("\"type\":\"user\"", StringComparison.Ordinal) >= 0 || l.IndexOf("\"type\":\"assistant\"", StringComparison.Ordinal) >= 0 ||
                        l.IndexOf("\"subtype\":\"compact_boundary\"", StringComparison.Ordinal) >= 0) lignes.Add(l);
                if (depart == 0) fin = 0;
                return lignes.ToArray();
            }
        }
    }
}
