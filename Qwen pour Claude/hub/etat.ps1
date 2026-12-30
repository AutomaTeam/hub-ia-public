# Etat en direct du serveur : pastille, carte Serveur, memoire, dernieres reponses
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- etat en direct ----------
function Get-Differences($e) {
    $d = @()
    if (-not $e -or -not $e.Props) { return $d }
    if ($e.ModelFile -and $e.ModelFile -ne $Modeles[[string]$P.modele].fichier) {
        $charge = @($Modeles.Keys | Where-Object { $Modeles[$_].fichier -eq $e.ModelFile })[0]
        $d += "modèle $(if ($charge) { $Modeles[$charge].nom } else { $e.ModelFile })"
    }
    if ($e.Cmd -and $e.ModelFile -eq $Modeles[[string]$P.modele].fichier) {
        $charge = if ($e.Cmd -match '(?:^|\s)--mmproj(?:\s+|=)("[^"]+"|\S+)') { $Matches[1].Trim('"') } else { '' }
        if ($charge -ne $script:CapacitesChoisies.projector) { $d += 'vision' }
    }
    if ($e.NCtx -and $e.NCtx -ne $P.contexte) { $d += "contexte $(Format-K $e.NCtx)" }
    # Normale / Courte : plafond envoye par Claude Code a chaque message, le serveur n'a pas a redemarrer. Seul « Désactivée » le concerne.
    $sansReflexion = $e.Cmd -match '--reasoning\s+off'
    if ($e.Cmd -and $sansReflexion -ne ($P.reflexion -eq 0)) { $d += "réflexion $(if ($sansReflexion) { 'désactivée' } else { 'active' })" }
    return $d
}
function Update-Avis {
    $e = $Sync.Etat
    $diff = @(Get-Differences $e)
    if ($diff.Count -gt 0) {
        $Ui.Avis.Text = "Le serveur tourne avec d'autres réglages ($($diff -join ', ')). Il redémarrera avec ceux-ci à la prochaine session ($DelaiServeur), ou tout de suite avec « Appliquer les réglages »."
        $Ui.AvisBox.Visibility = 'Visible'
    } else { $Ui.AvisBox.Visibility = 'Collapsed' }
    return $diff
}

$SeuilVram = 97   # % : au-delà, la mémoire graphique déborde dans celle du PC et Qwen ralentit
$script:Pulsant = $false
function Set-Pastille([string]$couleur, [string]$texte, [bool]$pulse = $false) {
    $Ui.PillDot.Fill = Get-Brosse $Couleurs[$couleur]
    $Ui.PillText.Text = if ($texte -match 'Qwen|Port') { $texte } else { "Qwen · $($texte.ToLower())" }
    $Ui.RailServer.ToolTip = "Serveur Qwen   ·   $texte   (Ctrl+7)"
    if ($NavQwen) { $NavQwen.Text = ($texte -replace '^Qwen\s*·?\s*', '').ToLower(); $NavQwen.Foreground = Get-Brosse $Couleurs[$couleur]; $NavEntree['serveur'].ToolTip = $Ui.RailServer.ToolTip }
    $script:CouleurServeur = $Couleurs[$couleur]
    Update-IconeHub
    if ($pulse -ne $script:Pulsant) {
        if ($pulse) { [QwenUi.Natif]::Eclairer($Ui.PillDot) }
        $script:Pulsant = $pulse
    }
}
function Set-Barre($barre, [double]$frac, [string]$couleur = $null) {
    $barre.Value = [Math]::Max(0, [Math]::Min(100, $frac * 100))
    if ($couleur) { $barre.Foreground = Get-Brosse $couleur }
}

