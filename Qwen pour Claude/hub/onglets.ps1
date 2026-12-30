# Onglets (barre de navigation) et etiquettes
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- onglets ----------
$Pages = [ordered]@{ claude = @('Discussions', $Ui.ChatHost); projects = @('Projets', $Ui.Page4)
    suivi = @('Suivi', $Ui.Page4); labo = @('Labo', $Ui.Page4); outils = @('Réglages', $Ui.Page2); agents = @('Agents', $Ui.Page6)
    serveur = @('Serveur Qwen', $Ui.Page5); fichiers = @('Modèles & disque', $Ui.Page3); freefall = @('Freefall', $Ui.Page7) }
# Cinq entrées à gauche ; celles qui ont plusieurs pages les montrent en haut, à un clic.
$Entrees = [ordered]@{ claude = @('Discussions', 'claude'); projects = @('Projets', 'projects', 'suivi'); fichiers = @('Modèles', 'fichiers', 'labo')
    serveur = @('Qwen', 'serveur', 'agents', 'freefall'); outils = @('Réglages', 'outils') }
$NomsSousNav = @{ fichiers = 'Installés'; serveur = 'Serveur' }
$NavRb = @{}; $NavEntree = @{}; $EntreeDe = @{}; $script:DernierePage = @{}
$DescOutils = [ordered]@{ projects = 'Fiches, notes et mémoire de tes projets'; suivi = 'Tâches à faire, en cours et terminées'
    labo = 'Trouver, tester et comparer des modèles'; agents = 'Mesures du PC et petits agents'
    serveur = 'Démarrer, arrêter et régler Qwen'; fichiers = 'Fichiers installés et place occupée'; freefall = 'Commander le PC à la voix (à l''essai)' }
