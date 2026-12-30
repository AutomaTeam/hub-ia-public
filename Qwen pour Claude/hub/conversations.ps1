# Discussions : liste de la barre de gauche, liste complete avec recherche, et projet actif
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- projet ----------
function Update-Projet {
    $d = $script:P.dossiers[0]
    $Ui.DosNom.Text = $(if ([IO.Path]::GetFileName($d.TrimEnd('\'))) { [IO.Path]::GetFileName($d.TrimEnd('\')) } else { $d })
    $Ui.DosChemin.Text = $d
    $Ui.Recents.Children.Clear()
    $i = 0
    foreach ($r in @($script:P.dossiers | Select-Object -First 6)) {
        $nom = [IO.Path]::GetFileName($r.TrimEnd('\')); if (-not $nom) { $nom = $r }
        $rb = New-Object Windows.Controls.RadioButton
        $rb.Style = $Seg; $rb.GroupName = 'dossier'; $rb.Content = $nom; $rb.Tag = $r; $rb.ToolTip = $r
        $rb.IsChecked = ($i -eq 0)
        $rb.Add_Click({ param($s) $chemin = [string]$s.Tag
            if ($chemin -ne $script:P.dossiers[0]) { $script:DossierAChoisir = $chemin; [void]$Win.Dispatcher.BeginInvoke([Action]{ Set-DossierActif $script:DossierAChoisir }) } })
        [void]$Ui.Recents.Children.Add($rb)
        $i++
    }
    Update-Conversations
}
$script:CacheApercu = @{}; $script:SigConv = ''
function Update-SuiviProjet([switch]$Force) {
    $file = Join-Path $LaboDonnees 'suivi-projets.json'
    $stamp = $script:P.dossiers[0] + '|' + [IO.File]::GetLastWriteTimeUtc($file).Ticks
    if (-not $Force -and $script:SuiviStamp -eq $stamp) { return }
    $row = $null
    if ([IO.File]::Exists($file)) {
        try {
            $data = [IO.File]::ReadAllText($file) | ConvertFrom-Json
            $row = $data.PSObject.Properties | ForEach-Object { $_.Value } | Where-Object { $_.dossier -eq $script:P.dossiers[0] } | Select-Object -First 1
        } catch { return }
    }
    $script:SuiviStamp = $stamp
    $tasks = @($row.tasks | Where-Object { $_ })
    $done = @($tasks | Where-Object { $_.state -eq 'done' }).Count
    $next = $tasks | Where-Object { $_.state -ne 'done' } | Sort-Object { $_.state -ne 'doing' }, { -not $_.important }, { -not $_.due }, due | Select-Object -First 1
    $Ui.SuiviBut.Text = $(if ($row.goal) { $row.goal } elseif ($tasks.Count) { $Ui.DosNom.Text } else { 'Aucun objectif défini' })
    $Ui.SuiviBar.Visibility = $(if ($tasks.Count) { 'Visible' } else { 'Collapsed' })
    $Ui.SuiviBar.Value = 100.0 * $done / [Math]::Max(1,$tasks.Count)
    $Ui.SuiviSuite.Text = $(if ($next) { "$done/$($tasks.Count)  ·  $(if ($next.state -eq 'doing') { 'En cours' } else { 'À faire' })  ·  $($next.title)" }
        elseif ($done) { "$done/$done  ·  Toutes les tâches sont terminées" } else { 'Ouvre la fiche pour ajouter des tâches et des notes.' })
    $Ui.SuiviSuite.ToolTip = $Ui.SuiviSuite.Text
    $Ui.SuiviBut.ToolTip = $Ui.SuiviBut.Text
}
# Barre de gauche : les discussions récentes, groupées par projet. La discussion ouverte (bouton RailChat, avec son état)
# prend sa place dans la liste.
$StyleFilRail = $Win.FindResource('FilRail')
$script:GroupesOuverts = @{}   # projets dont on a demandé toute la liste
function New-BoutonRail([string]$texte, [string]$aide, [string]$couleur = '#Doux', [double]$gauche = 16, [string]$marque = '') {
    $b = New-Object Windows.Controls.Button; $b.Style = $StyleFilRail; $b.ToolTip = $aide
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = Get-Brosse $couleur; $t.Margin = "$gauche,0,0,0"
    $b.Content = $t
    if ($marque) {
        $dp = New-Object Windows.Controls.DockPanel; $m = New-Object Windows.Controls.TextBlock; $m.Text = $marque; $m.FontSize = 11; $m.Foreground = Get-Brosse '#Gris'; $m.Margin = '8,1,0,0'; $m.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($m, 'Right'); $b.Content = $dp; [void]$dp.Children.Add($m); [void]$dp.Children.Add($t); $texte += ", $marque"
    }
    [Windows.Automation.AutomationProperties]::SetName($b, $texte)
    return $b
}
# une discussion de la liste : clic pour l'ouvrir, clic droit ou F2 pour la renommer ou l'épingler
function New-BoutonDiscussion([string]$dossier, $f, [string]$titre) {
    $marque = $(if ((Get-Brouillons).ContainsKey($f.BaseName)) { 'brouillon' } else { '' })
    $b = New-BoutonRail $(if ($titre.Length -gt 200) { Get-TitreCourt $titre 200 } else { $titre }) "$titre`n$($f.LastWriteTime.ToString('dd/MM à HH:mm'))" '#Doux' 16 $marque
    $b.Tag = @($dossier, $f.BaseName, $titre)
    $b.Add_Click({ param($s) Open-Discussion $s.Tag[0] $s.Tag[1] })
    return $b
}
function Move-RailChat($panneau) {
    $avant = $Ui.RailChat.Parent
    if ($avant) { $avant.Children.Remove($Ui.RailChat) }
    [void]$panneau.Children.Add($Ui.RailChat)
}
function Update-Conversations([switch]$Force) {
    if (-not $script:HubPret) { return }   # ouverture : construite une seule fois, par Complete-CoqueHub
    Update-SuiviProjet -Force:$Force
    $ouvert = if (Test-FilVierge) { $null } else { $script:Chat }
    $groupes = @(foreach ($d in $script:P.dossiers) {
        $f = @(Get-Conversations $d)
        if ($d -eq $script:P.dossiers[0]) { $script:NbConv = $f.Count }
        $ici = $ouvert -and $ouvert.Dossier -eq $d
        if ($f.Count -or $ici) { [pscustomobject]@{ Dossier = $d; Fichiers = $f; Ici = $ici; Date = $(if ($f.Count) { $f[0].LastWriteTime } else { Get-Date }) } }
    })
    $groupes = @($groupes | Sort-Object Date -Descending)
    Update-RepriseAccueil $groupes
    $id = if ($ouvert.Commence) { [string]$ouvert.SessionId } else { '' }
    # reconstruite seulement si la liste change
    $sig = "$($script:RailCompact)|$($null -ne $ouvert)|$id|$($ouvert.Dossier)|" + (@($groupes | ForEach-Object { "$($_.Dossier)>$($script:GroupesOuverts[$_.Dossier])>" + (@($_.Fichiers | Select-Object -First 40 | ForEach-Object Name) -join ',') }) -join ';')
    if (-not $Force -and $sig -eq $script:SigConv) { return }
    $script:SigConv = $sig
    if ($Ui.RailChat.Parent -ne $Ui.RailOuvert) { Move-RailChat $Ui.RailOuvert }
    $Ui.ConvListe.Children.Clear()
    $Ui.ConvCompte.Visibility = if ($groupes.Count -or $script:RailCompact) { 'Collapsed' } else { 'Visible' }
    if ($script:RailCompact) { return }
    # épinglées d'abord, tous projets confondus
    $hautes = @{}; $connues = Get-Discussions     # une fois pour toute la liste : cent discussions, cent appels de moins
    foreach ($k in $connues.Keys) { if ($connues[$k].epingle) { $hautes[$k] = $true } }
    $epingles = @(if ($hautes.Count) { foreach ($g in $groupes) { foreach ($f in $g.Fichiers) { if ($hautes[$f.BaseName]) { , @($g.Dossier, $f) } } } })
    if ($epingles.Count) {
        $tete = New-Object Windows.Controls.TextBlock; $tete.Text = 'Épinglées'; $tete.FontSize = 12; $tete.FontWeight = 'SemiBold'; $tete.Foreground = Get-Brosse '#Gris'; $tete.Margin = '12,5,10,6'
        [void]$Ui.ConvListe.Children.Add($tete)
        $noms = Get-TitresDistincts @($epingles | ForEach-Object { $_[1] })
        foreach ($x in $epingles) {
            if ($id -and $x[1].BaseName -eq $id) { Move-RailChat $Ui.ConvListe; continue }
            [void]$Ui.ConvListe.Children.Add((New-BoutonDiscussion $x[0] $x[1] $noms[$x[1].BaseName]))
        }
    }
    foreach ($g in $groupes) {
        $nom = Get-NomProjet $g.Dossier
        $tete = New-BoutonRail $nom "Nouvelle discussion dans « $nom »`n$($g.Dossier)" '#Gris' 2
        $tete.Margin = $(if ($Ui.ConvListe.Children.Count) { '0,12,0,1' } else { '0,0,0,1' }); $tete.Padding = '10,5'
        $ligne = New-Object Windows.Controls.DockPanel
        $plus = New-Object Windows.Controls.TextBlock; $plus.Text = '+'; $plus.FontSize = 16; $plus.Foreground = Get-Brosse '#Gris'; $plus.VerticalAlignment = 'Center'; $plus.Margin = '8,-3,0,0'
        [Windows.Controls.DockPanel]::SetDock($plus, 'Right'); [void]$ligne.Children.Add($plus)
        if (Test-Brouillon (Get-CleNouveau $g.Dossier)) {
            $m = New-Object Windows.Controls.TextBlock; $m.Text = 'brouillon'; $m.FontSize = 11; $m.Foreground = Get-Brosse '#Gris'; $m.VerticalAlignment = 'Center'; $m.Margin = '8,1,0,0'
            [Windows.Controls.DockPanel]::SetDock($m, 'Right'); [void]$ligne.Children.Add($m)
        }
        $t = $tete.Content; $tete.Content = $null; $t.FontSize = 12; $t.FontWeight = 'SemiBold'; $t.VerticalAlignment = 'Center'; [void]$ligne.Children.Add($t)
        $tete.Content = $ligne; $tete.Tag = $g.Dossier
        [Windows.Automation.AutomationProperties]::SetName($tete, "Nouvelle discussion dans $nom")
        $tete.Add_Click({ param($s) Open-Discussion ([string]$s.Tag) '' })
        [void]$Ui.ConvListe.Children.Add($tete)
        # pas encore dans un fichier : la discussion ouverte passe en tête de son projet
        $connue = $g.Ici -and $id -and @($g.Fichiers | Where-Object BaseName -eq $id).Count
        if ($connue -and $hautes[$id]) { $connue = $false }   # déjà placée, dans les épinglées
        elseif ($g.Ici -and -not $connue) { Move-RailChat $Ui.ConvListe }
        $max = if ($script:GroupesOuverts[$g.Dossier]) { 40 } else { 5 }
        $n = 0; $libres = @($g.Fichiers)
        if ($hautes.Count) { $libres = @(foreach ($f in $libres) { if (-not $hautes[$f.BaseName]) { $f } }) }
        $noms = Get-TitresDistincts $(if ($libres.Count -gt $max) { $libres[0..($max - 1)] } else { $libres })
        foreach ($f in $libres) {
            $n++
            $moi = $connue -and $f.BaseName -eq $id
            if ($n -gt $max -and -not $moi) { continue }
            if ($moi) { Move-RailChat $Ui.ConvListe; continue }
            [void]$Ui.ConvListe.Children.Add((New-BoutonDiscussion $g.Dossier $f $noms[$f.BaseName]))
        }
        if ($libres.Count -gt 5) {
            $deplie = [bool]$script:GroupesOuverts[$g.Dossier]
            $b = New-BoutonRail $(if ($deplie) { 'Afficher moins' } else { "Afficher plus ($($libres.Count - 5))" }) $null '#Gris'
            $b.FontSize = 12; $b.Padding = '10,5'; $b.Tag = $g.Dossier
            $b.Add_Click({ param($s) $script:GroupesOuverts[[string]$s.Tag] = -not $script:GroupesOuverts[[string]$s.Tag]; Update-Conversations -Force })
            [void]$Ui.ConvListe.Children.Add($b)
        }
    }
    if ($script:Lecture) { Update-RailLecture }
}

# toutes les discussions, et recherche dans leur texte : lecture dans hub\recherche.cs, hors du fil d'affichage.
# les essais du Labo et des tests travaillent dans le dossier temporaire : pas des discussions
function New-RechercheDiscussions([string]$texte, [int]$max) {
    return [QwenUi.Natif+RechercheDiscussions]::new((Join-Path $QwenConfigDir 'projects'), $texte, [IO.Path]::GetTempPath(), $max)
}
function New-LigneConversation([string]$titre, [string]$droite, [string]$sous, $tag) {
    $b = New-Object Windows.Controls.Button; $b.Style = $StyleLigne; $b.Tag = $tag
    $sp = New-Object Windows.Controls.StackPanel
    $dp = New-Object Windows.Controls.DockPanel
    $q = New-Object Windows.Controls.TextBlock; $q.Text = $droite; $q.Foreground = Get-Brosse $Couleurs.Gris; $q.FontSize = 12; $q.Margin = '12,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($q, 'Right'); [void]$dp.Children.Add($q)
    $a = New-Object Windows.Controls.TextBlock; $a.Text = $titre; $a.TextTrimming = 'CharacterEllipsis'
    [void]$dp.Children.Add($a); [void]$sp.Children.Add($dp)
    if ($sous) { $s2 = New-Object Windows.Controls.TextBlock; $s2.Text = $sous; $s2.Foreground = Get-Brosse '#Gris'; $s2.FontSize = 12; $s2.TextWrapping = 'Wrap'; $s2.Margin = '0,4,0,0'; [void]$sp.Children.Add($s2) }
    $b.Content = $sp
    $b.Add_Click({ param($s) $t = $s.Tag; $t.w.Close(); Open-Discussion $(if ($t.cwd) { $t.cwd } else { $script:P.dossiers[0] }) $t.id })
    return $b
}
# titre choisi, sinon proposé, sinon le début de la première demande
function Get-ApercuCache($f) { return Get-TitreDiscussion $f.BaseName (Get-ApercuBrut $f) }
function Get-ApercuBrut($f) {
    $cle = "$($f.FullName)|$($f.LastWriteTime.Ticks)"
    $t = $script:CacheApercu[$cle]
    if ($null -eq $t) {
        $t = [string](Get-Apercu $f)
        if ($t.Length -gt 300) { $t = $t.Substring(0, 300) }      # un document collé peut faire 100 000 caractères
        if (-not $t) { $t = '(sans texte)' }
        if ($script:CacheApercu.Count -gt 1000) { $script:CacheApercu.Clear() }   # une entrée par version de chaque discussion
        $script:CacheApercu[$cle] = $t
    }
    return $t
}
function Step-ListeConversations($etat) {
    $r = $etat.cherche
    $lot = @($r.Prendre(12)); $fini = $r.Finie
    # l'ancienne liste reste affichee jusqu'au premier resultat : pas de clignotement
    if ($etat.vider -and ($lot.Count -or $fini)) { $etat.sp.Children.Clear(); $etat.vider = $false }
    foreach ($d in $lot) {
        $droite = "$(Get-NomProjet $d.Dossier)  ·  $(Format-Depuis $d.Date)"
        if ($etat.q) { $droite += "  ·  $($d.Passages) passage$(if ($d.Passages -gt 1) { 's' })" }
        [void]$etat.sp.Children.Add((New-LigneConversation (Get-TitreDiscussion $d.Id $d.Titre) $droite $d.Extrait @{ id = $d.Id; cwd = $d.Dossier; w = $etat.w }))
    }
    $etat.n += $lot.Count
    $n = $etat.n; $s = $(if ($n -gt 1) { 's' })
    if ($fini) { $etat.pas.Stop() }
    $texte = if (-not $etat.q) { if ($n) { "$n discussion$s, de la plus récente à la plus ancienne" } elseif ($fini) { 'Aucune discussion pour le moment.' } else { 'Lecture des discussions…' } }
        elseif (-not $fini) { "« $($etat.q) » : recherche… $($r.Vus) / $($r.Total)$(if ($n) { "  ·  $n trouvée$s" })" }
        elseif ($n) { "« $($etat.q) » : $n conversation$s  (le projet est choisi avec)" } else { "« $($etat.q) » : aucune conversation ne contient ce texte." }
    if ($etat.entete.Text -ne $texte) { $etat.entete.Text = $texte }
}
function Show-ListeConversations([switch]$Recherche) {
    $w = New-Object Windows.Window
    $w.Title = 'Toutes les discussions'; $w.Width = 760; $w.Height = 680; $w.Owner = $(if ($Win.IsVisible) { $Win } else { $null })
    $w.WindowStartupLocation = $(if ($Win.IsVisible) { 'CenterOwner' } else { 'CenterScreen' }); $w.Background = Get-Brosse '#Fond'; $w.Foreground = Get-Brosse '#Texte'
    $w.FontFamily = 'Segoe UI Variable Text, Segoe UI'; $w.FontSize = 13; if ($grand) { $w.Icon = $grand }
    $w.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse("<ResourceDictionary xmlns=`"http://schemas.microsoft.com/winfx/2006/xaml/presentation`" xmlns:x=`"http://schemas.microsoft.com/winfx/2006/xaml`">$StylesXaml</ResourceDictionary>"))
    $dock = New-Object Windows.Controls.DockPanel; $dock.Margin = '16,14,16,14'
    # champ de recherche (toutes les conversations, tous les projets)
    $cadre = New-Object Windows.Controls.Border; $cadre.Background = Get-Brosse '#Rail'; $cadre.BorderBrush = Get-Brosse '#Trait'; $cadre.BorderThickness = 1; $cadre.CornerRadius = 10; $cadre.Padding = '10,6'; $cadre.Margin = '0,0,0,10'
    $grille = New-Object Windows.Controls.Grid
    $champ = New-Object Windows.Controls.TextBox; $champ.Background = [Windows.Media.Brushes]::Transparent; $champ.BorderThickness = 0; $champ.Foreground = Get-Brosse '#Texte'; $champ.CaretBrush = [Windows.Media.Brushes]::White; $champ.FontSize = 14
    $aide = New-Object Windows.Controls.TextBlock; $aide.Text = 'Rechercher dans toutes les conversations (tous les projets)…'; $aide.Foreground = Get-Brosse '#Doux'; $aide.IsHitTestVisible = $false; $aide.FontSize = 14; $aide.Margin = '2,0,0,0'
    [void]$grille.Children.Add($champ); [void]$grille.Children.Add($aide); $cadre.Child = $grille
    [Windows.Controls.DockPanel]::SetDock($cadre, 'Top'); [void]$dock.Children.Add($cadre)
    $sv = New-Object Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object Windows.Controls.StackPanel; $sv.Content = $sp; [void]$dock.Children.Add($sv)
    $w.Content = $dock
    $entete = New-Object Windows.Controls.TextBlock; $entete.Foreground = Get-Brosse $Couleurs.Gris; $entete.Margin = '0,0,0,10'; $entete.TextWrapping = 'Wrap'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($entete, 'Polite')
    [Windows.Controls.DockPanel]::SetDock($entete, 'Top'); $dock.Children.Insert(1, $entete)
    $etat = @{ w = $w; sp = $sp; champ = $champ; aide = $aide; entete = $entete; cherche = $null; q = ''; n = 0 }
    # les resultats arrivent par petits paquets : la fenetre reste utilisable pendant la lecture
    $etat.pas = New-Object Windows.Threading.DispatcherTimer; $etat.pas.Interval = [TimeSpan]::FromMilliseconds(30)
    $etat.pas.Tag = $etat
    $etat.pas.Add_Tick({ param($s) Step-ListeConversations $s.Tag })
    $remplir = {
        param($etat)
        if ($etat.cherche) { $etat.cherche.Arreter() }
        $q = $etat.champ.Text.Trim(); if ($q.Length -lt 2) { $q = '' }
        $etat.q = $q; $etat.n = 0; $etat.vider = $true
        $etat.cherche = New-RechercheDiscussions $q $(if ($q) { 1000 } else { 80 })
        $etat.pas.Start()
    }
    # recherche lancee 350 ms apres la derniere touche
    $minut = New-Object Windows.Threading.DispatcherTimer; $minut.Interval = [TimeSpan]::FromMilliseconds(350)
    $minut.Tag = @($etat, $remplir)
    $minut.Add_Tick({ param($s) $s.Stop(); & $s.Tag[1] $s.Tag[0] })
    $champ.Tag = $minut
    $champ.Add_TextChanged({ param($s) $e = $s.Tag.Tag[0]; $e.aide.Visibility = $(if ($s.Text) { 'Collapsed' } else { 'Visible' }); $s.Tag.Stop(); $s.Tag.Start() })
    $champ.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { if ($s.Text) { $s.Text = '' } else { $s.Tag.Tag[0].w.Close() }; $ev.Handled = $true } })
    & $remplir $etat
    $w.Add_SourceInitialized({ param($s) $hh = (New-Object Windows.Interop.WindowInteropHelper $s).Handle; $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($hh, 20, [ref]$v, 4) })
    $w.Tag = $etat
    $w.Add_Closed({ param($s) $s.Tag.pas.Stop(); $s.Tag.champ.Tag.Stop(); $s.Tag.cherche.Arreter() })
    $w.Show()
    if ($Recherche) { [void]$champ.Focus() }
    return $w
}
