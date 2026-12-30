# Fenetre principale : XAML (fenetre.xaml + styles.xaml), icone, barre de titre, messages
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- fenetre ----------
# $Win vient de coque.ps1. Le contenu reste hors de la fenetre pendant le chargement (Complete-CoqueHub le pose).
$ContenuHub = [Windows.Markup.XamlReader]::Parse("<Grid $EspacesXaml UseLayoutRounding=`"True`" SnapsToDevicePixels=`"True`"><Grid.Resources>$StylesXaml</Grid.Resources>$CorpsXaml</Grid>")
$Win.Resources = $ContenuHub.Resources
$Ui = @{}
foreach ($m in [regex]::Matches($CorpsXaml, 'x:Name="(\w+)"')) {
    $nom = $m.Groups[1].Value
    if (-not $Ui[$nom]) { $Ui[$nom] = $ContenuHub.FindName($nom) }
}
# Barre latérale : 264 points avec les discussions, 70 (icônes seules) quand elle est repliée (Ctrl+B) ou la fenêtre étroite.
# Dans une fenêtre étroite, l'ouvrir la pose par-dessus la page, le temps de choisir une discussion.
function Update-FormatHub {
    $etroit = $Win.ActualWidth -lt 1120
    if (-not $etroit) { $script:RailPose = $false }
    $compact = if ($etroit) { -not $script:RailPose } else { [bool]$HP.railPlie }
    $rail = if ($compact) { 70 } else { 264 }
    $dessus = $script:RailPose -and $Ui.Page4.Visibility -ne 'Visible'      # la page web du Labo passerait devant
    $Ui.HubRail.Margin = if ($dessus) { '0,0,-194,0' } else { '0' }
    [Windows.Controls.Panel]::SetZIndex($Ui.HubRail, $(if ($dessus) { 5 } else { 0 }))
    $court = $Win.ActualHeight -lt 745
    $pile = $Win.ActualWidth - $(if ($dessus) { 70 } else { $rail }) -lt 950   # largeur qui reste pour la page
    $format = "$compact/$court/$pile"
    if ($script:FormatHub -eq $format) { return }
    $script:FormatHub = $format
    $script:RailCompact = $compact
    $Ui.HubRail.Width = $rail
    $aide = if ($compact) { 'Montrer les discussions' } else { 'Replier la barre' }
    $Ui.BtnPlier.ToolTip = "$aide (Ctrl+B)"; [Windows.Automation.AutomationProperties]::SetName($Ui.BtnPlier, $aide)
    $Ui.BtnPlier.Margin = if ($compact) { '0,0,9,0' } else { '0' }; $Ui.BtnPlier.Parent.Margin = if ($compact) { '0,2,0,14' } else { '10,2,0,14' }
    $Ui.ZonePages.Margin = if ($etroit) { '6,8,6,6' } else { '16,12,16,10' }
    foreach ($n in 'HubIdentite','HubSigne','IndiceNouvelle','IndiceVocalLocal','IndiceRecherche','PillText','RailChatLabel','RailChatPoint','ConvListe','IndiceListe') { $Ui[$n].Visibility = if ($compact) { 'Collapsed' } else { 'Visible' } }
    foreach ($n in 'RailChatIcone','ListeIcone') { $Ui[$n].Visibility = if ($compact) { 'Visible' } else { 'Collapsed' } }
    $Ui.RailChat.Padding = if ($compact) { '13,8' } else { '10,8' }
    foreach ($n in 'BtnNouvelle','BtnVocalLocal','BtnRecherche') { $Ui[$n].Padding = if ($compact) { '18,10' } else { '12,10' } }
    $Ui.RailServer.Visibility = if ($compact) { 'Visible' } else { 'Collapsed' }   # l'état de Qwen est écrit à côté de son nom
    foreach ($btn in $NavEntree.Values) { $btn.HorizontalContentAlignment = if ($compact) { 'Center' } else { 'Left' }; $btn.Margin = if ($court) { '0,0,0,1' } else { '0,0,0,4' } }
    Update-Conversations -Force   # la discussion ouverte passe de la liste à l'icône, ou l'inverse
    if ($script:Apres.Count) { return }   # les autres pages : a la fin de l'ouverture
    Update-FormatPages $pile
}
function Switch-RailHub {
    if ($Win.ActualWidth -lt 1120) { $script:RailPose = -not $script:RailPose } else { $HP.railPlie = -not $HP.railPlie; Save-HubPrefs }
    Update-FormatHub
}
function Close-RailPose { if ($script:RailPose) { $script:RailPose = $false; Update-FormatHub } }
$Ui.BtnPlier.Add_Click({ Switch-RailHub })
$Ui.ZonePages.Add_PreviewMouseDown({ Close-RailPose })
function Update-FormatPages([bool]$pile) {
    $Ui.PerfLibelleGodot.Text = if ($pile) { 'Optimisation' } else { 'Optimisation Godot' }
    foreach ($n in 0,1,3,4) {
        $g = $Ui["Split$n"]
        if ($g.RowDefinitions.Count -eq 0) {
            foreach ($j in 1,2) { $r = New-Object Windows.Controls.RowDefinition; $r.Height = 'Auto'; [void]$g.RowDefinitions.Add($r) }
        }
        [Windows.Controls.Grid]::SetColumnSpan($g.Children[0],$(if ($pile) { 2 } else { 1 }))
        [Windows.Controls.Grid]::SetColumnSpan($g.Children[1],$(if ($pile) { 2 } else { 1 }))
        [Windows.Controls.Grid]::SetColumn($g.Children[1],$(if ($pile) { 0 } else { 1 }))
        [Windows.Controls.Grid]::SetRow($g.Children[1],$(if ($pile) { 1 } else { 0 }))
    }
}
Add-Apres { if ($script:FormatHub) { Update-FormatPages ($script:FormatHub -like '*/True') } }
$Win.Add_SizeChanged({ if ($script:HubPret) { Update-FormatHub } })
$script:BrossesHub = @{}
$script:ConvertisseurHub = [Windows.Media.BrushConverter]::new()
function Get-Brosse([string]$hex) {
    if ($script:BrossesHub.ContainsKey($hex)) { return $script:BrossesHub[$hex] }
    $paint = $script:ConvertisseurHub.ConvertFromString([QwenUi.Natif]::Couleur($hex))
    if ($paint.CanFreeze) {
        $paint.Freeze()
        if ($script:BrossesHub.Count -lt 256) { $script:BrossesHub[$hex] = $paint }
    }
    return $paint
}
# Élément actif de la barre de gauche : fond clair et trait menthe (style FilRail). « Outils » et « Réglages » le font seuls.
function Set-RailActif($bouton, [bool]$actif) {
    $bouton.Background = Get-Brosse $(if ($actif) { '#Relief' } else { '#00000000' })
    $bouton.BorderBrush = Get-Brosse $(if ($actif) { '#Menthe' } else { '#00000000' })
}
# Bleu : Qwen lit, réfléchit ou se sert d'un outil. Vert : il écrit, ou il est prêt. Jaune : il attend ton accord. Rouge : erreur.
$Couleurs = @{ Bleu = '#Glace'; Vert = '#Menthe'; Jaune = '#Ambre'; Rouge = '#Corail'; Gris = '#Gris'; Texte = '#Texte' }

# icone : fenetre + logo (image 256 px du .ico)
if (Test-Path $IconeFichier) {
    try {
        $fs = [IO.File]::OpenRead($IconeFichier)
        $dec = [Windows.Media.Imaging.IconBitmapDecoder]::new($fs, 'None', 'OnLoad'); $fs.Close()
        $grand = @($dec.Frames | Sort-Object PixelWidth -Descending)[0]
        $Ui.Logo.Source = $grand; $Win.Icon = $grand
    } catch {}
}
function Show-Toast([string]$msg, [string]$couleur = 'Texte') {
    if (-not $Win.IsVisible -and $script:Tray) { $script:Tray.ShowBalloonTip(5000, 'HUB IA', $msg, $(if ($couleur -eq 'Rouge') { 'Warning' } else { 'Info' })); return }
    $Ui.Toast.Text = "$((Get-Date).ToString('HH:mm'))   $msg"
    $Ui.Toast.Foreground = Get-Brosse $Couleurs[$couleur]
    $Ui.ToastBox.Visibility = 'Visible'
    [QwenUi.Natif]::Annoncer($Ui.Toast, $msg, ($couleur -eq 'Rouge'))
    $script:ToastFin = (Get-Date).AddSeconds(12)
}
function Confirm-Action([string]$msg, [string]$titre = 'HUB IA') {
    if ($Win.IsVisible) { return [Windows.MessageBox]::Show($Win, $msg, $titre, 'YesNo', 'Question') -eq 'Yes' }
    return [Windows.MessageBox]::Show($msg, $titre, 'YesNo', 'Question') -eq 'Yes'
}
