// Membres de QwenUi.Natif : mouvements courts (90 a 220 ms) des survols, menus et pages. Opacite et deplacement seulement, jamais en boucle.
// Coupes sur batterie, ou si Windows reduit les animations (Accessibilite, Effets visuels) : verifie a chaque mouvement.
public static bool? MouvementsForces;      // tests
public static int Mouvements;              // nombre de mouvements lances
private static bool survolsActifs;
public static bool MouvementsActifs { get {
    if (MouvementsForces.HasValue) return MouvementsForces.Value;
    return System.Windows.SystemParameters.ClientAreaAnimation && System.Windows.SystemParameters.PowerLineStatus != System.Windows.PowerLineStatus.Offline;
} }
private static System.Windows.Media.Animation.DoubleAnimation Mouvement(double depart, int ms) {
    // sans arrivee : va vers la valeur normale de l'element, puis s'efface ; rien ne reste anime
    var a = new System.Windows.Media.Animation.DoubleAnimation { From = depart, Duration = TimeSpan.FromMilliseconds(Math.Max(90, Math.Min(220, ms))), FillBehavior = System.Windows.Media.Animation.FillBehavior.Stop,
        EasingFunction = new System.Windows.Media.Animation.CubicEase { EasingMode = System.Windows.Media.Animation.EasingMode.EaseOut } };
    Mouvements++; return a;
}
// une page ou un menu arrive : il apparait en glissant de quelques pixels
public static void Glisser(System.Windows.UIElement e, double dx, double dy, int ms) {
    if (e == null || !MouvementsActifs) return;
    var t = e.RenderTransform as System.Windows.Media.TranslateTransform;
    if (t == null || t.IsFrozen) {
        if (e.RenderTransform != null && !e.RenderTransform.Value.IsIdentity) return;    // deja deplace par ailleurs : on n'y touche pas
        t = new System.Windows.Media.TranslateTransform(); e.RenderTransform = t;
    }
    if (dx != 0) t.BeginAnimation(System.Windows.Media.TranslateTransform.XProperty, Mouvement(dx, ms));
    if (dy != 0) t.BeginAnimation(System.Windows.Media.TranslateTransform.YProperty, Mouvement(dy, ms));
    e.BeginAnimation(System.Windows.UIElement.OpacityProperty, Mouvement(0, ms));
}
// un etat change : le point s'eclaire une fois, puis reste fixe
public static void Eclairer(System.Windows.UIElement e) {
    if (e != null && MouvementsActifs) e.BeginAnimation(System.Windows.UIElement.OpacityProperty, Mouvement(0.2, 220));
}
// survol des boutons : le voile « hov » de leur modele arrive et repart en fondu
public static void ActiverSurvols() {
    if (survolsActifs) return;
    survolsActifs = true;
    var zone = typeof(System.Windows.Controls.Primitives.ButtonBase);
    System.Windows.EventManager.RegisterClassHandler(zone, System.Windows.UIElement.MouseEnterEvent, new System.Windows.Input.MouseEventHandler((s, e) => Survoler(s, true)), true);
    System.Windows.EventManager.RegisterClassHandler(zone, System.Windows.UIElement.MouseLeaveEvent, new System.Windows.Input.MouseEventHandler((s, e) => Survoler(s, false)), true);
}
public static bool Survoler(object s, bool entre) {
    var b = s as System.Windows.Controls.Control;
    if (b == null || b.Template == null || !MouvementsActifs) return false;
    var voile = b.Template.FindName("hov", b) as System.Windows.UIElement;
    if (voile == null) return false;
    // en partant, le voile a deja repris sa valeur de repos : on repart de ce qu'il valait
    double plein = voile is System.Windows.FrameworkElement && ((System.Windows.FrameworkElement)voile).Tag is string ? 1 : 0.07;
    voile.BeginAnimation(System.Windows.UIElement.OpacityProperty, Mouvement(entre ? 0 : plein, entre ? 90 : 140));
    return true;
}

// Dit un changement aux lecteurs d'ecran (Narrateur, NVDA), sans deplacer le clavier. Rien si aucun n'ecoute.
public static int Annonces; public static string DerniereAnnonce = "";      // tests
public static void Annoncer(System.Windows.UIElement e, string texte, bool urgent) {
    if (e == null) return;
    Annonces++; DerniereAnnonce = texte;
    System.Windows.Automation.AutomationProperties.SetLiveSetting(e, urgent ? System.Windows.Automation.AutomationLiveSetting.Assertive : System.Windows.Automation.AutomationLiveSetting.Polite);
    if (!System.Windows.Automation.Peers.AutomationPeer.ListenerExists(System.Windows.Automation.Peers.AutomationEvents.LiveRegionChanged)) return;
    if (!(e is System.Windows.Controls.TextBlock)) System.Windows.Automation.AutomationProperties.SetName(e, texte);
    var pair = System.Windows.Automation.Peers.UIElementAutomationPeer.CreatePeerForElement(e);
    if (pair != null) pair.RaiseAutomationEvent(System.Windows.Automation.Peers.AutomationEvents.LiveRegionChanged);
}