$script:NavEnCours = $false
# « claude » montre toujours la discussion ; -Options montre les options du projet à la place, -Lecture la discussion à lire.
function Select-PageHub([string]$cle, [switch]$DepuisWeb, [string]$route = '', [switch]$Options, [switch]$Lecture) {
    if ($cle -eq 'discussions' -and $DepuisWeb) { $cle = 'claude' }
    if ($script:NavEnCours -or -not $Pages.Contains($cle) -or ($cle -eq 'freefall' -and -not $HP.essai)) { return }
    if ($cle -ne 'claude' -or $Options) { Complete-Apres }
    $script:NavEnCours = $true
    try {
        $voirOptions = $Options -and $cle -eq 'claude'
        $voirLecture = $Lecture -and $cle -eq 'claude' -and $script:Lecture
        $afficheFil = $cle -eq 'claude' -and !$voirOptions -and !$voirLecture -and !$DepuisWeb
        if ($afficheFil -and !$script:Chat) { New-FilChat; Reset-Chat 'new' '' }
        $lab = $cle -in 'labo','serveur','fichiers'
        $web = $cle -in 'projects','suivi','labo' -or ($DepuisWeb -and $cle -eq 'claude')
        $ouvrirFF = $cle -eq 'freefall' -and $script:PageCourante -ne 'freefall'
        if ($script:PageCourante -eq 'freefall' -and $cle -ne 'freefall' -and $script:FFJob -and $script:FFJob.Mode -ne 'run') { Stop-Freefall }
        $avantPage = $script:PageCourante; $script:PageCourante = $cle
        Close-RailPose
        $Ui.LabToolbar.Visibility = $(if ($lab -or $script:LabEchec) { 'Visible' } else { 'Collapsed' })
        foreach ($i in 1..7) { $Ui["Page$i"].Visibility = 'Collapsed' }
        $Ui.ChatHost.Visibility = if ($afficheFil) { 'Visible' } else { 'Collapsed' }
        if ($voirLecture) { $Ui.LectureHost.Visibility = 'Visible' } elseif ($script:Lecture) { Close-LectureSeule }
        if ($web) { $Ui.Page4.Visibility = 'Visible' }
        elseif ($voirOptions) { $Ui.Page1.Visibility = 'Visible' }
        elseif (!$afficheFil -and !$voirLecture) { $Pages[$cle][1].Visibility = 'Visible' }
        if ($afficheFil) { $script:Chat.NonLu = $false }
        if ($script:Chat) { Update-RailChat }
        if ($voirOptions) { Update-Conversations -Force; Update-CapacitesChoisies }
        foreach ($k in $NavRb.Keys) { $NavRb[$k].IsChecked = ($k -eq $cle) }
        Update-SousNav
        $Sync.LaboVisible = $web
        if ($ouvrirFF) { Start-Freefall 'list'; [void]$Ui.FFText.Focus() }
        if ($cle -eq 'fichiers') { Update-Modeles; Update-Disque $Sync.Etat; Update-Nettoyage }
        if ($cle -eq 'agents') { Update-CapacitesChoisies; Update-AgentsHub $Sync.Etat }
        if ($cle -eq 'serveur') {
            $script:SigVit = ''
            $Win.UpdateLayout()
            Show-GrapheGpu
            Show-GrapheVitesse @($Sync.Etat.Reqs)
        }
        if ($web -and -not $DepuisWeb) {
            $script:SigLabo = ''
            Update-Labo $Sync.Etat
            if (-not $ModeTest) {
                if (-not $route) { $route = $cle }
                Show-LaboInterne $route
            }
        }
        # la page arrive en glissant ; pas les pages web : leur image est posée par Windows au-dessus de la fenêtre
        if (-not $web -and $avantPage -ne $cle -and $Win.IsVisible) {
            [QwenUi.Natif]::Glisser($(if ($afficheFil) { $Ui.ChatHost } elseif ($voirLecture) { $Ui.LectureHost } elseif ($voirOptions) { $Ui.Page1 } else { $Pages[$cle][1] }), 0, 10, 180)
        }
    } finally { $script:NavEnCours = $false }
}
foreach ($e in $Entrees.Keys) {
    $rb = New-Object Windows.Controls.RadioButton
    $rb.Style = $Win.FindResource('HubNav'); $rb.GroupName = 'nav'; $rb.HorizontalContentAlignment = 'Left'
    $rb.Tag = $e; $rb.Margin = '0,0,0,4'
    $rb.Content = $Entrees[$e][0]
    if ($e -eq 'serveur') {
        # « Qwen » dit aussi dans quel état il est ; barre repliée, la pastille du bas s'en charge
        $rb.Content = New-Object Windows.Controls.StackPanel; $rb.Content.Orientation = 'Horizontal'
        $t = New-Object Windows.Controls.TextBlock; $t.Text = 'Qwen'; [void]$rb.Content.Children.Add($t)
        $script:NavQwen = New-Object Windows.Controls.TextBlock; $NavQwen.FontSize = 12; $NavQwen.Margin = '10,0,0,0'; $NavQwen.VerticalAlignment = 'Center'; $NavQwen.MaxWidth = 130; $NavQwen.TextTrimming = 'CharacterEllipsis'
        [void]$rb.Content.Children.Add($NavQwen)
    }
    [Windows.Automation.AutomationProperties]::SetName($rb, $Entrees[$e][0])
    # l'entrée rouvre la dernière page vue ; -claude- revient à la discussion
    $rb.Add_Click({ param($s) $e = [string]$s.Tag
        if ($e -eq 'claude') { Show-FilChat } else { $k = $script:DernierePage[$e]; Select-PageHub $(if ($k) { $k } else { $e }) }
        Update-SousNav })
    $NavEntree[$e] = $rb
    [void]$Ui.NavBas.Children.Add($rb)
    foreach ($k in @($Entrees[$e] | Select-Object -Skip 1)) { $EntreeDe[$k] = $e }
}
foreach ($k in @($Pages.Keys)) {
    $rb = New-Object Windows.Controls.RadioButton
    $rb.Style = $Win.FindResource('Seg'); $rb.GroupName = 'pages'
    $rb.Content = $(if ($NomsSousNav[$k]) { $NomsSousNav[$k] } else { $Pages[$k][0] })
    $rb.Tag = $k
    $key = 'Ctrl+' + ($NavRb.Count + 1)
    $rb.ToolTip = "$(if ($DescOutils[$k]) { $DescOutils[$k] } else { $Pages[$k][0] })   ·   $key"
    [Windows.Automation.AutomationProperties]::SetName($rb,$Pages[$k][0])
    [Windows.Automation.AutomationProperties]::SetAcceleratorKey($rb,$key)
    if ($NavEntree[$k]) { $NavEntree[$k].ToolTip = "$(@($Entrees[$k] | Select-Object -Skip 1 | ForEach-Object { $Pages[$_][0] }) -join ', ')   ·   $key"; [Windows.Automation.AutomationProperties]::SetAcceleratorKey($NavEntree[$k],$key) }
    $rb.IsChecked = ($k -eq 'claude')
    $rb.Add_Checked({ param($s) Select-PageHub ([string]$s.Tag) })
    $NavRb[$k] = $rb
}
$script:PageCourante = 'claude'
function Test-PageOfferte([string]$k) { return ($k -ne 'freefall' -or $HP.essai) -and ($k -ne 'agents' -or $AgentsPresents) }
# l'entrée de la page affichée, et ses pages voisines en haut
function Update-SousNav {
    $e = $EntreeDe[[string]$script:PageCourante]; $script:DernierePage[$e] = $script:PageCourante
    # dans une discussion, c'est elle qui est marquée dans la liste, au-dessus : un seul repère à la fois
    foreach ($k in $NavEntree.Keys) { $NavEntree[$k].IsChecked = ($k -eq $e -and $k -ne 'claude') }
    $voir = @($Entrees[$e] | Select-Object -Skip 1 | Where-Object { Test-PageOfferte $_ })
    $Ui.SousNav.Visibility = $(if ($voir.Count -gt 1) { 'Visible' } else { 'Collapsed' })
    if ($script:SousNavDe -ne "$voir") {
        $script:SousNavDe = "$voir"; $Ui.SousNav.Children.Clear()
        if ($voir.Count -gt 1) { foreach ($k in $voir) { [void]$Ui.SousNav.Children.Add($NavRb[$k]) } }
    }
}
# Fonctions à l'essai (interrupteur dans Réglages) : Freefall n'apparaît que si on le demande.
function Set-FonctionsEssai([bool]$actif) {
    $script:HP.essai = $actif
    if (-not $actif -and $script:PageCourante -eq 'freefall') { Stop-Freefall; Select-PageHub 'outils' }
    $NavRb['freefall'].Visibility = if ($actif) { 'Visible' } else { 'Collapsed' }
    Update-SousNav
    if ($MiFreefall) { $MiFreefall.Visible = $actif }   # menu près de l'horloge, créé plus tard
}
# Ouvre les sections repliées qui contiennent un élément, pour pouvoir le montrer.
function Open-Plis($el) {
    while ($el) {
        if ($el -is [Windows.Controls.Expander]) { $el.IsExpanded = $true }
        $el = [Windows.LogicalTreeHelper]::GetParent($el)
    }
    $Win.UpdateLayout()
}
# Bouton « ••• » : ouvre son menu, un second clic le referme, un choix aussi.
$script:MenusFermes = @{}
function Register-MenuHub($bouton, $menu) {
    $bouton.Tag = $menu
    $menu.Add_Opened({ param($s) [QwenUi.Natif]::Glisser($s.Child, 0, $(if ($s.Placement -eq 'Top') { 6 } else { -6 }), 120) })
    $menu.Add_Closed({ param($s) $script:MenusFermes[$s.Name] = [Environment]::TickCount })
    $bouton.Add_Click({ param($s)
        $quand = $script:MenusFermes[$s.Tag.Name]
        if ($null -eq $quand -or [Math]::Abs([Environment]::TickCount - $quand) -gt 250) { $s.Tag.IsOpen = $true }
    })
    $menu.Child.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{ param($s, $ev)
        if ($ev.OriginalSource -is [Windows.Controls.Button]) { $s.Parent.IsOpen = $false }
    })
}
Register-MenuHub $Ui.BtnProjetPlus $Ui.MenuProjet
Register-MenuHub $Ui.LabPlus $Ui.MenuLabo
Register-MenuHub $Ui.BtnLaboPlus $Ui.MenuLaboDossiers
Register-MenuHub $Ui.BtnAtelierPlus $Ui.MenuAtelier
# Les courbes ont besoin de la largeur réelle : elles sont tracées à l'ouverture.
$Ui.PliActivite.Add_Expanded({
    $Win.UpdateLayout(); $script:SigVit = ''
    Show-GrapheGpu; Show-GrapheVitesse @($Sync.Etat.Reqs)
})
$Ui.LabHome.Add_Click({ Select-PageHub 'labo' -route 'labo' })
$Ui.RailServer.Add_Click({ Select-PageHub 'serveur' })
if (-not $AgentsPresents) { $NavRb['agents'].Visibility = 'Collapsed'; $Ui.BtnMiniAgents.Visibility = 'Collapsed' }
$Ui.BtnRetourFil.Add_Click({ Show-FilChat })
$Ui.RailChat.Add_Click({ Show-FilChat })
$Ui.BtnFicheProjet.Add_Click({ Select-PageHub 'projects' -route 'projects/active' })
$Ui.BtnSuiviProjet.Add_Click({ Select-PageHub 'suivi' -route 'suivi/active' })

function New-Etiquette([string]$texte, [string]$fond, [string]$encre) {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = 7; $b.Padding = '7,1,7,2'; $b.Margin = '8,0,0,0'; $b.Background = Get-Brosse $fond; $b.VerticalAlignment = 'Center'
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.FontSize = 11; $t.Foreground = Get-Brosse $encre
    $b.Child = $t
    return $b
}

foreach ($pageIndex in 2,3,5) { $Ui["Live$pageIndex"].Add_Click({ Select-PageHub 'agents' }) }

. (Join-Path $HubDir 'navigation-ui.ps1')
. (Join-Path $HubDir 'freefall.ps1')
