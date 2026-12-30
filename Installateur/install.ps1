# Assistant d'installation du HUB IA (fenetre). Lance par « Installer Hub IA.exe » (construire.ps1) ou directement.
#   install.ps1 [-Paquet hubia.zip]          assistant normal
#   install.ps1 -Essai <dossier>             installe dans <dossier>\HUB IA, reglages dans <dossier>\profil,
#                                            ni raccourcis ni inscription dans Windows (pour tester)
#   install.ps1 -Essai <d> -Auto [-Modele cle|aucun]   sans fenetre (tests)
#   install.ps1 -Essai <d> -Auto -Logiciels git,godot...   avec des logiciels facultatifs (cles de composants.ps1)
#   install.ps1 -Capture <dossier>           enregistre une image de chaque page, sans rien installer (tests)
#   install.ps1 -FauxMachine <json>          fait comme si le PC avait ce materiel (tests)
#   install.ps1 -Ajout                       hub deja en place : seulement ajouter un modele ou des logiciels
#                                            (bouton « Ajouter… » du hub)
param([switch]$ProgrammeSeul, [string]$Paquet = '', [string]$Essai = '', [switch]$Auto, [string]$Modele = '', [string]$Capture = '', [string]$FauxMachine = '', [switch]$Ajout, [string[]]$Logiciels = @())
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
Add-Type -AssemblyName System.IO.Compression.FileSystem

