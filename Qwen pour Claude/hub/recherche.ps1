# Recherche locale du Hub. Les destinations sont des onglets, des sections et des pages du Labo.
function ConvertTo-CleRecherche([string]$texte) {
    return ($texte.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', '').ToLowerInvariant().Trim()
}
function New-AccesHub([string]$titre, [string]$indice, [string]$onglet, [string]$cible, [string]$mots) {
    [PSCustomObject]@{
        Titre = $titre; Indice = $indice; Onglet = $onglet; Cible = $cible
        Debut = ConvertTo-CleRecherche $titre
        Index = ConvertTo-CleRecherche "$titre $indice $mots"
    }
}
function Get-AccesHub {
    $i = 1
    foreach ($k in $Pages.Keys) {
        if ($k -eq 'freefall' -and -not $HP.essai) { $i++; continue }
        New-AccesHub $Pages[$k][0] "Ctrl+$i" $k '' $(if ($k -eq 'claude') { 'projet dossier messages' } elseif ($k -eq 'freefall') { 'voix texte piloter micro dictée commande vocale contrôle pc windows' } elseif ($k -eq 'agents') { 'dashboard mini-agents CPU délégation automatique veille missions RAM GPU VRAM' })
        $i++
    }
    New-AccesHub 'Ajouter un modèle ou un logiciel' 'Réglages' 'outils' 'CarteAjout' 'installer télécharger blender godot unity python node tailscale docker'
    New-AccesHub 'Vitesse de Qwen' 'Agents' 'agents' 'AnchorPerformance' 'centre performance mémoire index cpu débit ram qwen'
    New-AccesHub 'Agent de fond' 'Agents' 'agents' 'AnchorRenfort' 'gros modèle ram cpu erreurs reprendre tâche mission renfort'
    New-AccesHub 'Dépendances et impact' 'Agents' 'agents' 'APerfImpact' 'fichiers impact analyse'
    New-AccesHub 'Optimisation Godot' 'Agents' 'agents' 'APerfGame' 'gdscript scènes'
    New-AccesHub 'Validation sur copie' 'Agents' 'agents' 'APerfSandbox' 'bac à sable corrections'
    New-AccesHub 'Historique des corrections' 'Agents' 'agents' 'AObsHistory' 'restaurer comparer sauvegardes'
    New-AccesHub 'Rapport du matin' 'Agents' 'agents' 'AObsMorning' 'nuit veille'
    New-AccesHub 'Régressions' 'Agents' 'agents' 'AObsRisks' 'écarts'
    New-AccesHub 'Rechercher une conversation' 'Ctrl+F' 'claude' 'chercher' 'historique messages projets'
    New-AccesHub 'Options du projet' 'Discussions' 'claude' 'PanPerm' 'permissions autorisation web sons consignes avancement dossier'
    New-AccesHub 'Modèle, contexte et réflexion' 'Serveur Qwen' 'serveur' 'PanModele' 'réglages mémoire'
    New-AccesHub 'Activité et performances' 'Serveur Qwen' 'serveur' 'GraphGpu' 'gpu vram ram vitesse'
    if ($Machine.backend -ne 'cpu') { New-AccesHub 'Libérer la carte graphique' 'Serveur Qwen' 'serveur' 'liberer-carte' 'gpu vram fermer couper arrêter logiciel programme jeu blender godot ralenti lent' }
    New-AccesHub 'Espace disque' 'Stockage' 'fichiers' 'DisqueTxt' 'dossiers nettoyage'
    New-AccesHub 'Accès depuis le téléphone' 'Applis et réglages' 'outils' 'CbLaboTel' 'iphone mobile qr code distant'
    if ($script:BlenderHub) { New-AccesHub 'Ouvrir Blender' 'Création 3D' 'outils' 'ouvrir-blender' '3d animation rendu' }
    New-AccesHub 'Sauvegarder le Hub' 'Applis et réglages' 'outils' 'BtnSauvegarder' 'sauvegarde copie archive restaurer disque externe'
    if (Test-Path -LiteralPath $TutoVideo) { New-AccesHub 'Tuto vidéo' 'Applis et réglages' 'outils' 'tuto' 'aide débuter prise en main comment ça marche apprendre' }
    New-AccesHub 'Fichiers lisibles' 'Applis et réglages' 'outils' 'CarteLecture' 'pdf word excel powerpoint doc docx xlsx pptx zip rar 7z image vidéo audio mp3 mp4 joindre lire installer'
    New-AccesHub 'Raccourcis clavier' 'Applis et réglages' 'outils' 'RaccourcisGrid' 'touches aide'
    New-AccesHub 'Catalogue Hugging Face' 'Labo LLM' 'labo' 'catalog' 'télécharger installer gguf'
    New-AccesHub 'Vision et outils' 'Labo LLM' 'labo' 'local' 'images capacités projecteur mmproj tools'
    New-AccesHub 'Mes modèles' 'Labo LLM' 'labo' 'local' 'locaux réglages gguf'
    New-AccesHub 'Téléchargements' 'Labo LLM' 'labo' 'downloads'
    New-AccesHub 'Préparer des tests' 'Labo LLM' 'labo' 'tests' 'campagne benchmark'
    New-AccesHub 'File des tests' 'Labo LLM' 'labo' 'queue' 'suivi en cours'
    New-AccesHub 'Résultats' 'Labo LLM' 'labo' 'results' 'classement historique scores'
    New-AccesHub 'Comparer les modèles' 'Labo LLM' 'labo' 'compare' 'duel'
    New-AccesHub 'Bac à sable' 'Labo LLM' 'labo' 'playground' 'chat essai essayer'
    # Même clé que le bouton « Tester » de Modèles & disque, y compris pour les GGUF découpés.
    $noms = @{}
    foreach ($m in $Modeles.Values) { $noms["$($m.dossier)\$($m.fichier)"] = $m.nom }
    foreach ($dir in @(Get-ChildItem -LiteralPath $ModelesDir -Directory -ErrorAction SilentlyContinue)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir.FullName -Filter '*.gguf' -File -ErrorAction SilentlyContinue)) {
            if (-not (Test-PoidsModele $f.Name)) { continue }
            $nom = $noms["$($dir.Name)\$($f.Name)"]
            if (-not $nom) { $nom = $f.BaseName }
            New-AccesHub $nom 'Préparer un test' 'labo' ('tests/' + [Uri]::EscapeDataString($f.FullName)) "modèle local $($dir.Name) $($f.Name)"
        }
    }
}
function Update-RechercheHub($dialogue) {
    $liste = $dialogue.FindName('Choix')
    $q = ConvertTo-CleRecherche $dialogue.FindName('Recherche').Text
    $mots = $q -split '\s+'
    $debut = @(); $autres = @()
    foreach ($acces in $dialogue.Tag) {
        $ok = $true
        foreach ($mot in $mots) { if (-not $acces.Index.Contains($mot)) { $ok = $false; break } }
        if (-not $ok) { continue }
        if ($acces.Debut.StartsWith($q)) { $debut += $acces } else { $autres += $acces }
    }
    $liste.ItemsSource = $debut + $autres
    $dialogue.FindName('Vide').Visibility = $(if ($liste.Items.Count) { 'Collapsed' } else { 'Visible' })
    if ($liste.Items.Count) { $liste.SelectedIndex = 0; $liste.ScrollIntoView($liste.SelectedItem) }
}
function Open-AccesHub($acces) {
    if (-not $acces) { return }
    if ($acces.Cible -eq 'ouvrir-blender') { Start-BlenderHub; return }
    if ($acces.Cible -eq 'liberer-carte') { Show-FenetreCarte; return }
    if ($acces.Cible -eq 'tuto') { Show-Tuto; return }
    if ($acces.Onglet -eq 'labo' -and $acces.Cible) { Start-Labo $acces.Cible; return }
    $rb = $NavRb[$acces.Onglet]
    Select-PageHub $acces.Onglet -Options:($acces.Cible -eq 'PanPerm')
    if ($acces.Onglet -eq 'claude' -and -not $acces.Cible) { return }   # la discussion garde le curseur dans le message
    [void]$rb.Focus()
    if ($acces.Cible -eq 'chercher') { Start-Session 'chercher'; return }
    if ($acces.Cible -eq 'PanModele') { Set-ChoixServeur $true; $Ui.ServerFilter.BringIntoView(); return }
    if ($acces.Cible -like 'APerf*') { Open-PerformanceHub $Ui[$acces.Cible].Tag; return }
    if ($acces.Cible -like 'AObs*') { Open-Observatoire $Ui[$acces.Cible].Tag; return }
    if ($acces.Cible) { Open-Plis $Ui[$acces.Cible]; $Ui[$acces.Cible].BringIntoView() }
}
function New-RechercheHub {
    # Une fenêtre propriétaire reste au-dessus de la vue native du Labo.
    $d = [Windows.Markup.XamlReader]::Parse(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Recherche rapide · HUB IA"
        Width="570" Height="414" WindowStartupLocation="CenterOwner" WindowStyle="None" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#16191C" Foreground="#E9EDF0" FontFamily="Segoe UI" FontSize="14">
  <Window.Resources>$StylesXaml</Window.Resources>
  <Border BorderBrush="#3A4249" BorderThickness="1" Padding="16">
    <DockPanel>
      <DockPanel DockPanel.Dock="Top" Margin="4,0,0,12">
        <Button IsCancel="True" DockPanel.Dock="Right" Style="{StaticResource Btn}" Content="Échap" Padding="10,5" Margin="8,0,0,0" ToolTip="Fermer"/>
        <TextBlock Text="Rechercher dans le Hub" FontWeight="SemiBold" FontSize="18" VerticalAlignment="Center"/>
      </DockPanel>
      <Border DockPanel.Dock="Top" CornerRadius="8" Padding="11,9" Background="#101316" BorderBrush="#6FD6BB" BorderThickness="1" Margin="0,0,0,10">
        <Grid>
          <TextBlock x:Name="Aide" Text="Onglet, outil ou modèle…" IsHitTestVisible="False" Foreground="#C6CED4" Margin="2,0"/>
          <TextBox x:Name="Recherche" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White"
                   AutomationProperties.Name="Onglet, outil ou modèle" MaxLength="200"/>
        </Grid>
      </Border>
      <TextBlock DockPanel.Dock="Bottom" Margin="5,12,0,0" Foreground="#98A3AC" FontSize="12"
                 Text="↑ ↓   Sélectionner        Entrée   Ouvrir        Échap   Fermer"/>
      <Grid>
        <ListBox x:Name="Choix" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                 AutomationProperties.Name="Résultats" ScrollViewer.CanContentScroll="False">
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/>
              <Setter Property="Template">
                <Setter.Value>
                  <ControlTemplate TargetType="ListBoxItem">
                    <Border x:Name="Ligne" Background="Transparent" Padding="11,9" CornerRadius="7">
                      <DockPanel>
                        <TextBlock DockPanel.Dock="Right" Text="{Binding Indice}" Foreground="#C6CED4" FontSize="12" Margin="12,0,0,0" VerticalAlignment="Center"/>
                        <TextBlock Text="{Binding Titre}" ToolTip="{Binding Titre}" TextTrimming="CharacterEllipsis" Foreground="#E9EDF0"/>
                      </DockPanel>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ligne" Property="Background" Value="#262C31"/></Trigger>
                      <Trigger Property="IsSelected" Value="True"><Setter TargetName="Ligne" Property="Background" Value="#1D2B28"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Setter.Value>
              </Setter>
            </Style>
          </ListBox.ItemContainerStyle>
        </ListBox>
        <TextBlock x:Name="Vide" Text="Aucun résultat. Essaie un nom plus court." Foreground="#98A3AC" Margin="12,8" IsHitTestVisible="False"/>
      </Grid>
    </DockPanel>
  </Border>
</Window>
"@)
    $d.Owner = $Win
    $d.Tag = @(Get-AccesHub)
    $d.Add_ContentRendered({ param($s) [void]$s.FindName('Recherche').Focus() })
    $d.FindName('Recherche').Add_TextChanged({ param($s)
        $dlg = [Windows.Window]::GetWindow($s)
        $dlg.FindName('Aide').Visibility = $(if ($s.Text) { 'Collapsed' } else { 'Visible' })
        Update-RechercheHub $dlg
    })
    $d.Add_PreviewKeyDown({ param($s, $ev)
        $liste = $s.FindName('Choix')
        $n = $liste.Items.Count
        if ($ev.Key -eq 'K' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') {
            $ev.Handled = $true
            if (-not $ev.IsRepeat) { $s.Close() }
        } elseif ($ev.Key -eq 'Return' -and ($s.FindName('Recherche').IsKeyboardFocused -or $liste.IsKeyboardFocusWithin)) {
            $ev.Handled = $true
            if ($liste.SelectedItem) { $s.DialogResult = $true }
        } elseif ($n -and $ev.Key -in 'Up','Down') {
            $ev.Handled = $true
            $pas = if ($ev.Key -eq 'Up') { -1 } else { 1 }
            $liste.SelectedIndex = ($liste.SelectedIndex + $pas + $n) % $n
            $liste.ScrollIntoView($liste.SelectedItem)
        }
    })
    $d.FindName('Choix').Add_PreviewMouseLeftButtonUp({ param($s, $ev)
        $ligne = [Windows.Controls.ItemsControl]::ContainerFromElement($s, $ev.OriginalSource)
        if ($ligne -and $ligne.IsSelected) { ([Windows.Window]::GetWindow($s)).DialogResult = $true }
    })
    Update-RechercheHub $d
    return $d
}
function Show-RechercheHub {
    $d = New-RechercheHub
    if ($d.ShowDialog()) { Open-AccesHub $d.FindName('Choix').SelectedItem }
}
$Ui.BtnRecherche.Add_Click({ Show-RechercheHub })
