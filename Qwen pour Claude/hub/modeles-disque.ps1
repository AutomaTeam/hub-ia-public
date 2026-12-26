# Onglet Modeles & disque : modeles, llama.cpp, disque, nettoyage
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# onglet Modeles & disque : un bloc par dossier de HuggingFace
# Tout ce dont depend la liste : fichiers des modeles, capacites, Code Mode, reglages mesures, choix en cours.
function Get-SignatureModeles($e) {
    $s = New-Object Text.StringBuilder "$($P.modele)|$($P.contexte)|$($e.ModelFile)|$([IO.File]::Exists($LaboScript))|"
    $cm = Join-Path $DonneesDir 'CodeMode'
    foreach ($f in (Join-Path $AiDir 'capacites.json'), $ProfilsServeurFile, (Join-Path $cm 'mcp.json'), (Join-Path $cm 'lib\_quickjs.pyd')) { [void]$s.Append([IO.File]::GetLastWriteTimeUtc($f).Ticks).Append('|') }
    if ([IO.Directory]::Exists($cm)) { [void]$s.Append([IO.Directory]::GetFiles($cm, '*.off') -join ',') }
    foreach ($d in [IO.DirectoryInfo]::new($ModelesDir).GetDirectories()) {
        [void]$s.Append('|').Append($d.Name)
        foreach ($f in $d.GetFiles()) { if ($f.Extension -in '.gguf', '.json') { [void]$s.Append('/').Append($f.Name).Append($f.Length).Append(':').Append($f.LastWriteTimeUtc.Ticks) } }
    }
    return $s.ToString()
}
$script:SigModeles = ''
function Update-Modeles {
    $e = $Sync.Etat
    $sig = try { Get-SignatureModeles $e } catch { '' }
    if (-not $sig -or $sig -ne $script:SigModeles) {
        Add-ChoixModeles
        $script:SigModeles = ''
        Update-ListeDisque $e
        $script:SigModeles = $sig
    }
    Update-FiltreDisque
    Update-VersionLlama
}
function Update-ListeDisque($e) {
    $Ui.ModelesPanel.Children.Clear()
    foreach ($dir in @(Get-ChildItem -LiteralPath $ModelesDir -Directory -ErrorAction SilentlyContinue)) {
        $ggufs = @(Get-ChildItem -LiteralPath $dir.FullName -Filter *.gguf -File -ErrorAction SilentlyContinue)
        $poids = @($ggufs | Where-Object { Test-PoidsModele $_.Name -ToutesParties })
        $prem = $poids | Where-Object { Test-PoidsModele $_.Name } | Sort-Object Name | Select-Object -First 1
        if (-not $prem) { continue }
        $noms = @($poids | ForEach-Object { $_.Name })
        $cle = @($Modeles.Keys | Where-Object { $noms -contains $Modeles[$_].fichier })[0]
        $bloc = New-Object Windows.Controls.Border
        $bloc.BorderBrush = Get-Brosse '#20252A'; $bloc.BorderThickness = '0,1,0,0'
        $bloc.Padding = '2,12'
        $dp = New-Object Windows.Controls.DockPanel
        $btns = New-Object Windows.Controls.WrapPanel; $btns.Margin = '0,8,0,0'     # boutons sous le nom : place pour les noms longs
        $taille = New-Object Windows.Controls.TextBlock
        $taille.Text = '{0:N1} Go' -f ((@($poids) | Measure-Object Length -Sum).Sum / 1GB); $taille.Foreground = Get-Brosse '#C6CED4'; $taille.VerticalAlignment = 'Center'
        $droite = New-Object Windows.Controls.StackPanel; $droite.Orientation = 'Horizontal'; $droite.VerticalAlignment = 'Top'; $droite.Margin = '12,0,0,0'
        $btns.Visibility = 'Collapsed'     # rangés derrière « ••• »
        [Windows.Controls.DockPanel]::SetDock($droite, 'Right'); [void]$dp.Children.Add($droite); [void]$droite.Children.Add($taille)
        if ($cle -and $cle -ne $P.modele) {
            $bu = New-Object Windows.Controls.Button; $bu.Style = $Win.FindResource('Btn'); $bu.Content = 'Utiliser'; $bu.Padding = '12,6'; $bu.Margin = '14,0,0,0'
            $bu.Tag = $cle; $bu.ToolTip = 'Choisir ce modèle pour le serveur Qwen (onglet Serveur Qwen)'; $bu.VerticalAlignment = 'Center'
            $bu.Add_Click({ param($s) $c = [string]$s.Tag; $RbModele[$c].IsChecked = $true; Update-Modeles; Show-Toast "Modèle choisi : $($Modeles[$c].nom)." 'Vert' })
            [void]$droite.Children.Add($bu)
        }
        if (Test-Path $LaboScript) {
            # cle du modele dans le Labo : chemin du fichier (1re partie s'il est decoupe)
            $bt = New-Object Windows.Controls.Button; $bt.Style = $Win.FindResource('Btn'); $bt.Content = 'Tester'; $bt.Padding = '11,5'; $bt.Margin = '0,0,8,0'
            $bt.Tag = $prem.FullName; $bt.ToolTip = 'Lancer des tests sur ce modèle dans le Labo LLM'; $bt.VerticalAlignment = 'Center'
            $bt.Add_Click({ param($s) Start-Labo ('tests/' + [Uri]::EscapeDataString([string]$s.Tag)) })
            $btns.Children.Insert(0, $bt)
            if ($cle -and $Modeles[$cle].auto) {
                $br = New-Object Windows.Controls.Button; $br.Style = $Win.FindResource('Btn'); $br.Content = 'Régler pour le serveur'; $br.Padding = '11,5'; $br.Margin = '0,0,8,0'
                $br.Tag = "$cle|$($prem.FullName)"; $br.VerticalAlignment = 'Center'
                $br.ToolTip = "Mesurer la meilleure répartition carte graphique / processeur pour le serveur Qwen, au contexte $($Contextes[[string]$P.contexte].court) (Labo LLM)"
                $br.Add_Click({ param($s) $t = ([string]$s.Tag).Split('|', 2); Start-ReglageServeur $t[0] $t[1] })
                $btns.Children.Insert(1, $br)
            }
        }
        $sp = New-Object Windows.Controls.StackPanel
        $ligne = New-Object Windows.Controls.StackPanel; $ligne.Orientation = 'Horizontal'
        $nom = New-Object Windows.Controls.TextBlock; $nom.Text = $(if ($cle) { $Modeles[$cle].nom } else { $dir.Name }); $nom.FontWeight = 'SemiBold'; $nom.FontSize = 14
        [void]$ligne.Children.Add($nom)
        $inst = Join-Path $dir.FullName 'installed.json'
        if ((Test-Path $inst) -and (Select-String -LiteralPath $inst -Pattern '"Source"\s*:\s*"Labo LLM"' -Quiet)) {
            [void]$ligne.Children.Add((New-Etiquette 'Labo' '#262C31' '#C6CED4'))
            try { $nj = [string](Get-Content -LiteralPath $inst -Raw -Encoding UTF8 | ConvertFrom-Json).Name; if ($nj -and -not $cle) { $nom.Text = $nj } } catch {}
        }
        if ($e -and $e.ModelFile -and $noms -contains $e.ModelFile) { [void]$ligne.Children.Add((New-Etiquette 'chargé' '#1D2B28' '#6FD6BB')) }
        if ($cle -and $cle -eq $P.modele) { [void]$ligne.Children.Add((New-Etiquette 'choisi' '#3A4249' '#6FD6BB')) }
        $cap = Get-CapacitesModele $prem.FullName
        if ($cap.codeConfig) {
            $cm = New-Object Windows.Controls.Button
            $cm.Style = $Win.FindResource('Btn'); $cm.Padding = '11,5'; $cm.Margin = '0,0,8,0'
            $cm.Content = if ($cap.codeMode) { 'Code Mode actif · Désactiver' } else { 'Activer Code Mode' }
            $cm.Tag = $prem.FullName; $cm.IsEnabled = $cap.tools
            $cm.ToolTip = if ($cap.tools) { 'Calcul JavaScript et analyse des résultats du Labo en lecture seule. Effet à la prochaine conversation.' } else { 'Active Outils dans Mes modèles pour utiliser Code Mode.' }
            $cm.Add_Click({
                param($s)
                $c = Get-CapacitesModele ([string]$s.Tag)
                if (-not $c.tools -or -not $c.codeOff) { Update-Modeles; return }
                try {
                    if ($c.codeMode) {
                        $handle = [IO.File]::Open($c.codeOff, [IO.FileMode]::CreateNew)
                        $handle.Dispose()
                    } else { [IO.File]::Delete($c.codeOff) }
                    Update-Modeles
                    Update-CapacitesChoisies
                    Show-Toast "Code Mode $(if ($c.codeMode) { 'désactivé' } else { 'activé' }) pour les prochaines conversations de ce modèle." 'Vert'
                } catch { Show-Toast "Impossible de modifier Code Mode. $($_.Exception.Message)" 'Rouge' }
            })
            [void]$btns.Children.Add($cm)
        }
        if ($cap.vision) { [void]$ligne.Children.Add((New-Etiquette 'vision' '#20252A' '#C6CED4')) }
        [void]$sp.Children.Add($ligne)
        $reg = ''
        if ($cle -and $Modeles[$cle].auto) {
            $pr = Get-ProfilServeur $cle ([int]$P.contexte)
            $reg = "  ·  " + $(if ($pr) { "réglé pour $($Contextes[[string]$P.contexte].court) : ~$([Math]::Round([double]$pr.tg)) tok/s" } else { "pas encore réglé pour $($Contextes[[string]$P.contexte].court)" })
        }
        $reg += $(if ($cap.tools) { '' } else { '  ·  outils inactifs' })
        $sous = New-Object Windows.Controls.TextBlock; $sous.TextWrapping = 'Wrap'; $sous.ToolTip = $dir.Name; $sous.FontSize = 12; $sous.Text = ("$(if ($poids.Count -gt 1) { "  ·  $($poids.Count) fichiers" })$reg" -replace '^  ·  ', ''); $sous.Foreground = Get-Brosse $Couleurs.Gris; $sous.FontSize = 12; $sous.Margin = '0,3,0,0'
        [void]$sp.Children.Add($sous)
        if ($btns.Children.Count) {
            [void]$sp.Children.Add($btns)
            $plus = New-Object Windows.Controls.Button; $plus.Style = $Win.FindResource('BtnNu'); $plus.Content = '•••'; $plus.FontSize = 11; $plus.Padding = '10,8'; $plus.Margin = '4,0,0,0'
            $plus.ToolTip = 'Tester, régler…'; [Windows.Automation.AutomationProperties]::SetName($plus, "Actions pour $($nom.Text)"); $plus.Tag = $btns
            $plus.Add_Click({ param($s) $s.Tag.Visibility = $(if ($s.Tag.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }) })
            [void]$droite.Children.Add($plus)
        }
        [void]$dp.Children.Add($sp)
        $bloc.Child = $dp
        $bloc.Tag = "$($dir.Name) $($prem.Name) $($nom.Text)"
        [void]$Ui.ModelesPanel.Children.Add($bloc)
    }
}
function Update-VersionLlama {
    # version de llama.cpp : cible de la jonction llama.cpp
    $j = Get-Item -LiteralPath (Join-Path $IaDir 'llama.cpp') -Force -ErrorAction SilentlyContinue
    $actuel = if ($j -and $j.LinkType) { Split-Path @($j.Target)[0] -Leaf } else { 'llama.cpp' }
    $autres = @(Get-ChildItem -LiteralPath $IaDir -Directory -Filter 'llama.cpp-b*' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $actuel } | ForEach-Object { $_.Name })
    $vf = Get-JsonFichier $MajVerif
    $num = { param($v) $x = ([string]$v) -replace '\D', ''; if ($x) { [int]$x } else { 0 } }
    $dispo = if ($vf -and [string]$vf.version -and (& $num $vf.version) -gt (& $num $actuel)) { [string]$vf.version } else { '' }
    $Ui.LlamaTxt.Text = "Moteur : $actuel" + $(if ($dispo) { "  ·  $dispo disponible" } elseif ($vf -and $vf.verifie) { "  ·  à jour (vérifié $(Format-Depuis ([datetime]$vf.verifie)))" } else { '' }) +
        $(if ($autres.Count) { "  ·  aussi sur le disque : $($autres -join ', ')" } else { '' })
    Update-BoutonMaj $dispo
}