# ---------- fichiers du programme : paquet decompresse dans un dossier temporaire ----------
$Ici = $PSScriptRoot
if (-not $Paquet -and (Test-Path (Join-Path $Ici 'hubia.zip'))) { $Paquet = Join-Path $Ici 'hubia.zip' }
$Temp = Join-Path $env:TEMP ("hub-ia-installation-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $Temp -Force)
if ($Paquet) {
    $Source = Join-Path $Temp 'programme'
    [IO.Compression.ZipFile]::ExtractToDirectory($Paquet, $Source)
    $manifest = Join-Path $Source 'manifest-sha256.json'
    $attendus = @{}
    foreach ($entree in ([IO.File]::ReadAllText($manifest) | ConvertFrom-Json)) {
        $attendus.Add($entree.chemin, $entree.sha256)
    }
    if (-not $attendus.Count) { throw 'Manifeste vide.' }
    foreach ($f in (Get-ChildItem -LiteralPath $Source -File -Recurse -Force)) {
        if ($f.FullName -eq $manifest) { continue }
        $rel = $f.FullName.Substring($Source.Length + 1)
        if (-not $attendus.ContainsKey($rel) -or
            (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash -ne $attendus[$rel]) {
            throw "Paquet endommagé ou fichier inattendu : $rel"
        }
        $attendus.Remove($rel)
    }
    if ($attendus.Count) { throw "Fichiers absents : $($attendus.Keys -join ', ')" }
} else {
    $Source = Split-Path $Ici -Parent                       # lance depuis un HUB IA deja en place (developpement)
}
$Version = if (Test-Path (Join-Path $Source 'version.txt')) { ([IO.File]::ReadAllText((Join-Path $Source 'version.txt'))).Trim() } else { 'dev' }
. (Join-Path $Source 'Qwen pour Claude\machine.ps1')
. (Join-Path $Source 'Qwen pour Claude\composants.ps1')
Update-Chemins
$Machine = if ($FauxMachine) { [IO.File]::ReadAllText($FauxMachine) | ConvertFrom-Json } else { Get-Machine }

$DossierDefaut = if ($Ajout) { $Source } elseif ($Essai) { Join-Path $Essai 'HUB IA' } else { Join-Path $env:LOCALAPPDATA 'HUB IA' }
$Profil = if ($Essai) { Join-Path $Essai 'profil' } else { '' }
function Get-Libre([string]$d) {
    try { $r = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($d)); return [double]((New-Object IO.DriveInfo($r)).AvailableFreeSpace) / 1GB } catch { return 0 }
}
function Test-ClaudePresent {
    $u = if ($Profil) { $Profil } else { $env:USERPROFILE }
    if (Test-Path (Join-Path $u '.local\bin\claude.exe')) { return $true }
    if ($Profil) { return $false }
    if (Get-Command claude.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*WindowsApps*' }) { return $true }
    return [bool](Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Claude-Data') -Recurse -Filter 'claude.exe' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like '*\claude-code\*' } | Select-Object -First 1)
}

function New-Plan([string]$dossier, [string]$modele, [bool]$claude, [bool]$bureau, [bool]$demarrage, [string[]]$logiciels = @()) {
    $plan = [ordered]@{ source = $Source; programmeSeul = [bool]$script:ProgrammeSeul; dossier = $dossier; modele = $modele; logiciels = @($logiciels | Where-Object { $_ }); ajout = [bool]$Ajout; claude = $(if ($claude) { 'installer' } else { 'passer' })
        raccourcis = $bureau; demarrage = $demarrage; essai = [bool]$Essai; profil = $Profil; version = $Version; avance = (Join-Path $Temp 'avance.json') }
    $f = Join-Path $Temp 'plan.json'
    [IO.File]::WriteAllText($f, ([pscustomobject]$plan | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
    Remove-Item -LiteralPath $plan.avance -Force -ErrorAction SilentlyContinue
    return $f
}
function Start-Travail([string]$planFichier) {
    return Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Source 'Installateur\travail.ps1')`"", '-Plan', "`"$planFichier`"") -WindowStyle Hidden -PassThru
}
function Read-Avance {
    try { return [IO.File]::ReadAllText((Join-Path $Temp 'avance.json')) | ConvertFrom-Json } catch { return $null }
}

# ---------- sans fenetre (tests) ----------
if ($Auto) {
    $choix = @(Get-ModelesConseilles $Machine (Get-Libre $DossierDefaut))
    $m = if ($Modele -eq 'aucun') { '' } elseif ($Modele) { $Modele } else { [string](@($choix | Where-Object conseille)[0].modele.cle) }
    $pr = Start-Travail (New-Plan $DossierDefaut $m $false $false $false @($Logiciels -split ',' | ForEach-Object { $_.Trim() }))
    $vu = ''
    while (-not $pr.HasExited) {
        Start-Sleep -Milliseconds 1000
        $a = Read-Avance
        if ($a) { $l = "$($a.etape) | $($a.libelle)" + $(if ($a.total) { ' {0:N0} %' -f (100 * $a.fait / $a.total) } else { '' }); if ($l -ne $vu) { $l; $vu = $l } }
    }
    $a = Read-Avance
    $a.journal; "statut : $($a.statut) $($a.erreur)"
    Remove-Item -LiteralPath $Temp -Recurse -Force -ErrorAction SilentlyContinue
    exit $(if ($a.statut -eq 'termine') { 0 } else { 1 })
}

# ---------- fenetre ----------
[xml]$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Installer le HUB IA" Width="820" Height="600" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        Background="#0D0F15" Foreground="#E7E9F0" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources>
    <SolidColorBrush x:Key="Muted" Color="#8B93A7"/>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#151922"/><Setter Property="BorderBrush" Value="#232838"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="18,16"/><Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="H" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#7D86A0"/><Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="Bold"/><Setter Property="Margin" Value="0,0,0,10"/>
    </Style>
    <Style x:Key="Titre" TargetType="TextBlock">
      <Setter Property="FontSize" Value="24"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontFamily" Value="Segoe UI Variable Display, Segoe UI"/><Setter Property="Margin" Value="0,0,0,6"/>
    </Style>
    <Style x:Key="Sous" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8B93A7"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Margin" Value="0,0,0,18"/>
    </Style>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#E7E9F0"/><Setter Property="Background" Value="#222736"/>
      <Setter Property="BorderBrush" Value="#2E3446"/><Setter Property="Padding" Value="18,9"/>
      <Setter Property="Margin" Value="8,0,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10"/>
              <Border x:Name="hov" Background="White" Opacity="0" CornerRadius="10"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hov" Property="Opacity" Value="0.07"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="hov" Property="Opacity" Value="0.14"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnAccent" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="BorderBrush" Value="#8B73FF"/>
      <Setter Property="Background">
        <Setter.Value>
          <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#7C5CFF" Offset="0"/><GradientStop Color="#3F8CFF" Offset="1"/></LinearGradientBrush>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Choix" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#E7E9F0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="#10131B" BorderBrush="#1F2433" BorderThickness="1" CornerRadius="10" Padding="14,10">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#4A4F6A"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#7C5CFF"/><Setter TargetName="b" Property="Background" Value="#1A1830"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E7E9F0"/><Setter Property="Margin" Value="0,0,0,10"/><Setter Property="Cursor" Value="Hand"/>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Margin" Value="4,7,0,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border Background="#2C3243" CornerRadius="4"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <DockPanel Background="#0D0F15">
    <!-- etapes -->
    <Border DockPanel.Dock="Left" Width="200" Background="#10131B" BorderBrush="#1C2030" BorderThickness="0,0,1,0" Padding="22,26">
      <StackPanel>
        <TextBlock Text="HUB IA" FontSize="20" FontWeight="Bold" FontFamily="Segoe UI Variable Display, Segoe UI"/>
        <TextBlock x:Name="TxtVersion" Foreground="{StaticResource Muted}" FontSize="11" Margin="0,2,0,28"/>
        <StackPanel x:Name="PanEtapes"/>
      </StackPanel>
    </Border>
    <!-- boutons -->
    <Border DockPanel.Dock="Bottom" BorderBrush="#1C2030" BorderThickness="0,1,0,0" Padding="26,14">
      <DockPanel>
        <TextBlock x:Name="TxtBas" DockPanel.Dock="Left" Foreground="{StaticResource Muted}" VerticalAlignment="Center" TextWrapping="Wrap" MaxWidth="330"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="BtnRetour" Style="{StaticResource Btn}" Content="Retour"/>
          <Button x:Name="BtnSuivant" Style="{StaticResource BtnAccent}" Content="Suivant" MinWidth="120"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Grid Margin="30,26,30,10">
      <!-- 1 bienvenue -->
      <StackPanel x:Name="Page1">
        <TextBlock Style="{StaticResource Titre}" Text="Bienvenue"/>
        <TextBlock Style="{StaticResource Sous}" Text="Le HUB IA fait tourner un modèle d'IA (Qwen) sur ce PC et le branche sur Claude Code : un assistant qui lit, écrit et teste dans vos dossiers. Tout reste sur ce PC : pas d'abonnement, rien n'est envoyé en ligne."/>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="CE PC"/>
            <TextBlock x:Name="TxtMachine" TextWrapping="Wrap" LineHeight="21"/>
            <TextBlock x:Name="TxtVerdict" TextWrapping="Wrap" Margin="0,12,0,0" FontWeight="SemiBold"/>
          </StackPanel>
        </Border>
        <TextBlock Style="{StaticResource Sous}" Text="Il faut une connexion internet pendant l'installation : llama.cpp, Python, Whisper, les dix voix Supertonic et le modèle choisi sont téléchargés depuis leurs sites officiels, puis vérifiés. Tout est automatique. S'il manque un composant à Windows, il demande votre accord au début."/>
      </StackPanel>
      <!-- 2 dossier -->
      <StackPanel x:Name="Page2" Visibility="Collapsed">
        <TextBlock Style="{StaticResource Titre}" Text="Dossier d'installation"/>
        <TextBlock Style="{StaticResource Sous}" Text="Le programme et les modèles téléchargés iront dans ce dossier (les modèles prennent de 2 à 35 Go)."/>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnParcourir" DockPanel.Dock="Right" Style="{StaticResource Btn}" Content="Parcourir…"/>
              <TextBox x:Name="TbDossier" Background="#0D0F15" Foreground="#E7E9F0" BorderBrush="#2E3446" Padding="8,7" VerticalContentAlignment="Center" CaretBrush="White"/>
            </DockPanel>
            <Button x:Name="BtnProgramme" Visibility="Collapsed" Style="{StaticResource Btn}" Margin="0,10,0,0" Content="Mettre à jour le Hub uniquement"/>
            <TextBlock x:Name="TxtLibre" Foreground="{StaticResource Muted}" Margin="0,10,0,0" TextWrapping="Wrap"/>
          </StackPanel>
        </Border>
      </StackPanel>
      <!-- 3 modele -->
      <DockPanel x:Name="Page3" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top">
          <TextBlock x:Name="TxtTitreModele" Style="{StaticResource Titre}" Text="Premier modèle"/>
          <TextBlock x:Name="TxtSousModele" Style="{StaticResource Sous}" Margin="0,0,0,12" Text="Choisi d'après ce PC. Vous pourrez en essayer d'autres ensuite dans le Labo LLM (catalogue Hugging Face, tests, comparaisons)."/>
        </StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PanModeles"/></ScrollViewer>
      </DockPanel>
      <!-- 4 logiciels -->
      <DockPanel x:Name="Page4" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top">
          <TextBlock Style="{StaticResource Titre}" Text="Logiciels en plus"/>
          <TextBlock Style="{StaticResource Sous}" Margin="0,0,0,12" Text="Rien n'est obligatoire : cochez seulement ce qui vous sert. Vous pourrez en ajouter plus tard depuis le hub (Réglages)."/>
        </StackPanel>
        <TextBlock DockPanel.Dock="Bottom" Foreground="{StaticResource Muted}" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,0" Text="Installés depuis le catalogue officiel de Windows. Cocher un logiciel vaut accord avec sa licence."/>
        <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PanLogiciels"/></ScrollViewer>
      </DockPanel>
      <!-- 5 options -->
      <StackPanel x:Name="Page5" Visibility="Collapsed">
        <TextBlock Style="{StaticResource Titre}" Text="Derniers réglages"/>
        <TextBlock Style="{StaticResource Sous}" Text="Tout se change ensuite dans le HUB IA."/>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="RACCOURCIS"/>
            <CheckBox x:Name="CbBureau" Content="Raccourci sur le Bureau" IsChecked="True"/>
            <CheckBox x:Name="CbDemarrage" Content="Lancer le hub avec Windows (discret, dans la zone de notification)" Margin="0"/>
          </StackPanel>
        </Border>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="À TÉLÉCHARGER"/>
            <TextBlock x:Name="TxtTotal" TextWrapping="Wrap" LineHeight="21"/>
          </StackPanel>
        </Border>
        <Border Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="CLAUDE CODE"/>
            <CheckBox x:Name="CbClaude" Content="Installer Claude Code (programme officiel d'Anthropic, gratuit avec Qwen en local)" IsChecked="True"/>
            <TextBlock x:Name="TxtClaude" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
          </StackPanel>
        </Border>
        <TextBlock Foreground="{StaticResource Muted}" TextWrapping="Wrap" Text="Par prudence, Qwen demandera votre accord avant chaque modification de fichier ou commande (réglable dans le hub)."/>
      </StackPanel>
      <!-- 6 installation -->
      <DockPanel x:Name="Page6" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top">
          <TextBlock x:Name="TxtTitreInstall" Style="{StaticResource Titre}" Text="Installation…"/>
          <TextBlock x:Name="TxtEtape" Style="{StaticResource Sous}" Margin="0,0,0,10"/>
          <Grid Height="8" Margin="0,0,0,6">
            <Border Background="#1C2030" CornerRadius="4"/>
            <Border x:Name="Barre" HorizontalAlignment="Left" Width="0" CornerRadius="4">
              <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#7C5CFF" Offset="0"/><GradientStop Color="#3F8CFF" Offset="1"/></LinearGradientBrush></Border.Background>
            </Border>
          </Grid>
          <TextBlock x:Name="TxtChiffres" Foreground="{StaticResource Muted}" FontSize="12" Margin="0,0,0,14"/>
        </StackPanel>
        <Border Style="{StaticResource Card}" Padding="14,12">
          <ScrollViewer x:Name="SvJournal" VerticalScrollBarVisibility="Auto">
            <TextBlock x:Name="TxtJournal" TextWrapping="Wrap" Foreground="#B8BED0" LineHeight="20"/>
          </ScrollViewer>
        </Border>
      </DockPanel>
      <!-- 7 fin -->
      <StackPanel x:Name="Page7" Visibility="Collapsed">
        <TextBlock x:Name="TxtFinTitre" Style="{StaticResource Titre}"/>
        <TextBlock x:Name="TxtFin" Style="{StaticResource Sous}"/>
        <Border x:Name="CarteAvert" Style="{StaticResource Card}" Background="#2A2412" BorderBrush="#4A3B12" Visibility="Collapsed">
          <TextBlock x:Name="TxtAvert" TextWrapping="Wrap" Foreground="#F5D98B"/>
        </Border>
        <Border x:Name="CarteSuite" Style="{StaticResource Card}">
          <StackPanel>
            <TextBlock Style="{StaticResource H}" Text="POUR COMMENCER"/>
            <TextBlock TextWrapping="Wrap" LineHeight="21" Text="1. Ouvrez le HUB IA et choisissez un dossier de projet sous la zone de message.&#x0a;2. Écrivez votre demande. Le modèle démarre tout seul (une à deux minutes la première fois).&#x0a;3. Pour ajouter un modèle ou un logiciel plus tard : Réglages, puis «&#160;Ajouter…&#160;»."/>
          </StackPanel>
        </Border>
        <CheckBox x:Name="CbOuvrir" Content="Ouvrir le HUB IA maintenant" IsChecked="True"/>
      </StackPanel>
    </Grid>
  </DockPanel>
</Window>
'@
$Win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
$Ui = @{}
foreach ($n in $Xaml.SelectNodes('//*[@*[local-name()="Name"]]')) { $nom = $n.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); if ($nom) { $Ui[$nom] = $Win.FindName($nom) } }
function Get-Brosse([string]$c) { return New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($c)) }
$Couleurs = @{ Vert = '#3DDC97'; Jaune = '#F5C451'; Rouge = '#FF6B6B'; Gris = '#8B93A7'; Texte = '#E7E9F0' }
$Ui.TxtVersion.Text = $(if ($Essai) { "version $Version · essai" } else { "version $Version" })

# etapes (colonne de gauche)
$Etapes = @('Bienvenue', 'Dossier', 'Modèle', 'Logiciels', 'Réglages', 'Installation', 'Terminé')
$Suite = if ($Ajout) { @(3, 4, 6, 7) } else { @(1..7) }      # pages montrees, dans l'ordre
if ($Ajout) { $Win.Title = 'Ajouter au HUB IA'; $Ui.TxtTitreModele.Text = 'Ajouter un modèle'; $Ui.TxtSousModele.Text = 'Triés d''après ce PC. Le Labo du hub en propose d''autres (catalogue Hugging Face, tests, comparaisons).' }
$EtapesTxt = @()
foreach ($e in $Etapes) {
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $e; $t.Margin = '0,0,0,14'; $t.FontSize = 14
    if (($EtapesTxt.Count + 1) -notin $Suite) { $t.Visibility = 'Collapsed' }
    [void]$Ui.PanEtapes.Children.Add($t); $EtapesTxt += $t
}
$script:Page = $Suite[0]
function Show-Page([int]$n) {
    $script:Page = $n
    foreach ($i in 1..7) { $Ui["Page$i"].Visibility = $(if ($i -eq $n) { 'Visible' } else { 'Collapsed' }) }
    for ($i = 0; $i -lt 7; $i++) {
        $EtapesTxt[$i].Foreground = Get-Brosse $(if ($i + 1 -eq $n) { $Couleurs.Texte } elseif ($i + 1 -lt $n) { '#7C5CFF' } else { '#4A5068' })
        $EtapesTxt[$i].FontWeight = $(if ($i + 1 -eq $n) { 'SemiBold' } else { 'Normal' })
        $EtapesTxt[$i].Text = $(if ($i + 1 -lt $n) { "✓  " } else { "    " }) + $Etapes[$i]
    }
    $Ui.BtnRetour.Visibility = $(if ($n -lt 6 -and $n -ne $Suite[0]) { 'Visible' } else { 'Collapsed' })
    $Ui.BtnSuivant.Content = $(if ($n -eq 6) { 'Arrêter' } elseif ($n -eq 7) { 'Terminer' } elseif ($n -eq $Suite[-3]) { 'Installer' } else { 'Suivant' })
    $Ui.BtnSuivant.IsEnabled = $true
    $Ui.TxtBas.Text = ''
    switch ($n) { 2 { Update-Dossier } 3 { Update-Modeles } 4 { Update-Logiciels } 5 { Update-Options } }
}

# ---- page 1 : ce PC ----
$g = $Machine.gpu
$lignes = @()
$lignes += 'Carte graphique : ' + $(if ($g) { "$($g.nom) ($($g.vram) Go)" + $(if ($Machine.backend -eq 'cpu') { ' : trop peu de mémoire vidéo, non utilisée' } else { '' }) } else { 'aucune' })
$lignes += "Mémoire (RAM) : $($Machine.ram) Go"
$lignes += "Processeur : $($Machine.processeur) ($($Machine.coeurs) cœurs)"
$lignes += 'Moteur choisi : ' + @{ cuda = 'llama.cpp pour NVIDIA (CUDA)'; vulkan = 'llama.cpp pour AMD / Intel (Vulkan)'; cpu = 'llama.cpp sur le processeur' }[[string]$Machine.backend]
$Ui.TxtMachine.Text = $lignes -join "`n"
$ok = @(Get-ModelesConseilles $Machine 1e9 | Where-Object { $_.verdict -ne 'impossible' })
$Ui.TxtVerdict.Text = if (-not $ok.Count) { 'Ce PC a trop peu de mémoire (8 Go de RAM au minimum) : le hub s''installera, mais aucun modèle conseillé ne peut y tourner.' }
    elseif ($Machine.backend -eq 'cpu') { 'Ce PC peut faire tourner un modèle sur le processeur : ça marche, mais lentement. Une carte graphique de 8 Go ou plus change tout.' }
    elseif (@($ok | Where-Object { $_.verdict -eq 'ok' }).Count -ge 3) { 'Ce PC convient très bien.' }
    else { 'Ce PC convient : un modèle adapté à sa mémoire vous sera proposé.' }
$Ui.TxtVerdict.Foreground = Get-Brosse $(if (-not $ok.Count) { $Couleurs.Rouge } elseif ($Machine.backend -eq 'cpu') { $Couleurs.Jaune } else { $Couleurs.Vert })

# ---- page 2 : dossier ----
$Ui.TbDossier.Text = $DossierDefaut
function Update-Dossier {
    $d = $Ui.TbDossier.Text.Trim()
    $libre = Get-Libre $d
    $existe = Test-Path -LiteralPath (Join-Path $d 'Qwen pour Claude\qwen-lanceur.ps1')
    $Ui.BtnProgramme.Visibility = if ($existe -and $Paquet) { 'Visible' } else { 'Collapsed' }
    $Ui.TxtLibre.Text = ('{0:N0} Go libres sur ce disque.' -f $libre) + $(if ($existe) { "`nHub détecté. La mise à jour seule conserve les modèles et réglages. Pour une installation complète, utilisez Suivant." } else { '' })
    $Ui.TxtLibre.Foreground = Get-Brosse $(if ($libre -lt 6) { $Couleurs.Rouge } else { $Couleurs.Gris })
    $Ui.BtnSuivant.IsEnabled = [bool]($d -and [IO.Path]::IsPathRooted($d) -and $libre -ge 1)
}
$Ui.BtnProgramme.Add_Click({ $script:ProgrammeSeul = $true; Start-Installation })
$Ui.TbDossier.Add_TextChanged({ if ($script:Page -eq 2) { Update-Dossier } })
$Ui.BtnParcourir.Add_Click({
    $f = New-Object System.Windows.Forms.FolderBrowserDialog
    $f.Description = 'Dossier où installer le HUB IA (un sous-dossier « HUB IA » y sera créé)'
    if ($f.ShowDialog() -eq 'OK') { $Ui.TbDossier.Text = Join-Path $f.SelectedPath 'HUB IA' }
})

# ---- page 3 : modele ----
$script:ModeleChoisi = $null; $script:RbModeles = @()
# modele deja telecharge dans ce hub (tous ses fichiers) ?
function Test-ModeleInstalle($x) {
    $d = Join-Path $Ui.TbDossier.Text.Trim() ('Donn{0}es\GodotLocalAI\HuggingFace\{1}' -f [char]0xE9, $x.cle)
    return -not @($x.fichiers | Where-Object { -not (Test-Path -LiteralPath (Join-Path $d (Split-Path $_ -Leaf))) }).Count
}
function New-Ligne([string]$titre, [string]$badge, [string]$couleur, [string]$detail) {
    $sp = New-Object Windows.Controls.StackPanel
    $l1 = New-Object Windows.Controls.DockPanel
    if ($badge) {
        $b = New-Object Windows.Controls.Border; $b.CornerRadius = 8; $b.Padding = '8,2'; $b.Background = Get-Brosse '#1C2030'; [Windows.Controls.DockPanel]::SetDock($b, 'Right')
        $bt = New-Object Windows.Controls.TextBlock; $bt.FontSize = 11; $bt.FontWeight = 'SemiBold'; $bt.Text = $badge; $bt.Foreground = Get-Brosse $couleur
        $b.Child = $bt; [void]$l1.Children.Add($b)
    }
    $n = New-Object Windows.Controls.TextBlock; $n.Text = $titre; $n.FontWeight = 'SemiBold'; $n.FontSize = 14; $n.TextTrimming = 'CharacterEllipsis'
    [void]$l1.Children.Add($n); [void]$sp.Children.Add($l1)
    if ($detail) {
        $d = New-Object Windows.Controls.TextBlock; $d.TextWrapping = 'Wrap'; $d.Foreground = Get-Brosse $Couleurs.Gris; $d.Margin = '0,4,0,0'; $d.Text = $detail
        [void]$sp.Children.Add($d)
    }
    return $sp
}
function Update-Modeles {
    $Ui.PanModeles.Children.Clear(); $script:RbModeles = @()
    $libre = Get-Libre $Ui.TbDossier.Text.Trim()
    # le conseille en tete ; ceux qui ne tiendraient pas sont seulement nommes
    $liste = @(Get-ModelesConseilles $Machine $libre)
    $deja = @($liste | Where-Object { Test-ModeleInstalle $_.modele } | ForEach-Object { $_.modele.cle })
    $liste = @($liste | Sort-Object @{ e = { $_.modele.cle -in $deja } }, @{ e = { -not $_.conseille } }, @{ e = { $_.verdict -ne 'ok' } }, @{ e = { -$_.modele.taille } })
    if ($null -eq $script:ModeleChoisi) {
        $c = @($liste | Where-Object conseille)[0]
        $script:ModeleChoisi = if ($c -and $c.modele.cle -notin $deja -and -not ($Ajout -and $deja.Count)) { [string]$c.modele.cle } else { '' }
    }
    foreach ($r in @($liste | Where-Object { $_.verdict -ne 'impossible' -or $_.modele.cle -in $deja })) {
        $x = $r.modele; $la = $x.cle -in $deja
        $rb = New-Object Windows.Controls.RadioButton
        $rb.Style = $Win.FindResource('Choix'); $rb.GroupName = 'modele'; $rb.Tag = $x.cle
        $badge, $coul = if ($la) { 'Déjà installé', $Couleurs.Gris } elseif ($r.conseille) { 'Conseillé pour ce PC', $Couleurs.Vert } elseif ($r.verdict -eq 'ok') { 'Possible', $Couleurs.Gris } else { 'Déconseillé', $Couleurs.Jaune }
        $vit = Get-LibelleVitesse $r.vitesse
        $rb.Content = New-Ligne "$($x.nom)   ·   $(Format-Taille $x.taille)   ·   $vit" $badge $coul ($x.pourquoi + $(if ($r.note) { " Sur ce PC : $($r.note)." } else { '' }))
        $rb.IsEnabled = -not $la
        $rb.IsChecked = ($script:ModeleChoisi -eq $x.cle)
        $rb.Add_Checked({ param($s) $script:ModeleChoisi = [string]$s.Tag; Update-BasModele })
        [void]$Ui.PanModeles.Children.Add($rb); $script:RbModeles += $rb
    }
    $rb = New-Object Windows.Controls.RadioButton
    $rb.Style = $Win.FindResource('Choix'); $rb.GroupName = 'modele'; $rb.Tag = ''
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $(if ($Ajout) { 'Ne pas ajouter de modèle' } else { 'Aucun pour l''instant (le hub proposera d''en ajouter un)' }); $t.Foreground = Get-Brosse $Couleurs.Gris
    $rb.Content = $t; $rb.IsChecked = ($script:ModeleChoisi -eq '')
    $rb.Add_Checked({ $script:ModeleChoisi = ''; Update-BasModele })
    [void]$Ui.PanModeles.Children.Add($rb)
    $trop = @($liste | Where-Object { $_.verdict -eq 'impossible' -and $_.modele.cle -notin $deja })
    if ($trop.Count) {
        $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#6B7389'; $t.FontSize = 12; $t.Margin = '2,6,0,0'
        $t.Text = 'Trop gros pour ce PC : ' + (($trop | ForEach-Object { "$($_.modele.nom) ($($_.note))" }) -join ', ') + '.'
        [void]$Ui.PanModeles.Children.Add($t)
    }
    Update-BasModele
}
function Update-BasModele {
    $x = @($ModelesConseilles | Where-Object { $_.cle -eq $script:ModeleChoisi })[0]
    $Ui.TxtBas.Text = if ($x) { "Téléchargement : $(Format-Taille $x.taille) (reprend où il en était si la connexion coupe)." } else { 'Rien à télécharger pour le modèle.' }
}

# ---- page 4 : logiciels ----
$script:LogicielsChoisis = @(); $script:EtatLogiciels = $null
function Update-Logiciels {
    if (-not $script:EtatLogiciels) {
        $script:EtatLogiciels = @{}
        foreach ($x in $Composants) { $script:EtatLogiciels[$x.cle] = Test-Composant $x.cle }
        foreach ($x in @($Composants | Where-Object genre -eq 'facultatif')) {
            $la = $script:EtatLogiciels[$x.cle]
            $cb = New-Object Windows.Controls.CheckBox; $cb.Tag = $x.cle; $cb.Margin = '2,0,8,12'; $cb.VerticalContentAlignment = 'Top'; $cb.HorizontalContentAlignment = 'Stretch'
            $cb.Content = New-Ligne "$($x.nom)$(if (-not $la) { '   ·   ' + (Format-Taille $x.taille) })" $(if ($la) { 'Déjà installé' } else { '' }) $Couleurs.Gris $x.pourquoi
            $cb.Content.Margin = '6,-2,0,0'
            $cb.IsEnabled = -not $la; if ($la) { $cb.Opacity = 0.55 }
            $cb.Add_Click({ $script:LogicielsChoisis = @($Ui.PanLogiciels.Children | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag }); Update-BasLogiciels })
            [void]$Ui.PanLogiciels.Children.Add($cb)
        }
    }
    Update-BasLogiciels
}
function Update-BasLogiciels {
    $rien = $Ajout -and -not $script:ModeleChoisi -and -not $script:LogicielsChoisis.Count
    if ($Ajout) { $Ui.BtnSuivant.IsEnabled = -not $rien }
    $Ui.TxtBas.Text = if ($rien) { 'Rien de choisi : cochez un logiciel, ou revenez choisir un modèle.' } elseif ($Ajout) { Get-TexteTotal } else { '' }
}
function Format-Taille([double]$go) { if ($go -ge 1) { return '{0:N1} Go' -f $go } else { return '{0:N0} Mo' -f ($go * 1000) } }
# tout ce qui reste a telecharger, selon ce que ce PC a deja
function Get-TotalGo {
    $go = 0.0; $d = $Ui.TbDossier.Text.Trim()
    $x = @($ModelesConseilles | Where-Object { $_.cle -eq $script:ModeleChoisi })[0]
    if ($x) { $go += $x.taille }
    foreach ($c in $Composants) {
        if (($c.genre -eq 'requis' -and -not $script:EtatLogiciels[$c.cle]) -or $c.cle -in $script:LogicielsChoisis) { $go += $c.taille }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $d ('Donn{0}es\GodotLocalAI\llama.cpp\llama-server.exe' -f [char]0xE9)))) { $go += $(if ($Machine.backend -eq 'cuda') { 0.8 } else { 0.04 }) }
    if (-not $Ajout -and -not (Test-Path -LiteralPath (Join-Path $d 'Données\AssistantVocal\runtime\pret.txt'))) {
        $go += $(if ($Machine.backend -eq 'cuda') { 1.8 } else { 1.2 })
    }
    if (-not $ClaudePresent -and $Ui.CbClaude.IsChecked) { $go += 0.33 }
    return $go
}
function Get-TexteTotal {
    $go = Get-TotalGo
    $min = [Math]::Max(1, [Math]::Ceiling($go * 8 * 1.073 / 0.1 / 60 * 1.1))
    return "Environ $(Format-Taille $go), soit $min min avec une connexion à 100 Mbit/s$(if ($min -ge 8) { " ($([Math]::Max(1, [Math]::Ceiling($min / 6))) min avec une bonne fibre)" })."
}

