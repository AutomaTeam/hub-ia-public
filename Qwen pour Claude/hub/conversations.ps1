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
function New-BoutonRail([string]$texte, [string]$aide, [string]$couleur = '#C6CED4', [double]$gauche = 16) {
    $b = New-Object Windows.Controls.Button; $b.Style = $StyleFilRail; $b.ToolTip = $aide
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = Get-Brosse $couleur; $t.Margin = "$gauche,0,0,0"
    $b.Content = $t
    [Windows.Automation.AutomationProperties]::SetName($b, $texte)
    return $b
}
function Move-RailChat($panneau) {
    $avant = $Ui.RailChat.Parent
    if ($avant) { $avant.Children.Remove($Ui.RailChat) }
    [void]$panneau.Children.Add($Ui.RailChat)
}
function Update-Conversations([switch]$Force) {
    Update-SuiviProjet -Force:$Force
    $ouvert = if (Test-FilVierge) { $null } else { $script:Chat }
    $groupes = @(foreach ($d in $script:P.dossiers) {
        $f = @(Get-Conversations $d)
        if ($d -eq $script:P.dossiers[0]) { $script:NbConv = $f.Count }
        $ici = $ouvert -and $ouvert.Dossier -eq $d
        if ($f.Count -or $ici) { [pscustomobject]@{ Dossier = $d; Fichiers = $f; Ici = $ici; Date = $(if ($f.Count) { $f[0].LastWriteTime } else { Get-Date }) } }
    })
    $groupes = @($groupes | Sort-Object Date -Descending)
    $id = if ($ouvert.Commence) { [string]$ouvert.SessionId } else { '' }
    # reconstruite seulement si la liste change
    $sig = "$($script:RailCompact)|$($null -ne $ouvert)|$id|$($ouvert.Dossier)|" + (@($groupes | ForEach-Object { "$($_.Dossier)>$($script:GroupesOuverts[$_.Dossier])>" + (@($_.Fichiers | Select-Object -First 40 | ForEach-Object Name) -join ',') }) -join ';')
    if (-not $Force -and $sig -eq $script:SigConv) { return }
    $script:SigConv = $sig
    if ($Ui.RailChat.Parent -ne $Ui.RailOuvert) { Move-RailChat $Ui.RailOuvert }
    $Ui.ConvListe.Children.Clear()
    $Ui.ConvCompte.Visibility = if ($groupes.Count -or $script:RailCompact) { 'Collapsed' } else { 'Visible' }
    if ($script:RailCompact) { return }
    foreach ($g in $groupes) {
        $nom = Get-NomProjet $g.Dossier
        $tete = New-BoutonRail $nom "Nouvelle discussion dans « $nom »`n$($g.Dossier)" '#98A3AC' 2
        $tete.Margin = $(if ($Ui.ConvListe.Children.Count) { '0,12,0,1' } else { '0,0,0,1' }); $tete.Padding = '10,5'
        $ligne = New-Object Windows.Controls.DockPanel
        $plus = New-Object Windows.Controls.TextBlock; $plus.Text = '+'; $plus.FontSize = 16; $plus.Foreground = Get-Brosse '#98A3AC'; $plus.VerticalAlignment = 'Center'; $plus.Margin = '8,-3,0,0'
        [Windows.Controls.DockPanel]::SetDock($plus, 'Right'); [void]$ligne.Children.Add($plus)
        $t = $tete.Content; $tete.Content = $null; $t.FontSize = 12; $t.FontWeight = 'SemiBold'; $t.VerticalAlignment = 'Center'; [void]$ligne.Children.Add($t)
        $tete.Content = $ligne; $tete.Tag = $g.Dossier
        [Windows.Automation.AutomationProperties]::SetName($tete, "Nouvelle discussion dans $nom")
        $tete.Add_Click({ param($s) Open-Discussion ([string]$s.Tag) '' })
        [void]$Ui.ConvListe.Children.Add($tete)
        # pas encore dans un fichier : la discussion ouverte passe en tête de son projet
        $connue = $g.Ici -and $id -and @($g.Fichiers | Where-Object BaseName -eq $id).Count
        if ($g.Ici -and -not $connue) { Move-RailChat $Ui.ConvListe }
        $max = if ($script:GroupesOuverts[$g.Dossier]) { 40 } else { 5 }
        $n = 0
        foreach ($f in $g.Fichiers) {
            $n++
            $moi = $connue -and $f.BaseName -eq $id
            if ($n -gt $max -and -not $moi) { continue }
            if ($moi) { Move-RailChat $Ui.ConvListe; continue }
            $titre = Get-ApercuCache $f
            if ($titre.Length -gt 200) { $titre = $titre.Substring(0, 199) + '…' }
            $b = New-BoutonRail $titre "$titre`n$($f.LastWriteTime.ToString('dd/MM à HH:mm'))"
            $b.Tag = @($g.Dossier, $f.BaseName)
            $b.Add_Click({ param($s) Open-Discussion $s.Tag[0] $s.Tag[1] })
            [void]$Ui.ConvListe.Children.Add($b)
        }
        if ($g.Fichiers.Count -gt 5) {
            $deplie = [bool]$script:GroupesOuverts[$g.Dossier]
            $b = New-BoutonRail $(if ($deplie) { 'Afficher moins' } else { "Afficher plus ($($g.Fichiers.Count - 5))" }) $null '#98A3AC'
            $b.FontSize = 12; $b.Padding = '10,5'; $b.Tag = $g.Dossier
            $b.Add_Click({ param($s) $script:GroupesOuverts[[string]$s.Tag] = -not $script:GroupesOuverts[[string]$s.Tag]; Update-Conversations -Force })
            [void]$Ui.ConvListe.Children.Add($b)
        }
    }
}