# ---------- mise a jour de llama.cpp (maj-llama.ps1, sans fenetre) ----------
$MajScript = Join-Path $Ici 'maj-llama.ps1'
$MajVerif  = Join-Path $IaDir 'maj-llama.verif.json'
$MajEtat   = Join-Path $IaDir 'maj-llama.etat.json'
$script:MajSuivi = $false; $script:MajRelancer = $false; $script:MajVerifA = [datetime]::MinValue
function Get-JsonFichier([string]$f) {
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { return [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { return $null }
}
function Test-MajEnCours {
    $m = Get-JsonFichier $MajEtat
    return [bool]($m -and $m.statut -eq 'en cours' -and (Get-Process -Id ([int]$m.pid) -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -eq 'powershell' }))
}
function Update-BoutonMaj([string]$dispo) {
    if (Test-MajEnCours) { $Ui.BtnMajLlama.Content = 'Mise à jour en cours…'; $Ui.BtnMajLlama.IsEnabled = $false; return }
    $Ui.BtnMajLlama.IsEnabled = $true
    $Ui.BtnMajLlama.Content = $(if ($dispo) { "Installer llama.cpp $dispo" } else { 'Vérifier les mises à jour' })
    $Ui.BtnMajLlama.Tag = $dispo
    $Ui.BtnMajLlama.ToolTip = $(if ($dispo) { "Télécharge $dispo (~380 Mo), vérifie qu'elle accepte les options du serveur, puis mesure les deux versions sur ton modèle : elle n'est adoptée que si elle est au moins aussi rapide." } else { 'Chercher une nouvelle version de llama.cpp sur GitHub (vérifié aussi une fois par jour)' })
}
# verification discrete une fois par jour (au demarrage du hub puis toutes les 24 h)
function Step-VerifMaj {
    if ($ModeTest -or ((Get-Date) - $script:MajVerifA).TotalHours -lt 6) { return }
    $script:MajVerifA = Get-Date
    $vf = Get-JsonFichier $MajVerif
    if ($vf -and $vf.verifie -and ((Get-Date) - [datetime]$vf.verifie).TotalHours -lt 24) { return }
    Start-Cache "-File `"$MajScript`" -Action Verifier" { param($t, $code) if ($Ui.Page3.Visibility -eq 'Visible') { Update-Modeles } }
}
$Ui.BtnMajLlama.Add_Click({
    $dispo = [string]$Ui.BtnMajLlama.Tag
    if (-not $dispo) {
        Start-Cache "-File `"$MajScript`" -Action Verifier" { param($t, $code)
            Update-Modeles
            if ($code -ne 0) { Show-Toast "Vérification impossible : $($t -replace '^ERREUR : ', '')" 'Rouge' }
            elseif ([string]$Ui.BtnMajLlama.Tag) { Show-Toast "llama.cpp $($Ui.BtnMajLlama.Tag) est disponible : bouton « Installer »." 'Cyan' }
            else { Show-Toast 'llama.cpp est à jour.' 'Vert' } } 'Recherche d''une nouvelle version de llama.cpp…'
        return
    }
    Start-MajLlama $dispo
})
function Start-MajLlama([string]$version) {
    $e = $Sync.Etat
    $lab = if ($e) { $e.Labo } else { $null }
    if ($lab -and ($lab.current -or $lab.engine.running -or ($lab.tuner -and $lab.tuner.status -eq 'en cours'))) { Show-Toast 'Le Labo LLM utilise la carte graphique : attends la fin de ses tests.' 'Jaune'; return }
    $srv = [bool]($e -and $e.Owner -and $e.OwnerName -eq 'llama-server')
    if ($srv -and -not $e.AnotreScript) { Show-Toast "Le serveur du port 8080 a été lancé par un autre programme (l'Atelier ?) : ferme-le d'abord." 'Jaune'; return }
    $mod = if (@('q4', 'uncensored') -contains [string]$P.modele) { [string]$P.modele } else { 'uncensored' }
    $msg = "Installer llama.cpp $version ?`n`nTéléchargement (~380 Mo, empreinte vérifiée), contrôle des options du serveur, puis mesure de l'ancienne et de la nouvelle version sur $($Modeles[$mod].nom) (~5 min en tout). " +
           "La nouvelle n'est adoptée que si elle est au moins aussi rapide ; l'ancienne reste sur le disque pour revenir en arrière."
    if ($srv) {
        $msg += "`n`nLe serveur Qwen sera arrêté pendant la mesure (il occupe la carte graphique) puis relancé."
        if ((Get-NbSessions $e) -gt 0) { $msg += " Une conversation est ouverte : elle ne pourra pas répondre pendant ce temps." }
    }
    if (-not (Confirm-Action $msg 'Mise à jour de llama.cpp')) { return }
    $script:MajRelancer = $srv
    if ($srv) { Stop-Serveur -Silencieux -Attendre }
    Remove-Item -LiteralPath $MajEtat -Force -ErrorAction SilentlyContinue
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$MajScript`" -Action Installer -Modele $mod" -WindowStyle Hidden
    $script:MajSuivi = $true; $script:MajMasque = ''
    Show-Toast "Mise à jour de llama.cpp lancée : suivi ci-dessus (onglet Modèles & disque)." 'Cyan'
    Update-BoutonMaj ''; $Ui.BtnMajLlama.Content = 'Mise à jour en cours…'; $Ui.BtnMajLlama.IsEnabled = $false
}
# cadre de suivi (pendant la mise a jour, puis le resultat jusqu'a « OK »)
$script:MajMasque = ''
function Update-MajBox {
    $m = Get-JsonFichier $MajEtat
    if (-not $m -or [string]$m.debut -eq $script:MajMasque -or ($m.statut -ne 'en cours' -and -not $script:MajSuivi -and ((Get-Date) - [datetime]$m.debut).TotalHours -gt 12)) { $Ui.MajBox.Visibility = 'Collapsed'; return }
    $Ui.MajBox.Visibility = 'Visible'
    $enCours = $m.statut -eq 'en cours'
    if ($enCours -and -not (Test-MajEnCours)) { $m.statut = 'erreur'; $m.message = 'La mise à jour s''est arrêtée sans finir.'; $enCours = $false }
    if ($enCours) {
        $Ui.MajTitre.Text = "Mise à jour de llama.cpp : $($m.ancienne) → $($m.nouvelle)"; $Ui.MajTitre.Foreground = Get-Brosse $Couleurs.Cyan
        $Ui.MajSous.Text = [string]$m.phase + $(if ([double]$m.total -gt 1000) { '  ·  {0:N0} / {1:N0} Mo' -f ([double]$m.fait / 1MB), ([double]$m.total / 1MB) } else { '' })
        $Ui.MajBar.Visibility = 'Visible'; Set-Barre $Ui.MajBar $(if ([double]$m.total -gt 0) { [double]$m.fait / [double]$m.total } else { 0 })
        $Ui.BtnMajRetour.Visibility = 'Collapsed'; $Ui.BtnMajMasquer.Visibility = 'Collapsed'
    } else {
        $ok = $m.statut -eq 'termine'
        $Ui.MajTitre.Text = $(if (-not $ok) { 'Mise à jour de llama.cpp : erreur' } elseif ($m.adoptee) { "llama.cpp $($m.nouvelle) adopté" } else { "llama.cpp $($m.ancienne) gardé" })
        $Ui.MajTitre.Foreground = Get-Brosse $(if (-not $ok) { $Couleurs.Rouge } elseif ($m.adoptee) { $Couleurs.Vert } else { $Couleurs.Jaune })
        $Ui.MajSous.Text = [string]$m.message
        $Ui.MajBar.Visibility = 'Collapsed'; $Ui.BtnMajMasquer.Visibility = 'Visible'; $Ui.BtnMajMasquer.Tag = [string]$m.debut
        $retour = $ok -and $m.adoptee -and $m.ancienne -and (Test-Path -LiteralPath (Join-Path $IaDir "llama.cpp-$($m.ancienne)\llama-server.exe"))
        $Ui.BtnMajRetour.Visibility = $(if ($retour) { 'Visible' } else { 'Collapsed' })
        $Ui.BtnMajRetour.Content = "Revenir à $($m.ancienne)"; $Ui.BtnMajRetour.Tag = [string]$m.ancienne
    }
}
# fin de la mise a jour : notification, serveur relance s'il tournait avant
function Watch-MajLlama {
    if (-not $script:MajSuivi) { return }
    $m = Get-JsonFichier $MajEtat
    if (-not $m) { return }
    if ($m.statut -eq 'en cours' -and (Test-MajEnCours)) { return }
    $script:MajSuivi = $false
    Send-Notif 'Mise à jour de llama.cpp' $(if ($m.statut -eq 'termine') { [string]$m.message } else { "Erreur : $($m.message)" }) $(if ($m.statut -eq 'termine') { 'Info' } else { 'Warning' })
    if ($script:MajRelancer) { $script:MajRelancer = $false; Start-Serveur }
    if ($Ui.Page3.Visibility -eq 'Visible') { Update-Modeles; Update-Nettoyage }
}
$Ui.BtnMajMasquer.Add_Click({ $script:MajMasque = [string]$Ui.BtnMajMasquer.Tag; $Ui.MajBox.Visibility = 'Collapsed' })
$Ui.BtnMajRetour.Add_Click({
    $v = [string]$Ui.BtnMajRetour.Tag
    if (-not (Confirm-Action "Revenir à llama.cpp $v ? Le serveur Qwen l'utilisera à son prochain démarrage.")) { return }
    Remove-Item -LiteralPath $MajEtat -Force -ErrorAction SilentlyContinue
    Start-Cache "-File `"$MajScript`" -Action Basculer -Version $v" { param($t, $code) Update-Modeles; Update-Nettoyage
        $script:MajMasque = ''
        if ($code -eq 0) { Show-Toast "llama.cpp $v utilisé de nouveau." 'Vert' } else { Show-Toast "Retour impossible : $($t -replace '^ERREUR : ', '')" 'Rouge' } } "Retour à llama.cpp $v…"
})