# ---- page 5 : options ----
$ClaudePresent = Test-ClaudePresent
function Update-Options {
    $Ui.TxtTotal.Text = (Get-TexteTotal) + " Le PC peut rester sans surveillance une fois les demandes de Windows acceptées."
    $manque = (Get-TotalGo) * 1.15 + 3 - (Get-Libre $Ui.TbDossier.Text.Trim())
    if ($manque -gt 0) { $Ui.TxtTotal.Text = "Il manque environ $([Math]::Ceiling($manque)) Go sur ce disque : choisissez un modèle plus léger ou un autre dossier."; $Ui.BtnSuivant.IsEnabled = $false }
    $Ui.TxtTotal.Foreground = Get-Brosse $(if ($manque -gt 0) { $Couleurs.Rouge } else { $Couleurs.Texte })
    if ($ClaudePresent) { $Ui.CbClaude.IsChecked = $false; $Ui.CbClaude.IsEnabled = $false; $Ui.TxtClaude.Text = 'Déjà installé sur ce PC : il sera utilisé tel quel.' }
    else { $Ui.TxtClaude.Text = 'Indispensable pour les conversations. Installé par la commande officielle d''Anthropic, sans droits administrateur. Aucun compte n''est nécessaire pour l''utiliser avec Qwen.' }
}

