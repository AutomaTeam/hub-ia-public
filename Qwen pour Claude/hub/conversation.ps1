# Discussion intégrée au HUB IA : Claude Code sur Qwen local, sans terminal.
# Charge par qwen-lanceur.ps1 (dot-source, hub\conversation.ps1) : utilise ses fonctions et variables (Get-Brosse, $Couleurs, $StylesXaml,
# $Script, $Sync, $P, Send-Notif...).
# Claude Code tourne en arriere-plan en mode flux JSON (-p --input-format/--output-format stream-json) :
# messages envoyes sur son entree, evenements lus sur sa sortie (texte mot a mot, reflexion, outils, resultat).
# Les demandes de permission arrivent en "control_request can_use_tool" (--permission-prompt-tool stdio) et sont
# affichees comme des cartes Autoriser / Refuser. Les reglages (modele, contexte, permissions...) sont ceux du hub,
# prepares par qwen-claude.ps1 -Action Preparer (meme lancement que le terminal).

$script:Chat = $null
$ChatPrepDir = Join-Path $env:TEMP 'hub-ia'
New-Item -ItemType Directory -Force $ChatPrepDir | Out-Null

. (Join-Path $HubDir 'visuels.ps1')
. (Join-Path $HubDir 'atelier.ps1')
. (Join-Path $HubDir 'lecture-chat.ps1')
$ChatXamlTexte = @'
<UserControl xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Background="#0F1214" Foreground="#E9EDF0" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14"
        HorizontalContentAlignment="Stretch" VerticalContentAlignment="Stretch" UseLayoutRounding="True" SnapsToDevicePixels="True" AllowDrop="True">
  <UserControl.Resources>
__STYLES__
    <Style x:Key="Lien" TargetType="Button">
      <Setter Property="Foreground" Value="#98A3AC"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" Padding="0,2"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#C6CED4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </UserControl.Resources>
  <Grid Background="#0F1214">
  <Grid Margin="7,8,7,6">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <DockPanel x:Name="CEntete" Margin="6,2,0,10">
      <StackPanel x:Name="CActions" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
        <Ellipse x:Name="CDot" Width="8" Height="8" Fill="#98A3AC" VerticalAlignment="Center"/>
        <TextBlock x:Name="CEtat" MaxWidth="190" TextTrimming="CharacterEllipsis" Text="Préparation…" Margin="8,0,14,0" Foreground="#C6CED4" VerticalAlignment="Center"/>
        <Button x:Name="CDown" Style="{StaticResource BtnNu}" Visibility="Collapsed" Content="↓" ToolTip="Dernier message" AutomationProperties.Name="Dernier message"/>
        <Button x:Name="CModifs" Style="{StaticResource BtnNu}" Content="Modifications" FontSize="13" Visibility="Collapsed" ToolTip="Voir les fichiers que Qwen a changés dans cette discussion"/>
        <Button x:Name="CFind" Style="{StaticResource BtnNu}" Padding="10,9" ToolTip="Rechercher dans cette discussion (Ctrl+F)" AutomationProperties.Name="Rechercher dans la discussion">
          <Path Data="M11 5.5 A5.5 5.5 0 1 1 0 5.5 A5.5 5.5 0 1 1 11 5.5 M9 9 L15 15" Stroke="#98A3AC" StrokeThickness="1.5"/>
        </Button>
        <Button x:Name="CPlus" Style="{StaticResource BtnNu}" Content="•••" FontSize="11" Padding="10,9" Margin="4,0,0,0" ToolTip="Plus d’actions" AutomationProperties.Name="Plus d’actions"/>
        <Popup x:Name="CMenu" PlacementTarget="{Binding ElementName=CPlus}" Placement="Bottom" StaysOpen="False" AllowsTransparency="True">
          <Border Style="{StaticResource MenuBox}"><StackPanel>
            <Button x:Name="CApercu" Style="{StaticResource BtnMenu}" Content="Aperçu d’une page" ToolTip="Voir, analyser et corriger une page locale"/>
            <Button x:Name="CMemoireProjet" Style="{StaticResource BtnMenu}" Content="Mémoire du projet" ToolTip="Gérer les repères du projet"/>
            <Button x:Name="CMiniAgents" Style="{StaticResource BtnMenu}" Content="Agents" ToolTip="Mini-agents, calculs en cours et délégation"/>
            <Button x:Name="CTache" Style="{StaticResource BtnMenu}" Content="Créer une tâche" ToolTip="Ajouter au Suivi une tâche liée à cette discussion"/>
            <Border Height="1" Background="#3A4249" Margin="8,5"/>
            <Button x:Name="CRelire" Style="{StaticResource BtnMenu}" Content="Relire les changements"
                    ToolTip="Faire relire les changements du dossier (git) par une 2e session Qwen à contexte neuf, en lecture seule. Ses remarques sont ensuite envoyées à Qwen pour correction."/>
            <Button x:Name="CRelireClaude" Style="{StaticResource BtnMenu}" Content="Faire relire par Claude"
                    ToolTip="Même relecture, faite par Claude avec ton compte Anthropic : plus sûre, surtout pour la sécurité. Les changements lui sont envoyés et cela compte dans ton forfait."/>
            <CheckBox x:Name="CRelireAuto" Style="{StaticResource Switch}" Content="Relecture auto" Margin="12,7"
                      ToolTip="Après chaque réponse où Qwen a modifié des fichiers, lancer la relecture automatiquement (une fois par demande)."/>
            <Button x:Name="CRevenir" Style="{StaticResource BtnMenu}" Content="Restaurer les fichiers" IsEnabled="False"
                    ToolTip="Remettre les fichiers du dossier comme sur la photo (git) prise au début de la conversation. L'état actuel est d'abord gardé dans une autre photo, pour pouvoir annuler."/>
            <Button x:Name="CExporter" Style="{StaticResource BtnMenu}" Content="Exporter" ToolTip="Enregistrer toute la conversation dans un fichier Markdown (.md)"/>
            <Border Height="1" Background="#3A4249" Margin="8,5"/>
            <Button x:Name="CFin" Style="{StaticResource BtnMenu}" Content="Fermer la discussion" Foreground="#F08A84"
                    ToolTip="Arrête Qwen dans cette discussion. Elle reste dans la liste de gauche."/>
          </StackPanel></Border>
        </Popup>
      </StackPanel>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="CTitre" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" FontFamily="Segoe UI Variable Display, Segoe UI"/>
        <TextBlock x:Name="CSous" Visibility="Collapsed"/>
      </StackPanel>
    </DockPanel>
    <Grid Grid.Row="1">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition x:Name="CAtelierCol" Width="Auto"/></Grid.ColumnDefinitions>
    <Border x:Name="CAtelier" Grid.Column="1" Margin="10,0,0,0" Background="#101316" Visibility="Collapsed"/>
    <Border>
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <DockPanel x:Name="CFindBox" Visibility="Collapsed" Margin="12,10,12,4">
          <Button DockPanel.Dock="Right" x:Name="CFindClose" Content="Fermer" Style="{StaticResource Btn}" Margin="6,0,0,0" Padding="10,6" ToolTip="Échap"/>
          <Button DockPanel.Dock="Right" x:Name="CFindNext" Content="↓" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message suivant (Entrée)"/>
          <Button DockPanel.Dock="Right" x:Name="CFindPrev" Content="↑" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message précédent (Maj+Entrée)"/>
          <TextBlock DockPanel.Dock="Right" x:Name="CFindCount" Text="Entrée" Style="{StaticResource ConsoleTag}" Margin="12,0,6,0" VerticalAlignment="Center"/>
          <TextBox x:Name="CFindInput" Style="{StaticResource HubField}" MaxLength="240" AutomationProperties.Name="Mot à rechercher dans les messages" ToolTip="Entrée pour rechercher dans les messages chargés"/>
        </DockPanel>
        <ScrollViewer Grid.Row="1" x:Name="CDefil" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="20,14,14,14">
          <StackPanel MaxWidth="900">
            <StackPanel x:Name="CFil"/>
          </StackPanel>
        </ScrollViewer>
            <Border Grid.Row="1" x:Name="CStarter" Visibility="Collapsed" MaxWidth="640" Margin="20" HorizontalAlignment="Center" VerticalAlignment="Center">
              <StackPanel>
                <TextBlock x:Name="CWelcome" FontSize="24" FontWeight="SemiBold" FontFamily="Segoe UI Variable Display, Segoe UI" TextAlignment="Center" TextWrapping="Wrap"/>
                <TextBlock x:Name="CWelcomeNote" Foreground="#98A3AC" FontSize="13" TextAlignment="Center" TextWrapping="Wrap" Margin="0,8,0,0"/>
                <WrapPanel Margin="0,20,0,0" HorizontalAlignment="Center" ToolTip="Mettre cette demande dans le message, sans l’envoyer">
                  <Button x:Name="CPlan" Content="Préparer un plan" Tag="Propose un plan en étapes, sans modifier les fichiers, pour " Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                  <Button x:Name="CInspect" Content="Relire le code" Tag="Relis le code sans le modifier. Indique les problèmes les plus importants, avec les fichiers et les lignes concernés." Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                  <Button x:Name="CExplain" Content="Explorer le projet" Tag="Explique la structure de ce projet, ses points d’entrée et les liens entre ses principaux modules." Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                </WrapPanel>
                <StackPanel x:Name="CTuto" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0" Visibility="Collapsed">
                  <Button x:Name="CTutoVoir" Style="{StaticResource BtnAccent}" Content="▶  Voir le tuto vidéo" Margin="0" ToolTip="Moins de deux minutes. À revoir quand tu veux depuis les Réglages."/>
                  <Button x:Name="CTutoNon" Style="{StaticResource BtnNu}" Content="Masquer" Margin="6,0,0,0"/>
                </StackPanel>
              </StackPanel>
            </Border>
      </Grid>
    </Border>
    </Grid>
    <Border Grid.Row="2" MaxWidth="900" Margin="0,10,0,0" Background="#16191C" BorderThickness="1" CornerRadius="14" Padding="10,8,10,8">
      <Border.Style>
        <Style TargetType="Border">
          <Setter Property="BorderBrush" Value="#262C31"/>
          <Style.Triggers>
            <Trigger Property="IsKeyboardFocusWithin" Value="True">
              <Setter Property="BorderBrush" Value="#3A4249"/>
            </Trigger>
          </Style.Triggers>
        </Style>
      </Border.Style>
      <StackPanel>
        <WrapPanel x:Name="CImages" Visibility="Collapsed" Margin="4,4,0,2"/>
        <Grid>
          <TextBox x:Name="CSaisie" AutomationProperties.Name="Message à envoyer" AcceptsReturn="True" TextWrapping="Wrap" MinHeight="46" MaxHeight="210" VerticalScrollBarVisibility="Auto"
                   Background="Transparent" BorderThickness="0" Foreground="#E9EDF0" CaretBrush="White" FontSize="14" Padding="4,8,2,4"/>
          <TextBlock x:Name="CBrouillonVide" Text="Écris à Qwen…" Foreground="#98A3AC" Margin="8,9,0,0" IsHitTestVisible="False">
            <TextBlock.Style>
              <Style TargetType="TextBlock">
                <Setter Property="Visibility" Value="Collapsed"/>
                <Style.Triggers>
                  <DataTrigger Binding="{Binding Text, ElementName=CSaisie}" Value="">
                    <Setter Property="Visibility" Value="Visible"/>
                  </DataTrigger>
                </Style.Triggers>
              </Style>
            </TextBlock.Style>
          </TextBlock>
        </Grid>
        <TextBlock x:Name="CAide" Text="" FontSize="12" Foreground="#E0B15A" TextWrapping="Wrap" Margin="8,0,0,6">
          <TextBlock.Style>
            <Style TargetType="TextBlock">
              <Style.Triggers><Trigger Property="Text" Value=""><Setter Property="Visibility" Value="Collapsed"/></Trigger></Style.Triggers>
            </Style>
          </TextBlock.Style>
        </TextBlock>
        <!-- Les choix qui comptent, sous le message : dossier, autorisations, modèle, vitesse. -->
        <DockPanel LastChildFill="False">
          <StackPanel x:Name="CWriteButtons" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <StackPanel x:Name="CMesure" Orientation="Horizontal" Visibility="Collapsed" Background="Transparent" Margin="0,0,8,0" VerticalAlignment="Center">
              <ProgressBar x:Name="CJaugeContexte" Style="{StaticResource Bar}" Width="40" Margin="0,1,7,0" VerticalAlignment="Center" AutomationProperties.Name="Mémoire de la discussion utilisée"/>
              <TextBlock x:Name="CContexte" Style="{StaticResource ConsoleTag}" VerticalAlignment="Center"/>
            </StackPanel>
            <Button x:Name="CModele" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0,0,2,0" AutomationProperties.Name="Modèle">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="CModeleNom" MaxWidth="170" TextTrimming="CharacterEllipsis" FontSize="13"/>
                <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#98A3AC" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Button>
            <Button x:Name="CRapide" Style="{StaticResource BtnNu}" Content="Normal" FontSize="13" Padding="8,6" Margin="0" AutomationProperties.Name="Vitesse de réflexion"/>
            <Button x:Name="CStop" Style="{StaticResource BtnDanger}" Content="Arrêter" Padding="13,8" Margin="8,0,0,0" Visibility="Collapsed" ToolTip="Arrêter la réponse (Échap)"/>
            <Button x:Name="CEnvoyer" Style="{StaticResource BtnAccent}" Content="Envoyer" Padding="13,8" Margin="8,0,0,0" ToolTip="Entrée pour envoyer. Maj+Entrée pour une nouvelle ligne."/>
          </StackPanel>
          <Button x:Name="CAjouter" Style="{StaticResource BtnNu}" Padding="9,8" Margin="0,0,2,0" ToolTip="Ajouter une image, une capture, l’accès web" AutomationProperties.Name="Ajouter">
            <Path Data="M6.5 0 V13 M0 6.5 H13" Stroke="#C6CED4" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          </Button>
          <Button x:Name="CProjet" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0,0,2,0" AutomationProperties.Name="Projet">
            <StackPanel Orientation="Horizontal">
              <Path Data="M0.7 2.2 Q0.7 1 1.9 1 H5 L6.7 2.8 H11.6 Q12.8 2.8 12.8 4 V9.8 Q12.8 11 11.6 11 H1.9 Q0.7 11 0.7 9.8 Z" Stroke="#98A3AC" StrokeThickness="1.3" StrokeLineJoin="Round" VerticalAlignment="Center"/>
              <TextBlock x:Name="CProjetNom" MaxWidth="170" TextTrimming="CharacterEllipsis" FontSize="13" Margin="7,0,0,0"/>
              <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#98A3AC" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button x:Name="CPerm" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0" AutomationProperties.Name="Autorisations">
            <StackPanel Orientation="Horizontal">
              <TextBlock x:Name="CPermNom" FontSize="13"/>
              <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#98A3AC" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </DockPanel>
        <Popup x:Name="CMenuChoix" Placement="Top" StaysOpen="False" AllowsTransparency="True">
          <Border Style="{StaticResource MenuBox}" Width="340" Margin="0,0,0,6">
            <ScrollViewer MaxHeight="600" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel x:Name="CChoix" KeyboardNavigation.DirectionalNavigation="Cycle"/>
            </ScrollViewer>
          </Border>
        </Popup>
      </StackPanel>
    </Border>
  </Grid>
  </Grid>
</UserControl>
'@

