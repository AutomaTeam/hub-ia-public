// Membres de QwenUi.Natif : defilement au doigt dans toutes les fenetres du Hub, et courbes.
private static bool tactileActif;
public static void ActiverTactile() {
    if (tactileActif) return;
    tactileActif = true;
    var zone = typeof(System.Windows.Controls.ScrollViewer);
    System.Windows.EventManager.RegisterClassHandler(zone, System.Windows.Controls.ScrollViewer.ScrollChangedEvent,
        new System.Windows.Controls.ScrollChangedEventHandler(ReglerDoigt), true);
    System.Windows.EventManager.RegisterClassHandler(zone, System.Windows.UIElement.ManipulationDeltaEvent,
        new EventHandler<System.Windows.Input.ManipulationDeltaEventArgs>(Prolonger), true);
    // Sans cela, Windows secoue toute la fenetre quand le doigt arrive au bout d'une liste.
    System.Windows.EventManager.RegisterClassHandler(typeof(System.Windows.Window), System.Windows.UIElement.ManipulationBoundaryFeedbackEvent,
        new EventHandler<System.Windows.Input.ManipulationBoundaryFeedbackEventArgs>((s, e) => { e.Handled = true; }));
}
// Seules les zones qui debordent prennent le doigt : un texte sans ascenseur le laisse a la page qui le contient.
private static void ReglerDoigt(object s, System.Windows.Controls.ScrollChangedEventArgs e) {
    var z = s as System.Windows.Controls.ScrollViewer;
    if (z == null || e.OriginalSource != s) return;
    bool v = z.ScrollableHeight > 0.5 && z.VerticalScrollBarVisibility != System.Windows.Controls.ScrollBarVisibility.Disabled;
    bool h = z.ScrollableWidth > 0.5 && z.HorizontalScrollBarVisibility != System.Windows.Controls.ScrollBarVisibility.Disabled;
    var mode = h ? System.Windows.Controls.PanningMode.Both : v ? System.Windows.Controls.PanningMode.VerticalOnly : System.Windows.Controls.PanningMode.None;
    if (z.PanningMode != mode) z.PanningMode = mode;
}
private static bool PeutBouger(System.Windows.Controls.ScrollViewer z, double dy) {
    if (z.VerticalScrollBarVisibility == System.Windows.Controls.ScrollBarVisibility.Disabled) return false;
    return dy > 0 ? z.VerticalOffset > 0.5 : z.VerticalOffset < z.ScrollableHeight - 0.5;
}
// Une petite zone arrivee au bout passe le mouvement a la page.
private static void Prolonger(object s, System.Windows.Input.ManipulationDeltaEventArgs e) {
    var z = s as System.Windows.Controls.ScrollViewer;
    if (z == null || e.ManipulationContainer != s) return;
    var d = e.DeltaManipulation.Translation;
    if (Math.Abs(d.Y) <= Math.Abs(d.X) || PeutBouger(z, d.Y)) return;
    for (var p = System.Windows.Media.VisualTreeHelper.GetParent(z); p != null; p = System.Windows.Media.VisualTreeHelper.GetParent(p)) {
        var parent = p as System.Windows.Controls.ScrollViewer;
        if (parent == null || !PeutBouger(parent, d.Y)) continue;
        parent.ScrollToVerticalOffset(parent.VerticalOffset - d.Y);
        return;
    }
}

// Ligne puis surface sous la ligne : une seule fois en C# au lieu d'un objet PowerShell par point.
public static System.Windows.Media.PointCollection[] Courbe(double[] x, double[] y, double bas) {
    var ligne = new System.Windows.Media.PointCollection(x.Length);
    var aire = new System.Windows.Media.PointCollection(x.Length + 2);
    if (x.Length > 0) {
        aire.Add(new System.Windows.Point(x[0], bas));
        for (int i = 0; i < x.Length; i++) { var p = new System.Windows.Point(x[i], y[i]); ligne.Add(p); aire.Add(p); }
        aire.Add(new System.Windows.Point(x[x.Length - 1], bas));
    }
    ligne.Freeze(); aire.Freeze();
    return new[] { ligne, aire };
}
