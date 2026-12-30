# Versions du projet : la frise des versions Git gardées par le Hub. Comparer, revenir en arrière, repartir d'une version.
# Le travail est fait par versions-projet.ps1, en fond. Un retour garde d'abord l'état actuel : il s'annule de la même façon.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$ScriptVersions = Join-Path $Ici 'versions-projet.ps1'
$script:Frise = $null
$GenresFrise = @{ qwen = @('#Menthe', 'Réponse de Qwen'); toi = @('#Doux', 'Tes changements'); depart = @('#Glace', 'Début du projet'); photo = @('#Gris', 'Photo'); retour = @('#Ambre', 'Retour en arrière') }
function Show-VersionsProjet([string]$dossier = $P.dossiers[0]) {
    if ($script:Frise) { [void]$script:Frise.Win.Activate(); return }
    $d = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Versions du projet · HUB IA"
        Width="1060" Height="700" MinWidth="700" MinHeight="440" ShowInTaskbar="False" Background="#Fond" Foreground="#Texte" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13" UseLayoutRounding="True">
  <Window.Resources>$StylesXaml$LignesXaml
    <Style x:Key="RangFrise" TargetType="ListBoxItem">
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="FocusVisualStyle" Value="{StaticResource AnneauClavier}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Grid><Border x:Name="b" Background="#Relief" CornerRadius="8" Opacity="0"/><ContentPresenter/></Grid>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.5"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Opacity" Value="1"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <DataTemplate x:Key="UneVersion">
      <StackPanel>
        <TextBlock Text="{Binding Jour}" Visibility="{Binding JourVu}" Foreground="#Gris" FontSize="12" FontWeight="SemiBold" Margin="34,12,0,4"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="34"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Width="1.5" Background="#Bord" HorizontalAlignment="Center"/>
          <Ellipse Width="11" Height="11" Fill="{Binding Teinte}" Stroke="#Fond" StrokeThickness="2" VerticalAlignment="Top" Margin="0,12,0,0"/>
          <StackPanel Grid.Column="1" Margin="0,8,10,8">
            <TextBlock Text="{Binding Titre}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Titre}"/>
            <TextBlock Text="{Binding Detail}" Foreground="#Gris" FontSize="12" Margin="0,1,0,0"/>
          </StackPanel>
        </Grid>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="UnFichier">
      <DockPanel Margin="8,4">
        <TextBlock DockPanel.Dock="Right" Text="{Binding Moins}" Foreground="#Corail" FontSize="12" Margin="6,0,0,0"/><TextBlock DockPanel.Dock="Right" Text="{Binding Plus}" Foreground="#Menthe" FontSize="12" Margin="8,0,0,0"/>
        <TextBlock Text="{Binding Libelle}" Foreground="#Gris" FontSize="12" Width="62"/><TextBlock Text="{Binding Nom}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Chemin}"/>
      </DockPanel>
    </DataTemplate>
  </Window.Resources>
  <Grid Margin="16,14,16,14">
    <Grid.ColumnDefinitions><ColumnDefinition Width="5*" MinWidth="230" MaxWidth="380"/><ColumnDefinition Width="9*"/></Grid.ColumnDefinitions>
    <DockPanel>
      <StackPanel DockPanel.Dock="Top" Margin="4,0,8,6"><TextBlock x:Name="FTitre" FontSize="18" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="FInfo" Foreground="#Gris" FontSize="12" TextWrapping="Wrap" Margin="0,3,0,0"/></StackPanel>
      <ListBox x:Name="FListe" Background="Transparent" BorderThickness="0" Foreground="#Texte" Padding="0" ItemTemplate="{StaticResource UneVersion}" ItemContainerStyle="{StaticResource RangFrise}" ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.ScrollUnit="Pixel" AutomationProperties.Name="Versions du projet"/>
    </DockPanel>
    <Border Grid.Column="1" Background="#Creux" CornerRadius="12" Padding="14,12" Margin="12,0,0,0">
      <DockPanel x:Name="FDroite">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
          <Button x:Name="FRevenir" DockPanel.Dock="Right" Style="{StaticResource BtnAccent}" Content="Revenir à cette version" Height="36" Padding="13,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Tous les fichiers du projet reviennent comme à ce moment. L’état actuel est gardé d’abord : tu pourras y revenir."/>
          <Button x:Name="FCopier" DockPanel.Dock="Right" Style="{StaticResource Btn}" Content="Repartir d’ici" Height="36" Padding="13,0" VerticalAlignment="Center" Margin="0,0,8,0" IsEnabled="False" ToolTip="Copie cette version dans un nouveau dossier, à côté du projet. Le projet actuel ne change pas."/>
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center"><RadioButton x:Name="FDepuis" Style="{StaticResource Seg}" Content="Changé depuis" IsChecked="True" Margin="0,0,6,0" ToolTip="Différences entre cette version et maintenant"/><RadioButton x:Name="FContenu" Style="{StaticResource Seg}" Content="Dans cette version" Margin="0" ToolTip="Ce que cette version avait changé"/></StackPanel>
        </DockPanel>
        <TextBlock x:Name="FNote" DockPanel.Dock="Top" Foreground="#Gris" TextWrapping="Wrap" Margin="2,0,0,8"/>
        <ListBox x:Name="FFichiers" DockPanel.Dock="Top" MaxHeight="170" Background="Transparent" BorderThickness="0" Foreground="#Texte" Padding="0" ItemTemplate="{StaticResource UnFichier}" ItemContainerStyle="{StaticResource RangFrise}" ScrollViewer.HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="Fichiers changés"/>
        <Border Background="#Rail" CornerRadius="8" Margin="0,8,0,0"><ListBox x:Name="FLignes" Background="Transparent" BorderThickness="0" Padding="0,4" FontFamily="Cascadia Mono, Consolas" ItemContainerStyle="{StaticResource RangLigne}" ItemTemplate="{StaticResource UneLigne}"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.VirtualizationMode="Recycling" VirtualizingPanel.ScrollUnit="Pixel" AutomationProperties.Name="Lignes changées"/></Border>
      </DockPanel>
    </Border>
  </Grid>
</Window>
"@))
    if ($Win.IsVisible) { $d.Owner = $Win; $d.WindowStartupLocation = 'CenterOwner' }; if ($grand) { $d.Icon = $grand }
    $f = @{ Win = $d; Dossier = $dossier; Version = $null; Demande = ''; Diffs = @{}; Occupe = $false }; $script:Frise = $f
    foreach ($n in 'FTitre', 'FInfo', 'FListe', 'FRevenir', 'FCopier', 'FDepuis', 'FContenu', 'FNote', 'FFichiers', 'FLignes') { $f[$n] = $d.FindName($n) }
    $f.FTitre.Text = [IO.Path]::GetFileName($dossier.TrimEnd('\')); $f.FTitre.ToolTip = $dossier
    $f.FListe.Add_SelectionChanged({ $f = $script:Frise; if ($f -and $f.FListe.SelectedItem) { $f.Version = $f.FListe.SelectedItem; Read-VersionFrise } })
    $f.FFichiers.Add_SelectionChanged({ $f = $script:Frise; if ($f) { $x = $f.FFichiers.SelectedItem; $f.FLignes.ItemsSource = $(if ($x) { , [QwenUi.Natif+SuiviDossier]::Lignes([string]$f.Diffs[$x.Chemin]) }) } })
    foreach ($n in 'FDepuis', 'FContenu') { $f[$n].Add_Click({ if ($script:Frise.Version) { Read-VersionFrise } }) }
    $f.FRevenir.Add_Click({ Restore-VersionFrise }); $f.FCopier.Add_Click({ Copy-VersionFrise })
    $d.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { $ev.Handled = $true; $s.Close() } })
    $d.Add_SourceInitialized({ param($s) $h = (New-Object Windows.Interop.WindowInteropHelper $s).Handle; $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 20, [ref]$v, 4) })
    $d.Add_Closed({ $script:Frise = $null })
    if (-not $ModeTest) { $d.Show() }
    Read-Frise
}
function Start-Frise([string]$quoi, [string]$commit, [scriptblock]$suite) {
    Start-Cache "-File `"$ScriptVersions`" -Quoi $quoi -Dossier `"$($script:Frise.Dossier.TrimEnd('\'))`"$(if ($commit) { " -Commit $commit" })" $suite
}
function ConvertFrom-Frise([string]$txt) { try { $r = $txt | ConvertFrom-Json; if ($r) { return $r } } catch {}; return [pscustomobject]@{ erreur = 'Git n''a pas répondu. Réessaie.' } }
function Read-Frise {
    $script:Frise.FInfo.Text = 'Lecture des versions…'
    Start-Frise 'Liste' '' { param($t) if ($script:Frise) { Show-Frise (ConvertFrom-Frise $t) } }
}
function Show-Frise($r) {
    $f = $script:Frise; $avant = ''; $auj = (Get-Date).Date
    $l = New-Object Collections.ArrayList
    foreach ($v in @($r.versions | Where-Object { $_ })) {
        $d = [datetime]$v.date; $g = $GenresFrise[[string]$v.genre]; $n = [int]$v.fichiers
        $jour = if ($d.Date -eq $auj) { 'Aujourd''hui' } elseif ($d.Date -eq $auj.AddDays(-1)) { 'Hier' } else { $d.ToString('dddd d MMMM', [Globalization.CultureInfo]::GetCultureInfo('fr-FR')) }
        [void]$l.Add([pscustomobject]@{ Commit = [string]$v.commit; Date = $d; Titre = $(if ($v.genre -eq 'toi') { 'Changements faits par toi' } else { [string]$v.titre }); Teinte = (Get-Brosse $g[0]); Jour = $jour; JourVu = $(if ($jour -ne $avant) { 'Visible' } else { 'Collapsed' })
            Detail = "$($d.ToString('HH:mm'))  ·  $($g[1])$(if ($n -ge 0) { "  ·  $n fichier$(if ($n -gt 1) { 's' })" })" })
        $avant = $jour
    }
    $f.FListe.ItemsSource = $l
    $f.FInfo.Text = if ($r.erreur) { [string]$r.erreur } elseif ($l.Count) { "$($l.Count) version$(if ($l.Count -gt 1) { 's' }), gardées sur ce PC. Choisis un moment." } else { 'Aucune version pour l''instant : la première viendra avec la prochaine réponse de Qwen qui change des fichiers.' }
    if ($l.Count) { $f.FListe.SelectedIndex = 0 }
}
function Set-FriseOccupee([bool]$o, [string]$note = '') { $f = $script:Frise; $f.Occupe = $o; $f.FNote.Text = $note; $f.FNote.Foreground = Get-Brosse '#Gris'; foreach ($n in 'FRevenir', 'FCopier') { $f[$n].IsEnabled = -not $o -and $f.Version } }
function Read-VersionFrise {
    $f = $script:Frise; $f.FFichiers.ItemsSource = $null; $f.FLignes.ItemsSource = $null
    Set-FriseOccupee $true 'Comparaison…'
    $quoi = $(if ($f.FDepuis.IsChecked) { 'Depuis' } else { 'Contenu' }); $f.Demande = "$quoi $($f.Version.Commit)"
    # une réponse à une question d'avant (l'utilisateur a déjà cliqué ailleurs) est ignorée
    Start-Frise $quoi $f.Version.Commit { param($t) $r = ConvertFrom-Frise $t; $f = $script:Frise; if ($f -and (-not $r.demande -or $r.demande -eq $f.Demande)) { Show-VersionFrise $r ($f.Demande -like 'Depuis*') } }
}
function Show-VersionFrise($r, [bool]$depuis) {
    $f = $script:Frise; $f.Diffs = @{}
    if ($r.erreur) { Set-FriseOccupee $false ([string]$r.erreur); $f.FRevenir.IsEnabled = $false; return }
    $noms = @{ A = 'Nouveau'; D = 'Supprimé'; R = 'Renommé' }; $l = New-Object Collections.ArrayList
    # un morceau de texte par fichier, dans l'ordre de la liste
    $morceaux = @([regex]::Split([string]$r.diff, '(?m)^(?=diff --git )') | Where-Object { $_ }); $i = 0
    foreach ($x in @($r.fichiers | Where-Object { $_ })) {
        if ($i -lt $morceaux.Count) { $f.Diffs[[string]$x.chemin] = $morceaux[$i] }; $i++
        $lib = $noms[[string]$x.etat]
        [void]$l.Add([pscustomobject]@{ Chemin = [string]$x.chemin; Nom = [IO.Path]::GetFileName([string]$x.chemin); Libelle = $(if ($lib) { $lib } else { 'Modifié' }); Plus = $(if ($x.plus -match '^[1-9]') { "+$($x.plus)" }); Moins = $(if ($x.moins -match '^[1-9]') { "−$($x.moins)" }) })
    }
    $n = $l.Count; $f.FFichiers.ItemsSource = $l
    Set-FriseOccupee $false $(if (-not $n) { if ($depuis) { 'Rien n''a changé depuis cette version.' } else { 'Cette version n''a changé aucun fichier.' } }
        elseif ($depuis) { "$n fichier$(if ($n -gt 1) { 's ont' } else { ' a' }) changé depuis. En vert : ajouté depuis ; en rouge : ce qui reviendrait." } else { "$n fichier$(if ($n -gt 1) { 's' }) dans cette version." }) 
    if ($r.coupe) { $f.FNote.Text += ' Seul le début des changements est montré.' }
    if ($depuis -and -not $n) { $f.FRevenir.IsEnabled = $false }
    if ($n) { $f.FFichiers.SelectedIndex = 0 }
}
function Test-FriseLibre {
    $c = $script:Chat
    if ($c -and $c.Occupe -and [string]$c.Dossier -eq $script:Frise.Dossier) { $script:Frise.FNote.Text = 'Qwen travaille dans ce projet : attends la fin de sa réponse.'; $script:Frise.FNote.Foreground = Get-Brosse '#Ambre'; return $false }
    return -not $script:Frise.Occupe
}
function Restore-VersionFrise {
    $f = $script:Frise; if (-not (Test-FriseLibre)) { return }
    $quand = $f.Version.Date.ToString('dd/MM à HH:mm'); $script:FriseRetour = @{ quand = $quand; dossier = [string]$f.Dossier }
    if (-not (Confirm-Action "Remettre tout le projet « $($f.FTitre.Text) » comme le $quand ?`n`nL'état actuel est d'abord gardé : il restera en haut de cette liste, tu pourras y revenir." 'Revenir à une version')) { return }
    Set-FriseOccupee $true 'Retour en arrière…'
    Start-Frise 'Revenir' $f.Version.Commit { param($t)
        $r = ConvertFrom-Frise $t; $f = $script:Frise; $quand = $script:FriseRetour.quand; $dossier = $script:FriseRetour.dossier; $ko = @($r.rates | Where-Object { $_ })
        $err = $(if ($r.erreur) { $r.erreur } elseif ($r.etat -eq 'erreur') { $r.raison })
        if ($err) { if ($f) { Set-FriseOccupee $false "Retour impossible. $err" } else { Show-Toast "Retour impossible. $err" 'Rouge' }; return }
        $note = "Projet revenu à la version du $quand ($($r.fichiers) fichier$(if ([int]$r.fichiers -gt 1) { 's' }))."
        if ($ko.Count) { $note += " Pas remis, sans doute ouverts ailleurs : $(@($ko | Select-Object -First 4) -join ', ')." }
        $c = $script:Chat
        if ($c -and [string]$c.Dossier -eq $dossier) {
            [void](Add-Note "↩ $note L'état d'avant est gardé dans « Versions du projet »." '#Menthe')
            # Qwen ne voit pas ce retour : on le prévient au prochain message
            if ($c.Commence) { $c.NoteRestauration = "[Note du HUB : l'utilisateur a remis tout le projet à la version du $quand. Relis les fichiers avant de les modifier.]" }
        }
        Show-Toast $note $(if ($ko.Count) { 'Jaune' } else { 'Vert' })
        if ($f) { Set-FriseOccupee $false; Read-Frise }
    }
}
function Copy-VersionFrise {
    $f = $script:Frise; if ($f.Occupe) { return }
    Set-FriseOccupee $true 'Copie…'
    Start-Frise 'Copier' $f.Version.Commit { param($t)
        $r = ConvertFrom-Frise $t; $f = $script:Frise; $err = $(if ($r.erreur) { $r.erreur } elseif ($r.etat -ne 'fait') { $r.raison })
        if ($err) { if ($f) { Set-FriseOccupee $false "Copie impossible. $err" }; return }
        if ($f) { $f.Win.Close() }
        Show-Toast "Version copiée dans « $([IO.Path]::GetFileName([string]$r.dossier)) ». Le projet d'origine n'a pas changé." 'Vert'
        Open-Discussion ([string]$r.dossier) ''
    }
}