# ---- page 6 : installation ----
$script:Travail = $null; $script:Fini = $false
$Timer = New-Object Windows.Threading.DispatcherTimer; $Timer.Interval = [TimeSpan]::FromMilliseconds(500)
$NomsEtapes = @{ programme = 'Copie du programme'; logiciels = 'Logiciels'; python = 'Python'; voix = 'Assistant vocal'; llama = 'llama.cpp'; claude = 'Claude Code'; modele = 'Modèle'; reglages = 'Réglages'; raccourcis = 'Raccourcis' }
function Start-Installation {
    $d = $Ui.TbDossier.Text.Trim()
    $script:Dossier = $d
    $Ui.TxtJournal.Text = ''; $Ui.Barre.Width = 0; $Ui.TxtTitreInstall.Text = 'Installation…'
    $script:Travail = Start-Travail (New-Plan $d $script:ModeleChoisi ([bool]$Ui.CbClaude.IsChecked) ([bool]$Ui.CbBureau.IsChecked) ([bool]$Ui.CbDemarrage.IsChecked) $script:LogicielsChoisis)
    Show-Page 6
    if ($script:ProgrammeSeul) { $Ui.BtnSuivant.IsEnabled = $false }
    $Timer.Start()
}
$Timer.Add_Tick({
    $a = Read-Avance
    if ($a) {
        $Ui.TxtEtape.Text = [string]$a.libelle
        $l = (($Ui.Barre.Parent).ActualWidth)
        if ($a.total -gt 0) {
            $Ui.Barre.Width = [Math]::Max(0, [Math]::Min($l, $l * $a.fait / $a.total))
            $Ui.TxtChiffres.Text = $(if ($a.total -gt 50MB) { '{0:N1} / {1:N1} Go' -f ($a.fait / 1GB), ($a.total / 1GB) } else { '{0:N0} / {1:N0} Mo' -f ($a.fait / 1MB), ($a.total / 1MB) })
        } else { $Ui.Barre.Width = 0; $Ui.TxtChiffres.Text = '' }
        $j = (@($a.journal) | ForEach-Object { "•  $_" }) -join "`n"
        if ($j -ne $Ui.TxtJournal.Text) { $Ui.TxtJournal.Text = $j; $Ui.SvJournal.ScrollToEnd() }
    }
    if ($script:Travail -and $script:Travail.HasExited) {
        $Timer.Stop()
        Show-Fin $(Read-Avance)
    }
})
function Show-Fin($a) {
    $ok = $a -and $a.statut -eq 'termine'
    $script:Fini = $ok
    Show-Page 7
    if ($ok -and $script:ProgrammeSeul) {
        $Ui.TxtFinTitre.Text = 'Le Hub est à jour'
        $Ui.TxtFin.Text = 'Modèles et réglages conservés. Si le Hub est ouvert, quittez-le puis relancez-le.'
        $Ui.CarteSuite.Visibility = 'Collapsed'
    } elseif ($ok -and $Ajout) {
        $Ui.TxtFinTitre.Text = 'C''est ajouté'
        $Ui.TxtFin.Text = 'Le hub s''en sert dès la prochaine discussion.' + $(if ($script:ModeleChoisi) { ' Le nouveau modèle est déjà choisi.' } else { '' })
        $Ui.CarteSuite.Visibility = 'Collapsed'; $Ui.CbOuvrir.Visibility = 'Collapsed'; $Ui.CbOuvrir.IsChecked = $false
    } elseif ($ok) {
        $Ui.TxtFinTitre.Text = 'Le HUB IA est installé'
        $Ui.TxtFin.Text = "Dans $script:Dossier. " + $(if (-not $Essai) { 'Raccourcis dans le menu Démarrer (dossier HUB IA). Pour le désinstaller : Paramètres > Applications.' } else { '(essai : ni raccourcis ni inscription dans Windows)' })
        $Ui.CarteSuite.Visibility = 'Visible'; $Ui.CbOuvrir.Visibility = 'Visible'
    } else {
        $Ui.TxtFinTitre.Text = 'L''installation n''a pas abouti'
        $Ui.TxtFin.Text = $(if ($a -and $a.erreur) { [string]$a.erreur } else { 'Arrêtée avant la fin.' }) + "`n`nRelancer l'installateur reprend où il en était (les téléchargements faits sont gardés)."
        $Ui.CarteSuite.Visibility = 'Collapsed'; $Ui.CbOuvrir.Visibility = 'Collapsed'
        $Ui.BtnSuivant.Content = 'Réessayer'
    }
    $av = @($a.avertissements | Where-Object { $_ })
    if ($av.Count) { $Ui.CarteAvert.Visibility = 'Visible'; $Ui.TxtAvert.Text = ($av -join "`n`n") } else { $Ui.CarteAvert.Visibility = 'Collapsed' }
}
function Stop-Travail {
    if ($script:Travail -and -not $script:Travail.HasExited) {
        # le travail et ce qu'il a lance (maj-llama...) : arbre de processus de l'installateur uniquement
        [void](& taskkill.exe /T /F /PID $script:Travail.Id 2>&1)
    }
}

