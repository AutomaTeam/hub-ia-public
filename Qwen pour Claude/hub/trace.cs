// Membres de QwenUi.Natif : la Trace, empreinte d'une reponse. Le trait du logo avance avec le temps ; sa hauteur est la vitesse
// d'ecriture, sa couleur l'etat. Dessinee seulement quand un releve arrive (une fois par seconde) : aucune animation.
public sealed class Trace : System.Windows.FrameworkElement {
    public const int Lit = 0, Ecrit = 1, Attend = 2, Erreur = 3;
    private const int Max = 240;          // au-dela, les releves voisins sont reunis : une reponse d'une heure reste legere
    private static readonly string[] Teintes = { "#Glace", "#Menthe", "#Ambre", "#Corail" };
    private sealed class Releve { public int Etat; public double Vitesse, Duree; }
    private readonly System.Collections.Generic.List<Releve> releves = new System.Collections.Generic.List<Releve>();
    private readonly double[] durees = new double[4];
    private double total, pointe;
    private bool finie;
    public int Nombre { get { return releves.Count; } }
    public double Total { get { return total; } }
    public double Pointe { get { return pointe; } }
    public bool Finie { get { return finie; } }
    public double DureeEtat(int etat) { return durees[etat]; }
    public Trace() { Height = 24; SnapsToDevicePixels = false; }

