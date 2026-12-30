# « Libérer la carte graphique » : l'utilisateur coche les logiciels à fermer (page Serveur, note de ralentissement, Ctrl+K)
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
# Le travail est fait par liberer-vram.ps1 (-Liste, -Fermer, -Forcer), en arriere-plan : la fenetre ne se fige pas.
# Rien ne se ferme sans un clic ; la fermeture est douce (le logiciel peut proposer d'enregistrer) ; forcer se confirme a part.

$ScriptVram = Join-Path $Ici 'liberer-vram.ps1'
$script:Carte = $null
$CarteCocheMo = 300   # coches d'avance : ceux qui genent vraiment Qwen

function Format-MoCarte([double]$mo) { if ($mo -ge 1000) { return '{0:N1} Go' -f ($mo / 1024) } else { return '{0:N0} Mo' -f $mo } }
# derniere ligne JSON de la sortie ; $null si le script a echoue
function ConvertFrom-SortieCarte([string]$txt) {
    $l = @($txt -split "`n" | Where-Object { $_.Trim().StartsWith('{') })
    if (-not $l.Count) { return $null }
    try { return $l[-1] | ConvertFrom-Json } catch { return $null }
}
function Show-FenetreCarte {
    if ($script:Carte) { [void]$script:Carte.Win.Activate(); return }
    $d = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Libérer la carte graphique · HUB IA"
        Width="560" SizeToContent="Height" MaxHeight="640" WindowStyle="None" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#Carte" Foreground="#Texte" FontFamily="Segoe UI" FontSize="14">
  <Window.Resources>$StylesXaml</Window.Resources>
  <Border BorderBrush="#Bord" BorderThickness="1" Padding="20,16">
    <DockPanel>
      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,4">
        <Button x:Name="Echap" IsCancel="True" DockPanel.Dock="Right" Style="{StaticResource Btn}" Content="Échap" Padding="10,5" Margin="8,0,0,0" ToolTip="Fermer cette fenêtre"/>
        <TextBlock Text="Libérer la carte graphique" FontWeight="SemiBold" FontSize="18" VerticalAlignment="Center"/>
      </DockPanel>
      <TextBlock x:Name="Info" DockPanel.Dock="Top" TextWrapping="Wrap" Foreground="#Doux" Margin="0,4,0,12"/>
      <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
        <Button x:Name="Fermer" DockPanel.Dock="Right" Style="{StaticResource BtnDanger}" Content="Fermer" IsEnabled="False" Margin="8,0,0,0"/>
        <Button x:Name="Relire" DockPanel.Dock="Right" Style="{StaticResource BtnNu}" Content="Actualiser" IsEnabled="False"/>
        <TextBlock/>
      </DockPanel>
      <TextBlock x:Name="Restent" DockPanel.Dock="Bottom" TextWrapping="Wrap" Foreground="#Gris" FontSize="12" Margin="0,10,0,0"/>
      <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="340"><StackPanel x:Name="Liste"/></ScrollViewer>
    </DockPanel>
  </Border>
</Window>
"@))
    if ($Win.IsVisible) { $d.Owner = $Win; $d.WindowStartupLocation = 'CenterOwner' } else { $d.WindowStartupLocation = 'CenterScreen' }
    $script:Carte = @{ Win = $d; Coches = @(); Forcer = $false; Occupe = $false }
    foreach ($n in 'Info', 'Liste', 'Restent', 'Fermer', 'Relire', 'Echap') { $script:Carte[$n] = $d.FindName($n) }
    $script:Carte.Echap.Add_Click({ $script:Carte.Win.Close() })
    $script:Carte.Relire.Add_Click({ Read-Carte })
    $script:Carte.Fermer.Add_Click({ Close-LogicielsCarte })
    $d.Add_Closed({ $script:Carte = $null })
    if (-not $ModeTest) { $d.Show() }
    Read-Carte
}
function Set-CarteOccupee([bool]$o, [string]$info) {
    $w = $script:Carte; $w.Occupe = $o; $w.Info.Text = $info; $w.Relire.IsEnabled = -not $o; $w.Liste.IsEnabled = -not $o
    if ($o) { $w.Fermer.IsEnabled = $false }
}
function Read-Carte {
    Set-CarteOccupee $true 'Je regarde quels logiciels occupent la carte…'
    Start-Cache "-File `"$ScriptVram`" -Liste" { param($t) Show-ListeCarte (ConvertFrom-SortieCarte $t) }
}
function Show-ListeCarte($r) {
    $w = $script:Carte
    if (-not $w) { return }   # fenetre fermee entre-temps
    $w.Forcer = $false; $w.Coches = @(); $w.Liste.Children.Clear(); $w.Restent.Text = ''
    if (-not $r) { Set-CarteOccupee $false 'Impossible de lire l''occupation de la carte graphique. Réessaie avec « Actualiser ».'; Update-BoutonCarte; return }
    $e = $Sync.Etat
    $place = if ($e -and $e.VramTotal) { "$(Format-MoCarte $r.utilise_mo) occupés sur $(Format-MoCarte $e.VramTotal)" } else { "$(Format-MoCarte $r.utilise_mo) occupés" }
    $oui = @($r.programmes | Where-Object { $_ -and $_.fermable }); $non = @($r.programmes | Where-Object { $_ -and -not $_.fermable })
    foreach ($p in $oui) {
        $cb = New-Object Windows.Controls.CheckBox; $cb.Style = $w.Win.FindResource('Switch'); $cb.Margin = '0,5'; $cb.Tag = $p
        $cb.IsChecked = $p.mo -ge $CarteCocheMo
        $tb = New-Object Windows.Controls.TextBlock; $tb.TextTrimming = 'CharacterEllipsis'; $tb.MaxWidth = 430
        $run = New-Object Windows.Documents.Run "$($p.titre)  ·  $(Format-MoCarte $p.mo)"; [void]$tb.Inlines.Add($run)
        if ($p.fenetre -and $p.fenetre -ne $p.titre) {
            $run = New-Object Windows.Documents.Run "`n$($p.fenetre)"; $run.FontSize = 12; $run.Foreground = Get-Brosse '#Gris'; [void]$tb.Inlines.Add($run)
        }
        $cb.Content = $tb; [Windows.Automation.AutomationProperties]::SetName($cb, "$($p.titre), $(Format-MoCarte $p.mo)")
        $cb.Add_Click({ Update-BoutonCarte })
        [void]$w.Liste.Children.Add($cb); $w.Coches += $cb
    }
    if ($non.Count) { $w.Restent.Text = 'Restent toujours ouverts (Windows, Claude, le hub) : ' + (@($non | Select-Object -First 5 | ForEach-Object { "$(if ($_.nom -eq 'dwm') { 'affichage de Windows' } else { $_.titre }) ($(Format-MoCarte $_.mo))" }) -join ', ') + '.' }
    Set-CarteOccupee $false $(if ($oui.Count) { "$place. Coche ce que tu veux fermer : chaque logiciel pourra te proposer d'enregistrer ton travail." } else { "$place. Aucun logiciel à fermer : il ne reste que Windows, Claude et Qwen." })
    Update-BoutonCarte
}
function Get-ChoixCarte { return @($script:Carte.Coches | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag }) }
function Update-BoutonCarte {
    $w = $script:Carte; $n = @(Get-ChoixCarte).Count
    $w.Fermer.IsEnabled = $n -gt 0 -and -not $w.Occupe
    $w.Fermer.Content = $(if ($w.Forcer) { "Forcer l'arrêt…" } elseif ($n -gt 1) { "Fermer ces $n logiciels" } elseif ($n) { 'Fermer ce logiciel' } else { 'Fermer' })
}
# question a part : « Non » par defaut
function Confirm-ForcerCarte([string]$noms) {
    return [Windows.MessageBox]::Show($script:Carte.Win, "Forcer l'arrêt de $noms ?`n`nTout ce qui n'y est pas enregistré sera perdu.", 'Forcer l''arrêt', 'YesNo', 'Warning', 'No') -eq 'Yes'
}
function Close-LogicielsCarte {
    $w = $script:Carte; $choix = @(Get-ChoixCarte)
    if (-not $choix.Count -or $w.Occupe) { return }
    $noms = @($choix | ForEach-Object { $_.titre }) -join ', '
    if ($w.Forcer -and -not (Confirm-ForcerCarte $noms)) { return }
    $liste = @($choix | ForEach-Object { $_.nom }) -join '|'
    Set-CarteOccupee $true $(if ($w.Forcer) { "Arrêt de $noms…" } else { "Fermeture de $noms… Si un logiciel te demande d'enregistrer, réponds-lui." })
    Start-Cache "-File `"$ScriptVram`" -Fermer `"$liste`" -Attente 25$(if ($w.Forcer) { ' -Forcer' })" { param($t) Show-BilanCarte (ConvertFrom-SortieCarte $t) }
}
function Show-BilanCarte($r) {
    $w = $script:Carte; $force = [bool]($w -and $w.Forcer)
    if (-not $r) { if ($w) { Set-CarteOccupee $false 'La fermeture a échoué. Réessaie avec « Actualiser ».'; Update-BoutonCarte }; return }
    $restent = @($r.restent | Where-Object { $_ })
    if ($r.fermes.Count) {
        $suite = if (Test-ServeurRalenti $Sync.Etat) { ' Si Qwen reste lent, redémarre son serveur (Ctrl+D).' } else { '' }
        Show-Toast "Fermé : $(@($r.fermes) -join ', '). $(Format-MoCarte $r.liberes_mo) libérés sur la carte graphique.$suite" 'Vert'
    }
    if (-not $w) { return }
    if (-not $restent.Count) { $w.Win.Close(); return }
    # ne garder que ceux qui restent, coches : un 2e clic, confirme a part, peut les forcer
    $noms = @($restent | ForEach-Object { $_.nom })
    foreach ($cb in $w.Coches) { $cb.IsChecked = $noms -contains $cb.Tag.nom; $cb.Visibility = $(if ($cb.IsChecked) { 'Visible' } else { 'Collapsed' }) }
    $w.Forcer = $true
    $qui = @($restent | ForEach-Object { $_.titre }) -join ', '
    Set-CarteOccupee $false $(if ($force) { "Windows a refusé d'arrêter $qui (peut-être lancé en administrateur). Ferme-le à la main." }
        else { "Encore ouvert : $qui. Il attend peut-être ta réponse pour enregistrer, ou il reste en arrière-plan. Réponds-lui puis « Actualiser », ou force l'arrêt : le travail non enregistré serait perdu." })
    Update-BoutonCarte
}

$Ui.BtnLibererCarte.Add_Click({ Show-FenetreCarte })
if ($Machine.backend -eq 'cpu') { $Ui.BtnLibererCarte.Visibility = 'Collapsed' }