function Update-Etat {
    if ($Ui.Page1.IsVisible -or $Ui.Page5.IsVisible) { Update-CapacitesChoisies }
    $e = $Sync.Etat
    if (-not $e) { return }
    $llama = $e.Owner -and $e.OwnerName -eq 'llama-server'
    $affiche = $Win.IsVisible -and $Win.WindowState -ne 'Minimized'
    if ($affiche) { $diff = @(Update-Avis) }
    # pastille + titre
    if ($e.Owner -and -not $llama) {
        Set-Pastille 'Rouge' 'Port 8080 occupé'
        $Ui.SrvTitre.Text = 'Port occupé'
        $Ui.SrvSous.Text = "Le port 8080 est pris par '$($e.OwnerName)' (PID $($e.Owner)) : le serveur Qwen ne peut pas démarrer tant qu'il tourne."
    } elseif ($e.Starting -or ($llama -and -not $e.Props)) {
        Set-Pastille 'Jaune' 'Démarrage…' $true
        $Ui.SrvTitre.Text = 'Démarrage en cours'
        $Ui.SrvSous.Text = $(if ($e.StartMsg) { $e.StartMsg } else { "Chargement du modèle ($DelaiServeur)…" })
    } elseif ($llama) {
        if ($e.Busy) {
            Set-Pastille $(if ($e.NDecoded -gt 0) { 'Vert' } else { 'Bleu' }) 'Qwen répond' $true
            $Ui.SrvTitre.Text = 'En marche  ·  Qwen répond'
            $Ui.SrvSous.Text = $(if ($e.NDecoded -gt 0) { "$($e.NDecoded) tokens écrits pour cette réponse…" } else { 'Lecture de la demande…' })
        } else {
            Set-Pastille 'Vert' 'Prêt'
            $Ui.SrvTitre.Text = 'En marche  ·  au repos'
            $Ui.SrvSous.Text = $(if ($e.AnotreScript) { 'Lancé par ce lanceur.' + $(if ($null -ne $script:ResteArret) { "  Arrêt automatique dans $([Math]::Max(1, [Math]::Ceiling($script:ResteArret))) min s'il ne sert pas." } else { '' }) } elseif ($e.Cmd -match 'atelier-llama') { "Lancé par l'Atelier Agent : les réglages ci-contre ne s'y appliquent que s'il redémarre." } else { "Lancé par un autre programme : les réglages ci-contre ne s'y appliquent que s'il redémarre." })
        }
    } else {
        Set-Pastille 'Gris' 'Arrêté'
        $Ui.SrvTitre.Text = 'Arrêté'
        $Ui.SrvSous.Text = $(if ($e.StartFail) { "Le dernier démarrage a échoué : $($e.StartFail)" } else { "Il démarre tout seul à l'ouverture d'une session ($DelaiServeur), ou avec le bouton Démarrer." })
        if ($e.StartFail) { $Ui.SrvSous.Foreground = Get-Brosse $Couleurs.Rouge }
    }
    if (-not $e.StartFail -or $llama) { $Ui.SrvSous.Foreground = Get-Brosse $Couleurs.Gris }
    if (!$affiche) { Update-Graphes $e; return }
    # details
    if ($llama -and $e.Props) {
        $charge = @($Modeles.Keys | Where-Object { $Modeles[$_].fichier -eq $e.ModelFile })[0]
        $Ui.VModele.Text = $(if ($charge) { $Modeles[$charge].nom } else { $e.ModelFile }) + $(if ($e.Cmd -match 'draft-mtp') { ' + MTP' } else { '' }) + $(if ($e.Cmd -match '(?:^|\s)--mmproj(?:\s+|=)') { ' + vision' } else { '' })
        $Ui.VContexte.Text = '{0:N0} tokens{1}' -f $e.NCtx, $(if ($e.Cmd -match '--cache-type-k\s+q4_0') { ' (cache compressé q4_0)' } else { '' })
        $Ui.VCache.Text = $(if ($e.Cmd -match '--moe-cache-mib\s+(\d+)') { "$($Matches[1]) Mo sur la carte" } else { 'aucun' })
        $Ui.VReflexion.Text = $(if ($e.Cmd -match '--reasoning\s+off') { 'désactivée' } elseif ($P.reflexion -gt 0) { "$($P.reflexion) tokens max par étape" + $(if ($HP.rapide -and $e.Cmd -match '--reasoning-budget\s+(\d+)') { " ($($Matches[1]) en Rapide)" }) } else { 'active' })
        $d = (Get-Date) - $e.Debut
        $Ui.VDepuis.Text = $(if ($d.TotalHours -ge 1) { '{0} h {1:00} min' -f [Math]::Floor($d.TotalHours), $d.Minutes } else { '{0} min' -f [Math]::Floor($d.TotalMinutes) }) + ('  ·  {0:N1} Go de RAM' -f ($e.RamSrv / 1GB))
        $fen = Get-Fenetre $e.NCtx
        $taille = $e.NPrompt + $e.NDecoded
        Set-Barre $Ui.ConvBar ($taille / $fen) $(if ($taille / $fen -ge 0.8) { $Couleurs.Rouge } elseif ($taille / $fen -ge 0.55) { $Couleurs.Jaune } else { '#Menthe' })
        $Ui.ConvPct.Text = '{0:N0} %' -f [Math]::Min(100, 100.0 * $taille / $fen)
        $Ui.ConvTxt.Text = $(if ($taille -gt 0) { '{0:N0} tokens sur {1:N0}' -f $taille, $fen } else { 'Aucune conversation chargee' })
    } else {
        foreach ($k in 'VModele', 'VContexte', 'VCache', 'VReflexion', 'VDepuis') { $Ui[$k].Text = '-' }
        Set-Barre $Ui.ConvBar 0; $Ui.ConvPct.Text = ''; $Ui.ConvTxt.Text = ''
    }
    $s = Get-NbSessions $e
    $Ui.VSessions.Text = $(if ($s -eq 0) { 'aucune conversation ouverte' } elseif ($s -eq 1) { $(if (Test-ChatOccupe) { '1 conversation, Qwen travaille' } else { '1 conversation ouverte' }) } else { "$s conversations ouvertes (une seule place sur le serveur : elles se ralentissent)" })
    $Ui.VSessions.Foreground = Get-Brosse $(if ($s -gt 1) { $Couleurs.Jaune } else { $Couleurs.Texte })
    # boutons du serveur
    $Ui.BtnArreter.IsEnabled = [bool]($llama -or $e.Starting)
    if ($e.Starting -or ($llama -and -not $e.Props)) { $Ui.BtnDemarrer.Content = 'Démarrage…'; $Ui.BtnDemarrer.IsEnabled = $false }
    elseif ($llama -and $diff.Count -gt 0) { $Ui.BtnDemarrer.Content = 'Appliquer les réglages'; $Ui.BtnDemarrer.IsEnabled = $true }
    elseif ($llama -and (Test-ServeurRalenti $e)) { $Ui.BtnDemarrer.Content = 'Redémarrer'; $Ui.BtnDemarrer.IsEnabled = $true }
    elseif ($llama) { $Ui.BtnDemarrer.Content = 'À jour'; $Ui.BtnDemarrer.IsEnabled = $false }
    else { $Ui.BtnDemarrer.Content = 'Démarrer'; $Ui.BtnDemarrer.IsEnabled = -not $e.Owner }
    # memoire
    if ($Ui.Page7.IsVisible) { Update-FFMoteur $e }
    $Ui.VramTxt.ToolTip = if ($null -ne $e.VramFree) { "$($e.VramFree) Mio de VRAM libres selon le pilote" } else { 'VRAM libre indisponible' }
    if ($e.VramTotal) {
        $f = $e.VramUsed / $e.VramTotal
        Set-Barre $Ui.VramBar $f $(if (100 * $f -ge $SeuilVram) { $Couleurs.Jaune } else { '#Menthe' })
        $Ui.VramTxt.Text = ('{0:N1} / {1:N1} Go · calcul {2,3} %' -f ($e.VramUsed / 1024), ($e.VramTotal / 1024), $e.GpuUtil) + $(if ($null -ne $e.GpuTemp) { ' · {0} {1}C' -f $e.GpuTemp, [char]0x00B0 } else { '' })
    } else { $Ui.VramTxt.Text = $(if ($Machine.backend -eq 'cpu') { 'pas de carte graphique utilisée (processeur seul)' } else { 'mesure indisponible' }) }
    if ($e.Ram) {
        $u = $e.Ram.Total - $e.Ram.Libre
        Set-Barre $Ui.RamBar ($u / $e.Ram.Total)
        $Ui.RamTxt.Text = '{0,3:N0} / {1:N0} Go{2}' -f ($u / 1GB), ($e.Ram.Total / 1GB), $(if ($llama) { ' · serveur {0:N1} Go' -f ($e.RamSrv / 1GB) } else { '' })
    }
    # dernieres reponses
    Update-Requetes @($e.Reqs | Select-Object -Last 5)
    Update-Graphes $e
    # Claude Desktop
    if ($e.Desktop) {
        $Ui.DeskTxt.Text = 'Branché sur Qwen local (mode léger : outils réduits).'; $Ui.DeskTxt.Foreground = Get-Brosse $Couleurs.Bleu
        $Ui.BtnDesktop.Content = 'Rebrancher sur le compte Anthropic'
    } else {
        $Ui.DeskTxt.Text = 'Sur le compte Anthropic (normal). Les sessions de ce lanceur ne le touchent pas.'; $Ui.DeskTxt.Foreground = Get-Brosse $Couleurs.Gris
        $Ui.BtnDesktop.Content = 'Brancher Claude Desktop sur Qwen'
    }
    Update-Outils $e
    if ($Ui.Page3.Visibility -eq 'Visible') { Update-Disque $e }
}

