// Membres de QwenUi.Natif : texte des reponses (titres, listes, gras, `code`, blocs ```) et lecture de fin de journal.
// Le document se remplit par morceaux : pendant une reponse, seules les lignes nouvelles sont ajoutees.
public sealed class EtatDocument {
    public readonly System.Windows.Documents.FlowDocument Document = new System.Windows.Documents.FlowDocument();
    internal System.Collections.Generic.List<string> tableau;   // lignes a barres, pas encore un tableau
    internal TableauVif tab;                                    // tableau et bloc de code en cours : on y ajoute, sans les refaire
    internal CodeVif code;
    internal bool ecart;
    internal int pos, queue;
    internal EtatDocument() {
        Document.PagePadding = new System.Windows.Thickness(0); Document.FontFamily = PoliceTexte; Document.FontSize = 14.5;
        Document.Foreground = Encre("#Texte"); Document.LineHeight = 21;
    }
}
private static readonly System.Windows.Media.FontFamily PoliceTexte = new System.Windows.Media.FontFamily("Segoe UI Variable Text, Segoe UI");
private static readonly System.Windows.Media.FontFamily PoliceCode = new System.Windows.Media.FontFamily("Cascadia Mono, Consolas");
private static readonly System.Collections.Generic.Dictionary<string, System.Windows.Media.Brush> encres = new System.Collections.Generic.Dictionary<string, System.Windows.Media.Brush>();
private static System.Windows.Media.Brush Encre(string hex) {
    System.Windows.Media.Brush b;
    if (encres.TryGetValue(hex, out b)) return b;
    b = new System.Windows.Media.SolidColorBrush((System.Windows.Media.Color)System.Windows.Media.ColorConverter.ConvertFromString(Couleur(hex)));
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
            r.Background = Encre("#Relief"); r.Foreground = Encre("#Menthe");
        } else if (m.Length > 4 && m.StartsWith("**", StringComparison.Ordinal) && m.EndsWith("**", StringComparison.Ordinal)) {
            EnLigne(p, m.Substring(2, m.Length - 4), true); continue;   // **du gras avec du `code` dedans**
        } else if (m.Length > 2 && m[0] == '*' && m[m.Length - 1] == '*') {
            r = new System.Windows.Documents.Run(m.Substring(1, m.Length - 2)); r.FontStyle = System.Windows.FontStyles.Italic;
        } else { r = new System.Windows.Documents.Run(m); if (gras) r.Foreground = Encre("#FFFFFF"); }
        if (gras) r.FontWeight = System.Windows.FontWeights.SemiBold;
        p.Inlines.Add(r);
    }
}
// Bloc de code : un paragraphe toutes les 40 lignes dans un meme cadre. WPF ne remet en page que le dernier.
internal sealed class CodeVif {
    private const int ParParagraphe = 40;
    private readonly System.Windows.Documents.Section cadre = new System.Windows.Documents.Section();
    private readonly System.Text.StringBuilder texte = new System.Text.StringBuilder();
    private System.Windows.Documents.Run run;
    private int lignes, vides;
    internal CodeVif(EtatDocument e) {
        cadre.FontFamily = PoliceCode; cadre.FontSize = 13; cadre.LineHeight = 19; cadre.Background = Encre("#Creux"); cadre.Foreground = Encre("#Doux");
        cadre.Padding = new System.Windows.Thickness(12, 9, 12, 9); cadre.Margin = new System.Windows.Thickness(0, 4, 0, 10);
        cadre.BorderBrush = Encre("#Trait"); cadre.BorderThickness = new System.Windows.Thickness(1);
        Paragraphe(); e.Document.Blocks.Add(cadre);
    }
    private void Paragraphe() {
        run = new System.Windows.Documents.Run(); lignes = 0; texte.Clear();
        var p = new System.Windows.Documents.Paragraph(run); p.Margin = new System.Windows.Thickness(0); cadre.Blocks.Add(p);
    }
    internal void Ajouter(string l) {
        if (l.Trim().Length == 0) { vides++; return; }      // lignes vides : seulement si du code suit
        for (; vides > 0; vides--) Pousser("");
        Pousser(l);
    }
    private void Pousser(string l) {
        if (lignes == ParParagraphe) { Montrer(""); Paragraphe(); }
        if (lignes++ > 0) texte.Append('\n');
        texte.Append(l);
    }
    // debut = derniere ligne, peut-etre incomplete : montree, pas gardee
    internal void Montrer(string debut) {
        string t = texte.ToString();
        if (debut.Trim().Length > 0) t += (lignes > 0 ? "\n" : "") + new string('\n', vides) + debut;
        if (run.Text != t) run.Text = t;
    }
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
    if (tete) c.Background = Encre("#Entete");
    if (!derniere) { c.BorderBrush = Encre("#Trait"); c.BorderThickness = new System.Windows.Thickness(0, 0, 0, 1); }
    rang.Cells.Add(c);
}
// Tableau rempli ligne par ligne : une ligne de plus ne refait pas les autres. Un grand tableau est une suite de morceaux de
// 10 lignes, colles et de memes colonnes : WPF ne remet en page que le dernier.
internal sealed class TableauVif {
    private const int ParMorceau = 10;
    private readonly EtatDocument doc;
    private readonly System.Collections.Generic.List<System.Windows.Documents.Table> morceaux = new System.Collections.Generic.List<System.Windows.Documents.Table>();
    private System.Windows.Documents.TableRowGroup groupe;
    private System.Windows.GridLength[] largeurs;   // la derniere, en plus : le vide a droite d'un petit tableau
    private readonly int n;
    private readonly int[] large, mot;
    private readonly System.Collections.Generic.List<string> cotes;
    private bool provisoire;
    internal TableauVif(EtatDocument e, string tete, string trait) {
        doc = e; n = Math.Max(1, Cellules(tete).Count); large = new int[n]; mot = new int[n]; cotes = Cellules(trait);
        for (int k = 0; k < n; k++) { large[k] = 3; mot[k] = 3; }
        Morceau(); Ajouter(tete, false);
    }
    private void Morceau() {
        var t = new System.Windows.Documents.Table(); t.CellSpacing = 0; t.BorderBrush = Encre("#Trait");
        groupe = new System.Windows.Documents.TableRowGroup(); t.RowGroups.Add(groupe);
        if (largeurs != null) foreach (var w in largeurs) Colonne(t, w);
        morceaux.Add(t); Cadres(); doc.Document.Blocks.Add(t);
    }
    // un seul cadre autour de tous les morceaux
    private void Cadres() {
        for (int i = Math.Max(0, morceaux.Count - 2); i < morceaux.Count; i++) {
            bool haut = i == 0, bas = i == morceaux.Count - 1;
            morceaux[i].BorderThickness = new System.Windows.Thickness(1, haut ? 1 : 0, 1, bas ? 1 : 0);
            morceaux[i].Margin = new System.Windows.Thickness(0, haut ? 8 : 0, 0, bas ? 10 : 0);
        }
    }
    private static void Colonne(System.Windows.Documents.Table t, System.Windows.GridLength w) { var c = new System.Windows.Documents.TableColumn(); c.Width = w; t.Columns.Add(c); }
    internal void Retirer() {
        if (!provisoire) return;
        provisoire = false; groupe.Rows.RemoveAt(groupe.Rows.Count - 1);
        if (groupe.Rows.Count == 0) {
            doc.Document.Blocks.Remove(morceaux[morceaux.Count - 1]); morceaux.RemoveAt(morceaux.Count - 1);
            groupe = morceaux[morceaux.Count - 1].RowGroups[0]; Cadres();
        }
        Filet(0);
    }
    private void Filet(double bas) {
        foreach (var c in groupe.Rows[groupe.Rows.Count - 1].Cells) { c.BorderBrush = Encre("#Trait"); c.BorderThickness = new System.Windows.Thickness(0, 0, 0, bas); }
    }
    // provisoire = ligne peut-etre incomplete, retiree au passage suivant ; elle ne compte pas dans les largeurs gardees
    internal void Ajouter(string l, bool peutEtre) {
        var c = Cellules(l);
        while (c.Count < n) c.Add("");
        for (; c.Count > n; c.RemoveAt(n)) c[n - 1] += " | " + c[n];   // une barre de trop : rien n'est perdu
        int[] la = peutEtre ? (int[])large.Clone() : large, mo = peutEtre ? (int[])mot.Clone() : mot;
        for (int k = 0; k < n; k++) foreach (string x in ReSaut.Split(c[k].Replace("**", "").Replace("`", ""))) { la[k] = Math.Max(la[k], x.Trim().Length); foreach (string m in x.Split(' ')) mo[k] = Math.Max(mo[k], m.Length); }
        bool tete = groupe.Rows.Count == 0;
        if (!tete) Filet(1);
        if (groupe.Rows.Count == ParMorceau) Morceau();
        var rang = new System.Windows.Documents.TableRow();
        for (int k = 0; k < n; k++) {
            string s = k < cotes.Count ? cotes[k] : ""; bool g = s.StartsWith(":", StringComparison.Ordinal), d = s.Length > 1 && s.EndsWith(":", StringComparison.Ordinal);
            Cellule(rang, c[k], d ? (g ? System.Windows.TextAlignment.Center : System.Windows.TextAlignment.Right) : System.Windows.TextAlignment.Left, tete, true);
        }
        groupe.Rows.Add(rang); provisoire = peutEtre;
        Largeurs(la, mo);
    }
    // WPF donne la meme largeur a toutes les colonnes : on la regle sur le texte. Petit tableau : a sa taille ;
    // grand : les colonnes courtes (dates, montants) gardent la leur, les autres se partagent le reste.
    private void Largeurs(int[] la, int[] mo) {
        var poids = new double[n]; double total = 0, courtes = 0, longues = 0;
        for (int k = 0; k < n; k++) {
            poids[k] = Math.Max(Math.Min(mo[k], 30), Math.Min(la[k], 45)) * 7.8 + 24; total += poids[k];
            if (poids[k] <= 150) courtes += poids[k]; else longues += poids[k];
        }
        bool fixer = longues > 0 && courtes <= 240;
        var l = new System.Windows.GridLength[total <= 400 ? n + 1 : n];
        for (int k = 0; k < n; k++) {   // la somme des parts doit faire 100 : sinon WPF ecrase les autres colonnes
            double x = poids[k];
            l[k] = total <= 400 || (fixer && x <= 150) ? new System.Windows.GridLength(x) : new System.Windows.GridLength(100 * x / (fixer ? longues : total), System.Windows.GridUnitType.Star);
        }
        if (total <= 400) l[n] = System.Windows.GridLength.Auto;
        if (largeurs != null && System.Linq.Enumerable.SequenceEqual(l, largeurs)) return;
        largeurs = l;
        foreach (var t in morceaux) {
            for (int k = 0; k < l.Length; k++) { if (k == t.Columns.Count) Colonne(t, l[k]); else if (t.Columns[k].Width != l[k]) t.Columns[k].Width = l[k]; }
            if (t.Columns.Count > l.Length) t.Columns.RemoveAt(l.Length);
        }
    }
}
private static void FinTableau(EtatDocument e) {
    if (e.tableau != null) foreach (string x in e.tableau) {   // des barres, mais pas un tableau (ou sa 1re ligne, le temps que la suite arrive)
        if (ReTrait.IsMatch(x)) continue;
        var p = new System.Windows.Documents.Paragraph(); p.FontFamily = PoliceCode; p.FontSize = 12.5; p.LineHeight = 17; p.Margin = new System.Windows.Thickness(0);
        p.Inlines.Add(new System.Windows.Documents.Run(x.Trim())); e.Document.Blocks.Add(p);
    }
    e.tableau = null; e.tab = null;
}
private static void Ligne(EtatDocument e, string l) {
    if (e.code == null) {
        if (ReTableau.IsMatch(l)) {
            e.ecart = false;
            if (e.tab != null) { if (!ReTrait.IsMatch(l)) e.tab.Ajouter(l, false); return; }
            if (e.tableau == null) e.tableau = new System.Collections.Generic.List<string>();
            e.tableau.Add(l);
            if (e.tableau.Count == 2 && ReTrait.IsMatch(l)) { e.tab = new TableauVif(e, e.tableau[0], l); e.tableau = null; }
            return;
        }
        FinTableau(e);
    }
    if (ReBarriere.IsMatch(l)) {
        if (e.code != null) { e.code.Montrer(""); e.code = null; } else e.code = new CodeVif(e);
        return;
    }
    if (e.code != null) { e.code.Ajouter(l); return; }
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
        var r = new System.Windows.Documents.Run(m.Groups[2].Value + "  "); r.Foreground = Encre("#Doux"); p.Inlines.Add(r); EnLigne(p, m.Groups[3].Value);
    } else if ((m = ReCitation.Match(l)).Success) {
        p.BorderBrush = Encre("#Bord"); p.BorderThickness = new System.Windows.Thickness(3, 0, 0, 0); p.Padding = new System.Windows.Thickness(10, 0, 0, 0);
        p.Foreground = Encre("#Gris"); EnLigne(p, m.Groups[1].Value);
    } else EnLigne(p, l);
    e.Document.Blocks.Add(p);
}
public static System.Windows.Documents.FlowDocument Markdown(string md) {
    var e = new EtatDocument();
    foreach (string l in ReLigne.Split(md ?? "")) Ligne(e, l);
    if (e.code != null) e.code.Montrer("");
    FinTableau(e);
    return e.Document;
}
public static EtatDocument NouveauDocument() { return new EtatDocument(); }
public static void Completer(EtatDocument e, System.Text.StringBuilder texte) {
    // la derniere ligne, peut-etre incomplete, est provisoire : retiree puis refaite
    for (; e.queue > 0; e.queue--) e.Document.Blocks.Remove(e.Document.Blocks.LastBlock);
    if (e.tab != null) e.tab.Retirer();
    string reste = texte.ToString(e.pos, texte.Length - e.pos);
    int fin = reste.LastIndexOf('\n') + 1;
    if (fin > 0) {
        string[] lignes = ReLigne.Split(reste.Substring(0, fin));
        for (int i = 0; i < lignes.Length - 1; i++) Ligne(e, lignes[i]);
        e.pos += fin; reste = reste.Substring(fin);
    }
    if (e.code != null) { e.code.Montrer(ReBarriere.IsMatch(reste) ? "" : reste); return; }
    if (e.tab != null && ReTableau.IsMatch(reste)) { if (!ReTrait.IsMatch(reste)) e.tab.Ajouter(reste, true); return; }
    int n = e.Document.Blocks.Count; bool ecart = e.ecart; var tab = e.tab; var tableau = e.tableau;
    if (tableau != null) e.tableau = new System.Collections.Generic.List<string>(tableau);
    Ligne(e, reste);
    FinTableau(e);
    e.queue = e.Document.Blocks.Count - n; e.ecart = ecart; e.code = null; e.tab = tab; e.tableau = tableau;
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
