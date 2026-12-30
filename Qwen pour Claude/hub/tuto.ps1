# Tuto vidéo : hub\tuto.mp4 et ses chapitres (tuto.json), fabriqués par Installateur\tuto\fabriquer.ps1.
# (chargé par qwen-lanceur.ps1, dans son étendue : mêmes variables et fonctions)
# Proposé sur l'accueil tant qu'il n'a été ni ouvert ni masqué ; ensuite : Réglages, ou Ctrl+K « tuto ».

$TutoVideo = Join-Path $HubDir 'tuto.mp4'
$script:Tuto = $null

function Format-DureeTuto([double]$s) { $s = [Math]::Max(0, [Math]::Floor($s)); return '{0}:{1:00}' -f [Math]::Floor($s / 60), ($s % 60) }
function Read-Tuto {
    try { return [IO.File]::ReadAllText((Join-Path $HubDir 'tuto.json')) | ConvertFrom-Json } catch { return $null }
}
function Set-TutoVu {
    if ($HP.tutoVu) { return }
    $script:HP.tutoVu = $true; Save-HubPrefs
    if ($script:Chat -and $script:Chat.Ui) { Update-AccueilChat }
}
function Set-LectureTuto([bool]$joue) {
    $t = $script:Tuto
    if (-not $t) { return }
    if ($joue -and $t.Fini) { $t.Video.Position = [TimeSpan]::Zero; $t.Fini = $false }
    $t.Joue = $joue
    if ($joue) { $t.Video.Play() } else { $t.Video.Pause() }
    $t.Pause.Content = $(if ($joue) { 'Pause' } else { 'Lecture' })
}
function Move-Tuto([double]$s) {
    $t = $script:Tuto
    if (-not $t -or -not $t.Pret) { return }
    $s = [Math]::Max(0, [Math]::Min($t.Duree - 0.2, $s))
    $t.Fini = $false; $t.Video.Position = [TimeSpan]::FromSeconds($s); Update-Tuto $s
}
# $vise : position qui vient d'être demandée ; la vidéo met un instant à l'atteindre
function Update-Tuto([double]$vise = -1) {
    $t = $script:Tuto
    if (-not $t -or -not $t.Pret) { return }
    $s = if ($vise -ge 0) { $vise } else { $t.Video.Position.TotalSeconds }
    $t.Barre.Value = $s; $t.Temps.Text = "$(Format-DureeTuto $s) / $(Format-DureeTuto $t.Duree)"
    $n = 0; for ($i = 0; $i -lt $t.Debuts.Count; $i++) { if ($t.Debuts[$i] -le $s + 0.3) { $n = $i } }
    if ($n -ne $t.Chapitre) {
        $t.Chapitre = $n
        for ($i = 0; $i -lt $t.Boutons.Count; $i++) { $t.Boutons[$i].Foreground = Get-Brosse $(if ($i -eq $n) { '#Menthe' } else { '#Doux' }) }
        if ($t.Boutons.Count) { $t.Boutons[$n].BringIntoView() }
    }
}
function Set-PleinEcranTuto([bool]$plein) {
    $t = $script:Tuto; $w = $t.Win; $t.Plein = $plein
    $w.WindowState = 'Normal'   # sinon la barre des tâches reste visible
    $w.WindowStyle = $(if ($plein) { 'None' } else { 'SingleBorderWindow' }); $w.ResizeMode = $(if ($plein) { 'NoResize' } else { 'CanResize' })
    $t.Liste.Visibility = $(if ($plein) { 'Collapsed' } else { 'Visible' })
    if ($plein) { $w.WindowState = 'Maximized' }
    $t.Ecran.Content = $(if ($plein) { 'Quitter le plein écran' } else { 'Plein écran' })
}
# Windows sans lecteur multimédia (éditions N) : le tuto s'ouvre dans un autre logiciel
function Show-EchecTuto {
    $t = $script:Tuto
    if (-not $t) { return }
    $t.Pret = $false; $t.Echec.Visibility = 'Visible'; $t.Pause.IsEnabled = $false
}
function Show-Tuto {
    if ($script:Tuto) { [void]$script:Tuto.Win.Activate(); return }
    if (-not (Test-Path -LiteralPath $TutoVideo)) { Show-Toast 'Le tuto vidéo est absent de cette installation.' 'Jaune'; return }
    $infos = Read-Tuto
    $d = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Tuto vidéo · HUB IA"
        Width="1280" Height="700" MinWidth="640" MinHeight="420" Background="#Fond" Foreground="#Texte" FontFamily="Segoe UI" FontSize="14">
  <Window.Resources>$StylesXaml</Window.Resources>
  <DockPanel>
    <ScrollViewer x:Name="Liste" DockPanel.Dock="Right" Width="230" VerticalScrollBarVisibility="Auto" Background="#Rail">
      <StackPanel Margin="10,14,10,10">
        <TextBlock Text="Chapitres" FontWeight="SemiBold" Margin="10,0,0,8"/>
        <StackPanel x:Name="Chapitres"/>
      </StackPanel>
    </ScrollViewer>
    <DockPanel DockPanel.Dock="Bottom" Margin="14,8,14,12">
      <Button x:Name="Pause" DockPanel.Dock="Left" Style="{StaticResource Btn}" Content="Pause" MinWidth="82" Margin="0" VerticalAlignment="Center" ToolTip="Espace"/>
      <Button x:Name="Ecran" DockPanel.Dock="Right" Style="{StaticResource BtnNu}" Content="Plein écran" Margin="0" VerticalAlignment="Center" ToolTip="F"/>
      <Button x:Name="Son" DockPanel.Dock="Right" Style="{StaticResource BtnNu}" Content="Couper le son" Margin="0" VerticalAlignment="Center" ToolTip="M. Tout ce qui est dit est aussi écrit."/>
      <TextBlock x:Name="Temps" DockPanel.Dock="Right" Text="0:00" Foreground="#Gris" VerticalAlignment="Center" Margin="14,0,8,0"/>
      <Border x:Name="Zone" Background="Transparent" Cursor="Hand" Margin="14,0,0,0" ToolTip="Cliquer pour avancer ou reculer">
        <ProgressBar x:Name="Barre" Style="{StaticResource Bar}" VerticalAlignment="Center" AutomationProperties.Name="Avancement du tuto"/>
      </Border>
    </DockPanel>
    <Grid Background="#090B0D">
      <MediaElement x:Name="Video" LoadedBehavior="Manual" UnloadedBehavior="Close" ScrubbingEnabled="True" Stretch="Uniform"/>
      <StackPanel x:Name="Echec" Visibility="Collapsed" VerticalAlignment="Center" HorizontalAlignment="Center">
        <TextBlock Text="Ce PC ne peut pas lire la vidéo ici." HorizontalAlignment="Center" Margin="0,0,0,12"/>
        <Button x:Name="Ailleurs" Style="{StaticResource BtnAccent}" Content="Ouvrir avec un autre lecteur" HorizontalAlignment="Center"/>
      </StackPanel>
    </Grid>
  </DockPanel>
</Window>
"@))
    if ($grand) { $d.Icon = $grand }
    if ($Win.IsVisible) { $d.Owner = $Win; $d.WindowStartupLocation = 'CenterOwner' } else { $d.WindowStartupLocation = 'CenterScreen' }
    $t = @{ Win = $d; Pret = $false; Joue = $false; Fini = $false; Plein = $false; Duree = 0.0; Chapitre = -1; Debuts = @(); Boutons = @() }
    foreach ($n in 'Liste', 'Chapitres', 'Pause', 'Ecran', 'Son', 'Temps', 'Zone', 'Barre', 'Video', 'Echec', 'Ailleurs') { $t[$n] = $d.FindName($n) }
    $script:Tuto = $t
    foreach ($ch in @($infos.chapitres | Where-Object { $_ })) {
        $b = New-Object Windows.Controls.Button; $b.Style = $d.FindResource('BtnMenu'); $b.Content = [string]$ch.titre; $b.Padding = '10,7'; $b.Tag = [double]$ch.t
        $b.Add_Click({ param($s) Move-Tuto $s.Tag; Set-LectureTuto $true })
        [void]$t.Chapitres.Children.Add($b); $t.Boutons += $b; $t.Debuts += [double]$ch.t
    }
    $t.Video.IsMuted = [bool]$ModeTest   # essais sans bruit
    $t.Video.Add_MediaOpened({ $x = $script:Tuto; if ($x -and $x.Video.NaturalDuration.HasTimeSpan) { $x.Duree = $x.Video.NaturalDuration.TimeSpan.TotalSeconds; $x.Barre.Maximum = $x.Duree; $x.Pret = $true; Update-Tuto } })
    $t.Video.Add_MediaEnded({ $x = $script:Tuto; if ($x) { Update-Tuto; Set-LectureTuto $false; $x.Fini = $true; $x.Pause.Content = 'Revoir' } })
    $t.Video.Add_MediaFailed({ Show-EchecTuto })
    $t.Ailleurs.Add_Click({ Start-Process -FilePath $TutoVideo; $script:Tuto.Win.Close() })
    $t.Pause.Add_Click({ Set-LectureTuto (-not $script:Tuto.Joue) })
    $t.Ecran.Add_Click({ Set-PleinEcranTuto (-not $script:Tuto.Plein) })
    $t.Son.Add_Click({ $x = $script:Tuto; $x.Video.IsMuted = -not $x.Video.IsMuted; $x.Son.Content = $(if ($x.Video.IsMuted) { 'Remettre le son' } else { 'Couper le son' }) })
    $t.Zone.Add_MouseLeftButtonDown({ param($s, $ev) $x = $script:Tuto; if ($x.Pret) { Move-Tuto ($ev.GetPosition($x.Barre).X / [Math]::Max(1, $x.Barre.ActualWidth) * $x.Duree) } })
    $t.Video.Add_MouseLeftButtonDown({ Set-LectureTuto (-not $script:Tuto.Joue) })
    $d.Add_PreviewKeyDown({ param($s, $ev)
        $x = $script:Tuto; $ev.Handled = $true
        switch ([string]$ev.Key) {
            'Space' { Set-LectureTuto (-not $x.Joue) }
            'Left' { Move-Tuto ($x.Video.Position.TotalSeconds - 5) }
            'Right' { Move-Tuto ($x.Video.Position.TotalSeconds + 5) }
            'F' { Set-PleinEcranTuto (-not $x.Plein) }
            'M' { Invoke-Command { $x.Son.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $x.Son)) } }
            'Escape' { if ($x.Plein) { Set-PleinEcranTuto $false } else { $s.Close() } }
            default { $ev.Handled = $false }
        }
    })
    $d.Add_IsVisibleChanged({ param($s) if (-not $s.IsVisible -and $script:Tuto -and $script:Tuto.Joue) { Set-LectureTuto $false } })   # hub rangé près de l'horloge
    $t.Horloge = New-Object Windows.Threading.DispatcherTimer; $t.Horloge.Interval = [TimeSpan]::FromMilliseconds(250)
    $t.Horloge.Add_Tick({ Update-Tuto })
    $d.Add_Closed({ $x = $script:Tuto; $script:Tuto = $null; $x.Horloge.Stop(); $x.Video.Close() })
    Set-TutoVu
    if ($ModeTest) { $d.WindowStartupLocation = 'Manual'; $d.Left = -4000; $d.Top = 40; $d.ShowActivated = $false; $d.ShowInTaskbar = $false }
    $d.Show()
    $t.Video.Source = New-Object Uri($TutoVideo); $t.Horloge.Start(); Set-LectureTuto $true
}
$Ui.BtnTuto.Add_Click({ Show-Tuto })
if (-not (Test-Path -LiteralPath $TutoVideo)) { $Ui.CarteTuto.Visibility = 'Collapsed' }
else { $Ui.TutoAide.Text = "Le Hub en $(Format-DureeTuto (Read-Tuto).duree) : projet, demande, autorisations, modèles." }