# toutes les discussions, et recherche dans leur texte
# dossier d'une discussion, lu dans ses premieres lignes (le nom du dossier de Claude Code ne permet pas de le retrouver)
$script:CacheDossiers = @{}
function Get-DossierConversation($f) {
    if (-not $script:CacheDossiers.ContainsKey($f.FullName)) {
        $d = ''; $n = 0
        try { foreach ($l in [IO.File]::ReadLines($f.FullName, [Text.Encoding]::UTF8)) {
            if ($l -match '"cwd":("(?:[^"\\]|\\.)*")') { $d = [string]($Matches[1] | ConvertFrom-Json); break }
            if (++$n -ge 60) { break }
        } } catch {}
        $script:CacheDossiers[$f.FullName] = $d
    }
    return $script:CacheDossiers[$f.FullName]
}
# les essais du Labo et des tests travaillent dans le dossier temporaire : pas des discussions
function Get-ToutesConversations([int]$max = 80) {
    $temp = [IO.Path]::GetTempPath().TrimEnd('\')
    $r = @()
    foreach ($f in @(Get-ChildItem (Join-Path $QwenConfigDir 'projects') -Filter '*.jsonl' -Recurse -Depth 1 -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $d = Get-DossierConversation $f
        if (-not $d -or $d.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $r += @{ f = $f; cwd = $d }
        if ($r.Count -ge $max) { break }
    }
    return $r
}
$script:CacheTextes = @{}
# textes d'une conversation (messages de l'utilisateur et reponses de Qwen) + dossier du projet, gardes en memoire
function Get-TextesConversation($f) {
    $cle = "$($f.FullName)|$($f.LastWriteTime.Ticks)"
    if ($script:CacheTextes.ContainsKey($cle)) { return $script:CacheTextes[$cle] }
    $r = @{ cwd = ''; textes = New-Object Collections.Generic.List[string] }
    try {
        foreach ($l in [IO.File]::ReadLines($f.FullName, [Text.Encoding]::UTF8)) {
            if ($l -notmatch '"type":"(user|assistant)"') { continue }
            try { $o = $l | ConvertFrom-Json } catch { continue }
            if (-not $r.cwd -and $o.cwd) { $r.cwd = [string]$o.cwd }
            if ($o.isMeta -or $o.isSidechain) { continue }
            $c = $o.message.content
            if ($c -is [string]) { if (-not $c.TrimStart().StartsWith('<')) { $r.textes.Add($c) }; continue }
            foreach ($x in @($c)) { if ($x.type -eq 'text' -and $x.text -and -not ([string]$x.text).TrimStart().StartsWith('<')) { $r.textes.Add([string]$x.text) } }
        }
    } catch {}
    $script:CacheTextes[$cle] = $r
    return $r
}
function Find-Conversations([string]$q) {
    $res = @()
    foreach ($f in @(Get-ChildItem (Join-Path $QwenConfigDir 'projects') -Filter '*.jsonl' -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $t = Get-TextesConversation $f
        $n = 0; $extrait = ''
        foreach ($x in $t.textes) {
            $i = $x.IndexOf($q, [StringComparison]::OrdinalIgnoreCase)
            if ($i -lt 0) { continue }
            $n++
            if (-not $extrait) {
                $d = [Math]::Max(0, $i - 50); $extrait = $x.Substring($d, [Math]::Min($x.Length - $d, 150)) -replace '\s+', ' '
                $extrait = $(if ($d -gt 0) { '…' } else { '' }) + $extrait.Trim() + $(if ($d + 150 -lt $x.Length) { '…' } else { '' })
            }
        }
        if ($n) { $res += @{ f = $f; cwd = $t.cwd; n = $n; extrait = $extrait } }
    }
    return $res
}
function New-LigneConversation($f, [string]$titre, [string]$droite, [string]$sous, $tag) {
    $b = New-Object Windows.Controls.Button; $b.Style = $StyleLigne; $b.Tag = $tag
    $sp = New-Object Windows.Controls.StackPanel
    $dp = New-Object Windows.Controls.DockPanel
    $q = New-Object Windows.Controls.TextBlock; $q.Text = $droite; $q.Foreground = Get-Brosse $Couleurs.Gris; $q.FontSize = 12; $q.Margin = '12,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($q, 'Right'); [void]$dp.Children.Add($q)
    $a = New-Object Windows.Controls.TextBlock; $a.Text = $titre; $a.TextTrimming = 'CharacterEllipsis'
    [void]$dp.Children.Add($a); [void]$sp.Children.Add($dp)
    if ($sous) { $s2 = New-Object Windows.Controls.TextBlock; $s2.Text = $sous; $s2.Foreground = Get-Brosse '#98A3AC'; $s2.FontSize = 12; $s2.TextWrapping = 'Wrap'; $s2.Margin = '0,4,0,0'; [void]$sp.Children.Add($s2) }
    $b.Content = $sp
    $b.Add_Click({ param($s) $t = $s.Tag; $t.w.Close(); Open-Discussion $(if ($t.cwd) { $t.cwd } else { $script:P.dossiers[0] }) $t.id })
    return $b
}
function Get-ApercuCache($f) {
    $cle = "$($f.FullName)|$($f.LastWriteTime.Ticks)"
    if (-not $script:CacheApercu.ContainsKey($cle)) { $script:CacheApercu[$cle] = Get-Apercu $f }
    return $(if ($script:CacheApercu[$cle]) { $script:CacheApercu[$cle] } else { '(sans texte)' })
}
function Show-ListeConversations([switch]$Recherche) {
    $w = New-Object Windows.Window
    $w.Title = 'Toutes les discussions'; $w.Width = 760; $w.Height = 680; $w.Owner = $(if ($Win.IsVisible) { $Win } else { $null })
    $w.WindowStartupLocation = $(if ($Win.IsVisible) { 'CenterOwner' } else { 'CenterScreen' }); $w.Background = Get-Brosse '#0F1214'; $w.Foreground = Get-Brosse '#E9EDF0'
    $w.FontFamily = 'Segoe UI Variable Text, Segoe UI'; $w.FontSize = 13; if ($grand) { $w.Icon = $grand }
    $w.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Parse("<ResourceDictionary xmlns=`"http://schemas.microsoft.com/winfx/2006/xaml/presentation`" xmlns:x=`"http://schemas.microsoft.com/winfx/2006/xaml`">$StylesXaml</ResourceDictionary>"))
    $dock = New-Object Windows.Controls.DockPanel; $dock.Margin = '16,14,16,14'
    # champ de recherche (toutes les conversations, tous les projets)
    $cadre = New-Object Windows.Controls.Border; $cadre.Background = Get-Brosse '#0C0F11'; $cadre.BorderBrush = Get-Brosse '#262C31'; $cadre.BorderThickness = 1; $cadre.CornerRadius = 10; $cadre.Padding = '10,6'; $cadre.Margin = '0,0,0,10'
    $grille = New-Object Windows.Controls.Grid
    $champ = New-Object Windows.Controls.TextBox; $champ.Background = [Windows.Media.Brushes]::Transparent; $champ.BorderThickness = 0; $champ.Foreground = Get-Brosse '#E9EDF0'; $champ.CaretBrush = [Windows.Media.Brushes]::White; $champ.FontSize = 14
    $aide = New-Object Windows.Controls.TextBlock; $aide.Text = 'Rechercher dans toutes les conversations (tous les projets)…'; $aide.Foreground = Get-Brosse '#C6CED4'; $aide.IsHitTestVisible = $false; $aide.FontSize = 14; $aide.Margin = '2,0,0,0'
    [void]$grille.Children.Add($champ); [void]$grille.Children.Add($aide); $cadre.Child = $grille
    [Windows.Controls.DockPanel]::SetDock($cadre, 'Top'); [void]$dock.Children.Add($cadre)
    $sv = New-Object Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object Windows.Controls.StackPanel; $sv.Content = $sp; [void]$dock.Children.Add($sv)
    $w.Content = $dock
    $etat = @{ w = $w; sp = $sp; champ = $champ; aide = $aide }
    $remplir = {
        param($etat)
        $sp = $etat.sp; $sp.Children.Clear()
        $q = $etat.champ.Text.Trim()
        $etat.aide.Visibility = $(if ($etat.champ.Text) { 'Collapsed' } else { 'Visible' })
        $entete = New-Object Windows.Controls.TextBlock; $entete.Foreground = Get-Brosse $Couleurs.Gris; $entete.Margin = '0,0,0,10'; $entete.TextWrapping = 'Wrap'
        [void]$sp.Children.Add($entete)
        if ($q.Length -lt 2) {
            $convs = @(Get-ToutesConversations)
            $entete.Text = $(if ($convs.Count) { "$($convs.Count) discussion$(if ($convs.Count -gt 1) { 's' }), de la plus récente à la plus ancienne" } else { 'Aucune discussion pour le moment.' })
            foreach ($r in $convs) {
                [void]$sp.Children.Add((New-LigneConversation $r.f (Get-ApercuCache $r.f) "$(Get-NomProjet $r.cwd)  ·  $(Format-Depuis $r.f.LastWriteTime)" '' @{ id = $r.f.BaseName; cwd = $r.cwd; w = $etat.w }))
            }
            return
        }
        $res = @(Find-Conversations $q)
        $entete.Text = $(if ($res.Count) { "« $q » : $($res.Count) conversation$(if ($res.Count -gt 1) { 's' })  (le projet est choisi avec)" } else { "« $q » : aucune conversation ne contient ce texte." })
        foreach ($r in $res) {
            $proj = if ($r.cwd) { [IO.Path]::GetFileName($r.cwd.TrimEnd('\')) } else { '?' }
            [void]$sp.Children.Add((New-LigneConversation $r.f (Get-ApercuCache $r.f) ("$proj  ·  $(Format-Depuis $r.f.LastWriteTime)  ·  $($r.n) passage$(if ($r.n -gt 1) { 's' })") $r.extrait @{ id = $r.f.BaseName; cwd = $r.cwd; w = $etat.w }))
        }
    }
    # recherche lancee 350 ms apres la derniere touche
    $minut = New-Object Windows.Threading.DispatcherTimer; $minut.Interval = [TimeSpan]::FromMilliseconds(350)
    $minut.Tag = @($etat, $remplir)
    $minut.Add_Tick({ param($s) $s.Stop(); & $s.Tag[1] $s.Tag[0] })
    $champ.Tag = $minut
    $champ.Add_TextChanged({ param($s) $s.Tag.Stop(); $s.Tag.Start() })
    $champ.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { if ($s.Text) { $s.Text = '' } else { $s.Tag.Tag[0].w.Close() }; $ev.Handled = $true } })
    & $remplir $etat
    $w.Add_SourceInitialized({ param($s) $hh = (New-Object Windows.Interop.WindowInteropHelper $s).Handle; $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($hh, 20, [ref]$v, 4) })
    $w.Add_Closed({ param($s) })
    $w.Show()
    if ($Recherche) { [void]$champ.Focus() }
    return $w
}
