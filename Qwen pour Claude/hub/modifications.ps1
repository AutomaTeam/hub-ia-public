# Modifications des fichiers, comme les artefacts : apres chaque reponse qui touche des fichiers, une carte dans le fil et un
# panneau a droite (versions, changements en couleur, contenu, apercu, annuler). Le moteur est dans suivi.cs : il compare le
# dossier avant et apres, donc rien n'echappe, meme ce que Qwen change par une commande. Copies dans Donnees\Suivi, sur ce PC
# seulement ; un dossier qui n'est plus utilise depuis 45 jours est oublie, et le tout ne depasse pas 5 Go.
# (charge par qwen-lanceur.ps1, dans son etendue)
$SuiviDir = if ($ModeTest) { Join-Path $Test 'suivi' } else { Join-Path $DonneesDir 'Suivi' }
$SuiviTours = Join-Path $SuiviDir 'tours'
$script:SuiviAttentes = New-Object Collections.ArrayList
$script:SuiviMoteurs = @{}
if (-not $ModeTest) { [QwenUi.Natif+SuiviDossier]::Menage($SuiviDir, 45, 5000) }

function Get-GitSuivi {
    $g = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($g) { return $g.Source }
    $endroit = Join-Path $DonneesDir 'Git\cmd\git.exe'
    if (Test-Path -LiteralPath $endroit) { return $endroit }
}
# un moteur par dossier : ses photos passent l'une apres l'autre, meme si on change de discussion entre-temps
function Get-MoteurSuivi([string]$dossier) {
    if (($ModeTest -and -not $script:SuiviEssai) -or -not $dossier -or -not (Test-Path -LiteralPath $dossier -PathType Container)) { return }
    $k = $dossier.TrimEnd('\').ToLowerInvariant()
    if (-not $script:SuiviMoteurs[$k]) {
        $git = Get-GitSuivi; if (-not $git) { return }
        $py = Get-Pythonw; if ($py) { $py = Join-Path (Split-Path $py) 'python.exe' }
        $script:SuiviMoteurs[$k] = New-Object 'QwenUi.Natif+SuiviDossier' $dossier, $SuiviDir, $git, ([string]$py), (Join-Path (Split-Path $HubDir) 'lecture\lecture.py')
    }
    return $script:SuiviMoteurs[$k]
}

# ---------- travaux en fond : le resultat revient dans la fenetre ----------
$script:SuiviMinuteur = New-Object Windows.Threading.DispatcherTimer
$script:SuiviMinuteur.Interval = [TimeSpan]::FromMilliseconds(120)
$script:SuiviMinuteur.Add_Tick({ Step-Suivi })
function Add-AttenteSuivi($tache, [scriptblock]$suite, $x) {
    [void]$script:SuiviAttentes.Add(@{ tache = $tache; suite = $suite; x = $x })
    $script:SuiviMinuteur.Start()
}
function Step-Suivi {
    foreach ($a in @($script:SuiviAttentes)) {
        if (-not $a.tache.IsCompleted) { continue }
        $script:SuiviAttentes.Remove($a)
        $err = if ($a.tache.IsFaulted) { $a.tache.Exception.GetBaseException().Message } else { '' }
        try { & $a.suite $(if ($err) { $null } else { $a.tache.Result }) $err $a.x }
        catch { Add-Content $JournalErreurs "$(Get-Date -Format s) suivi : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
    }
    $s = $script:Chat.Suivi
    if ($s -and $s.Tour.Sale) { Update-SuiviEnDirect $s }
    elseif (-not $script:SuiviAttentes.Count) { $script:SuiviMinuteur.Stop() }
}

# ---------- une reponse de Qwen = une version ----------
function Reset-SuiviChat([string]$id = '') {
    $c = $script:Chat
    Close-ModifsChat
    $c.Suivi = @{ Moteur = (Get-MoteurSuivi $c.Dossier); Dossier = $c.Dossier; Session = $id; Tours = (New-Object Collections.ArrayList); Tour = $null
                  Derniere = ''; Refus = $false; Ferme = $false; Remis = @{}; Duree = 0.0; Chaude = $null }
    $c.DernierMessage = $null
    if ($id) { Import-SuiviTours $c.Suivi }
    if ($c.Suivi.Moteur -and -not $c.Suivi.Moteur.DejaVu) { Start-PhotoSuivi }   # projet jamais vu : la premiere photo est la plus longue, autant la commencer tout de suite
    Update-BoutonModifs
}
# des la premiere lettre du message : la premiere photo d'un gros dossier prend quelques secondes, autant qu'elle soit prete
function Start-PhotoSuivi {
    $s = $script:Chat.Suivi
    if ($s.Moteur -and -not $s.Chaude) { $s.Chaude = $s.Moteur.Photo(); Add-AttenteSuivi $s.Chaude { param($r, $err, $s) if ($err) { Set-RefusSuivi $s $err } } $s }
}
function Set-RefusSuivi($s, [string]$err) {
    if ($s.Refus) { return }
    $s.Refus = $true
    Add-Content $JournalErreurs "$(Get-Date -Format s) suivi de $($s.Dossier) : $err"
    if ($script:Chat -and $script:Chat.Suivi -eq $s) { [void](Add-Note "Les modifications de fichiers ne seront pas affichées pour ce dossier : $err" '#Ambre') }
}
function Start-SuiviTour {
    $c = $script:Chat; $s = $c.Suivi
    if (-not $s.Moteur -or $s.Refus -or $s.Tour) { return }
    $msg = $c.DernierMessage; $c.DernierMessage = $null
    # Qwen reprend seul apres une commande en arriere-plan : ce que la commande a change entre-temps compte aussi
    $avant = if ($null -eq $msg -and $s.Derniere) { [Threading.Tasks.Task]::FromResult([string]$s.Derniere) } else { $s.Moteur.Photo() }
    $s.Remis = @{}
    $s.Tour = @{ avantT = $avant; heure = (Get-Date); message = [string]$msg; comp = $null; hors = @(); noms = @(); nb = 0; plus = 0; moins = 0; Sale = $false; EnCours = $false; Prochain = (Get-Date) }
}
# un outil vient de finir : s'il a pu changer un fichier, le panneau suit pendant le travail, sans attendre la fin
$SuiviSansEffet = 'Read', 'Grep', 'Glob', 'LS', 'WebFetch', 'WebSearch', 'TodoWrite', 'TaskOutput', 'BashOutput'
function Request-SuiviChat($outil, [bool]$rate) {
    $s = $script:Chat.Suivi; $t = $s.Tour
    if (-not $t -or $outil.nom -in $SuiviSansEffet) { return }
    $ecrit = $outil.nom -in 'Write', 'Edit', 'MultiEdit', 'NotebookEdit'
    if ($ecrit -and $rate) { return }
    $endroit = [string]$(if (-not $ecrit) { '' } elseif ($outil.entree.file_path) { $outil.entree.file_path } else { $outil.entree.notebook_path })
    if ($endroit -and [IO.Path]::IsPathRooted($endroit)) {
        $endroit = [IO.Path]::GetFullPath($endroit)
        $base = $s.Dossier.TrimEnd('\') + '\'
        if ($endroit.StartsWith($base, 'OrdinalIgnoreCase')) { $t.Dernier = $endroit.Substring($base.Length).Replace('\', '/') }   # montre en premier
        elseif ($endroit -notin $t.hors) { $t.hors += $endroit }
    }
    if ($ecrit -and -not $t.avantT.IsCompleted) { $t.Tot = $true }   # premiere photo pas finie : ce changement-la peut manquer
    $t.Sale = $true
    $script:SuiviMinuteur.Start()
}
function Update-SuiviEnDirect($s) {
    $t = $s.Tour
    if ($t.EnCours -or (Get-Date) -lt $t.Prochain) { return }
    $t.Sale = $false; $t.EnCours = $true
    Add-AttenteSuivi $s.Moteur.ComparerActuel($t.avantT) { param($r, $err, $x)
        $t = $x.t; $t.EnCours = $false; $duree = ((Get-Date) - $x.debut).TotalSeconds
        $t.Prochain = (Get-Date).AddSeconds([Math]::Max(2.5, 4 * $duree))   # un gros dossier est regarde moins souvent
        if ($err) { Set-RefusSuivi $x.s $err; return }
        if (-not $t.Fini) { Set-ComparaisonTour $x.s $t $r }
    } @{ s = $s; t = $t; debut = (Get-Date) }
}
# $apres : fermeture de Claude Code encore en cours ; il peut finir d'écrire un fichier, la comparaison l'attend
function Complete-SuiviTour($apres = $null) {
    $c = $script:Chat; $s = $c.Suivi
    if (-not $s -or -not $s.Tour) { return }
    $t = $s.Tour; $s.Tour = $null; $t.Fini = $true
    if ($c.SessionId) { $s.Session = $c.SessionId }
    $n = $c.Ui.CFil.Children.Count
    $t.Ancre = if ($n) { $c.Ui.CFil.Children[$n - 1] } else { $null }
    $x = @{ s = $s; t = $t }
    if ($apres) { Add-AttenteSuivi $apres { param($r, $err, $x) Start-ComparaisonTour $x } $x } else { Start-ComparaisonTour $x }
}
function Start-ComparaisonTour($x) {
    Add-AttenteSuivi $x.s.Moteur.ComparerActuel($x.t.avantT) { param($r, $err, $x)
        if ($err) { Set-RefusSuivi $x.s $err; return }
        $x.s.Derniere = $r.Apres
        Set-ComparaisonTour $x.s $x.t $r
        if ($x.t.nb -or $x.t.hors.Count -or $x.t.Tot) { Add-CarteModifs $x.s $x.t; Export-SuiviTours $x.s }
    } $x
}
function Set-ComparaisonTour($s, $t, $r) {
    $t.comp = $r; $t.nb = $r.Fichiers.Count + $r.EnPlus; $t.plus = $r.Plus; $t.moins = $r.Moins
    $t.noms = @($r.Fichiers | Select-Object -First 5 | ForEach-Object { @{ chemin = $_.Chemin; nom = $_.Nom; libelle = $_.Libelle; plus = $_.Plus; moins = $_.Moins } })
    $t.titre = Get-TitreModifs $r
    $nouveau = $t.nb -and -not $s.Tours.Contains($t)
    if ($nouveau) { [void]$s.Tours.Add($t) }
    elseif (-not $t.nb) { $s.Tours.Remove($t) }
    if (-not $script:Chat -or $script:Chat.Suivi -ne $s) { return }
    Update-BoutonModifs
    $v = $script:Chat.Modifs
    if (Test-ModifsOuvert) { if ($s.Tours.Count) { if ($nouveau -and $v.Suit) { $v.Cible = [string]$t.Dernier }; if ($v.Suit -or $v.Tour -eq $t) { Set-VersionModifs ($s.Tours.Count - 1) } else { Update-VersionModifs } } else { Close-ModifsChat } }
    elseif ($t.nb -and -not $s.Ferme -and -not $script:Chat.Atelier -and $script:Chat.Vue.IsVisible -and (Get-LargeurModifs) -ge 900) { Show-ModifsChat -chemin ([string]$t.Dernier) }
}
function Get-TitreModifs($r) {
    $n = $r.Fichiers.Count + $r.EnPlus; $e = @($r.Fichiers | ForEach-Object { $_.Etat } | Sort-Object -Unique); $pluriel = $(if ($n -gt 1) { 's' } else { '' })
    $mot = if ($e.Count -eq 1) { @{ A = 'créé'; M = 'modifié'; D = 'supprimé'; R = 'renommé ou déplacé' }[[string]$e[0]] } else { 'changé' }
    if ($mot -eq 'renommé ou déplacé' -and $pluriel) { $mot = 'renommés ou déplacé' }
    return "$n fichier$pluriel $mot$pluriel"
}

# ---------- garde pour la prochaine ouverture de la discussion ----------
function Export-SuiviTours($s) {
    if ($s.Session -notmatch '^[A-Za-z0-9-]{4,80}$') { return }
    [void][IO.Directory]::CreateDirectory($SuiviTours)
    $l = @($s.Tours | ForEach-Object { @{ avant = $_.comp.Avant; apres = $_.comp.Apres; heure = $_.heure.ToString('s'); message = $_.message; nb = $_.nb; plus = $_.plus; moins = $_.moins; titre = $_.titre; noms = @($_.noms); hors = @($_.hors) } })
    $f = Join-Path $SuiviTours "$($s.Session).json"
    [IO.File]::WriteAllText("$f.tmp", (@{ dossier = $s.Dossier; tours = $l } | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath "$f.tmp" $f -Force
}
function Import-SuiviTours($s) {
    $f = Join-Path $SuiviTours "$($s.Session).json"
    if ($s.Session -notmatch '^[A-Za-z0-9-]{4,80}$' -or -not $s.Moteur -or -not (Test-Path -LiteralPath $f)) { return }
    try { $d = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { return }
    foreach ($x in @($d.tours)) {
        [void]$s.Tours.Add(@{ comp = [QwenUi.Natif+ComparaisonDossier]@{ Avant = $x.avant; Apres = $x.apres }; heure = [datetime]$x.heure; message = [string]$x.message; nb = [int]$x.nb
                              plus = [int]$x.plus; moins = [int]$x.moins; titre = [string]$x.titre; noms = @($x.noms); hors = @($x.hors | Where-Object { $_ }); Fini = $true; Relu = $true })
    }
    if ($s.Tours.Count) { $s.Derniere = $s.Tours[$s.Tours.Count - 1].comp.Apres }
    $fil = $script:Chat.Ui.CFil.Children; if ($fil.Count) { $s.Borne = $fil[$fil.Count - 1] }   # « reprise de la conversation »
    Set-CartesRelues $script:Chat
}
# chaque carte reprend sa place, sous la reponse qui suit le message. Rappele quand des messages plus anciens arrivent (historique.ps1).
function Set-CartesRelues($c) {
    $s = $c.Suivi
    if ($c -ne $script:Chat -or -not $s -or -not $s.Borne) { return }
    $fil = $c.Ui.CFil.Children; $fin = $fil.IndexOf($s.Borne)
    for ($i = $s.Tours.Count - 1; $i -ge 0; $i--) {
        $t = $s.Tours[$i]; if (-not $t.Relu -or -not $t.message) { continue }
        if ($t.Bulle) { $fin = $fil.IndexOf($t.Bulle); continue }
        $suivant = $fin                                      # message d'apres : la carte se place juste avant
        for ($k = $fin - 1; $k -ge 0; $k--) {
            if ($fil[$k].HorizontalAlignment -ne 'Right' -or -not $fil[$k].Tag.Recherche) { continue }
            if (([string]$fil[$k].Tag.Recherche).StartsWith($t.message)) { $t.Bulle = $fil[$k]; $t.Ancre = $fil[$suivant - 1]; Add-CarteModifs $s $t; $fin = $k; break }
            $suivant = $k
        }
        if (-not $t.Bulle -and $c.HistoriqueReste) { return }   # son message n'est pas encore affiche
    }
}

# ---------- carte dans le fil ----------
function New-TexteModifs([string]$t, [string]$couleur = '#Texte', [double]$taille = 13) {
    $x = New-Object Windows.Controls.TextBlock; $x.Text = $t; $x.Foreground = Get-Brosse $couleur; $x.FontSize = $taille; $x.VerticalAlignment = 'Center'; $x.TextTrimming = 'CharacterEllipsis'
    return $x
}
$CouleursModifs = @{ 'Nouveau' = '#Menthe'; 'Supprimé' = '#Corail'; 'Modifié' = '#Ambre' }
function Add-CarteModifs($s, $t) {
    $c = $script:Chat
    if (-not $c -or $c.Suivi -ne $s) { return }
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#Carte'; $b.BorderBrush = Get-Brosse '#MentheFonce'; $b.BorderThickness = 1; $b.CornerRadius = 12; $b.Padding = '14,10,8,10'; $b.Margin = '0,8,30,8'
    $sp = New-Object Windows.Controls.StackPanel; $b.Child = $sp
    if ($t.nb) {
        $dp = New-Object Windows.Controls.DockPanel
        $voir = New-Object Windows.Controls.Button; $voir.Style = $c.Vue.FindResource('BtnNu'); $voir.Foreground = Get-Brosse '#Menthe'; $voir.Content = 'Voir les changements'; $voir.Padding = '10,5'; $voir.Margin = '8,0,0,0'
        $voir.Tag = @{ t = $t; chemin = '' }; $voir.Add_Click({ param($b) Open-CarteModifs $b.Tag }); [Windows.Controls.DockPanel]::SetDock($voir, 'Right'); [void]$dp.Children.Add($voir)
        $tete = New-Object Windows.Controls.StackPanel; $tete.Orientation = 'Horizontal'
        $x = New-TexteModifs $t.titre; $x.FontWeight = 'SemiBold'; [void]$tete.Children.Add($x)
        if ($t.plus) { $x = New-TexteModifs "+$($t.plus)" '#Menthe' 12.5; $x.Margin = '12,0,0,0'; [void]$tete.Children.Add($x) }
        if ($t.moins) { $x = New-TexteModifs "−$($t.moins)" '#Corail' 12.5; $x.Margin = '8,0,0,0'; [void]$tete.Children.Add($x) }
        [void]$dp.Children.Add($tete); [void]$sp.Children.Add($dp)
        foreach ($n in @($t.noms)) {
            $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource('BtnMenu'); $bt.Padding = '8,4'; $bt.Margin = '-8,1,0,0'; $bt.HorizontalAlignment = 'Left'; $bt.ToolTip = ([string]$n.chemin).Replace('/', '\')
            $l = New-Object Windows.Controls.StackPanel; $l.Orientation = 'Horizontal'
            $e = $CouleursModifs[[string]$n.libelle]; if (-not $e) { $e = '#Gris' }
            $x = New-TexteModifs $n.libelle $e 12; $x.Width = 66; [void]$l.Children.Add($x)
            $x = New-TexteModifs $n.nom; $x.MaxWidth = 420; [void]$l.Children.Add($x)
            $bt.Content = $l; $bt.Tag = @{ t = $t; chemin = [string]$n.chemin }; $bt.Add_Click({ param($b) Open-CarteModifs $b.Tag }); [void]$sp.Children.Add($bt)
        }
        if ($t.nb -gt @($t.noms).Count) { $n = $t.nb - @($t.noms).Count; $x = New-TexteModifs "et $n autre$(if ($n -gt 1) { 's' })" '#Gris' 12; $x.Margin = '0,4,0,0'; [void]$sp.Children.Add($x) }
    }
    if ($t.Tot) { $x = New-TexteModifs 'Premier passage dans ce dossier : les tout premiers changements de cette réponse peuvent manquer ici.' '#Ambre' 12; $x.TextWrapping = 'Wrap'; $x.Margin = '0,4,0,0'; [void]$sp.Children.Add($x) }
    if ($t.hors.Count) {
        $x = New-TexteModifs ("Aussi modifié hors du dossier du projet, sans avant / après : " + ($t.hors -join ', ')) '#Ambre' 12; $x.TextWrapping = 'Wrap'; $x.Margin = '0,4,0,0'; [void]$sp.Children.Add($x)
    }
    $fil = $c.Ui.CFil.Children; $k = if ($t.Ancre) { $fil.IndexOf($t.Ancre) } else { -1 }
    if ($k -ge 0) { $fil.Insert($k + 1, $b) } else { [void]$fil.Add($b) }
    $t.Carte = $b
}
function Open-CarteModifs($x) { Show-ModifsChat $script:Chat.Suivi.Tours.IndexOf($x.t) $x.chemin }

# lignes en vert et rouge : panneau, et demande d'accord (accord.ps1)
$LignesXaml = @'
    <Style x:Key="RangLigne" TargetType="ListBoxItem">
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Focusable" Value="True"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Grid><ContentPresenter/><Border x:Name="b" Background="White" Opacity="0" IsHitTestVisible="False"/></Grid>
        <ControlTemplate.Triggers><Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.10"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <DataTemplate x:Key="UneLigne">
      <Border x:Name="f" Padding="0,1.5">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="46"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <TextBlock x:Name="n" Text="{Binding NumApres}" Foreground="#Sourd" FontSize="11.5" TextAlignment="Right" Margin="0,0,8,0"/>
          <TextBlock x:Name="g" Grid.Column="1" Text="{Binding Genre}" FontSize="12.5"/>
          <TextBlock x:Name="t" Grid.Column="2" TextWrapping="Wrap" FontSize="12.5" Foreground="#Doux" Margin="0,0,8,0"><Run Text="{Binding Debut, Mode=OneTime}"/><Run Text="{Binding Milieu, Mode=OneTime}"><Run.Style><Style TargetType="Run"><Style.Triggers><DataTrigger Binding="{Binding Genre}" Value="+"><Setter Property="Background" Value="#AjoutBord"/></DataTrigger><DataTrigger Binding="{Binding Genre}" Value="-"><Setter Property="Background" Value="#RetraitBord"/></DataTrigger></Style.Triggers></Style></Run.Style></Run><Run Text="{Binding Fin, Mode=OneTime}"/></TextBlock>
        </Grid>
      </Border>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding Genre}" Value="+"><Setter TargetName="f" Property="Background" Value="#AjoutFond"/><Setter TargetName="g" Property="Foreground" Value="#Menthe"/><Setter TargetName="t" Property="Foreground" Value="#Texte"/></DataTrigger>
        <DataTrigger Binding="{Binding Genre}" Value="-"><Setter TargetName="f" Property="Background" Value="#RetraitFond"/><Setter TargetName="g" Property="Foreground" Value="#Corail"/><Setter TargetName="n" Property="Text" Value="{Binding NumAvant}"/></DataTrigger>
        <DataTrigger Binding="{Binding Genre}" Value="@"><Setter TargetName="f" Property="Background" Value="#Carte"/><Setter TargetName="g" Property="Visibility" Value="Hidden"/><Setter TargetName="t" Property="Foreground" Value="#Sourd"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
'@
# ---------- panneau ----------
$ModifsXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TextElement.Foreground="#Texte" Background="#Creux">
  <Grid.Resources>
__STYLES__
    <Style x:Key="Mode" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#Gris"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12.5"/><Setter Property="Margin" Value="0,0,2,6"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="7" Padding="8,5"><ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#Texte"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#Menthe"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#MentheFond"/><Setter Property="Foreground" Value="White"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Rang" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="b" Background="Transparent" CornerRadius="7" Padding="10,6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#Entete"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#MentheFond"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <DataTemplate x:Key="UnFichier">
      <DockPanel ToolTip="{Binding Chemin}">
        <TextBlock x:Name="e" DockPanel.Dock="Left" Text="{Binding Libelle}" Width="66" FontSize="12" Foreground="#Gris" VerticalAlignment="Center"/>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Margin="10,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="{Binding TextePlus}" Foreground="#Menthe" FontSize="12"/><TextBlock Text="{Binding TexteMoins}" Foreground="#Corail" FontSize="12" Margin="7,0,0,0"/>
        </StackPanel>
        <TextBlock TextTrimming="CharacterEllipsis" VerticalAlignment="Center"><Run Text="{Binding Nom, Mode=OneTime}"/><Run Text="   "/><Run Text="{Binding Detail, Mode=OneTime}" Foreground="#Gris" FontSize="12"/></TextBlock>
      </DockPanel>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding Etat}" Value="A"><Setter TargetName="e" Property="Foreground" Value="#Menthe"/></DataTrigger>
        <DataTrigger Binding="{Binding Etat}" Value="D"><Setter TargetName="e" Property="Foreground" Value="#Corail"/></DataTrigger>
        <DataTrigger Binding="{Binding Etat}" Value="M"><Setter TargetName="e" Property="Foreground" Value="#Ambre"/></DataTrigger>
      </DataTemplate.Triggers>
    </DataTemplate>
__LIGNES__
  </Grid.Resources>
  <Thumb x:Name="MBord" Width="8" HorizontalAlignment="Left" Cursor="SizeWE" Panel.ZIndex="5" ToolTip="Glisser pour élargir">
    <Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="Transparent"><Border Width="1" HorizontalAlignment="Left" Background="#Trait"/></Border></ControlTemplate></Thumb.Template>
  </Thumb>
  <Grid Margin="14,8,6,6">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <DockPanel>
      <Button x:Name="MFermer" DockPanel.Dock="Right" Style="{StaticResource BtnNu}" Content="✕" Margin="0" ToolTip="Fermer le panneau" AutomationProperties.Name="Fermer les modifications"/>
      <StackPanel x:Name="MVersions" DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="MPrec" Style="{StaticResource BtnNu}" Content="‹" FontSize="16" Padding="9,3" Margin="0" ToolTip="Réponse précédente" AutomationProperties.Name="Version précédente"/>
        <TextBlock x:Name="MNumero" VerticalAlignment="Center" FontSize="12.5" Foreground="#Doux"/>
        <Button x:Name="MSuiv" Style="{StaticResource BtnNu}" Content="›" FontSize="16" Padding="9,3" Margin="0" ToolTip="Réponse suivante" AutomationProperties.Name="Version suivante"/>
        <Button x:Name="MTout" Style="{StaticResource BtnNu}" Content="Tout" FontSize="12.5" Margin="2,0,6,0" ToolTip="Tous les changements depuis le début de la discussion"/>
      </StackPanel>
      <TextBlock Text="Modifications" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
    </DockPanel>
    <TextBlock x:Name="MSous" Grid.Row="1" Foreground="#Gris" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,8,8"/>
    <ListBox x:Name="MListe" Grid.Row="2" MaxHeight="172" Background="Transparent" BorderThickness="0" Foreground="#Texte" ItemContainerStyle="{StaticResource Rang}" ItemTemplate="{StaticResource UnFichier}"
             ScrollViewer.HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="Fichiers modifiés"/>
    <StackPanel Grid.Row="3" Margin="0,8,0,0">
      <Border Height="1" Background="#Trait" Margin="0,0,8,8"/>
      <DockPanel LastChildFill="False" Margin="0,0,8,0">
        <WrapPanel x:Name="MModes" DockPanel.Dock="Left">
          <RadioButton x:Name="MApercu" Style="{StaticResource Mode}" Content="Aperçu"/>
          <RadioButton x:Name="MDiff" Style="{StaticResource Mode}" Content="Changements"/>
          <RadioButton x:Name="MApres" Style="{StaticResource Mode}" Content="Fichier"/>
          <RadioButton x:Name="MAvant" Style="{StaticResource Mode}" Content="Avant"/>
        </WrapPanel>
        <WrapPanel DockPanel.Dock="Right" HorizontalAlignment="Right">
          <Button x:Name="MCopier" Style="{StaticResource BtnNu}" Content="Copier" FontSize="12.5" Padding="6,5" Margin="0,0,0,6" ToolTip="Copier le texte du fichier"/>
          <Button x:Name="MOuvrir" Style="{StaticResource BtnNu}" Content="Ouvrir" FontSize="12.5" Padding="6,5" Margin="0,0,0,6" ToolTip="Ouvrir le fichier dans son logiciel habituel"/>
          <Button x:Name="MDossier" Style="{StaticResource BtnNu}" Content="Dossier" FontSize="12.5" Padding="6,5" Margin="0,0,0,6" ToolTip="Montrer le fichier dans l’Explorateur"/>
          <Button x:Name="MAnnuler" Style="{StaticResource BtnDanger}" Content="Annuler" FontSize="12.5" Padding="8,5" Margin="4,0,0,6"/>
        </WrapPanel>
      </DockPanel>
      <TextBlock x:Name="MNote" Foreground="#Gris" FontSize="12" TextWrapping="Wrap" Margin="0,0,8,6" Visibility="Collapsed"/>
    </StackPanel>
    <Border Grid.Row="4" Background="#Rail" CornerRadius="8" Margin="0,0,8,4" ClipToBounds="True">
      <Grid x:Name="MCorps">
        <ListBox x:Name="MLignes" Background="Transparent" BorderThickness="0" Padding="0,4" SelectionMode="Extended" FontFamily="Cascadia Mono, Consolas" ItemContainerStyle="{StaticResource RangLigne}" ItemTemplate="{StaticResource UneLigne}"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" VirtualizingPanel.ScrollUnit="Pixel" AutomationProperties.Name="Contenu du fichier"/>
        <RichTextBox x:Name="MRiche" IsReadOnly="True" Background="Transparent" BorderThickness="0" Foreground="#Texte" Padding="14,10" VerticalScrollBarVisibility="Auto" Visibility="Collapsed"/>
        <Grid x:Name="MImages" Visibility="Collapsed" Margin="10">
          <Grid.ColumnDefinitions><ColumnDefinition x:Name="MColAvant" Width="*"/><ColumnDefinition x:Name="MColApres" Width="*"/></Grid.ColumnDefinitions>
          <DockPanel><TextBlock DockPanel.Dock="Top" Text="Avant" Foreground="#Corail" FontSize="12" Margin="4"/><Image x:Name="MImgAvant" Stretch="Uniform" StretchDirection="DownOnly" Margin="4"/></DockPanel>
          <DockPanel Grid.Column="1"><TextBlock DockPanel.Dock="Top" Text="Après" Foreground="#Menthe" FontSize="12" Margin="4"/><Image x:Name="MImgApres" Stretch="Uniform" StretchDirection="DownOnly" Margin="4"/></DockPanel>
        </Grid>
        <Border x:Name="MWeb" Visibility="Collapsed"/>
      </Grid>
    </Border>
  </Grid>
</Grid>
'@
function Initialize-SuiviChat($w) {
    $w.FindName('CModifs').Add_Click({ if (Test-ModifsOuvert) { Close-ModifsChat -Voulu } else { Show-ModifsChat } })
    $w.FindName('CAtelier').Parent.Add_SizeChanged({ if (Test-ModifsOuvert) { Set-PlaceModifs } })
    Reset-SuiviChat
}
function Update-BoutonModifs { $c = $script:Chat; $c.Vue.FindName('CModifs').Visibility = $(if ($c.Suivi.Tours.Count) { 'Visible' } else { 'Collapsed' }) }
function Test-ModifsOuvert { $c = $script:Chat; return [bool]($c -and $c.Modifs -and $c.Vue.FindName('CAtelier').Child -eq $c.Modifs.El) }
function Get-LargeurModifs { return $script:Chat.Vue.FindName('CAtelier').Parent.ActualWidth }
# a cote de la discussion ; par-dessus quand la fenetre est etroite
function Set-PlaceModifs {
    $c = $script:Chat; $endroit = $c.Vue.FindName('CAtelier'); $col = $c.Vue.FindName('CAtelierCol'); $large = (Get-LargeurModifs) -ge 900
    [Windows.Controls.Grid]::SetColumn($endroit, $(if ($large) { 1 } else { 0 })); [Windows.Controls.Grid]::SetColumnSpan($endroit, $(if ($large) { 1 } else { 2 }))
    [Windows.Controls.Panel]::SetZIndex($endroit, $(if ($large) { 0 } else { 5 })); $endroit.Margin = $(if ($large) { '10,0,0,0' } else { '0' })
    $c.Modifs.Ui.MBord.Visibility = $(if ($large) { 'Visible' } else { 'Collapsed' })
    if (-not $large) { $col.Width = [Windows.GridLength]::Auto } elseif (-not $col.Width.IsStar) { $col.Width = [Windows.GridLength]::new($c.Modifs.Part, 'Star') }
}
function New-VueModifs {
    $el = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs($ModifsXaml.Replace('__STYLES__', $StylesXaml).Replace('__LIGNES__', $LignesXaml))); $u = @{}
    foreach ($n in 'MBord', 'MFermer', 'MVersions', 'MPrec', 'MNumero', 'MSuiv', 'MTout', 'MSous', 'MListe', 'MModes', 'MApercu', 'MDiff', 'MApres', 'MAvant', 'MCopier', 'MOuvrir', 'MDossier', 'MAnnuler', 'MNote', 'MLignes', 'MRiche', 'MImages', 'MColAvant', 'MColApres', 'MImgAvant', 'MImgApres', 'MWeb') { $u[$n] = $el.FindName($n) }
    $script:Chat.Modifs = @{ El = $el; Ui = $u; Index = 0; Tour = $null; Comp = $null; Fichier = $null; Vue = $null; Voulu = ''; Suit = $true; Jeton = 0; Part = 1.0; Web = $null; Cible = '' }
    $u.MFermer.Add_Click({ Close-ModifsChat -Voulu })
    $u.MPrec.Add_Click({ $v = $script:Chat.Modifs; Set-VersionModifs $(if ($v.Index -lt 0) { $script:Chat.Suivi.Tours.Count - 1 } else { $v.Index - 1 }) })
    $u.MSuiv.Add_Click({ Set-VersionModifs ($script:Chat.Modifs.Index + 1) })
    $u.MTout.Add_Click({ Set-VersionModifs $(if ($script:Chat.Modifs.Index -lt 0) { $script:Chat.Suivi.Tours.Count - 1 } else { -1 }) })
    $u.MListe.Add_SelectionChanged({ Show-FichierModifs })
    foreach ($n in 'MApercu', 'MDiff', 'MApres', 'MAvant') { $u[$n].Add_Click({ param($b) $script:Chat.Modifs.Voulu = $b.Name; Show-ContenuModifs }) }
    $u.MCopier.Add_Click({ $r = $script:Chat.Modifs.Vue; try { [Windows.Clipboard]::SetText($(if ($null -ne $r.TexteApres) { $r.TexteApres } else { $r.TexteAvant })); Show-Toast 'Texte copié.' 'Vert' } catch { Show-Toast 'Copie impossible, réessaie.' 'Jaune' } })
    $u.MOuvrir.Add_Click({ Open-FichierModifs }); $u.MDossier.Add_Click({ Open-FichierModifs -Dossier }); $u.MAnnuler.Add_Click({ Undo-FichierModifs })
    $u.MLignes.Add_PreviewKeyDown({ param($l, $ev)
        if ($ev.Key -eq 'C' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and $l.SelectedItems.Count) {
            $ev.Handled = $true; $choix = @{}; foreach ($x in $l.SelectedItems) { $choix[$x] = $true }
            try { [Windows.Clipboard]::SetText((@($l.Items | Where-Object { $choix[$_] } | ForEach-Object { "$($_.Debut)$($_.Milieu)$($_.Fin)" }) -join "`r`n")) } catch {}
        } })
    $u.MBord.Add_DragDelta({ param($b, $ev)
        $c = $script:Chat; $total = Get-LargeurModifs; $n = [Math]::Max(320, [Math]::Min($total - 320, $c.Vue.FindName('CAtelier').ActualWidth + 10 - $ev.HorizontalChange))
        $c.Modifs.Part = $n / ($total - $n); $c.Vue.FindName('CAtelierCol').Width = [Windows.GridLength]::new($c.Modifs.Part, 'Star') })
}
function Show-ModifsChat([int]$index = [int]::MaxValue, [string]$chemin = '') {
    $c = $script:Chat; if (-not $c.Suivi.Tours.Count) { return }
    if (-not (Test-ModifsOuvert)) {
        Close-AtelierChat   # une seule chose a la fois a droite
        if (-not $c.Modifs) { New-VueModifs }
        $endroit = $c.Vue.FindName('CAtelier'); $endroit.Child = $c.Modifs.El; $endroit.Visibility = 'Visible'; $c.Suivi.Ferme = $false
        Set-PlaceModifs
    }
    $c.Modifs.Cible = $chemin
    Set-VersionModifs ([Math]::Min($index, $c.Suivi.Tours.Count - 1))
}
function Close-ModifsChat([switch]$Voulu) {
    $c = $script:Chat; if (-not $c -or -not $c.Modifs) { return }
    if ($Voulu) { $c.Suivi.Ferme = $true }   # ferme par l'utilisateur : ne se rouvre plus seul dans cette discussion
    Close-WebModifs
    if (Test-ModifsOuvert) {
        $endroit = $c.Vue.FindName('CAtelier'); $endroit.Child = $null; $endroit.Visibility = 'Collapsed'; $c.Vue.FindName('CAtelierCol').Width = [Windows.GridLength]::Auto
        [Windows.Controls.Grid]::SetColumn($endroit, 1); [Windows.Controls.Grid]::SetColumnSpan($endroit, 1); [Windows.Controls.Panel]::SetZIndex($endroit, 0); $endroit.Margin = '10,0,0,0'
    }
    $c.Modifs = $null
}
function Update-VersionModifs {
    $c = $script:Chat; $v = $c.Modifs; $u = $v.Ui; $n = $c.Suivi.Tours.Count; $t = $v.Tour
    $u.MVersions.Visibility = $(if ($n -gt 1) { 'Visible' } else { 'Collapsed' })
    $u.MNumero.Text = $(if ($v.Index -lt 0) { "$n réponses" } else { "$($v.Index + 1) sur $n" })
    $u.MPrec.IsEnabled = $v.Index -ne 0; $u.MSuiv.IsEnabled = $v.Index -ge 0 -and $v.Index -lt $n - 1
    $u.MTout.Foreground = Get-Brosse $(if ($v.Index -lt 0) { '#Menthe' } else { '#Gris' })
    $msg = ($t.message -replace '\s+', ' ').Trim(); if ($msg.Length -gt 60) { $msg = $msg.Substring(0, 57) + '…' }
    $u.MSous.Text = $(if ($v.Index -lt 0) { 'Depuis le début de la discussion' } else { @($(if ($msg) { "« $msg »" }), $t.heure.ToString($(if ($t.heure.Date -eq (Get-Date).Date) { 'HH:mm' } else { 'dd/MM HH:mm' })), $t.titre | Where-Object { $_ }) -join '  ·  ' })
}
function Set-VersionModifs([int]$i) {
    $c = $script:Chat; $v = $c.Modifs; $s = $c.Suivi; $n = $s.Tours.Count
    $v.Index = $i; $v.Suit = $i -eq $n - 1; $v.Tour = $(if ($i -ge 0) { $s.Tours[$i] } else { $null })
    Update-VersionModifs
    if ($i -ge 0 -and $v.Tour.comp.Fichiers) { Set-ListeModifs $v.Tour.comp; return }
    $a = if ($i -ge 0) { $v.Tour.comp.Avant } else { $s.Tours[0].comp.Avant }; $b = if ($i -ge 0) { $v.Tour.comp.Apres } else { $s.Tours[$n - 1].comp.Apres }
    $jeton = ++$v.Jeton
    Add-AttenteSuivi $s.Moteur.ComparerPhotos($a, $b) { param($r, $err, $x)
        if ($x.v.Jeton -ne $x.jeton -or $script:Chat.Modifs -ne $x.v) { return }
        if ($err) { Show-NoteModifs $err; return }
        if ($x.v.Tour) { $x.v.Tour.comp = $r }
        Set-ListeModifs $r
        if (-not $r.Fichiers.Count) { Show-NoteModifs $(if ($x.v.Tour) { 'Cette version n''est plus disponible.' } else { 'Au total, rien n''a changé : les fichiers sont revenus comme au début.' }) }
    } @{ v = $v; jeton = $jeton }
}
function Set-ListeModifs($r) {
    $v = $script:Chat.Modifs; $l = $v.Ui.MListe; $garde = if ($v.Cible) { $v.Cible } elseif ($v.Fichier) { $v.Fichier.Chemin } else { '' }
    $v.Comp = $r; $v.Cible = ''; $v.Muet = $true
    $l.ItemsSource = $r.Fichiers
    $choix = @($r.Fichiers | Where-Object { $_.Chemin -eq $garde })[0]; if (-not $choix -and $r.Fichiers.Count) { $choix = $r.Fichiers[0] }
    $l.SelectedItem = $choix; $v.Muet = $false
    if ($choix) { $l.ScrollIntoView($choix) }
    Show-FichierModifs
}
function Show-NoteModifs([string]$t) { $n = $script:Chat.Modifs.Ui.MNote; $n.Text = $t; $n.Visibility = $(if ($t) { 'Visible' } else { 'Collapsed' }) }
function Get-CheminModifs($f) { return Join-Path $script:Chat.Suivi.Dossier $f.Chemin.Replace('/', '\') }
function Show-FichierModifs {
    $v = $script:Chat.Modifs; if ($v.Muet) { return }
    $u = $v.Ui; $f = $u.MListe.SelectedItem; $meme = $f -and $v.Fichier -and $v.Fichier.Chemin -eq $f.Chemin
    $v.Fichier = $f; $jeton = ++$v.Jeton
    if (-not $meme) { $v.Vue = $null; $v.Voulu = ''; $u.MLignes.ItemsSource = $null; Close-WebModifs; foreach ($n in 'MRiche', 'MImages') { $u[$n].Visibility = 'Collapsed' } }
    foreach ($n in 'MModes', 'MCopier', 'MOuvrir', 'MDossier', 'MAnnuler') { $u[$n].Visibility = $(if ($f) { 'Visible' } else { 'Collapsed' }) }
    if (-not $f) { $u.MLignes.ItemsSource = $null; return }
    if (-not $meme) { $u.MModes.Visibility = 'Hidden'; $u.MCopier.Visibility = 'Collapsed'; Show-NoteModifs 'Lecture…' }   # un document Word, Excel ou PDF prend une ou deux secondes
    $la = Test-Path -LiteralPath (Get-CheminModifs $f)
    $u.MOuvrir.IsEnabled = $la
    Update-AnnulerModifs
    Add-AttenteSuivi $script:Chat.Suivi.Moteur.Voir($v.Comp.Avant, $v.Comp.Apres, $f) { param($r, $err, $x)
        if ($script:Chat.Modifs -ne $x.v -or $x.v.Jeton -ne $x.jeton) { return }
        $x.v.Vue = if ($err) { [QwenUi.Natif+VueFichier]@{ Genre = 'message'; Message = $err } } else { $r }
        Show-ContenuModifs -Garder:$x.meme
    } @{ v = $v; jeton = $jeton; meme = $meme }
}
function Get-DefilementModifs($el) {
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $i++) {
        $x = [Windows.Media.VisualTreeHelper]::GetChild($el, $i); if ($x -is [Windows.Controls.ScrollViewer]) { return $x }
        $y = Get-DefilementModifs $x; if ($y) { return $y }
    }
}
function Show-ContenuModifs([switch]$Garder) {
    $v = $script:Chat.Modifs; $u = $v.Ui; $r = $v.Vue; $f = $v.Fichier; if (-not $r) { return }
    $texte = $r.Genre -eq 'texte'; $page = $texte -and $f.Etat -ne 'D' -and $f.Chemin -match '\.(html?|svg)$' -and (Test-Path -LiteralPath (Get-CheminModifs $f)); $md = $texte -and $f.Etat -ne 'D' -and $f.Chemin -match '\.(md|markdown)$'
    $possible = @{ MApercu = $page -or $md; MDiff = $texte -and $r.Lignes.Count -and $f.Etat -in 'M', 'R'; MApres = $texte -and $null -ne $r.TexteApres; MAvant = $texte -and $null -ne $r.TexteAvant }
    $u.MModes.Visibility = 'Visible'
    foreach ($n in $possible.Keys) { $u[$n].Visibility = $(if ($possible[$n]) { 'Visible' } else { 'Collapsed' }) }
    $mode = $v.Voulu
    if (-not $mode -or -not $possible[$mode]) { $mode = @($(if ($f.Etat -eq 'A') { 'MApercu' }), 'MDiff', 'MApres', 'MAvant' | Where-Object { $_ -and $possible[$_] })[0] }
    if ($mode) { $u[$mode].IsChecked = $true }
    $u.MCopier.Visibility = $(if ($texte) { 'Visible' } else { 'Collapsed' })
    $note = @([string]$r.Message; if ($r.Extrait) { 'Texte tiré du document : ouvre-le pour voir sa mise en page.' }; if ($mode -eq 'MApercu' -and $page) { 'La page telle qu''elle est maintenant.' }) | Where-Object { $_ }
    Show-NoteModifs ($note -join ' ')
    if ($mode -ne 'MApercu' -or -not $page) { Close-WebModifs }
    $u.MImages.Visibility = $(if ($r.Genre -eq 'image') { 'Visible' } else { 'Collapsed' })
    $u.MRiche.Visibility = $(if ($mode -eq 'MApercu' -and $md) { 'Visible' } else { 'Collapsed' })
    $u.MLignes.Visibility = $(if ($texte -and $mode -and $mode -ne 'MApercu') { 'Visible' } else { 'Collapsed' })
    if ($r.Genre -eq 'image') {
        $etoile = [Windows.GridLength]::new(1, 'Star'); $zero = [Windows.GridLength]::new(0)
        foreach ($x in @('MImgAvant', $r.ImageAvant, 'MColAvant'), @('MImgApres', $r.ImageApres, 'MColApres')) {
            $u[$x[2]].Width = $(if ($x[1]) { $etoile } else { $zero }); $u[$x[0]].Source = $null
            if ($x[1]) { try { $b = New-Object Windows.Media.Imaging.BitmapImage; $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.DecodePixelWidth = 1200; $b.UriSource = [uri]$x[1]; $b.EndInit(); $b.Freeze(); $u[$x[0]].Source = $b } catch { Show-NoteModifs 'Cette image ne peut pas être affichée ici. Ouvre-la pour la voir.' } }
        }
    } elseif ($mode -eq 'MApercu') { if ($page) { Show-WebModifs (Get-CheminModifs $f) } else { $u.MRiche.Document = ConvertTo-Document $r.TexteApres } }
    elseif ($mode) {
        $d = Get-DefilementModifs $u.MLignes; $y = if ($Garder -and $d) { $d.VerticalOffset } else { 0 }
        # affectations directes : passee par $(...), une liste d'une seule ligne n'est plus une liste
        if ($mode -eq 'MDiff') { $u.MLignes.ItemsSource = $r.Lignes }
        elseif ($mode -eq 'MApres') { $u.MLignes.ItemsSource = [QwenUi.Natif+SuiviDossier]::EnLignes($r.TexteApres) }
        else { $u.MLignes.ItemsSource = [QwenUi.Natif+SuiviDossier]::EnLignes($r.TexteAvant) }
        if ($d) { $u.MLignes.UpdateLayout(); $d.ScrollToVerticalOffset($y) }
    }
}

# ---------- apercu d'une page : comme dans un navigateur, mais sans sortir de la page ----------
function Close-WebModifs {
    $v = $script:Chat.Modifs; if (-not $v.Web) { return }
    $x = $v.Web; $v.Web = $null; $v.WebChemin = ''; $v.Ui.MWeb.Child = $null; $v.Ui.MWeb.Visibility = 'Collapsed'; $x.Dispose()
}
function Show-WebModifs([string]$chemin) {
    $v = $script:Chat.Modifs
    if ($v.Web -and $v.WebChemin -eq $chemin) { if ($v.Web.CoreWebView2) { $v.Web.CoreWebView2.Reload() }; return }
    Close-WebModifs
    if ($ModeTest) { $v.ApercuDemande = $chemin; return }
    try {
        $sdk = Join-Path $HubDir 'WebView2'
        foreach ($n in 'Core', 'Wpf') { [void][Reflection.Assembly]::LoadFrom((Join-Path $sdk "Microsoft.Web.WebView2.$n.dll")) }
        if (-not $script:LabChargeur) {
            $arch = if (-not [Environment]::Is64BitProcess) { 'x86' } elseif ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
            [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath((Join-Path $sdk $arch)); $script:LabChargeur = $true
        }
        $w = New-Object Microsoft.Web.WebView2.Wpf.WebView2; $opt = New-Object Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
        $opt.UserDataFolder = Join-Path $LaboDonnees 'vue-modifs'; $w.CreationProperties = $opt; $w.DefaultBackgroundColor = [Drawing.Color]::White
        $w.Add_CoreWebView2InitializationCompleted({ param($sender, $ev)
            if ($sender -ne $script:Chat.Modifs.Web) { return }
            if (-not $ev.IsSuccess) { Close-WebModifs; Show-NoteModifs 'Aperçu indisponible sur ce PC. Le bouton « Ouvrir » montre la page dans le navigateur.'; return }
            $core = $sender.CoreWebView2; $core.Settings.AreHostObjectsAllowed = $false; $core.Settings.IsWebMessageEnabled = $false; $core.Settings.AreDevToolsEnabled = $false
            $core.Add_NewWindowRequested({ param($a, $e) $e.Handled = $true }); $core.Add_DownloadStarting({ param($a, $e) $e.Cancel = $true }); $core.Add_PermissionRequested({ param($a, $e) $e.State = 'Deny' })
            $core.Add_NavigationStarting({ param($a, $e) $ok = $false; try { $x = [uri]$e.Uri; $ok = $x.IsFile -and $x.LocalPath -eq $script:Chat.Modifs.WebChemin } catch {}; if (-not $ok) { $e.Cancel = $true } })
        })
        $v.Web = $w; $v.WebChemin = $chemin; $v.Ui.MWeb.Child = $w; $v.Ui.MWeb.Visibility = 'Visible'; $w.Source = [uri]$chemin
    } catch { Close-WebModifs; Show-NoteModifs 'Aperçu indisponible sur ce PC. Le bouton « Ouvrir » montre la page dans le navigateur.' }
}

# ---------- ouvrir, annuler ----------
function Open-FichierModifs([switch]$Dossier) {
    $f = $script:Chat.Modifs.Fichier; $endroit = Get-CheminModifs $f; $la = Test-Path -LiteralPath $endroit
    if ($Dossier -or -not $la -or $endroit -match '\.(exe|com|msi|msp|scr|cpl|lnk|url|jar|dll|appx|msix)$') {   # jamais lance d'ici
        if ($la) { Start-Process explorer.exe -ArgumentList "/select,`"$endroit`"" } else { $d = Split-Path $endroit; if (Test-Path -LiteralPath $d) { Start-Process explorer.exe -ArgumentList "`"$d`"" } }
    } elseif ($endroit -match '\.(bat|cmd|ps1|psm1|psd1|vbs|vbe|js|jse|mjs|wsf|wsh|hta|reg|py|pyw|rb|sh|inf)$') { Start-Process notepad.exe -ArgumentList "`"$endroit`"" }   # un script s'ouvre pour etre lu
    else { try { Start-Process -FilePath $endroit } catch { Show-Toast 'Aucun logiciel n''ouvre ce type de fichier.' 'Jaune' } }
}
function Get-CleRemis { $v = $script:Chat.Modifs; return "$($v.Comp.Avant)>$($v.Fichier.Chemin)" }
function Update-AnnulerModifs {
    $c = $script:Chat; $v = $c.Modifs; $b = $v.Ui.MAnnuler; $f = $v.Fichier; $remis = $c.Suivi.Remis[(Get-CleRemis)]
    $b.Visibility = $(if ($f.Lourd) { 'Collapsed' } else { 'Visible' })
    $b.Content = $(if ($remis) { 'Rétablir' } else { 'Annuler' })
    $b.ToolTip = $(if ($remis) { 'Remettre les changements que tu viens d''annuler' } else { switch ($f.Etat) { 'A' { 'Retirer ce nouveau fichier (il part à la corbeille)' } 'D' { 'Faire revenir ce fichier' } 'R' { 'Lui rendre son ancien nom et son ancien contenu' } default { 'Remettre ce fichier comme il était avant' } } })
}
function Undo-FichierModifs {
    $c = $script:Chat; $v = $c.Modifs; $f = $v.Fichier; $s = $c.Suivi; $cle = Get-CleRemis; $remis = $s.Remis[$cle]
    if ($c.Occupe) { Show-Toast 'Qwen travaille encore : attends la fin de sa réponse.' 'Jaune'; return }
    if (-not $remis) {
        $suite = if ($v.Index -ge 0 -and $v.Index -lt $s.Tours.Count - 1) { "`n`nLes changements faits ensuite sur ce fichier partiront aussi." } else { '' }
        $quoi = switch ($f.Etat) { 'A' { "Retirer « $($f.Nom) », que Qwen a créé ?`n`nIl part à la corbeille." } 'D' { "Faire revenir « $($f.Nom) » ?" } default { "Remettre « $($f.Nom) » comme avant ?" } }
        if (-not (Confirm-Action "$quoi$suite`n`nLe bouton « Rétablir » permet de changer d'avis." 'Annuler un changement')) { return }
    }
    $v.Ui.MAnnuler.IsEnabled = $false
    Add-AttenteSuivi $s.Moteur.Etablir($(if ($remis) { $remis } else { $v.Comp.Avant }), $f) { param($r, $err, $x)
        $x.v.Ui.MAnnuler.IsEnabled = $true
        if ($err) { Show-Toast "Annulation impossible : $err" 'Rouge'; return }
        if ($x.remis) { $x.s.Remis.Remove($x.cle) } else { $x.s.Remis[$x.cle] = $r }
        $c = $script:Chat; if (-not $c -or $c.Suivi -ne $x.s) { return }
        [void](Add-Note $(if ($x.remis) { "↪ « $($x.f.Nom) » : changements rétablis." } else { "↩ « $($x.f.Nom) » remis comme avant." }) '#Menthe')
        # Qwen ne voit pas ce retour en arriere : on le previent au prochain message
        $noms = @($x.s.Remis.Keys | ForEach-Object { $_.Substring($_.IndexOf('>', $_.LastIndexOf('|') + 1) + 1) } | Sort-Object -Unique)
        $c.NoteRestauration = $(if ($noms.Count) { "[Note du HUB : l'utilisateur a annulé tes changements dans : $($noms -join ', '). Relis ces fichiers avant de les modifier.]" } else { $null })
        if ($c.Modifs -eq $x.v -and $x.v.Fichier) { Update-AnnulerModifs; $x.v.Ui.MOuvrir.IsEnabled = Test-Path -LiteralPath (Get-CheminModifs $x.v.Fichier); if ($x.v.Web) { $x.v.Web.CoreWebView2.Reload() } }
    } @{ s = $s; v = $v; f = $f; cle = $cle; remis = [bool]$remis }
}