$script:SigReq = '(rien)'
function Update-Requetes($reqs) {
    $sig = ($reqs | ForEach-Object { "$($_.pn)/$($_.gn)/$($_.ntok)" }) -join ';'
    if ($sig -eq $script:SigReq) { return }
    $script:SigReq = $sig
    $g = $Ui.ReqGrid
    $g.Children.Clear(); $g.RowDefinitions.Clear(); $g.ColumnDefinitions.Clear()
    foreach ($w in '*', '*', '*', '*') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = [Windows.GridLength]::new(1, 'Star'); $g.ColumnDefinitions.Add($cd) }
    $ajout = {
        param($ligne, $col, $txt, $coul, $gras)
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = $txt; $tb.Foreground = Get-Brosse $coul; $tb.Margin = '0,3,8,3'
        $tb.TextAlignment = 'Right'
        if ($gras) { $tb.FontSize = 11; $tb.FontWeight = 'SemiBold' }
        else { $tb.FontFamily = 'Cascadia Mono, Consolas'; $tb.FontSize = 12; $tb.Text = $txt.Replace([char]0x202F, [char]0xA0) }   # l'espace fine manque dans cette police
        [Windows.Controls.Grid]::SetRow($tb, $ligne); [Windows.Controls.Grid]::SetColumn($tb, $col)
        [void]$g.Children.Add($tb)
    }
    $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
    $i = 0; foreach ($h in 'Conversation', 'Lus', 'Lecture', 'Écriture') { & $ajout 0 $i $h '#Doux' $true; $i++ }
    if ($reqs.Count -eq 0) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = 'Pas encore de réponse depuis le démarrage du serveur.'; $tb.Foreground = Get-Brosse $Couleurs.Gris; $tb.Margin = '0,4,0,0'
        [Windows.Controls.Grid]::SetRow($tb, 1); [Windows.Controls.Grid]::SetColumnSpan($tb, 4); [void]$g.Children.Add($tb)
        return
    }
    $r = 1
    foreach ($x in @($reqs)[($reqs.Count - 1)..0]) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $lect = if ($x.pms -gt 0) { '{0:N0} tok/s' -f ($x.pn / $x.pms * 1000) } else { '-' }
        $ecr = if ($x.gms -gt 0 -and $x.gn -gt 1) { '{0:N1} tok/s' -f ($x.gn / $x.gms * 1000) } else { '-' }
        & $ajout $r 0 $(if ($x.ntok) { '{0:N0}' -f $x.ntok } else { '-' }) $Couleurs.Texte $false
        & $ajout $r 1 ('{0:N0}' -f $x.pn) $(if ($x.pn -gt 8000) { $Couleurs.Jaune } else { '#Doux' }) $false
        & $ajout $r 2 $lect '#Doux' $false
        & $ajout $r 3 $ecr $Couleurs.Vert $false
        $r++
    }
}
