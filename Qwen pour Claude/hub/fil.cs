// Membres de QwenUi.Natif : le fil d'une discussion. Quand la largeur change (fenetre, barre, panneau), seuls les messages a l'ecran
// sont remis en page tout de suite ; les autres gardent leur mise en page et suivent par petits morceaux, les plus proches d'abord.
// Mesure le 30/12/2026, fil de 300 elements : 1,0 a 1,3 s de fenetre figee avant. Tout reste un vrai element du fil : la selection,
// la recherche et les reperes de la Trace ne changent pas. Ce qu'on lit ne bouge pas pendant que le reste suit.
public sealed class FilDiscussion : System.Windows.Controls.StackPanel {
    private sealed class Etat { public double Largeur, Y; }
    private readonly System.Collections.Generic.Dictionary<System.Windows.UIElement, Etat> etats = new System.Collections.Generic.Dictionary<System.Windows.UIElement, Etat>();
    private readonly System.Collections.Generic.HashSet<System.Windows.UIElement> choisis = new System.Collections.Generic.HashSet<System.Windows.UIElement>();
    private readonly System.Collections.Generic.List<System.Windows.UIElement> retard = new System.Collections.Generic.List<System.Windows.UIElement>();
    private System.Windows.Controls.ScrollViewer defil;
    private readonly System.Collections.Generic.HashSet<System.Windows.UIElement> figes = new System.Collections.Generic.HashSet<System.Windows.UIElement>();
    private bool prevu; private int pas = 3;
    public int EnRetard { get { return retard.Count; } }

    private System.Windows.Controls.ScrollViewer Defil() {
        if (defil == null) {
            System.Windows.DependencyObject d = this;
            while (d != null && (defil = d as System.Windows.Controls.ScrollViewer) == null) d = System.Windows.Media.VisualTreeHelper.GetParent(d);
        }
        return defil;
    }
    protected override void OnVisualChildrenChanged(System.Windows.DependencyObject ajoute, System.Windows.DependencyObject retire) {
        var e = retire as System.Windows.UIElement;
        if (e != null) { etats.Remove(e); choisis.Remove(e); if (figes.Remove(e)) retard.Remove(e); }
        base.OnVisualChildrenChanged(ajoute, retire);
    }
    protected override System.Windows.Size MeasureOverride(System.Windows.Size place) {
        var v = Defil(); double haut = double.NegativeInfinity, bas = double.PositiveInfinity;
        if (v != null && v.ViewportHeight > 0) { haut = v.VerticalOffset - v.ViewportHeight / 2; bas = v.VerticalOffset + v.ViewportHeight * 1.5; }
        var libre = new System.Windows.Size(place.Width, double.PositiveInfinity);
        double y = 0, total = 0, large = 0; retard.Clear(); figes.Clear();
        foreach (System.Windows.UIElement e in InternalChildren) {
            if (e == null) continue;
            Etat s; bool connu = etats.TryGetValue(e, out s);
            double avant = e.DesiredSize.Height;
            bool loin = connu && (y + avant < haut || y > bas);
            if (loin && s.Largeur != place.Width && e.IsMeasureValid && avant > 0 && !choisis.Contains(e)) { retard.Add(e); figes.Add(e); }
            else {
                e.Measure(libre);
                if (!connu) { s = new Etat(); etats[e] = s; }
                s.Largeur = place.Width;
            }
            y += avant; total += e.DesiredSize.Height;
            if (s.Largeur == place.Width) large = Math.Max(large, e.DesiredSize.Width);
        }
        choisis.Clear();
        if (retard.Count > 0) Prevoir();
        return new System.Windows.Size(large, total);
    }
    protected override System.Windows.Size ArrangeOverride(System.Windows.Size place) {
        double y = 0;
        foreach (System.Windows.UIElement e in InternalChildren) {
            if (e == null) continue;
            Etat s; double l = Math.Max(place.Width, e.DesiredSize.Width);
            if (etats.TryGetValue(e, out s)) { s.Y = y; if (figes.Contains(e)) l = e.RenderSize.Width; }
            e.Arrange(new System.Windows.Rect(0, y, l, e.DesiredSize.Height));
            y += e.DesiredSize.Height;
        }
        return place;
    }
    private void Prevoir() {
        if (prevu) return;
        prevu = true;
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.ContextIdle, new Action(Suivre));
    }
    private void Suivre() {
        prevu = false;
        if (retard.Count == 0) return;
        var v = Defil(); if (v == null) { InvalidateMeasure(); return; }
        double ou = v.VerticalOffset, ecart = 0; bool enBas = ou >= v.ScrollableHeight - 40;
        System.Windows.UIElement repere = null;
        foreach (System.Windows.UIElement e in InternalChildren) {
            Etat s; if (e == null || !etats.TryGetValue(e, out s) || s.Y + e.DesiredSize.Height <= ou) continue;
            repere = e; ecart = s.Y - ou; break;
        }
        var reste = new System.Collections.Generic.List<System.Windows.UIElement>(retard);
        reste.Sort((a, b) => Math.Abs(etats[a].Y - ou).CompareTo(Math.Abs(etats[b].Y - ou)));
        for (int i = 0; i < pas && i < reste.Count; i++) choisis.Add(reste[i]);
        var t = System.Diagnostics.Stopwatch.StartNew();
        InvalidateMeasure(); UpdateLayout();
        long ms = t.ElapsedMilliseconds;
        if (ms < 15) pas = Math.Min(40, pas + 1); else if (ms > 30) pas = Math.Max(1, pas / 2);
        if (enBas) v.ScrollToEnd();
        else if (repere != null && etats.ContainsKey(repere)) {
            double y = etats[repere].Y - ecart;
            if (Math.Abs(y - ou) > 0.5) { v.ScrollToVerticalOffset(Math.Max(0, y)); v.UpdateLayout(); }
        }
        if (retard.Count > 0) Prevoir();
    }
}
