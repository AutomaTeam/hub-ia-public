// Membres de QwenUi.Natif : un cadran du PC (page Agents). Un seul element, redessine seulement quand un releve arrive : la courbe des
// 60 derniers releves, ou des segments avec le seuil a partir duquel la memoire graphique deborde dans celle du PC, bien plus lente.
public sealed class Cadran : System.Windows.FrameworkElement {
    public const int Max = 60, Segments = 24;
    private readonly System.Collections.Generic.List<double> valeurs = new System.Collections.Generic.List<double>();
    private readonly bool enSegments; private readonly double seuil; private bool absent = true;
    public int Dessins { get; private set; }
    public int Nombre { get { return valeurs.Count; } }
    public double Valeur { get { return absent ? double.NaN : valeurs[valeurs.Count - 1]; } }
    public double Pointe { get { double p = 0; foreach (double v in valeurs) p = Math.Max(p, v); return p; } }
    public bool AuSeuil { get { return !absent && seuil > 0 && Valeur >= seuil; } }
    public Cadran(bool enSegments, double seuil) { this.enSegments = enSegments; this.seuil = seuil; Height = 26; }

    // NaN : la mesure manque ; le cadran se vide, les releves deja faits restent
    public void Ajouter(double pour100) {
        absent = double.IsNaN(pour100) || double.IsInfinity(pour100);
        if (!absent) { valeurs.Add(Math.Max(0, Math.Min(100, pour100))); if (valeurs.Count > Max) valeurs.RemoveAt(0); }
        InvalidateVisual();
    }
    protected override System.Windows.Size MeasureOverride(System.Windows.Size place) {
        return new System.Windows.Size(double.IsInfinity(place.Width) ? 220 : place.Width, Height);
    }
    protected override void OnRender(System.Windows.Media.DrawingContext dc) {
        double w = ActualWidth, h = ActualHeight; Dessins++;
        dc.DrawRectangle(System.Windows.Media.Brushes.Transparent, null, new System.Windows.Rect(0, 0, w, h));   // toute la zone repond au survol
        if (w < 40) return;
        if (enSegments) DessinerSegments(dc, w, h); else DessinerCourbe(dc, w, h);
    }
    private void DessinerSegments(System.Windows.Media.DrawingContext dc, double w, double h) {
        const double vide = 2; double pas = (w + vide) / Segments, large = pas - vide, haut = 5, plein = absent ? 0 : Valeur / 100 * Segments;
        var fond = Encre("#Trait"); var encre = Encre(AuSeuil ? "#Ambre" : "#Menthe");
        for (int i = 0; i < Segments; i++) {
            double x = i * pas, part = Math.Max(0, Math.Min(1, plein - i));
            dc.DrawRoundedRectangle(fond, null, new System.Windows.Rect(x, haut, large, h - 2 * haut), 1.5, 1.5);
            if (part > 0) dc.DrawRoundedRectangle(encre, null, new System.Windows.Rect(x, haut, Math.Max(1, large * part), h - 2 * haut), 1.5, 1.5);
        }
        // le plus haut des derniers releves : un court debordement reste visible une minute
        if (!absent && Pointe > Valeur + 1) dc.DrawRectangle(Encre("#Doux"), null, new System.Windows.Rect(Math.Min(w - 2, w * Pointe / 100), haut, 2, h - 2 * haut));
        if (seuil > 0) dc.DrawRectangle(Encre("#Ambre"), null, new System.Windows.Rect(Math.Min(w - 2, Math.Round(w * seuil / 100) - 1), 0, 2, h));
    }
    private void DessinerCourbe(System.Windows.Media.DrawingContext dc, double w, double h) {
        double bas = h - 1.5, haut = h - 5;
        dc.DrawRectangle(Encre("#Trait"), null, new System.Windows.Rect(0, h - 1, w, 1));
        if (absent) return;
        // le dernier releve est toujours a droite : la courbe avance vers la gauche, sans s'etirer
        double pas = (w - 4) / (Max - 1), x = w - 3 - pas * (valeurs.Count - 1);
        var ligne = new System.Windows.Media.StreamGeometry(); var aire = new System.Windows.Media.StreamGeometry();
        using (var l = ligne.Open()) using (var a = aire.Open()) {
            a.BeginFigure(new System.Windows.Point(x, bas), true, true);
            for (int i = 0; i < valeurs.Count; i++) {
                var p = new System.Windows.Point(x + i * pas, bas - valeurs[i] / 100 * haut);
                if (i == 0) l.BeginFigure(p, false, false); else l.LineTo(p, true, true);
                a.LineTo(p, false, false);
            }
            a.LineTo(new System.Windows.Point(w - 3, bas), false, false);
        }
        ligne.Freeze(); aire.Freeze();
        dc.PushOpacity(0.1); dc.DrawGeometry(Encre("#Menthe"), null, aire); dc.Pop();
        dc.DrawGeometry(null, Trait("#Menthe", 1.5), ligne);
        dc.DrawEllipse(Encre("#Menthe"), null, new System.Windows.Point(w - 3, bas - Valeur / 100 * haut), 2.5, 2.5);
    }
    private static System.Windows.Media.Pen Trait(string teinte, double epaisseur) {
        var p = new System.Windows.Media.Pen(Encre(teinte), epaisseur) { LineJoin = System.Windows.Media.PenLineJoin.Round }; p.Freeze(); return p;
    }
}