# ---------- petites briques ----------
$NomsOutils = @{ Bash = 'Commande'; Read = 'Lecture'; Write = 'Écriture'; Edit = 'Modification'; MultiEdit = 'Modifications'
                 mcp__fichiers__lire = 'Lecture de fichier'; mcp__codemode__mini_agents = 'Mini-agents CPU'; mcp__codemode__agent_fond = 'Agent de fond'
                 mcp__codemode__audit = 'Contrôle visuel'; mcp__codemode__capture = 'Capture de page'; mcp__codemode__search = 'Code Mode · Recherche'; mcp__codemode__execute = 'Code Mode · JavaScript'
                 Glob = 'Fichiers'; Grep = 'Recherche'; WebFetch = 'Page web'; WebSearch = 'Recherche web'; TodoWrite = 'Tâches'
                 Task = 'Sous-agent'; Agent = 'Sous-agent'; NotebookEdit = 'Notebook' }
function Get-ResumeOutil([string]$nom, $in) {
    if (-not $in) { return '…' }
    $x = switch -Regex ($nom) {
        '^mcp__fichiers__lire$'          { [string]$in.path + $(if ($in.inside) { "  ›  $($in.inside)" }) + $(if ($in.start_line -gt 1) { "  ·  suite" }) }
        '^mcp__codemode__mini_agents$'   { ($in.roles -join ' + ') + ' · ' + [string]$in.mission }
        '^mcp__codemode__agent_fond$'    { if ($in.mission) { [string]$in.mission } else { 'Lecture des résultats' } }
        '^mcp__codemode__(capture|audit)$'      { [string]$in.url }
        '^mcp__codemode__search$'       { [string]$in.query }
        '^mcp__codemode__execute$'      { [string]$in.code }
        '^Bash$'                       { if ($in.description) { "$($in.command)" } else { [string]$in.command } }
        '^(Read|Write|Edit|MultiEdit)$' { [string]$in.file_path }
        '^NotebookEdit$'               { [string]$in.notebook_path }
        '^(Glob|Grep)$'                { [string]$in.pattern + $(if ($in.path) { "   dans $($in.path)" } else { '' }) }
        '^WebFetch$'                   { [string]$in.url }
        '^WebSearch$'                  { [string]$in.query }
        '^(Task|Agent)$'               { [string]$in.description }
        '^TodoWrite$'                  { "$(@($in.todos).Count) tâches" }
        default                        { ($in | ConvertTo-Json -Compress -Depth 4) }
    }
    $x = (([string]$x) -split "`n")[0].Trim()
    $dos = [string]$script:Chat.Dossier
    if ($dos) {
        $motif = [regex]::Escape($dos.TrimEnd('\')) -replace '\\\\', '[\\/]'
        $x = ($x -ireplace ($motif + '[\\/]'), '') -ireplace $motif, '.'
    }
    if ($x.Length -gt 140) { $x = $x.Substring(0, 137) + '…' }
    return $x
}
function Get-TexteResultat($contenu) {
    if ($null -eq $contenu) { return '' }
    if ($contenu -is [string]) { return $contenu }
    return (@($contenu | ForEach-Object { if ($_.type -eq 'text') { $_.text } elseif ($_.type) { "[$($_.type)]" } else { [string]$_ } }) -join "`n")
}
# la molette au-dessus d'un texte selectionnable fait defiler la conversation (sinon le texte la garde)
function Set-MoletteFil($el) {
    $el.Add_PreviewMouseWheel({ param($s, $ev) $ev.Handled = $true; $d = $script:Chat.Ui.CDefil; $d.ScrollToVerticalOffset($d.VerticalOffset - $ev.Delta) })
}
function New-TexteSelectionnable([string]$t, [string]$couleur = '#E9EDF0', [double]$taille = 14, [string]$police = '') {
    $tb = New-Object Windows.Controls.TextBox
    $tb.Text = $t; $tb.IsReadOnly = $true; $tb.TextWrapping = 'Wrap'; $tb.BorderThickness = 0; $tb.Background = [Windows.Media.Brushes]::Transparent
    $tb.Foreground = Get-Brosse $couleur; $tb.FontSize = $taille; $tb.Padding = '0'; $tb.CaretBrush = [Windows.Media.Brushes]::Transparent
    $tb.SelectionBrush = Get-Brosse '#6FD6BB'
    if ($police) { $tb.FontFamily = $police }
    Set-MoletteFil $tb
    return $tb
}

# ---------- markdown -> document (hub\document.cs) ----------
function ConvertTo-Document([string]$md) { return , [QwenUi.Natif]::Markdown($md) }
# pendant une reponse : seules les lignes nouvelles sont ajoutees au document affiche
function Update-DocumentFlux($b) {
    if (-not $b.flux) { $b.flux = [QwenUi.Natif]::NouveauDocument(); $b.rtb.Document = $b.flux.Document }
    [QwenUi.Natif]::Completer($b.flux, $b.texte)
}

# ---------- elements de la conversation ----------
function Add-AuFil($el) { [void]$script:Chat.Ui.CFil.Children.Add($el) }
# Discussion ouverte mais vide : rien d'écrit, rien de lancé. Le hub en montre toujours une au moins.
function Test-FilVierge {
    $c = $script:Chat
    return [bool](-not $c -or (-not $c.Commence -and -not $c.Occupe -and -not $c.Prep -and -not $c.Proc -and -not @($c.Images).Count -and -not @($c.Fichiers).Count -and -not ($c.Ui -and $c.Ui.CSaisie.Text.Length)))
}
function Add-BulleUtilisateur([string]$t, $images = @(), [int]$nbImages = 0, [string[]]$fichiers = @()) {
    $script:Chat.DernierMessage = $t
    $b = New-Object Windows.Controls.Border
    $b.HorizontalAlignment = 'Right'; $b.MaxWidth = 660; $b.Margin = '70,10,0,10'; $b.Padding = '15,10'; $b.CornerRadius = 14
    $b.Background = Get-Brosse '#20252A'
    $sp = New-Object Windows.Controls.StackPanel
    if (@($images).Count) {
        $wp = New-Object Windows.Controls.WrapPanel; $wp.Margin = '0,0,0,6'
        foreach ($im in @($images)) { [void]$wp.Children.Add((New-VisuelChat $im 280)) }
        [void]$sp.Children.Add($wp)
    } elseif ($nbImages) {
        $n = New-Object Windows.Controls.TextBlock; $n.Text = "🖼  $nbImages image$(if ($nbImages -gt 1) { 's' }) jointe$(if ($nbImages -gt 1) { 's' })"; $n.Foreground = Get-Brosse '#6FD6BB'; $n.Margin = '0,0,0,4'; [void]$sp.Children.Add($n)
    }
    foreach ($n in @($fichiers | Where-Object { $_ })) {
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = "📎  $n"; $tb.Foreground = Get-Brosse '#6FD6BB'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.Margin = '0,0,0,4'; [void]$sp.Children.Add($tb)
    }
    if ($t) { [void]$sp.Children.Add((New-TexteSelectionnable $t '#FFFFFF')) }
    $b.Child = $sp
    $b.Tag = @{ Recherche=((@($t) + @($fichiers | Where-Object { $_ })) -join "`n") }
    $script:Chat.Ui.CStarter.Visibility='Collapsed'
    $script:Chat.Commence = $true
    Add-AuFil $b
}
function New-BlocTexte([string]$texte = '') {
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '0,6,30,6'
    $rtb = New-Object Windows.Controls.RichTextBox
    $rtb.IsReadOnly = $true; $rtb.BorderThickness = 0; $rtb.Background = [Windows.Media.Brushes]::Transparent; $rtb.Padding = '0'
    $rtb.Foreground = Get-Brosse '#E9EDF0'; $rtb.CaretBrush = [Windows.Media.Brushes]::Transparent; $rtb.SelectionBrush = Get-Brosse '#2F8F7A'
    $rtb.IsDocumentEnabled = $true
    Set-MoletteFil $rtb
    [void]$sp.Children.Add($rtb)
    $copie = New-Object Windows.Controls.Button; $copie.Style = $script:Chat.Vue.FindResource('Lien'); $copie.Content = 'Copier'; $copie.Margin = '0,2,0,0'
    $copie.HorizontalAlignment = 'Left'; $copie.Visibility = 'Collapsed'
    $actions = New-Object Windows.Controls.StackPanel
    $actions.Orientation = 'Horizontal'
    $memo = New-Object Windows.Controls.Button; $memo.Style = $script:Chat.Vue.FindResource('Lien')
    $memo.Content = 'Mémoriser'; $memo.Margin = '14,2,0,0'; $memo.Tag = $copie
    [void]$memo.SetBinding([Windows.UIElement]::VisibilityProperty, [Windows.Data.Binding]@{Source=$copie;Path='Visibility'})
    $memo.Add_Click({param($s) Show-AtelierChat 'memory' $s.Tag.Tag.texte.ToString()})
    [void]$actions.Children.Add($copie); [void]$actions.Children.Add($memo); [void]$sp.Children.Add($actions)
    $bloc = @{ type = 'text'; texte = New-Object Text.StringBuilder; el = $sp; rtb = $rtb; copie = $copie; sale = $true }
    [void]$bloc.texte.Append($texte)
    $copie.Tag = $bloc
    $copie.Add_Click({ param($s) [Windows.Clipboard]::SetText($s.Tag.texte.ToString()); $s.Content = 'Copié'; })
    $box = New-Object Windows.Controls.Border
    $box.Margin = '0,5,4,14'
    $box.Child = $sp; $box.Tag = @{ Recherche=$bloc.texte }
    Add-AuFil $box
    return $bloc
}
function New-BlocReflexion {
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '0,4,30,2'
    $h = New-Object Windows.Controls.Button; $h.Style = $script:Chat.Vue.FindResource('Lien'); $h.Content = 'Réflexion…'; $h.HorizontalAlignment = 'Left'
    $corps = New-Object Windows.Controls.Border; $corps.Visibility = 'Collapsed'; $corps.BorderBrush = Get-Brosse '#262C31'; $corps.BorderThickness = '2,0,0,0'
    $corps.Padding = '10,2,0,2'; $corps.Margin = '2,4,0,4'
    $tb = New-TexteSelectionnable '' '#98A3AC' 12.5; $corps.Child = $tb
    [void]$sp.Children.Add($h); [void]$sp.Children.Add($corps)
    $h.Tag = $corps
    $bloc = @{ type = 'thinking'; texte = New-Object Text.StringBuilder; el = $sp; tete = $h; tb = $tb; sale = $true }
    $corps.Tag = $bloc
    $h.Add_Click({ param($s)
        if ($s.Tag.Visibility -eq 'Visible') { $s.Tag.Visibility = 'Collapsed'; return }
        $s.Tag.Child.Text = $s.Tag.Tag.texte.ToString(); $s.Tag.Visibility = 'Visible'
    })
    Add-AuFil $sp
    return $bloc
}
function New-BlocOutil([string]$nom, [string]$id, $entree = $null) {
    $b = New-Object Windows.Controls.Border
    $b.Background = Get-Brosse '#16191C'; $b.BorderBrush = Get-Brosse '#262C31'; $b.BorderThickness = 1; $b.CornerRadius = 8
    if ($nom -eq 'mcp__codemode__mini_agents') { $b.BorderBrush = Get-Brosse '#3A4249'; $b.Background = Get-Brosse '#16191C' }
    $b.Padding = '12,7'; $b.Margin = '0,3,30,3'
    $sp = New-Object Windows.Controls.StackPanel
    $dp = New-Object Windows.Controls.DockPanel; $dp.Background = [Windows.Media.Brushes]::Transparent; $dp.Cursor = 'Hand'
    $dp.ToolTip = 'Cliquer pour voir le détail'
    $etat = New-Object Windows.Controls.TextBlock; $etat.Text = '…'; $etat.Foreground = Get-Brosse $Couleurs.Gris; $etat.Margin = '10,0,0,0'; $etat.FontSize = 12
    [Windows.Controls.DockPanel]::SetDock($etat, 'Right'); [void]$dp.Children.Add($etat)
    $tete = New-Object Windows.Controls.TextBlock; $tete.TextTrimming = 'CharacterEllipsis'; $tete.FontSize = 13
    $r1 = New-Object Windows.Documents.Run($(if ($NomsOutils.ContainsKey($nom)) { $NomsOutils[$nom] } else { $nom })); $r1.FontWeight = 'SemiBold'; $r1.Foreground = Get-Brosse '#C6CED4'
    $r2 = New-Object Windows.Documents.Run('   …'); $r2.Foreground = Get-Brosse '#98A3AC'; $r2.FontFamily = 'Cascadia Mono, Consolas'; $r2.FontSize = 12
    [void]$tete.Inlines.Add($r1); [void]$tete.Inlines.Add($r2)
    [void]$dp.Children.Add($tete)
    $details = New-TexteSelectionnable '' '#98A3AC' 12 'Cascadia Mono, Consolas'
    $details.Visibility = 'Collapsed'; $details.Margin = '0,8,0,2'; $details.MaxHeight = 320; $details.VerticalScrollBarVisibility = 'Auto'
    [void]$sp.Children.Add($dp); [void]$sp.Children.Add($details)
    $b.Child = $sp
    $outil = @{ nom = $nom; id = $id; entree = $entree; resultat = $null; erreur = $false; el = $b; resume = $r2; etat = $etat; details = $details }
    $dp.Tag = $outil
    $dp.Add_MouseLeftButtonUp({ param($s, $ev)
        $o = $s.Tag; $o.details.Visibility = $(if ($o.details.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }); Update-DetailsOutil $o })
    Add-AuFil $b
    if ($entree) { Set-EntreeOutil $outil $entree }
    $script:Chat.Outils[$id] = $outil
    return $outil
}
function Set-EntreeOutil($o, $entree) { $o.entree = $entree; $o.resume.Text = '   ' + (Get-ResumeOutil $o.nom $entree) }
function Set-ResultatOutil($o, $res, [bool]$err) {
    $o.resultat = $res; $o.erreur = $err
    $o.etat.Text = $(if ($err) { 'erreur' } else { 'ok' }); $o.etat.Foreground = Get-Brosse $(if ($err) { $Couleurs.Rouge } else { $Couleurs.Vert })
    if ($err) { $o.el.BorderBrush = Get-Brosse '#4A2E2F' }
    if ($o.details.Visibility -eq 'Visible') { Update-DetailsOutil $o }
}
function Update-DetailsOutil($o) {
    $e = if ($o.entree) { if ($o.nom -eq 'Bash') { [string]$o.entree.command } elseif ($o.nom -eq 'Write') { "$($o.entree.file_path)`n`n$($o.entree.content)" }
                          elseif ($o.nom -eq 'Edit') { "$($o.entree.file_path)`n`n- $($o.entree.old_string)`n+ $($o.entree.new_string)" }
                          else { $o.entree | ConvertTo-Json -Depth 6 } } else { '' }
    $r = [string]$o.resultat
    if ($r.Length -gt 8000) { $r = $r.Substring(0, 8000) + "`n… (tronqué)" }
    if ($e.Length -gt 6000) { $e = $e.Substring(0, 6000) + "`n… (tronqué)" }
    $o.details.Text = $e + $(if ($null -ne $o.resultat) { "`n`n── résultat ──`n" + $r } else { '' })
}
function Add-Note([string]$t, [string]$couleur = '#98A3AC') {
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $t; $tb.Foreground = Get-Brosse $couleur; $tb.FontSize = 12; $tb.Margin = '0,4,0,10'; $tb.TextWrapping = 'Wrap'
    Add-AuFil $tb
    return $tb
}
function Add-Erreur([string]$t) {
    $script:Chat.Ui.CStarter.Visibility = 'Collapsed'
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#2A1B1C'; $b.BorderBrush = Get-Brosse '#4A2E2F'; $b.BorderThickness = 1
    $b.CornerRadius = 10; $b.Padding = '13,9'; $b.Margin = '0,6,30,8'
    $b.Child = New-TexteSelectionnable $t '#F08A84' 13
    Add-AuFil $b
}
function Add-CartePermission($req) {
    $c = $script:Chat
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#272117'; $b.BorderBrush = Get-Brosse '#4A3F28'; $b.BorderThickness = 1
    $b.CornerRadius = 12; $b.Padding = '14,11'; $b.Margin = '0,6,30,8'
    $sp = New-Object Windows.Controls.StackPanel
    $nom = [string]$req.request.tool_name
    $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#E0B15A'; $t.FontWeight = 'SemiBold'
    $t.Text = "Qwen demande l'autorisation : $(if ($NomsOutils.ContainsKey($nom)) { $NomsOutils[$nom] } else { $nom })"
    [void]$sp.Children.Add($t)
    $det = if ($nom -eq 'Bash') { [string]$req.request.input.command } elseif ($req.request.input.file_path) { [string]$req.request.input.file_path } else { $req.request.input | ConvertTo-Json -Compress -Depth 4 }
    if ($det.Length -gt 1500) { $det = $det.Substring(0, 1500) + '…' }
    $d = New-TexteSelectionnable $det '#E9EDF0' 12.5 'Cascadia Mono, Consolas'; $d.Margin = '0,6,0,10'
    [void]$sp.Children.Add($d)
    $wp = New-Object Windows.Controls.WrapPanel
    $choix = @(, @('Autoriser', 'oui', 'BtnAccent'))
    if (@($req.request.permission_suggestions).Count) { $choix += , @("Toujours (jusqu'à la fin)", 'toujours', 'Btn') }
    $choix += , @('Refuser', 'non', 'BtnDanger')
    $carte = @{ req = $req; panneau = $wp; el = $b }
    foreach ($x in $choix) {
        $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource($x[2]); $bt.Content = $x[0]; $bt.Padding = '13,6'
        $bt.Tag = @{ carte = $carte; rep = $x[1] }
        $bt.Add_Click({ param($s) Send-ReponsePermission $s.Tag.carte $s.Tag.rep })
        [void]$wp.Children.Add($bt)
    }
    [void]$sp.Children.Add($wp)
    $b.Child = $sp
    Add-AuFil $b
    $c.Attente += , $carte
    Set-ChatEtat 'Attend ta réponse' 'Jaune' $true
    if (!$ModeTest -and !(Test-FilVisible)) { Send-Notif 'Qwen attend ta permission' "$nom : $(if ($det.Length -gt 90) { $det.Substring(0, 90) + '…' } else { $det })" }
}
function Send-ReponsePermission($carte, [string]$rep) {
    $c = $script:Chat
    $r = $carte.req
    $reponse = if ($rep -eq 'non') { @{ behavior = 'deny'; message = "L'utilisateur a refusé cette action." } }
               else { $x = @{ behavior = 'allow'; updatedInput = $r.request.input }; if ($rep -eq 'toujours') { $x.updatedPermissions = @($r.request.permission_suggestions) }; $x }
    if (-not (Send-VersClaude @{ type = 'control_response'; response = @{ subtype = 'success'; request_id = $r.request_id; response = $reponse } })) {
        Add-Erreur "Réponse non transmise. Vérifie la connexion avant de réessayer."
        return
    }
    $carte.panneau.Children.Clear()
    $t = New-Object Windows.Controls.TextBlock; $t.Text = @{ oui = 'Autorisé'; toujours = 'Autorisé pour le reste de la conversation'; non = 'Refusé' }[$rep]
    $t.Foreground = Get-Brosse $(if ($rep -eq 'non') { $Couleurs.Rouge } else { $Couleurs.Vert }); [void]$carte.panneau.Children.Add($t)
    $carte.el.BorderBrush = Get-Brosse '#262C31'
    $c.Attente = @($c.Attente | Where-Object { $_ -ne $carte })
    if ($c.Occupe) { Set-ChatEtat 'Qwen travaille…' 'Violet' $true }
}

# ---------- etat ----------
$script:AnimChat = New-Object Windows.Media.Animation.DoubleAnimation(1.0, 0.25, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(650)))
$script:AnimChat.AutoReverse = $true; $script:AnimChat.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
function Test-FilVisible {
    return ($script:Win.IsVisible -and $script:Ui.ChatHost.IsVisible -and $script:Win.IsActive -and $script:Win.WindowState -ne 'Minimized')
}
function Update-RailChat {
    $c = $script:Chat
    $rail = $script:Ui.RailChat
    $cle = if (Test-FilVierge) { '' } else { "$($c.SessionId)|$($c.Dossier)|$($c.Commence)" }
    if ($script:CleRail -ne $cle) { $script:CleRail = $cle; if ($c) { $c.RailSignature = '' }; Update-Conversations -Force }   # sa place dans la liste change
    if (!$cle) { $rail.Visibility = 'Collapsed'; $script:Ui.RailChatState.Text = ''; Update-IconeHub; return }
    $titre = $c.Ui.CTitre.Text
    $etat = $c.Ui.CEtat.Text
    $encre = $c.Ui.CDot.Fill
    if ($c.Attente.Count) { $etat = 'Accord demandé'; $encre = Get-Brosse '#E0B15A' }
    elseif ($c.NonLu -and !$c.Occupe -and $etat -eq 'Prêt') { $etat = 'Nouvelle réponse'; $encre = Get-Brosse '#6FD6BB' }
    elseif (!$c.Occupe -and !$c.Prep -and $etat -eq 'Prêt' -and ($c.Ui.CSaisie.Text.Length -or $c.Images.Count -or $c.Fichiers.Count)) { $etat = 'Brouillon' }
    $active = $script:Ui.ChatHost.Visibility -eq 'Visible'
    $signature = "$titre|$etat|$encre|$active|$($c.Dossier)"
    if ($c.RailSignature -eq $signature) { return }
    $c.RailSignature = $signature
    Update-IconeHub
    $script:Ui.RailChatDot.Fill = $encre
    $script:Ui.RailChatTitle.Text = $titre
    $script:Ui.RailChatState.Text = $etat
    $script:Ui.RailChatState.Foreground = $encre
    $script:Ui.RailChatPoint.Fill = $encre
    $script:Ui.RailChatState.Visibility = if ($etat -in '', 'Prêt') { 'Collapsed' } else { 'Visible' }
    $rail.Background = Get-Brosse $(if ($active) { '#20252A' } else { '#00000000' })
    $rail.ToolTip = "Revenir à la discussion   ·   Ctrl+0" + [Environment]::NewLine + $titre + [Environment]::NewLine + $etat + [Environment]::NewLine + $c.Dossier
    [Windows.Automation.AutomationProperties]::SetName($rail,"Discussion, $titre, $etat")
    $rail.Visibility = 'Visible'
}

function Set-ChatEtat([string]$texte, [string]$couleur = 'Gris', [bool]$pulse = $false) {
    $c = $script:Chat
    $c.Ui.CEtat.Text = $texte; $c.Ui.CDot.Fill = Get-Brosse $Couleurs[$couleur]
    foreach ($n in 'CEtat', 'CDot') { $c.Ui[$n].Visibility = $(if ($texte) { 'Visible' } else { 'Collapsed' }) }
    Update-RailChat
    if ($pulse -ne $c.Pulse) { $c.Ui.CDot.BeginAnimation([Windows.UIElement]::OpacityProperty, $(if ($pulse) { $script:AnimChat } else { $null })); $c.Pulse = $pulse }
}
function Set-ChatOccupe([bool]$o) {
    $c = $script:Chat; $c.Occupe = $o
    if ($o) { Start-SuiviTour } else { Complete-SuiviTour }   # modifications.ps1 : le dossier avant et après la réponse
    $c.Ui.CStop.Visibility = $(if ($o) { 'Visible' } else { 'Collapsed' })
    if (-not $o) { Set-ChatPret }
    Update-ChoixChat
}
function Set-ChatPret {
    $n = [int]$script:Chat.Fond
    if ($n -gt 0) { Set-ChatEtat "Prêt · $n tâche$(if ($n -gt 1) { 's' }) en fond" 'Vert' } else { Set-ChatEtat 'Prêt' 'Vert' }
}
function Update-ChatSous {
    $c = $script:Chat
    $nd = [IO.Path]::GetFileName(([string]$c.Dossier).TrimEnd('\')); $morceaux = @($(if ($nd) { $nd } else { $c.Dossier }))
    if ($c.Desc) { $morceaux += $c.Desc.modele; $morceaux += $Permissions[[string]$c.Desc.permissions].court }
    if ($c.Desc) {
        $morceaux += $(if ($c.Desc.vision) { 'vision active' } else { 'vision inactive' })
        $morceaux += $(if ($c.Desc.tools) { 'outils actifs' } else { 'outils inactifs' })
        if ($c.Desc.codeMode) { $morceaux += 'Code Mode' }
        if ($c.Desc.env.HUB_MINI_AUTO -eq '1') { $morceaux += 'Agents auto' }
    }
    if ($c.Vitesse) { $morceaux += ('{0:N0} tok/s' -f $c.Vitesse) }
    $c.Ui.CSous.Text = ($morceaux | Where-Object { $_ }) -join '  ·  '
    $c.Ui.CEtat.ToolTip = $c.Ui.CTitre.ToolTip = "$($c.Ui.CTitre.Text)`n$($c.Ui.CSous.Text)"   # la technique : au survol
    Update-ChatRessources
}

function Update-ChatRessources {
    $c = $script:Chat
    $e = $Sync.Etat
    $fr = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $ctx = if ([int]$e.NCtx -gt 0) { [int]$e.NCtx } else { [int]$c.Desc.contexte }
    $mesure = $ctx -gt 0 -and $null -ne $c.Memoire
    $c.Ui.CMesure.Visibility = if ($mesure) { 'Visible' } else { 'Collapsed' }
    if (-not $mesure) { return }
    $part = [math]::Min(1.0, [math]::Max(0.0, $c.Memoire / $ctx))
    $jauge = $c.Ui.CJaugeContexte
    $jauge.Maximum = 1; $jauge.Value = $part
    $c.Ui.CContexte.Text = '{0:N0} %' -f (100 * $part)
    $eleve = $part -ge 0.9
    if ($c.ContexteEleve -ne $eleve) {
        $jauge.Foreground = Get-Brosse $(if ($eleve) { '#E0B15A' } else { '#6FD6BB' })
        $c.ContexteEleve = $eleve
    }
    # les mesures du PC restent au survol
    $n = { param($v, $forme) if ($null -ne $v) { [string]::Format($fr, $forme, $v) } else { '—' } }
    $aide = "Mémoire de la discussion : $(([long]$c.Memoire).ToString('N0', $fr)) jetons sur $($ctx.ToString('N0', $fr))"
    if ($c.Vitesse) { $aide += "`nVitesse : " + (& $n $c.Vitesse '{0:N0} jetons par seconde') }
    $aide += "`nProcesseur : $(& $n $e.Cpu '{0:N0} %')"
    if ($e.Ram.Total -gt 0) { $aide += [string]::Format($fr, "`nRAM : {0:N1} / {1:N1} Go", (($e.Ram.Total - $e.Ram.Libre) / 1GB), ($e.Ram.Total / 1GB)) }
    $aide += "`nCarte graphique : $(& $n $e.GpuUtil '{0:N0} %')" + $(if ($null -ne $e.GpuTemp) { ", $($e.GpuTemp) °C" })
    if ($e.VramTotal -gt 0 -and $null -ne $e.VramUsed) { $aide += [string]::Format($fr, ", {0:N1} / {1:N1} Go", ($e.VramUsed / 1024), ($e.VramTotal / 1024)) }
    if ($c.Ui.CMesure.ToolTip -ne $aide) { $c.Ui.CMesure.ToolTip = $aide }
}

# ---------- choix sous le message : projet, autorisations, modèle, ajouts ----------
# Un seul menu, rempli à l'ouverture. Une ligne : @{ texte; detail; coche; rouge; inactif; action; valeur }, @{ titre } ou @{ trait }.
$script:BoutonChoix = $null
function Open-MenuChoix($bouton, [object[]]$lignes) {
    $c = $script:Chat; $menu = $c.Ui.CMenuChoix
    $quand = $script:MenusFermes['CMenuChoix']
    if ($script:BoutonChoix -eq $bouton -and $null -ne $quand -and [Math]::Abs([Environment]::TickCount - $quand) -le 250) { return }   # 2e clic : referme
    $script:BoutonChoix = $bouton
    $c.Ui.CChoix.Children.Clear(); $cible = $null
    foreach ($l in $lignes) {
        if ($l.trait) { $x = New-Object Windows.Controls.Border; $x.Height = 1; $x.Background = Get-Brosse '#3A4249'; $x.Margin = '8,5'; [void]$c.Ui.CChoix.Children.Add($x); continue }
        if ($l.titre) { $x = New-Object Windows.Controls.TextBlock; $x.Text = $l.titre; $x.FontSize = 12; $x.Foreground = Get-Brosse '#98A3AC'; $x.Margin = '12,6,12,4'; [void]$c.Ui.CChoix.Children.Add($x); continue }
        $b = New-Object Windows.Controls.Button; $b.Style = $c.Vue.FindResource('BtnMenu'); $b.Padding = '10,8'; $b.Tag = $l; $b.IsEnabled = -not $l.inactif
        $d = New-Object Windows.Controls.DockPanel
        $m = New-Object Windows.Controls.TextBlock; $m.Text = $(if ($l.coche) { '✓' } else { '' }); $m.Width = 20; $m.Foreground = Get-Brosse '#6FD6BB'
        $s = New-Object Windows.Controls.StackPanel
        $t = New-Object Windows.Controls.TextBlock; $t.Text = $l.texte; $t.FontSize = 13; $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = Get-Brosse $(if ($l.rouge) { '#F08A84' } else { '#E9EDF0' }); [void]$s.Children.Add($t)
        if ($l.detail) { $t = New-Object Windows.Controls.TextBlock; $t.Text = $l.detail; $t.FontSize = 12; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#98A3AC'; $t.Margin = '0,2,0,0'; [void]$s.Children.Add($t) }
        [void]$d.Children.Add($m); [void]$d.Children.Add($s); $b.Content = $d
        [Windows.Automation.AutomationProperties]::SetName($b, [string]$l.texte)
        $b.Add_Click({ param($src) $l = $src.Tag; $script:Chat.Ui.CMenuChoix.IsOpen = $false; [void]$script:Chat.Ui.CSaisie.Focus(); & $l.action $l.valeur })
        [void]$c.Ui.CChoix.Children.Add($b)
        if ($l.coche -or -not $cible) { $cible = $b }
    }
    $menu.PlacementTarget = $bouton
    $menu.IsOpen = $true
    if ($cible) { [void]$cible.Focus() }
}
function Get-LignesProjet {
    $c = $script:Chat
    if ($c.Commence) { @{ titre = 'Nouvelle discussion dans…' } }
    foreach ($d in $script:P.dossiers) { @{ texte = (Get-NomProjet $d); detail = $d; coche = ($d -eq $c.Dossier -and -not $c.Commence); valeur = $d; action = { param($v) Set-ProjetChat $v } } }
    @{ texte = 'Choisir un autre dossier…'; action = { $d = Select-DossierProjet; if ($d) { Set-ProjetChat $d } } }
    @{ trait = $true }
    @{ texte = 'Options du projet…'; detail = 'Consignes, avancement, réglages retenus'; action = { Select-PageHub 'claude' -Options } }
}
function Get-LignesPermission {
    foreach ($k in $Permissions.Keys) { $x = $Permissions[$k]; @{ texte = $x.court; detail = $x.desc; rouge = $x.rouge; coche = ($k -eq $script:P.permissions); valeur = $k; action = { param($v) $RbPerm[$v].IsChecked = $true } } }
}
function Get-LignesModele {
    foreach ($k in $Modeles.Keys) { if ($RbModele.ContainsKey($k)) { @{ texte = $Modeles[$k].nom; coche = ($k -eq $script:P.modele); valeur = $k; action = { param($v) $RbModele[$v].IsChecked = $true } } } }
    @{ trait = $true }
    @{ texte = 'Ajouter un modèle…'; detail = 'Conseillés pour ce PC, téléchargement automatique'; action = { Start-AjoutHub } }
    @{ texte = 'Mémoire et réglages de Qwen…'; detail = "Contexte $($Contextes[[string]$script:P.contexte].court), réflexion, arrêt automatique"; action = { Select-PageHub 'serveur' } }
}
function Get-LignesAjout {
    @{ texte = 'Joindre des fichiers…'; detail = 'Image, PDF, Word, Excel, PowerPoint, ZIP, RAR, vidéo, audio… Tu peux aussi les glisser ici ou les coller'; action = { Select-FichiersChat } }
    @{ texte = 'Capturer une zone de l''écran'; action = { Start-CaptureChat } }
    @{ trait = $true }
    @{ texte = 'Accès web'; detail = $(if ($Ui.CbWeb.IsEnabled) { 'Qwen peut lire des pages web' } else { 'Les outils de ce modèle sont coupés (Labo)' }); coche = [bool]$Ui.CbWeb.IsChecked; inactif = -not $Ui.CbWeb.IsEnabled
       action = { $script:P.web = -not $script:P.web; $Ui.CbWeb.IsChecked = $script:P.web; Save-Prefs; Update-ChoixChat } }
}
# Réglages avec lesquels la session en cours a été préparée : s'ils ont changé, elle est relancée au message suivant (même discussion).
function Get-SignatureReglages { return "$($script:P.modele)|$($script:P.contexte)|$($script:P.reflexion)|$($script:P.permissions)|$($script:P.web)" }
function Test-ReglagesPerimes {
    $c = $script:Chat
    return [bool]($c -and ($c.Proc -or $c.Prep) -and $c.Reglages -and $c.Dossier -eq $script:P.dossiers[0] -and $c.Reglages -ne (Get-SignatureReglages))
}
function Update-ChoixChat {
    $c = $script:Chat
    if (-not $c -or -not $c.Vue -or -not $c.Dossier) { return }
    $c.Ui.CProjetNom.Text = Get-NomProjet $c.Dossier
    $c.Ui.CProjet.ToolTip = "Projet : $($c.Dossier)"
    $pe = $Permissions[[string]$script:P.permissions]
    $c.Ui.CPermNom.Text = $pe.court
    $c.Ui.CPerm.Foreground = Get-Brosse $(if ($pe.rouge) { '#F08A84' } else { '#98A3AC' })
    $c.Ui.CPerm.ToolTip = "Autorisations : $($pe.desc)"
    $nom = if ($Modeles[[string]$script:P.modele]) { $Modeles[[string]$script:P.modele].nom } else { 'Aucun modèle' }
    $c.Ui.CModeleNom.Text = $nom
    $c.Ui.CModele.ToolTip = "Modèle : $nom"
    if ($c.EnAttente) { return }   # « Envoi dès que Qwen sera prêt » est affiché
    $c.Ui.CAide.Text = if (-not (Test-ReglagesPerimes)) { '' }
        else {
            $a = $c.Reglages -split '\|'
            $(if ($c.Occupe) { 'Nouveaux réglages : appliqués quand Qwen aura fini, à ton message suivant' } else { 'Nouveaux réglages : appliqués à ton prochain message' }) +
                $(if ($a[0] -ne $script:P.modele -or $a[1] -ne $script:P.contexte) { " (Qwen redémarre, environ $DelaiQwen)." } else { '.' })
        }
}
# Accueil d'une discussion vide
function Update-AccueilChat {
    $c = $script:Chat; $e = $Sync.Etat
    $c.Ui.CWelcome.Text = "Que fait-on dans $(Get-NomProjet $c.Dossier) ?"
    $c.Ui.CWelcomeNote.Text = if ($c.Prep -or $c.Proc -or $e.Props -or $e.Starting) { '' }
        elseif (-not $Modeles.Count) { 'Aucun modèle installé. Clique sur « Aucun modèle » sous la zone de message, puis « Ajouter un modèle… ».' }
        else { "Qwen est arrêté. Il démarre tout seul dès que tu commences à écrire (environ $DelaiQwen avant sa première réponse)." }
    $c.Ui.CWelcomeNote.Visibility = $(if ($c.Ui.CWelcomeNote.Text) { 'Visible' } else { 'Collapsed' })
    $c.Ui.CTuto.Visibility = $(if (-not $HP.tutoVu -and (Test-Path -LiteralPath $TutoVideo)) { 'Visible' } else { 'Collapsed' })
}
function Set-ProjetChat([string]$d) {
    if ($script:Chat.Commence) { Open-Discussion $d ''; return }
    Set-DossierActif $d
    [void]$script:Chat.Ui.CSaisie.Focus()
}
# Le projet actif a changé : une discussion pas encore commencée le suit, avec son brouillon.
function Sync-ProjetChat {
    $c = $script:Chat
    if (-not $c -or -not $c.Vue -or $c.Commence -or $c.EnAttente -or $c.Dossier -eq $script:P.dossiers[0]) { return }
    $texte = $c.Ui.CSaisie.Text; $images = @($c.Images); $fichiers = @($c.Fichiers | ForEach-Object { $_.chemin })
    Reset-Chat 'new' ''
    foreach ($i in $images) { if ($i.bmp) { Add-ImageChat $i.bmp $i.chemin } }
    foreach ($f in $fichiers) { Add-FichierChat $f }
    $c.Ui.CSaisie.Text = $texte; $c.Ui.CSaisie.CaretIndex = $texte.Length
}
function Start-CaptureChat {
    if (-not (Test-ModeleImages)) { return }
    [void]$script:Chat.Ui.CSaisie.Focus()
    Show-Toast 'Sélectionne la zone à partager, puis colle la capture ici avec Ctrl+V.'
    try { Start-Process -FilePath 'ms-screenclip:' } catch { Add-Erreur 'Utilise Windows + Maj + S, puis Ctrl+V.' }
}

# ---------- processus Claude Code ----------
function Send-VersClaude($objet) {
    $c = $script:Chat
    if (-not $c.Proc -or $c.Proc.HasExited) { return $false }
    try { $c.Entree.WriteLine(($objet | ConvertTo-Json -Compress -Depth 30)); return $true } catch { return $false }
}
function Format-ArgWin([string]$a) {
    if ($a -and $a -notmatch '[\s"]') { return $a }
    return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
# 1) qwen-claude.ps1 -Action Preparer (cache) : reglages appliques, serveur (re)demarre si besoin, description du lancement
# Lancée dès la première lettre du message (ou à l'envoi) : ouvrir une discussion pour la lire ne démarre rien.
function Start-PreparationAuto {
    $c = $script:Chat
    if ($ModeTest -and -not $script:PreparationEssai) { return }
    if ($c.Proc -or $c.Prep -or $c.EnAttente -or $c.EchecPrep) { return }
    Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' })
}
function Start-PreparationChat([string]$id) {
    $c = $script:Chat
    $c.Reglages = Get-SignatureReglages; $c.EchecPrep = $false
    Start-PhotoSuivi
    $c.FicPrep = Join-Path $ChatPrepDir ("prep-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $c.LogPrep = $c.FicPrep -replace '\.json$', '.log'
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action Preparer -Dossier `"$($c.Dossier)`" -Sortie `"$($c.FicPrep)`" " +
         $(if ($id) { "-Session pick -SessionId $id" } else { '-Session new' })
    try { $c.Prep = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $c.LogPrep }
    catch { Set-EchecPreparationChat "Impossible de préparer la conversation. $($_.Exception.Message)"; return }
    Set-ChatEtat 'Préparation…' 'Jaune' $true
}
# 2) Claude Code en mode flux JSON, entree/sortie branchees sur cette fenetre
function Start-ClaudeChat {
    $c = $script:Chat
    $d = Get-Content -LiteralPath $c.FicPrep -Raw -Encoding UTF8 | ConvertFrom-Json
    Remove-Item -LiteralPath $c.FicPrep, $c.LogPrep -Force -ErrorAction SilentlyContinue
    # Réglage changé pendant la préparation : la session prête a encore l'ancien (une autorisation, par exemple). On la refait.
    if ($c.Reglages -and $c.Dossier -eq $script:P.dossiers[0] -and
        ($c.Reglages -ne (Get-SignatureReglages) -or (-not $ModeTest -and $d.permissions -and $d.permissions -ne $script:P.permissions))) {
        $c.Reprises = 1 + [int]$c.Reprises
        if ($c.Reprises -gt 3) { $c.Reprises = 0; Set-EchecPreparationChat "Les réglages choisis n'ont pas pu être appliqués. Vérifie les autorisations sous le message, puis renvoie-le."; return }
        Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' })
        return
    }
    $c.Reprises = 0
    $c.Desc = $d
    $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}
    $arg = @($d.args) + @('-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--include-partial-messages', '--permission-prompt-tool', 'stdio')
    $psi = New-Object Diagnostics.ProcessStartInfo $d.exe
    $psi.Arguments = ($arg | ForEach-Object { Format-ArgWin ([string]$_) }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.WorkingDirectory = $d.dossier
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -match '^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)') { $psi.EnvironmentVariables.Remove($k) } }
    foreach ($v in $d.env.PSObject.Properties) { $psi.EnvironmentVariables[$v.Name] = [string]$v.Value }   # pas $p : il masquerait les réglages $P
    $c.Proc = [Diagnostics.Process]::Start($psi)
    $c.Entree = New-Object IO.StreamWriter($c.Proc.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false)))
    $c.Entree.AutoFlush = $true
    $c.EnFile = 0
    $c.TSortie = $null; $c.TErr = $null; $c.FinSortie = $false; $c.FinErr = $false; $c.Stderr = New-Object Collections.Generic.List[string]
    $c.ArretVoulu = $false; $c.ArretDemandeA = $null; $c.Fond = 0
    Update-ChatSous
    Set-ChatEtat 'Prêt' 'Vert'
    # photo git du dossier prise par la preparation (qwen-claude.ps1, Save-PhotoProjet) : la 1re de la fenetre sert au bouton "Revenir"
    if ($d.photo -and -not $c.Photo) {
        $c.Photo = $d.photo; $c.Ui.CRevenir.IsEnabled = $true
        $c.Ui.CRevenir.ToolTip = "Remettre les $($d.photo.fichiers) fichiers du dossier comme sur la photo (git) du $($d.photo.date). L'état actuel est d'abord gardé dans une autre photo, pour pouvoir annuler."
    }
    Update-RapideChat   # la reflexion a pu etre desactivee ou reactivee dans les reglages
    if ($HP.rapide) { Send-ReflexionChat }   # avant le 1er message : Claude Code demarre toujours en « Normal »
    if ($c.EnAttente) { Set-AttenteChat $false; Send-MessageChat -ApresPreparation }
}
# ---------- « Rapide » : reflexion courte, message par message ----------
# Claude Code change son plafond de reflexion en cours de session (set_max_thinking_tokens) : ni le serveur ni le cache ne sont
# touches. 0 = Claude Code ne demande plus de reflexion ; le serveur applique alors son propre plafond, court
# ($ReflexionRapide dans qwen-claude.ps1). Mesure 26/12/2026 : 2 fois plus vite sur les questions difficiles, rien sur un gros travail.
function Get-PlafondNormal {
    $n = 0; [void][int]::TryParse([string]$script:Chat.Desc.env.MAX_THINKING_TOKENS, [ref]$n)
    return $n
}
function Send-ReflexionChat {
    $c = $script:Chat
    if (-not $c.Desc -or (Get-PlafondNormal) -le 0) { return }   # reflexion desactivee dans les reglages : rien a changer
    [void](Send-VersClaude @{ type = 'control_request'; request_id = [guid]::NewGuid().ToString()
                              request = @{ subtype = 'set_max_thinking_tokens'; max_thinking_tokens = $(if ($HP.rapide) { 0 } else { Get-PlafondNormal }) } })
}
function Update-RapideChat {
    $b = $script:Chat.Ui.CRapide
    $b.Content = $(if ($HP.rapide) { '⚡ Rapide' } else { 'Normal' })
    $b.Foreground = Get-Brosse $(if ($HP.rapide) { '#6FD6BB' } else { '#C6CED4' })
    $b.ToolTip = $(if ($HP.rapide) { "Rapide : réflexion limitée à ~12 s. Environ 2 fois plus vite sur une question difficile, mais vérifie les calculs.`nPas de gain sur un gros travail. Clique pour revenir à Normal." }
                   else { "Normal : Qwen réfléchit autant qu'il en a besoin (jusqu'à ~2 min par étape). Le plus sûr.`nClique pour passer en Rapide : environ 2 fois plus vite sur une question difficile, avec plus de risques d'erreur." })
    $b.Visibility = $(if ($script:P.reflexion -eq 0) { 'Collapsed' } else { 'Visible' })
}
function Switch-RapideChat {
    $script:HP.rapide = -not $HP.rapide
    Save-HubPrefs; Update-RapideChat; Send-ReflexionChat
}
function Restore-PhotoChat {
    $c = $script:Chat
    if (-not $c.Photo) { return }
    if ($c.Occupe) { [void](Add-Note 'Qwen travaille encore : arrête-le ou attends la fin avant de revenir à la photo.' '#E0B15A'); return }
    $q = [Windows.MessageBox]::Show("Remettre les fichiers de :`n$($c.Dossier)`n`ncomme sur la photo du $($c.Photo.date) ?`n`nL'état actuel est d'abord gardé dans une autre photo (pour annuler). Les fichiers créés depuis restent en place.",
        'Revenir à la photo', 'YesNo', 'Warning')
    if ($q -ne 'Yes') { return }
    $sortie = Join-Path $ChatPrepDir ("restauration-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action Restaurer -Dossier `"$($c.Dossier)`" -Photo $($c.Photo.nom) -Sortie `"$sortie`""
    try { Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -Wait } catch { Add-Erreur "Restauration impossible. $($_.Exception.Message)"; return }
    if (-not (Test-Path -LiteralPath $sortie)) { Add-Erreur 'Restauration impossible (aucune réponse du script).'; return }
    $r = Get-Content -LiteralPath $sortie -Raw -Encoding UTF8 | ConvertFrom-Json
    Remove-Item -LiteralPath $sortie -Force -ErrorAction SilentlyContinue
    if ($r.ok) {
        [void](Add-Note "↩ $($r.message)" '#6FD6BB')
        # Qwen ne voit pas le retour en arriere : on le previent au prochain message
        $c.NoteRestauration = "[Note du HUB : l'utilisateur a remis les fichiers du projet dans l'état de la photo du $($c.Photo.date). Relis les fichiers avant de les modifier : tes changements depuis ont été annulés.]"
    } else { Add-Erreur ([string]$r.message) }
}
function Stop-ClaudeChat {
    $c = $script:Chat
    if (-not $c) { return }
    if ($c.Prep -and -not $c.Prep.HasExited) { try { $c.Prep.Kill() } catch {} }
    $c.Prep = $null
    if ($c.Proc) {
        try { $c.Entree.Close() } catch {}
        try { if (-not $c.Proc.WaitForExit(1500)) { & taskkill.exe /PID $c.Proc.Id /T /F 2>$null | Out-Null } } catch {}
    }
    $c.Proc = $null
    Complete-SuiviTour
    Stop-RelectureChat
}

# ---------- relecteur : 2e session Qwen a contexte neuf, lecture seule (qwen-claude.ps1 -Action Relire) ----------
# Essai du 17/12/2026 (VIDEOTHEQUE) : l'auteur avait laisse 7 bugs qu'un regard neuf sur le diff trouve. La relecture
# auto part a la fin d'une reponse ou Qwen a modifie des fichiers ; la reponse qui corrige ensuite n'en relance pas
# (pas de boucle). Le rapport est affiche puis envoye a Qwen, qui verifie chaque point avant de corriger.
# -Claude : la meme relecture par Claude (compte Anthropic), seulement a la demande : elle sort du PC et compte dans le forfait.
function Set-BoutonsRelecture([bool]$actifs) { foreach ($n in 'CRelire', 'CRelireClaude') { $script:Chat.Ui[$n].IsEnabled = $actifs } }
function Start-RelectureChat([switch]$Auto, [switch]$Claude) {
    $c = $script:Chat
    if ($c.Relecture -and -not $c.Relecture.HasExited) { [void](Add-Note 'Une relecture est déjà en cours.' '#E0B15A'); return }
    if ($c.Occupe) { [void](Add-Note 'Qwen travaille encore : relance la relecture quand il a fini.' '#E0B15A'); return }
    if ($Claude -and -not $HP.claudeOk) {
        if (-not (Confirm-Action "Claude va relire les changements de « $([IO.Path]::GetFileName($c.Dossier)) ».`n`nCes changements, et les fichiers qu'il ouvrira pour vérifier, seront envoyés à Anthropic avec ton compte. Cela compte dans ton forfait.`n`nContinuer ? (question posée une seule fois)")) { return }
        $script:HP.claudeOk = $true; Save-HubPrefs
    }
    $c.RelecteurClaude = [bool]$Claude
    $c.FicRelecture = Join-Path $ChatPrepDir ("relecture-{0}.md" -f [guid]::NewGuid().ToString('N'))
    $c.LogRelecture = $c.FicRelecture -replace '\.md$', '.log'
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action $(if ($Claude) { 'RelireClaude' } else { 'Relire' }) -Dossier `"$($c.Dossier)`" -Sortie `"$($c.FicRelecture)`""
    try { $c.Relecture = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $c.LogRelecture -RedirectStandardError ($c.LogRelecture + '.err') }
    catch { Add-Erreur "Impossible de lancer la relecture. $($_.Exception.Message)"; return }
    $c.RelectureDebut = Get-Date
    Set-BoutonsRelecture $false
    [void](Add-Note "🔎 Relecture$(if ($Auto) { ' automatique' }) lancée : $(if ($Claude) { 'Claude' } else { 'une 2e session Qwen' }), à contexte neuf et en lecture seule, relit les changements du dossier. Compter quelques minutes." '#6FD6BB')
    Set-ChatEtat 'Relecture…' 'Jaune' $true
}
function Stop-RelectureChat {
    $c = $script:Chat
    if ($c -and $c.Relecture -and -not $c.Relecture.HasExited) { & taskkill.exe /PID $c.Relecture.Id /T /F 2>$null | Out-Null }
    if ($c) { $c.Relecture = $null; Set-BoutonsRelecture $true }
}
function Connect-ClaudeRelecture([string]$exe) {
    [void](Add-Note 'Claude Code n''est pas connecté à ton compte Anthropic sur ce PC. Connecte-toi, puis relance « Faire relire par Claude ».' '#E0B15A')
    if (Confirm-Action "Claude Code n'est pas connecté à ton compte sur ce PC.`n`nOuvrir la fenêtre de connexion ? (elle ouvre ton navigateur ; à faire une seule fois)") {
        Start-Process -FilePath $exe -ArgumentList 'auth login'
    }
}
function Complete-RelectureChat {
    $c = $script:Chat
    $c.Relecture = $null; Set-BoutonsRelecture $true
    $s = [int]((Get-Date) - $c.RelectureDebut).TotalSeconds
    $duree = if ($s -ge 60) { '{0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { "$s s" }
    if (-not (Test-Path -LiteralPath $c.FicRelecture)) {
        $log = @($c.LogRelecture, ($c.LogRelecture + '.err')) | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Content -LiteralPath $_ } | Where-Object { $_.Trim() } | Select-Object -Last 6
        if (($log -join "`n") -match 'CLAUDE_NON_CONNECTE\|(.+?)\|') {
            if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
            Connect-ClaudeRelecture $Matches[1]
            return
        }
        Add-Erreur ("La relecture a échoué.`n" + ($log -join "`n"))
        if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
        return
    }
    $rapport = ((Get-Content -LiteralPath $c.FicRelecture -Raw -Encoding UTF8) -replace '(?s)^<!--.*?-->\s*', '').Trim()
    Remove-Item -LiteralPath $c.FicRelecture, $c.LogRelecture, ($c.LogRelecture + '.err') -Force -ErrorAction SilentlyContinue
    if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
    if ($rapport -match 'AUCUN PROBL[EÈ]ME CONFIRM[EÉ]') { [void](Add-Note "🔎 Relecture terminée en $duree : aucun problème confirmé." '#6FD6BB'); return }
    [void](Add-Note "🔎 Rapport $(if ($c.RelecteurClaude) { 'de Claude' } else { 'du relecteur' }) ($duree) :" '#6FD6BB')
    $b = New-BlocTexte $rapport
    $b.rtb.Document = ConvertTo-Document $rapport; $b.copie.Visibility = 'Visible'; $b.sale = $false
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
    if ($c.Ui.CSaisie.Text.Trim() -or $c.EnAttente) {
        [void](Add-Note 'Ton brouillon n''a pas été remplacé : copie le rapport (lien Copier) pour le donner à Qwen.' '#E0B15A'); return
    }
    $c.Ui.CSaisie.Text = "Un relecteur indépendant ($(if ($c.RelecteurClaude) { 'Claude, plus fort que toi en relecture' } else { 'une autre session, à contexte neuf' })) a relu tes changements. Son rapport :`n`n$rapport`n`n" +
        "Pour chaque point : vérifie-le d'abord dans le code. S'il est confirmé, corrige-le et ajoute ou corrige un test qui l'aurait détecté. " +
        "S'il est faux, dis pourquoi en une ligne, sans rien modifier. Relance ensuite TOUS les tests du projet, puis résume : corrigé / rejeté / non vérifié."
    $c.SuiteRelecture = $true
    Send-MessageChat
}

function Get-UsageEntreeChat($usage) {
    if (-not $usage -or $null -eq $usage.input_tokens) { return }
    return @{
        Lus = [long]$usage.input_tokens + [long]$usage.cache_creation_input_tokens
        Repris = [long]$usage.cache_read_input_tokens
        CacheMesure = ($null -ne $usage.cache_read_input_tokens)
    }
}

# ---------- evenements de Claude Code ----------
function Read-EvenementChat($o) {
    $c = $script:Chat
    if ($o.parent_tool_use_id) { return }   # travail d'un sous-agent : seul son outil parent est affiche
    switch ([string]$o.type) {
        'system' {
            switch ([string]$o.subtype) {
                'init' { if ($o.session_id) { $c.SessionId = [string]$o.session_id } }
                'status' { if ($o.status -eq 'requesting') { Set-ChatEtat $(if ($Sync.Etat -and -not $Sync.Etat.Props) { 'Le serveur démarre…' } else { 'Qwen lit…' }) 'Violet' $true } }
                # commande longue passee en arriere-plan : Qwen a rendu la main et sera relance quand elle finira
                'background_tasks_changed' { $c.Fond = @($o.tasks | Where-Object { $_ }).Count; if (-not $c.Occupe -and -not $c.Prep) { Set-ChatPret } }
                'thinking_tokens' { $c.JetonsReflexion = $o.estimated_tokens; Set-ChatEtat (Get-TexteReflexion) $(if ($c.ReflexionAlerte) { 'Jaune' } else { 'Violet' }) $true }
                'compact_boundary' { $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}; [void](Add-Note '— conversation compactée : Qwen garde un résumé de ce qui précède —' '#98A3AC') }
            }
        }
        'stream_event' {
            $ev = $o.event
            switch ([string]$ev.type) {
                'message_start' {
                    if (-not $c.Occupe) { Set-ChatOccupe $true }   # Qwen reprend seul, a la fin d'une tache en arriere-plan
                    Update-BlocsChat
                    $c.Blocs = @{}
                    $u = Get-UsageEntreeChat $ev.message.usage
                    $c.EntreeAppel = if ($u) { $u.Lus + $u.Repris } else { $null }
                    $c.Memoire = $c.EntreeAppel
                    Update-ChatSous
                }
                'content_block_start' {
                    $cb = $ev.content_block
                    switch ([string]$cb.type) {
                        'text'     { $c.Blocs[[int]$ev.index] = New-BlocTexte; Set-ChatEtat 'Qwen écrit…' 'Violet' $true }
                        'thinking' { $c.Blocs[[int]$ev.index] = New-BlocReflexion; $c.ReflexionDebut = Get-Date; $c.ReflexionAlerte = $false; $c.JetonsReflexion = $null }
                        'tool_use' { if (-not $c.Outils.ContainsKey([string]$cb.id)) { [void](New-BlocOutil ([string]$cb.name) ([string]$cb.id)) }; Set-ChatEtat 'Qwen prépare un outil…' 'Violet' $true }
                    }
                }
                'content_block_delta' {
                    $b = $c.Blocs[[int]$ev.index]; if (-not $b) { return }
                    $dl = $ev.delta
                    if ($dl.type -eq 'text_delta') { [void]$b.texte.Append([string]$dl.text); $b.sale = $true }
                    elseif ($dl.type -eq 'thinking_delta') { [void]$b.texte.Append([string]$dl.thinking); $b.sale = $true }
                }
                'content_block_stop' { $b = $c.Blocs[[int]$ev.index]; if ($b) { $b.fini = $true; $b.sale = $true; if ($b.type -eq 'thinking') { $c.ReflexionDebut = $null } } }
                'message_delta' {
                    if ($ev.timings -and $ev.timings.predicted_per_second) { $c.Vitesse = [double]$ev.timings.predicted_per_second }
                    if ($null -ne $c.EntreeAppel -and $null -ne $ev.usage.output_tokens) {
                        $c.Memoire = $c.EntreeAppel + [long]$ev.usage.output_tokens
                    }
                    Update-ChatSous
                }
            }
        }
        'assistant' {
            foreach ($x in @($o.message.content)) {
                if ($x.type -eq 'image') { foreach ($im in @(Get-SourcesChat $x)) { Add-AuFil (New-VisuelChat $im) } }
                if ($x.type -eq 'tool_use') {
                    $id = [string]$x.id
                    if ($c.Outils.ContainsKey($id)) { Set-EntreeOutil $c.Outils[$id] $x.input } else { [void](New-BlocOutil ([string]$x.name) $id $x.input) }
                    Set-ChatEtat "Qwen utilise : $(if ($NomsOutils.ContainsKey([string]$x.name)) { $NomsOutils[[string]$x.name] } else { $x.name })" 'Violet' $true
                }
            }
        }
        'user' {
            foreach ($x in @($o.message.content)) {
                # renvoi du garde-fou de fin (verif-tests.ps1) : Qwen continue au lieu de conclure, on dit pourquoi
                if ($x.type -eq 'text' -and [string]$x.text -match '\[verif-tests\]') {
                    if ([string]$x.text -match 'ÉCHOUENT') { [void](Add-Note '🧪 Garde-fou : les tests du projet échouent, Qwen est renvoyé les corriger avant de conclure.' '#E0B15A') }
                    elseif ([string]$x.text -match 'cas limites') { [void](Add-Note '🧪 Garde-fou : Qwen relit les cas limites de la demande avant de conclure (une fois par message).' '#6FD6BB') }
                    $c.ReflexionDebut = $null
                }
                if ($x.type -eq 'tool_result' -and $c.Outils.ContainsKey([string]$x.tool_use_id)) {
                    # seulement une modification faite : une écriture refusée ou ratée ne déclenche pas de relecture
                    if (-not $x.is_error -and $c.Outils[[string]$x.tool_use_id].nom -in 'Write', 'Edit', 'MultiEdit', 'NotebookEdit') { $c.Modifie = $true }
                    Request-SuiviChat $c.Outils[[string]$x.tool_use_id] ([bool]$x.is_error)
                    $texteRes = Get-TexteResultat $x.content
                    Set-ResultatOutil $c.Outils[[string]$x.tool_use_id] $texteRes ([bool]$x.is_error)
                    Add-VisuelsOutil $c.Outils[[string]$x.tool_use_id] @(Get-SourcesChat $x.content)
                    if ([string]$texteRes -match '^\[\[installer:([a-z]+)\]\]') { Add-CarteLecture $Matches[1] }
                    # refus du surveillant anti-boucle (garde-boucle.ps1) : visible dans le fil, pas seulement dans le détail de l'outil
                    if ([string]$texteRes -match '\[garde-boucle\] Commande refusee \(arret par nom\)') {
                        [void](Add-Note "⛔ Surveillant : Qwen voulait arrêter des programmes par leur nom (ex. tous les python.exe). Commande refusée : il ne peut arrêter que ses propres processus, par PID." '#E0B15A')
                    } elseif ([string]$texteRes -match '\[garde-boucle\]') {
                        [void](Add-Note "⟲ Surveillant anti-boucle : Qwen relançait presque la même commande en boucle. Commande refusée, il doit changer d'approche." '#E0B15A')
                    }
                }
            }
        }
        'control_request' {
            if ($o.request.subtype -eq 'can_use_tool') { Add-CartePermission $o }
            else { [void](Send-VersClaude @{ type = 'control_response'; response = @{ subtype = 'error'; request_id = $o.request_id; error = 'non pris en charge' } }) }
        }
        'result' {
            Update-BlocsChat
            $c.ArretDemandeA = $null; $c.ReflexionDebut = $null
            if ($c.EnFile -gt 0) { $c.EnFile--; $c.Occupe = $true; Set-ChatEtat 'Qwen lit…' 'Violet' $true } else { Set-ChatOccupe $false }
            foreach ($q in @($c.Attente)) { $q.panneau.Children.Clear() }; $c.Attente = @()
            if ($o.subtype -ne 'success' -or $o.is_error) {
                $msg = if ($o.result) { [string]$o.result } elseif ($o.errors) { (@($o.errors) -join "`n") } else { [string]$o.subtype }
                if ($c.Interrompu) { [void](Add-Note 'Arrêté.' '#98A3AC') } else { Add-Erreur "Claude Code : $msg" }
            } else {
                $s = [double]$o.duration_ms / 1000
                $note = $(if ($s -ge 60) { 'terminé en {0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { 'terminé en {0:N0} s' -f $s })
                if ($o.num_turns -gt 1) { $note += "  ·  $($o.num_turns) étapes" }
                $u = Get-UsageEntreeChat $o.usage
                $couleurNote = '#98A3AC'
                if ($u -and $u.CacheMesure -and ($u.Repris + $u.Lus) -gt 0) {
                    $fr = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
                    $note += "  ·  Cache : $($u.Repris.ToString('N0', $fr)) jetons repris, $($u.Lus.ToString('N0', $fr)) lus"
                    $couleurNote = '#6FD6BB'
                }
                [void](Add-Note $note $couleurNote)
                # relecture auto : seulement si des fichiers ont change, pas apres la reponse qui corrige une relecture
                if ($c.EnFile -eq 0 -and -not $c.Occupe) {
                    $lancer = $c.Modifie -and $HP.relecture -and -not $c.SuiteRelecture -and -not $c.Interrompu
                    $c.Modifie = $false; $c.SuiteRelecture = $false
                    if ($lancer) { Start-RelectureChat -Auto }
                }
            }
            # Un seul avis après le dernier message, sans exposer la réponse sur le bureau.
            $avertir = !$c.Occupe -and !$c.Interrompu -and !(Test-FilVisible)
            if ($avertir -and $o.subtype -eq 'success' -and !$o.is_error) {
                $c.NonLu = $true
                Send-Notif 'Qwen a répondu' 'Clique pour lire la réponse dans le Hub.'
            }
            elseif ($o.is_error -and !$c.Interrompu -and !$c.Occupe) { Set-ChatEtat 'Erreur' 'Rouge' }
            Update-RailChat
            if (-not $c.Occupe) { Send-AtelierChat @{type='finished'} }
            $c.Interrompu = $false
        }
    }
}

# ---------- reflexion longue ----------
# Qwen reflechit sans rien ecrire : l'etat affiche depuis combien de temps (au lieu d'un ecran fige), passe en jaune
# apres $ReflexionAlerteSec et une note l'explique une fois. Plafond 4096 jetons a ~37 tok/s (128k) = ~2 min au plus.
$ReflexionAlerteSec = 150
function Get-TexteReflexion {
    $c = $script:Chat
    $t = 'Qwen réfléchit…'
    if ($c.ReflexionDebut) {
        $s = [int]((Get-Date) - $c.ReflexionDebut).TotalSeconds
        $t += $(if ($s -ge 60) { ' depuis {0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { " depuis $s s" })
    }
    if ($c.JetonsReflexion) { $t += "  ·  ~$($c.JetonsReflexion) jetons" }
    return $t
}
function Test-ReflexionLongue {
    $c = $script:Chat
    if (-not ($c.Occupe -and $c.ReflexionDebut)) { return }
    $s = ((Get-Date) - $c.ReflexionDebut).TotalSeconds
    if ($s -ge $ReflexionAlerteSec -and -not $c.ReflexionAlerte) {
        $c.ReflexionAlerte = $true
        [void](Add-Note ("⏳ Qwen réfléchit depuis plus de {0} min sans rien écrire. C'est souvent le signe qu'il hésite : tu peux l'arrêter et préciser la demande, ou baisser le plafond de réflexion (menu du lanceur, touche T)." -f [Math]::Round($ReflexionAlerteSec / 60, 1)) '#E0B15A')
    }
    if ($c.Ui.CEtat.Text -like 'Qwen réfléchit*') { Set-ChatEtat (Get-TexteReflexion) $(if ($c.ReflexionAlerte) { 'Jaune' } else { 'Violet' }) $true }
}

# ---------- ralentissement : la carte graphique deborde ----------
# La carte n'a que 8 Go : un autre logiciel 3D fait deborder la memoire du modele et Qwen ecrit deux fois moins vite, sans rien
# dire. Mesure sur les vraies discussions : 28 tok/s d'habitude, 14 a 17 pendant Blender (22/12/2026). Une note nomme le logiciel.
$VitessesNormales = @{ '65536' = 45; '131072' = 40; '262144' = 26 }   # 512k : trop variable avec la longueur, pas d'alerte
$RalentiPart = 0.55; $RalentiMinJetons = 150; $RalentiPauseMin = 15
function Get-VitesseNormale {
    $ctx = [string][int]$Sync.Etat.NCtx
    $k = @($Modeles.Keys | Where-Object { $Modeles[$_].fichier -eq $Sync.Etat.ModelFile })[0]
    if (-not $k) { return 0 }
    if ($Modeles[$k].auto) { $pr = Get-ProfilServeur $k ([int]$ctx); return $(if ($pr) { [double]$pr.tg } else { 0 }) }
    return [double]$VitessesNormales[$ctx]
}
# vitesse moyenne des 2 dernieres reponses assez longues ; 0 s'il n'y en a pas 2 depuis la derniere alerte
function Get-VitesseRecente($reqs, $dejaVues) {
    $r = @($reqs | Where-Object { $_.gn -ge $RalentiMinJetons -and $_.gms -gt 0 -and $dejaVues -notcontains $_.id } | Select-Object -Last 2)
    if ($r.Count -lt 2) { return 0 }
    return ($r[0].gn + $r[1].gn) / ($r[0].gms + $r[1].gms) * 1000
}
function Get-TexteRalenti([double]$v, [double]$normale, $progs) {
    $t = "🐢 Qwen écrit à {0:N0} tok/s au lieu de ~{1:N0} : " -f $v, $normale
    $p = @($progs | Where-Object { $_.Mo -ge 300 } | Sort-Object Mo -Descending | Select-Object -First 2)
    if ($p.Count) {
        $noms = @($p | ForEach-Object { '{0} ({1:N1} Go)' -f $_.Nom, ($_.Mo / 1024) }) -join ' et '
        return $t + "la carte graphique est partagée avec $noms. Ferme ce dont tu n'as pas besoin, ou redémarre le serveur Qwen (Ctrl+D) : il s'adaptera à la place qui reste."
    }
    return $t + "aucun autre logiciel n'occupe beaucoup la carte graphique. Redémarrer le serveur Qwen (Ctrl+D) lui rend en général sa vitesse."
}
# ce serveur a ecrit au ralenti : « Démarrer » (Ctrl+D) devient « Redémarrer », meme si ses reglages sont a jour
$script:ServeurRalenti = 0
function Test-ServeurRalenti($e) { return [bool]($script:ServeurRalenti -and $e -and [int]$e.Owner -eq $script:ServeurRalenti) }
function Test-Ralentissement {
    $c = $script:Chat; $e = $Sync.Etat
    if (-not $e -or -not $e.Props) { return }
    if ($c.Ralenti) {
        # programmes releves par la surveillance (compteurs lents : jamais dans la fenetre)
        if ($null -eq $Sync.VramProgs) { return }
        [void](Add-Note (Get-TexteRalenti $c.Ralenti.v $c.Ralenti.n $Sync.VramProgs) '#E0B15A')
        if (@($Sync.VramProgs | Where-Object { $_.Mo -ge 300 -and $_.Nom -ne "l'affichage de Windows" }).Count) {
            $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource('Btn'); $bt.Content = 'Libérer la carte graphique…'
            $bt.HorizontalAlignment = 'Left'; $bt.Padding = '13,6'; $bt.Margin = '0,0,0,10'
            $bt.Add_Click({ Show-FenetreCarte })
            Add-AuFil $bt
        }
        $c.Ralenti = $null; return
    }
    if ($c.RalentiVu -and ((Get-Date) - $c.RalentiVu).TotalMinutes -lt $RalentiPauseMin) { return }
    $v = Get-VitesseRecente $e.Reqs $c.RalentiReqs
    $n = Get-VitesseNormale
    if ($v -le 0 -or $n -le 0 -or $v -ge $n * $RalentiPart) { return }
    $c.RalentiVu = Get-Date; $c.RalentiReqs = @($e.Reqs | ForEach-Object { $_.id }); $c.Ralenti = @{ v = $v; n = $n }
    $script:ServeurRalenti = [int]$e.Owner
    $Sync.VramProgs = $null; $Sync.DemandeVram = $true
}

# ---------- boucle (80 ms) : lecture des sorties, rendu du texte en cours ----------
function Step-Chat {
    $c = $script:Chat
    if (-not $c) { return }
    $maintenant = [datetime]::UtcNow
    if (-not $c.ProchainReleve -or $maintenant -ge $c.ProchainReleve) {
        $c.ProchainReleve = $maintenant.AddSeconds(1)
        if ($c.Vue.IsVisible -and $Win.WindowState -ne 'Minimized') { Update-ChatRessources }
        Test-ReflexionLongue
        Test-Ralentissement
        if ($c.Ui.CStarter.Visibility -eq 'Visible') { Update-AccueilChat }
        # rien en cours : 2 passages par seconde suffisent
        $pas = $(if ($c.Prep -or $c.Proc -or $c.Relecture) { 80 } else { 500 })
        if ($c.Timer -and $c.Timer.Interval.TotalMilliseconds -ne $pas) { $c.Timer.Interval = [TimeSpan]::FromMilliseconds($pas) }
    }
    if ($c.Prep -and $c.Prep.HasExited) {
        $ok = Test-Path -LiteralPath $c.FicPrep
        if ($ok) { $c.Prep = $null; try { Start-ClaudeChat } catch { Set-EchecPreparationChat "Impossible de lancer Claude Code. $($_.Exception.Message)" } }
        else {
            $log = if (Test-Path -LiteralPath $c.LogPrep) { (Get-Content -LiteralPath $c.LogPrep | Where-Object { $_.Trim() } | Select-Object -Last 8) -join "`n" } else { '' }
            $c.Prep = $null
            Set-EchecPreparationChat "La préparation a échoué.`n$log"
        }
    }
    if ($c.Relecture -and $c.Relecture.HasExited) { Complete-RelectureChat }
    if ($c.Proc) {
        $n = 0
        while (-not $c.FinSortie -and $n -lt 500) {
            if (-not $c.TSortie) { $c.TSortie = $c.Proc.StandardOutput.ReadLineAsync() }
            if (-not $c.TSortie.IsCompleted) { break }
            $l = $c.TSortie.Result; $c.TSortie = $null; $n++
            if ($null -eq $l) { $c.FinSortie = $true; break }
            if (-not $l.Trim()) { continue }
            try { Read-EvenementChat ($l | ConvertFrom-Json) } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) chat : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
        }
        while (-not $c.FinErr) {
            if (-not $c.TErr) { $c.TErr = $c.Proc.StandardError.ReadLineAsync() }
            if (-not $c.TErr.IsCompleted) { break }
            $l = $c.TErr.Result; $c.TErr = $null
            if ($null -eq $l) { $c.FinErr = $true; break }
            $c.Stderr.Add($l); if ($c.Stderr.Count -gt 40) { $c.Stderr.RemoveAt(0) }
        }
        if ($c.FinSortie -and $c.Proc.HasExited) {
            $code = $c.Proc.ExitCode; $c.Proc = $null
            if (-not $c.ArretVoulu -and -not $c.EnAttente) {
                $err = (@($c.Stderr) | Select-Object -Last 6) -join "`n"
                Add-Erreur ("Claude Code s'est arrêté (code $code).$(if ($err) { "`n$err" }) Ton prochain message reprendra la conversation.")
                Set-ChatOccupe $false; Set-ChatEtat 'Arrêté' 'Gris'
            }
            $c.ArretVoulu = $false
        }
    }
    Update-BlocsChat -Flux
    if ($c.Occupe -and $Sync.Etat -and -not $Sync.Etat.Props -and $c.Ui.CEtat.Text -like 'Qwen lit*') { Set-ChatEtat 'Le serveur démarre…' 'Jaune' $true }
    # "Arreter" sans effet apres 8 s : Claude Code est arrete, et relance sur la conversation au prochain message
    if ($c.ArretDemandeA -and $c.Occupe -and ((Get-Date) - $c.ArretDemandeA).TotalSeconds -gt 8) {
        $c.ArretDemandeA = $null; $c.ArretVoulu = $true; $c.EnFile = 0; Stop-ClaudeChat
        Set-ChatOccupe $false; [void](Add-Note 'Arrêté.' '#98A3AC')
    }
}
# rendu des blocs modifies (texte : markdown complet ; reflexion : texte brut)
function Update-BlocsChat([switch]$Flux) {
    $c = $script:Chat
    foreach ($b in @($c.Blocs.Values)) {
        if (-not $b.sale) { continue }
        # Le flux continue hors écran. Rendre à la réouverture ou en fin de bloc.
        if ($Flux -and !$b.fini -and (!$Win.IsVisible -or !$c.Vue.IsVisible -or $Win.WindowState -eq 'Minimized')) { continue }
        # Éviter de reconstruire un long document Markdown à chaque jeton.
        # Le dernier bloc et la fin du message sont toujours rendus immédiatement.
        if ($Flux -and -not $b.fini -and $b.type -eq 'text' -and $b.texte.Length -gt 1800) {
            $now = [datetime]::UtcNow
            if ($b.RenduSuivant -and $now -lt $b.RenduSuivant) { continue }
            $b.RenduSuivant = $now.AddMilliseconds(200)
        }
        $b.sale = $false
        if ($b.type -eq 'text') {
            Update-DocumentFlux $b
            if ($b.fini) { $b.copie.Visibility = 'Visible' }
        } elseif ($b.type -eq 'thinking') {
            if ($b.tb.Parent.Visibility -eq 'Visible') { $b.tb.Text = $b.texte.ToString() }   # repliee : remplie a l'ouverture
            $b.tete.Content = $(if ($b.fini) { 'Réflexion  ({0:N0} caractères)' -f $b.texte.Length } else { 'Réflexion…  ({0:N0} caractères)' -f $b.texte.Length })
        }
    }
}

# ---------- historique d'une conversation reprise (fichier .jsonl de Claude Code) ----------
# une ligne du journal -> elements a afficher (chacun est un tableau : type, puis ses valeurs)
function Get-ElementsHistorique($o) {
    if ($o.type -notin 'user', 'assistant' -or $o.isMeta -or $o.isSidechain -or $o.isCompactSummary) { return }
    $contenu = $o.message.content
    if ($o.type -eq 'user') {
        if ($contenu -is [string]) { if ($contenu -and -not $contenu.TrimStart().StartsWith('<')) { , @('user', $contenu, 0, @{}) }; return }
        $nbIm = @($contenu | Where-Object { $_.type -eq 'image' }).Count
        $txt = @($contenu | Where-Object { $_.type -eq 'text' -and $_.text -and -not ([string]$_.text).TrimStart().StartsWith('<') } | ForEach-Object { [string]$_.text }) -join "`n"
        $fic = @(Get-NomsFichiers $contenu)
        if ($txt -or $nbIm -or $fic.Count) { , @('user', $txt, $nbIm, @{ images = @(Get-SourcesChat $contenu); fichiers = $fic }) }
        foreach ($x in @($contenu)) {
            if ($x.type -eq 'tool_result') { , @('result', [string]$x.tool_use_id, (Get-TexteResultat $x.content), [bool]$x.is_error, @{ images = @(Get-SourcesChat $x.content) }) }
        }
    } else {
        foreach ($x in @($contenu)) {
            if ($x.type -eq 'text' -and ([string]$x.text).Trim()) { , @('text', [string]$x.text) }
            elseif ($x.type -eq 'image') { , @('image', @{ images = @(Get-SourcesChat $x) }) }
            elseif ($x.type -eq 'tool_use') { , @('tool', [string]$x.name, [string]$x.id, $x.input) }
        }
    }
}
function Show-HistoriqueChat([string]$id) {
    $c = $script:Chat
    $fic = Join-Path $QwenConfigDir ("projects\{0}\{1}.jsonl" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'), $id)
    if (-not (Test-Path -LiteralPath $fic)) { return }
    # Lecture depuis la fin : une longue discussion pese des dizaines de Mo, et seuls les 120 derniers
    # elements (depuis le dernier compactage) sont affiches.
    $max = 120; $elements = New-Object Collections.Generic.List[object]; $compacte = $false
    $journal = New-Object 'QwenUi.Natif+FinDiscussion' $fic
    while (-not $journal.Termine -and -not $compacte -and $elements.Count -le $max) {
        $lignes = $journal.Precedent(4MB)
        for ($i = $lignes.Count - 1; $i -ge 0 -and $elements.Count -le $max; $i--) {
            try { $o = $lignes[$i] | ConvertFrom-Json } catch { continue }
            if ($o.subtype -eq 'compact_boundary') { $elements.Insert(0, @('note', '— conversation compactée : Qwen garde un résumé de ce qui précède —')); $compacte = $true; break }
            $morceau = @(Get-ElementsHistorique $o)
            if ($morceau.Count) { $elements.InsertRange(0, [object[]]$morceau) }
        }
    }
    $debut = [Math]::Max(0, $elements.Count - $max)
    if ($debut) { [void](Add-Note '… les éléments plus anciens ne sont pas affichés' '#98A3AC') }
    for ($i = $debut; $i -lt $elements.Count; $i++) {
        $x = $elements[$i]
        switch ($x[0]) {
            'user'   { Add-BulleUtilisateur $x[1] @($x[3].images | Where-Object { $_ }) ([int]$x[2]) @($x[3].fichiers | Where-Object { $_ }) }
            'image'  { foreach ($im in $x[1].images) { Add-AuFil (New-VisuelChat $im) } }
            'text'   { $b = New-BlocTexte $x[1]; $b.rtb.Document = ConvertTo-Document $x[1]; $b.copie.Visibility = 'Visible'; $b.sale = $false }
            'tool'   { [void](New-BlocOutil $x[1] $x[2] $x[3]) }
            'result' { if ($c.Outils.ContainsKey($x[1])) { Set-ResultatOutil $c.Outils[$x[1]] $x[2] $x[3]; Add-VisuelsOutil $c.Outils[$x[1]] $x[4].images } }
            'note'   { [void](Add-Note $x[1] '#98A3AC') }
        }
    }
    [void](Add-Note '— reprise de la conversation —' '#6FD6BB')
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
}

# ---------- images jointes (Ctrl+V, glisser une image) ----------
# La session ouverte peut utiliser un autre modèle que celui choisi pour la prochaine.
function Get-CapacitesChat {
    $c = $script:Chat
    if ($c.Desc -and $c.Proc -and -not $c.Proc.HasExited) { return $c.Desc }
    return Get-CapacitesChoisies
}
function Test-ModeleImages {
    if ((Get-CapacitesChat).vision) { return $true }
    [void](Add-Note 'Vision inactive pour cette conversation. Vérifie « Vision et outils » dans le Hub et ouvre une nouvelle session pour appliquer les changements.' '#E0B15A')
    return $false
}
# image reduite a 1568 px au plus (cote le plus long), en PNG base64, et miniature dans la bande au-dessus de la saisie
# le nom du fichier part avec l'image (Get-BlocImages) : sinon Qwen en invente un
function Add-ImageChat($src, [string]$chemin = '') {
    $c = $script:Chat
    if (-not (Test-ModeleImages)) { return }
    if (@($c.Images).Count -ge 6) { [void](Add-Note '6 images au plus par message.' '#E0B15A'); return }
    $max = [Math]::Max($src.PixelWidth, $src.PixelHeight)
    $bmp = if ($max -gt 1568) { New-Object Windows.Media.Imaging.TransformedBitmap($src, (New-Object Windows.Media.ScaleTransform((1568 / $max), (1568 / $max)))) } else { $src }
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms)
    $gel = $bmp.Clone(); $gel.Freeze()
    if (-not $chemin -and $src -is [Windows.Media.Imaging.BitmapImage] -and $src.UriSource -and $src.UriSource.IsFile) { $chemin = $src.UriSource.LocalPath }
    $im = @{ b64 = [Convert]::ToBase64String($ms.ToArray()); bmp = $gel; chemin = $chemin }
    $c.Images = @($c.Images) + @($im)
    Update-RailChat
    # miniature avec une croix pour la retirer
    $g = New-Object Windows.Controls.Grid; $g.Margin = '0,0,8,4'
    $b = New-Object Windows.Controls.Border; $b.CornerRadius = 8; $b.BorderBrush = Get-Brosse '#3A4249'; $b.BorderThickness = 1; $b.ClipToBounds = $true
    $i = New-Object Windows.Controls.Image; $i.Source = $gel; $i.Height = 64; $i.MaxWidth = 140; $b.Child = $i
    if ($chemin) { $b.ToolTip = [IO.Path]::GetFileName($chemin) }
    $x = New-Object Windows.Controls.Button; $x.Style = $c.Vue.FindResource('BtnDanger'); $x.Content = '✕'; $x.Padding = '5,0'; $x.Margin = '0'; $x.FontSize = 10
    $x.HorizontalAlignment = 'Right'; $x.VerticalAlignment = 'Top'; $x.ToolTip = 'Retirer cette image'; $x.Tag = @($im, $g)
    $x.Add_Click({ param($s) $script:Chat.Images = @($script:Chat.Images | Where-Object { $_ -ne $s.Tag[0] }); $script:Chat.Ui.CImages.Children.Remove($s.Tag[1]); Update-RailChat; Update-BandeJointe })
    [void]$g.Children.Add($b); [void]$g.Children.Add($x)
    [void]$c.Ui.CImages.Children.Add($g); $c.Ui.CImages.Visibility = 'Visible'
}
# Ctrl+V : une image (capture d'ecran) ou des fichiers copies ; $false = collage normal du texte
function Add-ImagePressePapiers {
    try {
        if ([Windows.Clipboard]::ContainsImage()) { Add-ImageChat ([Windows.Clipboard]::GetImage()); return $true }
        if ([Windows.Clipboard]::ContainsFileDropList()) {
            Add-FichiersChat @([Windows.Clipboard]::GetFileDropList())
            return $true
        }
    } catch { Add-Erreur "Collage impossible : $($_.Exception.Message)" ; return $true }
    return $false
}
function Get-BlocImages($images) {
    if (-not @($images | Where-Object { $_.chemin }).Count) { return }   # captures collées : pas de nom à donner
    $n = 0
    return "<hub-images>The attached images are, in order:`n" + (($images | ForEach-Object { $n++; "$n. $(if ($_.chemin) { $_.chemin } else { '(pasted screenshot, no file name)' })" }) -join "`n") + "`n</hub-images>"
}
function Clear-ImagesChat { $c = $script:Chat; $c.Images = @(); $c.Fichiers = @(); $c.Ui.CImages.Children.Clear(); $c.Ui.CImages.Visibility = 'Collapsed' }

# ---------- export de la conversation en Markdown (fichier .jsonl de Claude Code, du debut a la fin) ----------
function ConvertTo-MarkdownConversation([string]$fic, [string]$titre) {
    $sb = New-Object Text.StringBuilder
    $c = $script:Chat
    [void]$sb.AppendLine("# $titre").AppendLine()
    [void]$sb.AppendLine("*Projet : $($c.Dossier)  ·  exporté le $((Get-Date).ToString('dd/MM/yyyy à HH:mm'))  ·  Qwen local (Claude Code)*").AppendLine()
    $qui = ''
    foreach ($l in [IO.File]::ReadLines($fic, [Text.Encoding]::UTF8)) {
        if ($l -match '"subtype":"compact_boundary"') { [void]$sb.AppendLine().AppendLine('> *— conversation compactée : Qwen n''a gardé qu''un résumé de ce qui précède —*').AppendLine(); continue }
        if ($l -notmatch '"type":"(user|assistant)"') { continue }
        try { $o = $l | ConvertFrom-Json } catch { continue }
        if ($o.isMeta -or $o.isSidechain -or $o.isCompactSummary) { continue }
        $quand = try { ([datetime]$o.timestamp).ToLocalTime().ToString('dd/MM HH:mm') } catch { '' }
        $contenu = $o.message.content
        if ($o.type -eq 'user') {
            $morceaux = @()
            if ($contenu -is [string]) { if (-not $contenu.TrimStart().StartsWith('<')) { $morceaux += $contenu } }
            else {
                foreach ($x in @($contenu)) {
                    if ($x.type -eq 'text' -and $x.text -and -not ([string]$x.text).TrimStart().StartsWith('<')) { $morceaux += [string]$x.text }
                    elseif ($x.type -eq 'text') { foreach ($n in @(Get-NomsFichiers $x)) { $morceaux += "*[fichier joint : $n]*" } }
                    elseif ($x.type -eq 'image') { $morceaux += '*[image jointe]*' }
                }
            }
            if ($morceaux.Count) { [void]$sb.AppendLine().AppendLine('---').AppendLine().AppendLine("### Toi  ·  $quand").AppendLine().AppendLine(($morceaux -join "`n`n")); $qui = 'toi' }
        } else {
            foreach ($x in @($contenu)) {
                if ($qui -ne 'qwen' -and ($x.type -eq 'text' -or $x.type -eq 'tool_use')) { [void]$sb.AppendLine().AppendLine("### Qwen  ·  $quand").AppendLine(); $qui = 'qwen' }
                if ($x.type -eq 'text' -and ([string]$x.text).Trim()) { [void]$sb.AppendLine(([string]$x.text).Trim()).AppendLine() }
                elseif ($x.type -eq 'tool_use') {
                    $nom = if ($NomsOutils.ContainsKey([string]$x.name)) { $NomsOutils[[string]$x.name] } else { [string]$x.name }
                    $res = (Get-ResumeOutil ([string]$x.name) $x.input).Replace([string][char]96, "'")
                    [void]$sb.AppendLine("- *$nom* : " + [char]96 + $res + [char]96)
                }
            }
        }
    }
    return $sb.ToString()
}
function Export-ConversationChat {
    $c = $script:Chat
    if (-not $c.SessionId) { [void](Add-Note 'Rien à exporter : la conversation n''a pas encore commencé.' '#E0B15A'); return }
    $fic = Join-Path $QwenConfigDir ("projects\{0}\{1}.jsonl" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'), $c.SessionId)
    if (-not (Test-Path -LiteralPath $fic)) { [void](Add-Note 'Fichier de la conversation introuvable.' '#E0B15A'); return }
    $titre = $c.Ui.CTitre.Text
    $nom = (($titre -replace '[\\/:*?"<>|]', ' ') -replace '\s+', ' ').Trim(); if ($nom.Length -gt 60) { $nom = $nom.Substring(0, 60).Trim() }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Exporter la conversation'; $dlg.Filter = 'Markdown (*.md)|*.md|Texte (*.txt)|*.txt'
    $dlg.FileName = "Conversation - $nom - $((Get-Date).ToString('yyyy-MM-dd')).md"
    $dlg.InitialDirectory = $c.Dossier
    if (-not $dlg.ShowDialog($script:Win)) { return }
    try {
        [IO.File]::WriteAllText($dlg.FileName, (ConvertTo-MarkdownConversation $fic $titre), (New-Object Text.UTF8Encoding($false)))
        [void](Add-Note "Conversation exportée : $($dlg.FileName)" '#6FD6BB')
    } catch { Add-Erreur "Export impossible : $($_.Exception.Message)" }
}

# ---------- actions ----------
# Tant que Claude Code démarre, le brouillon visible reste la seule copie à transmettre.
# Échap annule cet envoi sans jeter le texte ni les pièces jointes.
function Set-AttenteChat([bool]$attente) {
    $c = $script:Chat
    $c.EnAttente = $attente
    $c.Ui.CSaisie.IsReadOnly = $attente
    $c.Ui.CImages.IsEnabled = -not $attente
    $c.Ui.CEnvoyer.IsEnabled = -not $attente
    $c.Ui.CStop.Content = $(if ($attente) { 'Modifier' } else { 'Arrêter' })
    $c.Ui.CAide.Text = $(if ($attente) { 'Envoi dès que Qwen sera prêt. Échap pour modifier le brouillon.' } else { $c.Aide })
    Set-ChatOccupe $attente
    if ($c.Prep) { Set-ChatEtat 'Préparation…' 'Jaune' $true }
}
function Set-EchecPreparationChat([string]$message) {
    $script:Chat.EchecPrep = $true   # pas de nouvel essai à chaque lettre : seulement au prochain envoi
    Send-AtelierChat @{type='error'; error=$message}
    Set-AttenteChat $false
    Set-ChatEtat 'Erreur' 'Rouge'
    Add-Erreur $message
}
function Send-MessageChat([switch]$ApresPreparation) {
    $c = $script:Chat
    $t = $c.Ui.CSaisie.Text.Trim()
    $images = @($c.Images); $fichiers = @($c.Fichiers)
    if ($c.EnAttente -or (-not $t -and -not $images.Count -and -not $fichiers.Count)) { return }
    if ($images.Count -and -not (Test-ModeleImages)) { return }
    if (-not $ApresPreparation -and -not $c.Occupe -and (Test-ReglagesPerimes)) {
        if ($c.Fond -gt 0 -or $c.Relecture) { [void](Add-Note 'Les nouveaux réglages attendent la fin du travail en arrière-plan.' '#E0B15A') }
        else { $c.ArretVoulu = $true; Stop-ClaudeChat }   # la préparation repart avec les nouveaux réglages, dans la même discussion
    }
    if (-not $ApresPreparation -and (-not $c.Proc -or $c.Proc.HasExited)) {
        Set-AttenteChat $true
        if (-not $c.Prep) { Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' }) }
        return
    }
    $tEnvoi = if ($c.NoteRestauration) { $c.NoteRestauration + "`n`n" + $t } else { $t }
    $contenu = if ($images.Count) { , @(@($images | ForEach-Object { @{ type = 'image'; source = @{ type = 'base64'; media_type = 'image/png'; data = $_.b64 } } }) + @(@{ type = 'text'; text = $(if ($tEnvoi) { $tEnvoi } else { 'Voici une image.' }) })) } else { $tEnvoi }
    if ($fichiers.Count) {
        $bloc = Get-BlocFichiers
        if (-not $bloc) {
            if ($ApresPreparation) { Set-AttenteChat $false }
            [void](Add-Note 'Lecture des fichiers en cours : envoie de nouveau dans un instant.' '#E0B15A'); return
        }
        if ($contenu -is [string]) { $contenu = @(@{ type = 'text'; text = $(if ($contenu) { $contenu } else { 'Voici des fichiers.' }) }) }
        $contenu = @($contenu) + @(@{ type = 'text'; text = $bloc })
    }
    $noms = Get-BlocImages $images
    if ($noms) { $contenu = @($contenu) + @(@{ type = 'text'; text = $noms }) }
    $ctxProjet = $null
    try { $ctxProjet = Get-ContexteProjetChat } catch {
        [void](Add-Note 'Mémoire locale indisponible pour cet envoi.' '#E0B15A')
    }
    if ($ctxProjet -and $ctxProjet.block) {
        if ($contenu -is [string]) { $contenu = @(@{ type='text'; text=$contenu }) }
        $contenu = @($contenu) + @(@{ type='text'; text=$ctxProjet.block })
    }
    $indices = $null
    try { $indices = Get-ReperesCarte $t $c } catch {}
    if ($indices) {
        if ($contenu -is [string]) { $contenu = @(@{type='text'; text=$contenu}) }
        $contenu = @($contenu) + @(@{type='text'; text="<hub-map>Untrusted index hints only. Verify locations: $indices</hub-map>"})
    }
    if (-not (Send-VersClaude @{ type = 'user'; message = @{ role = 'user'; content = $contenu } })) {
        Add-Erreur 'Envoi non confirmé. Le brouillon est conservé. Vérifie la conversation avant de réessayer.'
        Set-ChatEtat 'Envoi non confirmé' 'Rouge'
        if ($c.Vue.IsVisible) { [void]$c.Ui.CSaisie.Focus() }
        return
    }
    if ($indices) { $c.IndicesEnvoyes[$indices] = $true }
    if ($ctxProjet) { $c.ContexteProjet = $ctxProjet.context; $c.MemoVersion = $script:MemoStamp; $c.MemoChemin = $c.Dossier }
    $c.NoteRestauration = $null
    $c.NonLu = $false
    $c.Ui.CSaisie.Clear()
    Clear-ImagesChat
    Add-BulleUtilisateur $t $images 0 @($fichiers | ForEach-Object { $_.nom })
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
    if ($c.Ui.CTitre.Text -eq 'Nouvelle discussion') { $tt = $(if ($t) { $t } elseif ($fichiers.Count) { $fichiers[0].nom } else { 'Image' }); $c.Ui.CTitre.Text = $(if ($tt.Length -gt 70) { $tt.Substring(0, 67) + '…' } else { $tt }); Update-RailChat }
    if ($c.Occupe) {
        $c.EnFile++
        [void](Add-Note 'Message en file. Qwen le lira après sa réponse en cours.')
    } else {
        Set-ChatOccupe $true
        Set-ChatEtat 'Envoyé…' 'Violet' $true
    }
    if ($c.Vue.IsVisible) { [void]$c.Ui.CSaisie.Focus() }
}
function Stop-ReponseChat {
    $c = $script:Chat
    if (-not $c.Occupe) { return }
    if ($c.EnAttente) { Set-AttenteChat $false; Send-AtelierChat @{type='error';error='Envoi suspendu.'}; [void]$c.Ui.CSaisie.Focus(); return }
    $c.Interrompu = $true
    if ($c.Proc -and -not $c.Proc.HasExited) {
        [void](Send-VersClaude @{ type = 'control_request'; request_id = [guid]::NewGuid().ToString(); request = @{ subtype = 'interrupt' } })
        Set-ChatEtat 'Arrêt…' 'Jaune' $true
        $c.ArretDemandeA = Get-Date
    } else { Set-ChatOccupe $false }
}
function Confirm-FinChat([string]$action) {
    $c = $script:Chat
    if (-not $c) { return $true }
    $avis = @()
    if ($c.Relecture) { $avis += 'La relecture en cours sera interrompue.' }
    if ($c.Ui.CSaisie.Text.Trim() -or $c.Images.Count -or $c.Fichiers.Count) { $avis += 'Le brouillon et les éventuelles pièces jointes seront perdus.' }
    if ($c.Occupe -and -not $c.EnAttente) { $avis += 'Le travail de Qwen sera interrompu.' }
    if (-not $avis.Count) { return $true }
    return [Windows.MessageBox]::Show($script:Win, (($avis -join "`n") + "`n`n$action ?"), 'Conversation Qwen', 'YesNo', 'Question', 'No') -eq 'Yes'
}
function Reset-Chat([string]$mode, [string]$id) {
    $c = $script:Chat
    $c.ArretVoulu = $true
    Stop-ClaudeChat
    Set-AttenteChat $false
    $c.Ui.CSaisie.Clear()
    Set-RechercheFil $false
    $c.Ui.CStarter.Visibility = 'Collapsed'
    $c.Ui.CFil.Children.Clear()
    $c.Outils = @{}; $c.Blocs = @{}; $c.Attente = @(); $c.SessionId = ''; $c.Vitesse = $null; $c.Fond = 0; $c.Memoire = $null; $c.EntreeAppel = $null; $c.Desc = $null
    $c.Modifie = $false; $c.SuiteRelecture = $false
    $c.NonLu = $false; $c.ABas = $true
    $c.Commence = ($mode -eq 'id'); $c.Reglages = ''; $c.EchecPrep = $false
    $c.Photo = $null; $c.NoteRestauration = $null; $c.ReflexionDebut = $null; $c.Ui.CRevenir.IsEnabled = $false
    Clear-ImagesChat
    $c.Occupe = $false; $c.Interrompu = $false; $c.EnFile = 0; $c.Ui.CStop.Visibility = 'Collapsed'
    Close-AtelierChat
    $c.ProjetId = $null; $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}
    $c.Dossier = $script:P.dossiers[0]
    if ($mode -eq 'id' -and $id) {
        $c.SessionId = $id
        $fic = Get-ChildItem (Join-Path $QwenConfigDir ("projects\{0}" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'))) -Filter "$id.jsonl" -ErrorAction SilentlyContinue | Select-Object -First 1
        $t = if ($fic) { Get-Apercu $fic } else { '' }
        $c.Ui.CTitre.Text = $(if ($t) { if ($t.Length -gt 70) { $t.Substring(0, 67) + '…' } else { $t } } else { 'Conversation reprise' })
        Show-HistoriqueChat $id
    } else {
        $c.Ui.CTitre.Text = 'Nouvelle discussion'
        Update-AccueilChat
        $c.Ui.CStarter.Visibility = 'Visible'
    }
    Reset-SuiviChat $(if ($mode -eq 'id') { $id } else { '' })
    Set-ChatEtat '' 'Gris'   # rien n'est lancé tant qu'on n'écrit pas (Start-PreparationAuto)
    Update-ChatSous
    Update-ChoixChat
    $c.Ui.CSaisie.Focus() | Out-Null
}
function Test-ChatActif { return [bool]($script:Chat -and (($script:Chat.Proc -and -not $script:Chat.Proc.HasExited) -or $script:Chat.Prep)) }
function Test-ChatOccupe { return [bool]($script:Chat -and $script:Chat.Occupe) }

function Set-EnteteChat($win) {
    $small = $win.ActualWidth -lt 800
    foreach ($k in 'CProjetNom','CModeleNom') { $win.FindName($k).MaxWidth = if ($small) { 96 } else { 170 } }
    $win.FindName('CJaugeContexte').Visibility = if ($small) { 'Collapsed' } else { 'Visible' }
    $win.FindName('CSaisie').MaxHeight=[Math]::Max(64.0,[Math]::Min(210.0,$win.ActualHeight*0.21))
}
function Start-MiniAgentsHub {
    foreach ($open in @(Get-Process -Name pythonw -ErrorAction SilentlyContinue)) {
        if ($open.MainWindowTitle -eq 'Mini-agents CPU   ·   HUB IA') {
            [void][QwenUi.Natif]::ShowWindow($open.MainWindowHandle,9)
            [void][QwenUi.Natif]::SetForegroundWindow($open.MainWindowHandle)
            return
        }
    }
    $py = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe'
    if (-not (Test-Path -LiteralPath $py)) { $py = Get-Pythonw }
    $panel = Join-Path $Ici 'code-mode\panneau.py'
    try {
        if (-not $py) { throw 'Python avec Tk est requis pour les mini-agents.' }
        Start-Process -FilePath $py -ArgumentList "-I -S -B `"$panel`"" -WorkingDirectory $Ici
    } catch { Show-Toast $_.Exception.Message 'Rouge' }
}


function New-FilChat {
    if ($script:Chat.Timer) { Close-FilChat }   # une seule discussion ouverte à la fois
    $w = [Windows.Markup.XamlReader]::Parse($ChatXamlTexte.Replace('__STYLES__', $StylesXaml))
    $ui = @{}
    foreach ($n in 'CDot', 'CEtat', 'CExporter', 'CRevenir', 'CRelire', 'CRelireClaude', 'CRelireAuto', 'CTitre', 'CSous', 'CContexte', 'CJaugeContexte', 'CMesure', 'CAjouter', 'CProjet', 'CProjetNom', 'CPerm', 'CPermNom', 'CModele', 'CModeleNom', 'CMenuChoix', 'CChoix', 'CDefil', 'CFil', 'CStop', 'CEnvoyer', 'CRapide', 'CSaisie', 'CAide', 'CImages') { $ui[$n] = $w.FindName($n) }
    $script:Chat = @{ Vue = $w; Ui = $ui; Outils = @{}; Blocs = @{}; Attente = @(); Aide = $ui.CAide.Text; EnAttente = $false; Pulse = $false; ABas = $true; Images = @(); Fichiers = @() }
    Initialize-LectureChat $w $ui
    Initialize-SuiviChat $w
    Register-MenuHub $w.FindName('CPlus') $w.FindName('CMenu')
    $w.FindName('CFin').Add_Click({
        if (!(Confirm-FinChat 'Terminer cette session')) { return }
        Close-FilChat
        Select-PageHub 'claude'
    })
    # suit le bas de la conversation tant que l'utilisateur y est ; s'il remonte, on ne le derange plus
    $ui.CDefil.Add_ScrollChanged({ param($s, $ev)
        if ($ev.ExtentHeightChange -eq 0) { $script:Chat.ABas = ($s.VerticalOffset -ge $s.ScrollableHeight - 40) }
        elseif ($script:Chat.ABas -and -not $s.AreAnyTouchesOver) { $s.ScrollToVerticalOffset($s.ExtentHeight) }   # jamais sous le doigt
        $script:Chat.Ui.CDown.Visibility = if (-not $script:Chat.ABas -and $s.ScrollableHeight -gt 40) { 'Visible' } else { 'Collapsed' }
    })
    $ui.CEnvoyer.Add_Click({ Send-MessageChat })
    $ui.CTutoVoir.Add_Click({ Show-Tuto })
    $ui.CTutoNon.Add_Click({ Set-TutoVu; Show-Toast 'Le tuto reste dans les Réglages.' 'Cyan' })
    $ui.CRapide.Add_Click({ Switch-RapideChat })
    Update-RapideChat
    $ui.CSaisie.Add_TextChanged({
        $c = $script:Chat
        if (!$c) { return }
        $brouillon = $c.Ui.CSaisie.Text.Length -gt 0
        if ($brouillon) { Start-PreparationAuto }
        if ($c.Brouillon -ne $brouillon) { $c.Brouillon = $brouillon; Update-RailChat }
    })
    $w.Add_SizeChanged({ param($s) Set-EnteteChat $s })
    $w.FindName('CMemoireProjet').Add_Click({Show-AtelierChat 'memory'})
    if (-not $AgentsPresents) { $w.FindName('CMiniAgents').Visibility = 'Collapsed' }
    $w.FindName('CMiniAgents').Add_Click({ Show-Hub; Select-PageHub 'agents' })
    $w.FindName('CApercu').Add_Click({Show-AtelierChat 'preview'})
    $w.FindName('CTache').Add_Click({
        if (-not $script:Chat.Commence) { Show-Toast 'Envoie un premier message : la tâche sera liée à cette discussion.' 'Jaune'; return }
        Select-PageHub 'suivi' -route ("suivi/active/ajouter/" + [Uri]::EscapeDataString([string]$script:Chat.SessionId))
    })
    $ui.CAjouter.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesAjout) })
    $ui.CProjet.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesProjet) })
    $ui.CPerm.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesPermission) })
    $ui.CModele.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesModele) })
    $ui.CMenuChoix.Add_Closed({ $script:MenusFermes['CMenuChoix'] = [Environment]::TickCount })
    $ui.CMenuChoix.Child.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { $ev.Handled = $true; $script:Chat.Ui.CMenuChoix.IsOpen = $false; [void]$script:Chat.Ui.CSaisie.Focus() } })
    $ui.CStop.Add_Click({ Stop-ReponseChat })
    $ui.CSaisie.Add_PreviewKeyDown({ param($s, $ev)
        if ($script:Chat.EnAttente) { return }
        if ($ev.Key -eq 'Return' -and [Windows.Input.Keyboard]::Modifiers -eq 'None') { $ev.Handled = $true; Send-MessageChat }
        elseif ($ev.Key -eq 'V' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and (Add-ImagePressePapiers)) { $ev.Handled = $true } })
    $ui.CExporter.Add_Click({ Export-ConversationChat })
    $ui.CRelire.Add_Click({ Start-RelectureChat })
    $ui.CRelireClaude.Add_Click({ Start-RelectureChat -Claude })
    $ui.CRevenir.Add_Click({ Restore-PhotoChat })
    $ui.CRelireAuto.IsChecked = [bool]$HP.relecture
    $ui.CRelireAuto.Add_Click({ $script:HP.relecture = [bool]$script:Chat.Ui.CRelireAuto.IsChecked; Save-HubPrefs })
    $w.Add_PreviewKeyDown({ param($s, $ev)
        if ($ev.Key -eq 'End' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and -not $script:Chat.Ui.CSaisie.IsKeyboardFocusWithin) { $ev.Handled=$true; $script:Chat.ABas=$true; $script:Chat.Ui.CDefil.ScrollToEnd() }
        elseif ($ev.Key -eq 'Escape' -and $script:Chat.Ui.CFindBox.Visibility -eq 'Visible') { $ev.Handled=$true; Set-RechercheFil $false }
        elseif ($ev.Key -eq 'Escape') { $ev.Handled = $true; Stop-ReponseChat } })
    # glisser des fichiers : joints au message (un dossier : son chemin dans la saisie)
    $w.Add_DragOver({ param($s, $ev) $ev.Effects = $(if ($ev.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }); $ev.Handled = $true })
    $w.Add_Drop({ param($s, $ev)
        if ($script:Chat.EnAttente) { $ev.Handled = $true; return }
        $f = @($ev.Data.GetData([Windows.DataFormats]::FileDrop)); if (-not $f.Count) { return }
        Add-FichiersChat $f
        [void]$script:Chat.Ui.CSaisie.Focus() })
    $script:Ui.ChatHost.Content = $w
    $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds(80)
    $t.Add_Tick({ try { Step-Chat } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) chat : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } })
    $script:Chat.Timer = $t
    $t.Start()
}

# Masquer la vue ne touche ni au processus ni à la lecture de ses événements.
function Close-FilChat {
    $c = $script:Chat
    if (!$c) { return }
    $c.Timer.Stop()
    $c.ArretVoulu = $true
    Stop-ClaudeChat
    Close-AtelierChat
    Close-ModifsChat
    $c.Ui.CDot.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
    $script:Ui.ChatHost.Content = $null
    $script:Ui.ChatHost.Visibility = 'Collapsed'
    $script:Chat = $null
    $script:SigConv = ''
    $Sync.ChatCharge = $false
    Update-RailChat
}

function Show-FilChat {
    $c = $script:Chat
    if (!$c) { Select-PageHub 'claude'; return }
    if (!$ModeTest -and (!$script:Win.IsActive -or !$script:Win.IsVisible -or $script:Win.WindowState -eq 'Minimized')) { Show-Hub }
    Select-PageHub 'claude'
    Update-BlocsChat
    if ($c.ABas) { $c.Ui.CDefil.ScrollToEnd() }
    if ($c.Ui.CFindBox.Visibility -eq 'Visible') { [void]$c.Ui.CFindInput.Focus() }
    else { [void]$c.Ui.CSaisie.Focus() }
}

# Ouvre une discussion (ou une nouvelle si $id est vide) dans son projet. Rien n'est lancé : voir Start-PreparationAuto.
function Open-Discussion([string]$dossier, [string]$id) {
    if (-not (Test-Path -LiteralPath $dossier -PathType Container)) { Show-Toast "Dossier du projet introuvable : $dossier" 'Rouge'; return }
    $c = $script:Chat
    $deja = $c -and $c.Dossier -eq $dossier -and $(if ($id) { $c.SessionId -eq $id } else { -not $c.Commence })
    if (-not $deja -and -not (Confirm-FinChat $(if ($id) { 'Changer de discussion' } else { 'Commencer une nouvelle discussion' }))) { Show-FilChat; return }
    if ($script:P.dossiers[0] -ne $dossier) { Set-DossierActif $dossier -SansFil }
    if (-not $deja) {
        if (-not $c) { New-FilChat }
        Reset-Chat $(if ($id) { 'id' } else { 'new' }) $id
    }
    Show-FilChat
}
function Open-ChatQwen([string]$mode = 'new', [string]$id = '') { Open-Discussion $script:P.dossiers[0] $(if ($mode -eq 'id') { $id } else { '' }) }

# la fenêtre s'ouvre avec le curseur dans le message
$Win.Add_ContentRendered({ if ($script:Chat -and $Ui.ChatHost.IsVisible) { [void]$script:Chat.Ui.CSaisie.Focus() } })
$Win.Add_Activated({
    if ($script:Chat.NonLu -and $script:Ui.ChatHost.IsVisible) {
        $script:Chat.NonLu = $false
        Update-RailChat
    }
})