function Update-Disque($e) {
    if (-not $e) { return }
    if ($e.Disque) {
        $u = $e.Disque.Total - $e.Disque.Libre
        Set-Barre $Ui.DisqueBar ($u / $e.Disque.Total) $(if ($e.Disque.Libre -lt 50GB) { $Couleurs.Jaune } else { '#6FD6BB' })
        $Ui.DisqueTxt.Text = '{0:N0} Go libres sur {1:N0} Go' -f ($e.Disque.Libre / 1GB), ($e.Disque.Total / 1GB)
    }
    $sig = if ($e.Tailles) { ($e.Tailles.Values -join ';') } else { 'calcul' }
    if ($sig -eq $script:SigTailles) { return }
    $script:SigTailles = $sig
    $g = $Ui.TaillesGrid
    $g.Children.Clear(); $g.RowDefinitions.Clear(); $g.ColumnDefinitions.Clear()
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = [Windows.GridLength]::new(1, 'Star'); $g.ColumnDefinitions.Add($c1)
    $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = [Windows.GridLength]::Auto; $g.ColumnDefinitions.Add($c2)
    $lignes = if ($e.Tailles) { @($e.Tailles.Keys | ForEach-Object { , @($_, ('{0:N1} Go' -f ($e.Tailles[$_] / 1GB))) }) } else { @(, @('Calcul des tailles en cours...', '')) }
    $r = 0
    foreach ($l in $lignes) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $a = New-Object Windows.Controls.TextBlock; $a.Text = $l[0]; $a.Foreground = Get-Brosse $Couleurs.Gris; $a.Margin = '0,2,0,2'
        $b = New-Object Windows.Controls.TextBlock; $b.Text = $l[1]; $b.Foreground = Get-Brosse '#C6CED4'; $b.Margin = '0,2,0,2'
        [Windows.Controls.Grid]::SetRow($a, $r); [Windows.Controls.Grid]::SetRow($b, $r); [Windows.Controls.Grid]::SetColumn($b, 1)
        [void]$g.Children.Add($a); [void]$g.Children.Add($b)
        $r++
    }
}
$script:SigTailles = ''

