if (-not $ModeTest) { throw 'Test requis' }
# Raccourcis, clavier, lecteurs d'écran et petites fenêtres
function Test-Ergo([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Ergonomie : $quoi" } }
function Attendre-Image([int]$ms = 700) { $f = New-Object Windows.Threading.DispatcherFrame; $m = New-Object Windows.Threading.DispatcherTimer; $m.Interval = [TimeSpan]::FromMilliseconds($ms); $m.Add_Tick({ param($s) $s.Stop(); $f.Continue = $false }.GetNewClosure()); $m.Start(); [Windows.Threading.Dispatcher]::PushFrame($f) }
function Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
function Get-Parties($e, [type]$t) { $r = @(); if ($e -is $t) { $r += $e }; for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($e); $i++) { $r += Get-Parties ([Windows.Media.VisualTreeHelper]::GetChild($e, $i)) $t }; return $r }
$largeur = $Win.Width; $hauteur = $Win.Height; $railAvant = $HP.railPlie
try {
    # ---------- E9 : chercher ici, chercher partout ----------
    Select-PageHub 'outils'; Search-Hub; $c = $script:Chat
    Test-Ergo ($Ui.ChatHost.IsVisible -and $c.Ui.CFindBox.IsVisible) 'Ctrl+F depuis Réglages ne montre pas la recherche de la discussion'
    Set-RechercheFil $false; Close-FilChat; Select-PageHub 'outils'; Search-Hub; $c = $script:Chat   # aucune discussion ouverte
    Test-Ergo ($c.Ui.CFindInput.IsVisible -and $c.Ui.CFindInput.IsFocused) 'Ctrl+F sans discussion ouverte : le curseur n''est pas dans la recherche'
    $script:Mode = ''; $vraie = ${function:Start-Session}; function Start-Session([string]$mode) { $script:Mode = $mode }
    Set-RechercheFil $false; Search-Hub -Partout; ${function:Start-Session} = $vraie
    Test-Ergo ($script:Mode -eq 'chercher') 'Ctrl+Maj+F ne montre pas toutes les discussions'
    $aide = @($Ui.RaccourcisGrid.Children | ForEach-Object { $_.Text }) -join '|'
    Test-Ergo ($aide -match 'Chercher dans la discussion' -and $aide -match 'Chercher dans toutes les discussions' -and $aide -match 'Replier ou montrer la barre') "aide des raccourcis : $aide"
    # ---------- E10 : repère du clavier et annonces ----------
    foreach ($k in 'Btn', 'BtnAccent', 'BtnNu', 'BtnDanger', 'Ligne', 'FilRail', 'NavPli', 'HubNav', 'Seg', 'Switch') {
        $s = $Win.FindResource($k); $vu = $null; while ($s -and -not $vu) { $vu = @($s.Setters | Where-Object { $_.Property.Name -eq 'FocusVisualStyle' })[0]; $s = $s.BasedOn }
        Test-Ergo ($vu -and $vu.Value -eq $Win.FindResource('AnneauClavier')) "$k sans repère du clavier"
    }
    Show-FilChat; $c.Timer.Stop()
    $n = [QwenUi.Natif]::Annonces; Set-ChatEtat 'Qwen lit… 12 %' 'Bleu'; Set-ChatEtat 'Qwen lit… 47 %' 'Bleu'; Set-ChatEtat 'Qwen lit… 80 %' 'Bleu'
    Test-Ergo ([QwenUi.Natif]::Annonces - $n -le 1) 'l''avancement est répété'
    $n = [QwenUi.Natif]::Annonces; Set-ChatEtat 'Attend ta réponse' 'Jaune'
    Test-Ergo ([QwenUi.Natif]::Annonces -eq $n + 1 -and [QwenUi.Natif]::DerniereAnnonce -eq 'Attend ta réponse' -and [Windows.Automation.AutomationProperties]::GetLiveSetting($c.Ui.CEtat) -eq 'Polite') 'état pas annoncé'
    Show-Toast 'Message court' 'Vert'; Test-Ergo ([QwenUi.Natif]::DerniereAnnonce -eq 'Message court') 'message court pas annoncé'
    Set-ChatEtat 'Prêt' 'Vert'; $c.Timer.Start()
    # tout bouton visible a un nom
    foreach ($page in 'claude', 'outils', 'serveur', 'agents') {
        Select-PageHub $page; $Win.Content.UpdateLayout()
        foreach ($b in Get-Parties $Win.Content ([Windows.Controls.Primitives.ButtonBase]) | Where-Object { $_.IsVisible -and $_.Focusable -and $_.ActualWidth -gt 0 }) {
            $pair = [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($b); $nom = $pair.GetName()
            if (-not $nom) { $nom = (@(Get-Parties $b ([Windows.Controls.TextBlock]) | ForEach-Object { $_.Text }) -join ' ').Trim(); Test-Ergo ([bool]$nom) "$page : bouton sans nom ($($b.Name), $($b.ToolTip))" }
        }
    }
    # le repère du clavier, tel qu'il se voit sur un bouton menthe
    Show-FilChat; Attendre-Image 400; $ou = [Windows.Documents.AdornerLayer]::GetAdornerLayer($c.Ui.CEnvoyer)
    $fond = New-Object Windows.Controls.Control; $fond.Template = @($Win.FindResource('AnneauClavier').Setters)[0].Value; $fond.Width = $c.Ui.CEnvoyer.ActualWidth; $fond.Height = $c.Ui.CEnvoyer.ActualHeight
    $fond.Measure([Windows.Size]::new(400, 100)); $fond.Arrange([Windows.Rect]::new($fond.DesiredSize)); Test-Ergo ([Windows.Media.VisualTreeHelper]::GetChildrenCount($fond) -eq 1 -and $null -ne $ou) 'anneau vide'
    # ---------- E11 : barre repliée à la main, puis fenêtre étroite ----------
    Show-FilChat; $HP.railPlie = $false; $Win.Width = 1390; $Win.UpdateLayout(); Update-FormatHub; $Win.UpdateLayout()
    Test-Ergo ($Ui.HubRail.ActualWidth -eq 264 -and $Ui.HubSigne.IsVisible -and $Ui.BtnPlier.IsVisible) 'départ'
    $avant = $Ui.ZonePages.ActualWidth; Clic $Ui.BtnPlier; $Win.UpdateLayout()
    Test-Ergo ($Ui.HubRail.ActualWidth -eq 70 -and $Ui.ZonePages.ActualWidth -gt $avant + 150 -and $Ui.BtnPlier.IsVisible -and $HP.railPlie) "repliée : $($Ui.HubRail.ActualWidth), page $avant puis $($Ui.ZonePages.ActualWidth), bouton $($Ui.BtnPlier.IsVisible)"
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'rail-plie.png')
    Clic $Ui.BtnPlier; $Win.UpdateLayout(); Test-Ergo ($Ui.HubRail.ActualWidth -eq 264 -and -not $HP.railPlie) "rouverte"
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'rail-ouvert.png')
    $Win.Width = 760; $Win.Height = 520; $Win.UpdateLayout(); Update-FormatHub; $Win.UpdateLayout()
    Test-Ergo ($Win.ActualWidth -le 770 -and $Ui.HubRail.ActualWidth -eq 70) "petite fenêtre : $($Win.ActualWidth), barre $($Ui.HubRail.ActualWidth)"
    $page = $Ui.ZonePages.ActualWidth; Switch-RailHub; $Win.UpdateLayout()
    Test-Ergo ($Ui.HubRail.ActualWidth -eq 264 -and $Ui.ZonePages.ActualWidth -eq $page -and $Ui.ConvListe.IsVisible -and -not $HP.railPlie) "par-dessus : page $page puis $($Ui.ZonePages.ActualWidth)"
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'petite-ouverte.png')
    Select-PageHub 'claude'; $Win.UpdateLayout(); Test-Ergo ($Ui.HubRail.ActualWidth -eq 70) 'elle ne se range pas après le choix'
    # rien ne sort de la petite fenêtre
    foreach ($n in 'CEnvoyer', 'CSaisie', 'CAjouter', 'CModele', 'CProjet') { $e = $c.Ui[$n]; if ($e.IsVisible) { $coin = $e.TranslatePoint([Windows.Point]::new($e.ActualWidth, $e.ActualHeight), $Win.Content); Test-Ergo ($coin.X -le $Win.Content.ActualWidth + 1 -and $coin.Y -le $Win.Content.ActualHeight + 1) "$n sort de la fenêtre ($($coin.X), $($coin.Y))" } }
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'petite.png')
} finally { $HP.railPlie = $railAvant; $script:RailPose = $false; $Win.Width = $largeur; $Win.Height = $hauteur; Update-FormatHub }
