# Fenetre principale : XAML (fenetre.xaml + styles.xaml), icone, barre de titre, messages
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- fenetre ----------
# styles communs au hub et a la fenetre de conversation (hub\conversation.ps1)
$StylesXaml = [IO.File]::ReadAllText((Join-Path $HubDir 'styles.xaml'), [Text.Encoding]::UTF8)
[xml]$Xaml = ([IO.File]::ReadAllText((Join-Path $HubDir 'fenetre.xaml'), [Text.Encoding]::UTF8)).Replace('__STYLES__', $StylesXaml).Replace('<!--AGENTS-->', [IO.File]::ReadAllText((Join-Path $HubDir 'agents.xaml'))).Replace('<!--FREEFALL-->', [IO.File]::ReadAllText((Join-Path $HubDir 'freefall.xaml')))
$Win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
$Ui = @{}
foreach ($n in $Xaml.SelectNodes('//*[@*[local-name()="Name"]]')) {
    $nom = $n.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($nom) { $Ui[$nom] = $Win.FindName($nom) }
}
# Barre latérale : 264 points avec les discussions, 70 (icônes seules) quand la fenêtre est étroite.
$zone = [Windows.SystemParameters]::WorkArea
$Win.Width = [Math]::Min($Win.Width, $zone.Width)
$Win.Height = [Math]::Min($Win.Height, $zone.Height)
function Update-FormatHub {
    $compact = $Win.ActualWidth -lt 1120
    $rail = if ($compact) { 70 } else { 264 }
    $court = $Win.ActualHeight -lt 745
    $pile = $Win.ActualWidth - $rail -lt 950   # largeur qui reste pour la page
    $format = "$compact/$court/$pile"
    if ($script:FormatHub -eq $format) { return }
    $script:FormatHub = $format
    $script:RailCompact = $compact
    $Ui.HubRail.Width = $rail
    $Ui.ZonePages.Margin = if ($compact) { '6,8,6,6' } else { '16,12,16,10' }
    foreach ($n in 'HubIdentite','IndiceNouvelle','IndiceRecherche','PillText','RailChatLabel','RailChatPoint','ConvListe','IndiceListe') { $Ui[$n].Visibility = if ($compact) { 'Collapsed' } else { 'Visible' } }
    foreach ($n in 'RailChatIcone','ListeIcone') { $Ui[$n].Visibility = if ($compact) { 'Visible' } else { 'Collapsed' } }
    $Ui.RailChat.Padding = if ($compact) { '13,8' } else { '10,8' }
    foreach ($n in 'BtnNouvelle','BtnRecherche') { $Ui[$n].Padding = if ($compact) { '18,10' } else { '12,10' } }
    $NavRb['outils'].HorizontalContentAlignment = if ($compact) { 'Center' } else { 'Left' }
    foreach ($btn in $NavRb.Values) { $btn.Margin = if ($court) { '0,0,0,1' } else { '0,0,0,4' } }
    Update-Conversations -Force   # la discussion ouverte passe de la liste à l'icône, ou l'inverse
    $Ui.NavPlus.HorizontalContentAlignment = if ($compact) { 'Center' } else { 'Left' }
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
$Win.Add_SizeChanged({ Update-FormatHub })
$script:BrossesHub = @{}
$script:ConvertisseurHub = [Windows.Media.BrushConverter]::new()
function Get-Brosse([string]$hex) {
    if ($script:BrossesHub.ContainsKey($hex)) { return $script:BrossesHub[$hex] }
    $paint = $script:ConvertisseurHub.ConvertFromString($hex)
    if ($paint.CanFreeze) {
        $paint.Freeze()
        if ($script:BrossesHub.Count -lt 256) { $script:BrossesHub[$hex] = $paint }
    }
    return $paint
}
$Couleurs = @{ Vert = '#6FD6BB'; Jaune = '#E0B15A'; Rouge = '#F08A84'; Violet = '#C6CED4'; Gris = '#98A3AC'; Cyan = '#C6CED4'; Texte = '#E9EDF0' }

# icone : fenetre + logo (image 256 px du .ico)
if (Test-Path $IconeFichier) {
    try {
        $fs = [IO.File]::OpenRead($IconeFichier)
        $dec = [Windows.Media.Imaging.IconBitmapDecoder]::new($fs, 'None', 'OnLoad'); $fs.Close()
        $grand = @($dec.Frames | Sort-Object PixelWidth -Descending)[0]
        $Ui.Logo.Source = $grand; $Win.Icon = $grand
    } catch {}
}
# barre de titre sombre (Windows 11) de la couleur du fond
$Win.Add_SourceInitialized({
    $h = (New-Object Windows.Interop.WindowInteropHelper $Win).Handle
    $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
    $c = 0x0014120F; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 35, [ref]$c, 4)
})

function Show-Toast([string]$msg, [string]$couleur = 'Texte') {
    if (-not $Win.IsVisible -and $script:Tray) { $script:Tray.ShowBalloonTip(5000, 'HUB IA', $msg, $(if ($couleur -eq 'Rouge') { 'Warning' } else { 'Info' })); return }
    $Ui.Toast.Text = "$((Get-Date).ToString('HH:mm'))   $msg"
    $Ui.Toast.Foreground = Get-Brosse $Couleurs[$couleur]
    $Ui.ToastBox.Visibility = 'Visible'
    $script:ToastFin = (Get-Date).AddSeconds(12)
}
function Confirm-Action([string]$msg, [string]$titre = 'HUB IA') {
    if ($Win.IsVisible) { return [Windows.MessageBox]::Show($Win, $msg, $titre, 'YesNo', 'Question') -eq 'Yes' }
    return [Windows.MessageBox]::Show($msg, $titre, 'YesNo', 'Question') -eq 'Yes'
}