# ---------- nettoyage du disque (tout part a la corbeille) ----------
function Get-TailleDossier([string]$d) { return [double](@(Get-ChildItem -LiteralPath $d -Recurse -File -Force -ErrorAction SilentlyContinue) | Measure-Object Length -Sum).Sum }
function Update-Nettoyage {
    $items = @()
    $j = Get-Item -LiteralPath (Join-Path $IaDir 'llama.cpp') -Force -ErrorAction SilentlyContinue
    $actuel = if ($j -and $j.LinkType) { Split-Path @($j.Target)[0] -Leaf } else { '' }
    if ($actuel) {
        foreach ($d in @(Get-ChildItem -LiteralPath $IaDir -Directory -Filter 'llama.cpp-b*' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $actuel })) {
            $items += @{ nom = "Moteur $($d.Name)"; desc = "pas utilisé (moteur actuel : $actuel)"; chemin = $d.FullName; taille = Get-TailleDossier $d.FullName }
        }
    }
    $inst = Join-Path $ArchivesDir 'Installateurs llama.cpp (nov. 2026)'
    if (Test-Path -LiteralPath $inst) { $items += @{ nom = 'Installateurs llama.cpp (archives)'; desc = 'zips déjà installés'; chemin = $inst; taille = Get-TailleDossier $inst } }
    if (Test-Path -LiteralPath $CacheConvDir) {
        $t = Get-TailleDossier $CacheConvDir
        if ($t -gt 100MB) { $items += @{ nom = 'Caches des conversations Qwen'; desc = 'reprises plus rapides ; se recréent'; chemin = $CacheConvDir; taille = $t; contenu = $true } }
    }
    $logs = @(Get-ChildItem -LiteralPath $IaDir -Filter *.log -File -ErrorAction SilentlyContinue)
    $tl = [double]($logs | Measure-Object Length -Sum).Sum
    if ($tl -gt 50MB) { $items += @{ nom = 'Journaux des serveurs'; desc = 'fichiers .log de llama.cpp'; chemin = $IaDir; taille = $tl; logs = $true } }
    $Ui.NettoyagePanel.Children.Clear()
    if ($items.Count -eq 0) {
        $t = New-Object Windows.Controls.TextBlock; $t.Text = 'Rien de lourd à nettoyer.'; $t.Foreground = Get-Brosse $Couleurs.Gris
        [void]$Ui.NettoyagePanel.Children.Add($t); return
    }
    foreach ($it in $items) {
        $dp = New-Object Windows.Controls.DockPanel; $dp.Margin = '0,0,0,10'
        $b = New-Object Windows.Controls.Button; $b.Style = $Win.FindResource('Btn'); $b.Content = 'Corbeille'; $b.Padding = '11,5'; $b.Margin = '10,0,0,0'
        $b.VerticalAlignment = 'Center'; $b.Tag = $it; $b.ToolTip = 'Mettre à la corbeille (récupérable)'
        $b.Add_Click({ param($s) Remove-ElementNettoyage $s.Tag })
        [Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$dp.Children.Add($b)
        $sp = New-Object Windows.Controls.StackPanel
        $a = New-Object Windows.Controls.TextBlock; $a.Text = $it.nom; $a.FontWeight = 'SemiBold'
        $d2 = New-Object Windows.Controls.TextBlock; $d2.Text = ('{0:N1} Go  ·  {1}' -f ($it.taille / 1GB), $it.desc); $d2.Foreground = Get-Brosse $Couleurs.Gris; $d2.FontSize = 12
        [void]$sp.Children.Add($a); [void]$sp.Children.Add($d2); [void]$dp.Children.Add($sp)
        [void]$Ui.NettoyagePanel.Children.Add($dp)
    }
}
function Remove-ElementNettoyage($it) {
    if (-not (Confirm-Action ("Mettre à la corbeille : {0} ({1:N1} Go) ?`n`n{2}`n`nRécupérable depuis la Corbeille tant qu'elle n'est pas vidée." -f $it.nom, ($it.taille / 1GB), $it.chemin))) { return }
    try {
        if ($it.logs) {
            foreach ($f in @(Get-ChildItem -LiteralPath $it.chemin -Filter *.log -File)) { try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($f.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') } catch {} }
        } elseif ($it.contenu) {
            foreach ($f in @(Get-ChildItem -LiteralPath $it.chemin -Force)) {
                if ($f.PSIsContainer) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($f.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($f.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            }
        } else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($it.chemin, 'OnlyErrorDialogs', 'SendToRecycleBin') }
        Show-Toast "$($it.nom) : mis à la corbeille." 'Vert'
    } catch { Show-Toast "Impossible de nettoyer $($it.nom) : $($_.Exception.Message)" 'Rouge' }
    Update-Nettoyage; Update-Modeles
}