    // ---- reperes : une etape, un texte, un accord. Un point sous la courbe ; un clic (ou Entree) ramene a ce moment.
    public sealed class Repere { public double Instant; public string Sorte = "", Texte = ""; public int Etat; public object Cible, Source; }
    private readonly System.Collections.Generic.List<Repere> reperes = new System.Collections.Generic.List<Repere>();
    private int choisi = -1;
    private string aide = "";
    private System.Windows.Controls.ToolTip bulle;
    public event EventHandler Choisi;
    public Func<Repere, string> Decrire;       // le texte d'un repere, demande seulement quand on le regarde
    public System.Collections.Generic.List<Repere> Reperes { get { return reperes; } }
    public Repere Choix { get { return choisi >= 0 && choisi < reperes.Count ? reperes[choisi] : null; } }
    public string Aide { get { return aide; } set { aide = value ?? ""; if (bulle != null && Choix == null) bulle.Content = aide; } }
    public void AvecReperes() {
        Height = 32; bulle = new System.Windows.Controls.ToolTip { Content = aide, PlacementTarget = this, Placement = System.Windows.Controls.Primitives.PlacementMode.Top };
        ToolTip = bulle; System.Windows.Controls.ToolTipService.SetInitialShowDelay(this, 250); System.Windows.Controls.ToolTipService.SetShowDuration(this, 60000);
    }
    public Repere Marquer(string sorte, string texte, object cible, object source, double depuis) {
        var r = new Repere { Instant = total + (depuis > 0 ? depuis : 0), Sorte = sorte ?? "", Texte = texte ?? "", Cible = cible, Source = source };
        reperes.Add(r); Focusable = true; InvalidateVisual(); return r;
    }
    private double Pas(double w) { return total > 0 ? Math.Min(6, (w - 22) / total) : 6; }
    public double Position(int i) { return 17 + Math.Min(reperes[i].Instant, total) * Pas(ActualWidth); }
    // le plus proche du doigt ou de la souris, a 9 points pres ; -1 : aucun
    public int Pres(double x) {
        int mieux = -1; double d = 9.01;
        for (int i = 0; i < reperes.Count; i++) { double e = Math.Abs(Position(i) - x); if (e < d) { d = e; mieux = i; } }
        return mieux;
    }
    public string TexteRepere(int i) { string s = Decrire == null ? null : Decrire(reperes[i]); return string.IsNullOrEmpty(s) ? reperes[i].Texte : s; }
    public void Viser(int i) {
        if (i < -1 || i >= reperes.Count) return;
        bool change = i != choisi; choisi = i;
        if (bulle != null) {
            bulle.Content = i < 0 ? aide : TexteRepere(i) + (IsKeyboardFocused ? "" : "\nClic : revenir à ce moment");
            bulle.HorizontalOffset = i < 0 ? 0 : Math.Max(0, Position(i) - 17);
        }
        Cursor = i < 0 ? null : System.Windows.Input.Cursors.Hand;
        if (change) InvalidateVisual();
    }
    public void Ouvrir() { if (Choix != null && Choisi != null) Choisi(this, EventArgs.Empty); }
    protected override void OnMouseMove(System.Windows.Input.MouseEventArgs e) { base.OnMouseMove(e); if (reperes.Count > 0) Viser(Pres(e.GetPosition(this).X)); }
    protected override void OnMouseLeave(System.Windows.Input.MouseEventArgs e) { base.OnMouseLeave(e); if (!IsKeyboardFocused) Viser(-1); }
    protected override void OnMouseLeftButtonUp(System.Windows.Input.MouseButtonEventArgs e) {
        base.OnMouseLeftButtonUp(e); Viser(Pres(e.GetPosition(this).X)); if (Choix != null) { e.Handled = true; Ouvrir(); }
    }
    private void MontrerBulle(bool oui) { if (bulle != null && IsVisible) bulle.IsOpen = oui; }
    protected override void OnGotKeyboardFocus(System.Windows.Input.KeyboardFocusChangedEventArgs e) {
        base.OnGotKeyboardFocus(e); if (reperes.Count > 0) { Viser(choisi < 0 ? reperes.Count - 1 : choisi); MontrerBulle(true); }
    }
    protected override void OnLostKeyboardFocus(System.Windows.Input.KeyboardFocusChangedEventArgs e) { base.OnLostKeyboardFocus(e); MontrerBulle(false); Viser(-1); }
    protected override void OnKeyDown(System.Windows.Input.KeyEventArgs e) {
        base.OnKeyDown(e); int n = reperes.Count, i = choisi;
        if (e.Handled || n == 0) return;
        switch (e.Key) {
            case System.Windows.Input.Key.Left: i = Math.Max(0, i - 1); break;
            case System.Windows.Input.Key.Right: i = Math.Min(n - 1, i + 1); break;
            case System.Windows.Input.Key.Home: i = 0; break;
            case System.Windows.Input.Key.End: i = n - 1; break;
            case System.Windows.Input.Key.Enter: case System.Windows.Input.Key.Space: e.Handled = true; Ouvrir(); return;
            default: return;
        }
        e.Handled = true; if (i == choisi) return;
        Viser(i); Annoncer(this, "Repère " + (i + 1) + " sur " + n + ". " + TexteRepere(i), false);
    }
    protected override System.Windows.Automation.Peers.AutomationPeer OnCreateAutomationPeer() { return new PairTrace(this); }
    private sealed class PairTrace : System.Windows.Automation.Peers.FrameworkElementAutomationPeer {
        public PairTrace(Trace t) : base(t) { }
        protected override string GetClassNameCore() { return "Trace"; }
        protected override System.Windows.Automation.Peers.AutomationControlType GetAutomationControlTypeCore() { return System.Windows.Automation.Peers.AutomationControlType.Slider; }
    }
    private static string TeinteRepere(Repere r) {
        if (r.Etat == Erreur) return "#Corail";
        return r.Sorte == "accord" ? "#Ambre" : r.Sorte == "texte" || r.Sorte == "modification" || (r.Sorte == "test" && r.Etat == Ecrit) ? "#Menthe" : "#Glace";
    }
    private void DessinerReperes(System.Windows.Media.DrawingContext dc, double h) {
        double y = h - 4, dernierX = -99;
        for (int i = 0; i < reperes.Count; i++) {
            double x = Position(i); bool vise = i == choisi, fort = reperes[i].Etat == Erreur || reperes[i].Sorte == "accord";
            if (!vise && !fort && x - dernierX < 5) continue;        // trop serres : un seul point, le clavier les parcourt tous
            dernierX = x;
            if (vise) { var p = new System.Windows.Media.Pen(Encre("#Texte"), 1.5); p.Freeze(); dc.DrawEllipse(Encre(TeinteRepere(reperes[i])), p, new System.Windows.Point(x, y), 3.2, 3.2); }
            else dc.DrawEllipse(Encre(TeinteRepere(reperes[i])), null, new System.Windows.Point(x, y), 2, 2);
        }
    }