# ---- boutons ----
$Ui.BtnRetour.Add_Click({ $i = [Array]::IndexOf($Suite, $script:Page); if ($i -gt 0) { Show-Page $Suite[$i - 1] } })
$Ui.BtnSuivant.Add_Click({
    switch ($script:Page) {
        { $_ -eq $Suite[-3] } { Start-Installation; break }
        6 {
            if ($script:ProgrammeSeul) { return }
            if ([Windows.MessageBox]::Show($Win, "Arrêter l'installation ?`nLes téléchargements déjà faits sont gardés : relancer l'installateur reprend où il en était.", 'HUB IA', 'YesNo', 'Question') -eq 'Yes') { Stop-Travail }
        }
        7 {
            if (-not $script:Fini) { Start-Installation; return }
            if ($Ui.CbOuvrir.IsChecked -and -not $Essai) { Start-Process (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList "`"$(Join-Path $script:Dossier 'Qwen pour Claude\qwen-lanceur.vbs')`"" }
            $Win.Close()
        }
        default { Show-Page $Suite[[Array]::IndexOf($Suite, $script:Page) + 1] }
    }
})
$Win.Add_Closing({ param($s, $e)
    if ($script:Travail -and -not $script:Travail.HasExited) {
        if ($script:ProgrammeSeul) { $e.Cancel = $true; return }
        if ([Windows.MessageBox]::Show($Win, "L'installation est en cours. L'arrêter et fermer ?", 'HUB IA', 'YesNo', 'Warning') -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Travail
    }
})

Show-Page $Suite[0]
if ($Capture) {
    # une image par page (tests), sans rien installer ; on avance avec les vrais boutons
    function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)) }
    [void](New-Item -ItemType Directory -Path $Capture -Force)
    $Win.Left = -3000; $Win.ShowInTaskbar = $false; $Win.Show()
    $fauxFin = [pscustomobject]@{ statut = 'termine'; avertissements = @('Exemple d''avertissement : llama.cpp ne voit pas la carte graphique.') }
    foreach ($i in $Suite) {
        if ($i -eq 7) { $script:Dossier = $Ui.TbDossier.Text; Show-Fin $fauxFin } elseif ($i -eq 6) {
            Show-Page 6; $Ui.TxtEtape.Text = 'Téléchargement de Qwen3.5 9B (Q4)'; $Ui.TxtChiffres.Text = '2,5 / 6,2 Go'
            $Ui.TxtJournal.Text = "•  Programme copié.`n•  Machine : exemple.`n•  Python 3.12 installé."
        } elseif ($i -ne $Suite[0]) {
            Invoke-Clic $Ui.BtnSuivant; Invoke-Clic $Ui.BtnRetour; Invoke-Clic $Ui.BtnSuivant
            if ($script:Page -ne $i -or $script:Travail) { throw "Page $($script:Page) au lieu de $i" }
            $cb = if ($i -eq 4) { @($Ui.PanLogiciels.Children | Where-Object { $_.IsEnabled })[0] }
            if ($cb) { $cb.IsChecked = $true; Invoke-Clic $cb; if (-not $script:LogicielsChoisis.Count -or -not $Ui.BtnSuivant.IsEnabled) { throw 'Logiciel coché sans effet' } }
        }
        $Win.UpdateLayout()
        if ($i -eq 6) { $Ui.Barre.Width = $Ui.Barre.Parent.ActualWidth * 0.4; $Win.UpdateLayout() }
        $Win.Dispatcher.Invoke([action] {}, 'Background')
        $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$Win.ActualWidth, [int]$Win.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $rt.Render($Win.Content)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rt))
        $fs = [IO.File]::Create((Join-Path $Capture "page$i.png")); $enc.Save($fs); $fs.Close()
    }
    $Win.Close()
} else {
    [void]$Win.ShowDialog()
}
Remove-Item -LiteralPath $Temp -Recurse -Force -ErrorAction SilentlyContinue