    public void Ajouter(int etat, double vitesse, double secondes) {
        if (finie || etat < 0 || etat > 3 || !(secondes > 0) || double.IsInfinity(secondes)) return;
        if (!(vitesse > 0) || double.IsInfinity(vitesse)) vitesse = 0;
        releves.Add(new Releve { Etat = etat, Vitesse = vitesse, Duree = secondes });
        durees[etat] += secondes; total += secondes; pointe = Math.Max(pointe, vitesse);
        if (releves.Count > Max) Reunir();
        InvalidateVisual();
    }
    public void Finir(bool erreur) {
        if (finie) return;
        if (erreur && releves.Count > 0) releves[releves.Count - 1].Etat = Erreur;
        finie = true; InvalidateVisual();
    }
    // gardee dans un fichier : etat:vitesse:duree, un releve apres l'autre
    public string Texte() {
        var inv = System.Globalization.CultureInfo.InvariantCulture; var s = new System.Text.StringBuilder();
        foreach (Releve r in releves) { if (s.Length > 0) s.Append(' '); s.Append(r.Etat).Append(':').Append(r.Vitesse.ToString("0.#", inv)).Append(':').Append(r.Duree.ToString("0.##", inv)); }
        return s.ToString();
    }
    // null si le texte est vide ou abime
    public static Trace DepuisTexte(string texte) {
        var inv = System.Globalization.CultureInfo.InvariantCulture; var t = new Trace();
        foreach (string m in (texte ?? "").Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries)) {
            string[] p = m.Split(':'); int etat; double v, d;
            if (p.Length != 3 || !int.TryParse(p[0], out etat) || !double.TryParse(p[1], System.Globalization.NumberStyles.Float, inv, out v) || !double.TryParse(p[2], System.Globalization.NumberStyles.Float, inv, out d)) return null;
            t.Ajouter(etat, v, d);
        }
        if (t.releves.Count == 0) return null;
        t.finie = true; return t;
    }
    private void Reunir() {
        for (int i = 0; i + 1 < releves.Count; i++) {
            Releve a = releves[i], b = releves[i + 1]; double d = a.Duree + b.Duree;
            // une attente ou une erreur reste visible ; sinon l'etat qui a dure le plus
            int etat = Math.Max(a.Etat, b.Etat) >= Attend ? Math.Max(a.Etat, b.Etat) : a.Duree >= b.Duree ? a.Etat : b.Etat;
            releves[i] = new Releve { Etat = etat, Vitesse = (a.Vitesse * a.Duree + b.Vitesse * b.Duree) / d, Duree = d };
            releves.RemoveAt(i + 1);
        }
    }
    protected override System.Windows.Size MeasureOverride(System.Windows.Size place) {
        return new System.Windows.Size(double.IsInfinity(place.Width) ? 320 : place.Width, Height);
    }
    private static System.Windows.Media.Pen Trait(string teinte, double epaisseur) {
        var p = new System.Windows.Media.Pen(Encre(teinte), epaisseur);
        p.StartLineCap = p.EndLineCap = System.Windows.Media.PenLineCap.Round; p.LineJoin = System.Windows.Media.PenLineJoin.Round;
        p.Freeze(); return p;
    }
    private static void Ligne(System.Windows.Media.DrawingContext dc, System.Collections.Generic.List<System.Windows.Point> points, string teinte) {
        var g = new System.Windows.Media.StreamGeometry();
        using (var c = g.Open()) {
            c.BeginFigure(points[0], false, false);
            for (int i = 1; i < points.Count; i++) c.LineTo(points[i], true, true);
        }
        g.Freeze(); dc.DrawGeometry(null, Trait(teinte, 2), g);
    }
    protected override void OnRender(System.Windows.Media.DrawingContext dc) {
        double w = ActualWidth, h = ActualHeight, bas = h - (bulle == null ? 4 : 12), debut = 17;
        dc.DrawRectangle(System.Windows.Media.Brushes.Transparent, null, new System.Windows.Rect(0, 0, w, h));   // toute la zone repond au survol
        if (w < debut + 20) return;
        int dernier = releves.Count > 0 ? releves[releves.Count - 1].Etat : Lit;
        var chevron = new System.Collections.Generic.List<System.Windows.Point> { new System.Windows.Point(2, bas - 11), new System.Windows.Point(7.5, bas - 5.5), new System.Windows.Point(2, bas) };
        Ligne(dc, chevron, finie && dernier != Erreur ? "#Menthe" : Teintes[dernier]);
        if (reperes.Count > 0) DessinerReperes(dc, h);
        if (releves.Count == 0) return;
        // 6 points par seconde, puis tout se resserre quand la place manque
        double pas = Math.Min(6, (w - debut - 5) / total), echelle = (bas - 3) / Math.Max(40, pointe), x = debut;
        var points = new System.Collections.Generic.List<System.Windows.Point> { new System.Windows.Point(debut, bas) };
        for (int i = 0; i < releves.Count; i++) {
            Releve r = releves[i]; x += r.Duree * pas;
            points.Add(new System.Windows.Point(x, bas - r.Vitesse * echelle));
            if (i + 1 < releves.Count && releves[i + 1].Etat == r.Etat) continue;
            Ligne(dc, points, Teintes[r.Etat]);
            points = new System.Collections.Generic.List<System.Windows.Point> { points[points.Count - 1] };
        }
        if (!finie) dc.DrawEllipse(Encre(Teintes[dernier]), null, points[0], 3, 3);
    }
}
