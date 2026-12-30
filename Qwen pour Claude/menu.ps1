# Lanceur en mode texte : reglages retenus (lanceur.json), menu, lancement d'une session
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
# ---------------- Menu du lanceur terminal ----------------
function Read-Prefs {
    # (valeurs par defaut prudentes : une installation neuve ecrit les siennes, voir l'installateur)
    $p = [ordered]@{ modele = $(if ($Models.Contains('uncensored')) { 'uncensored' } else { $Modele }); permissions = 'manual'; web = $false; reflexion = 4096; sons = $true; contexte = 65536; dossiers = @(); niveaux = $null }
    if (Test-Path $PrefsFile) {
        try {
            $o = [IO.File]::ReadAllText($PrefsFile) | ConvertFrom-Json
            foreach ($k in @($p.Keys)) { if ($o.PSObject.Properties[$k]) { $p[$k] = $o.$k } }
        } catch {}
    }
    # dossier retenu par l'ancien lanceur
    $memo = Join-Path $QwenConfigDir 'dernier-dossier.txt'
    if (@($p.dossiers).Count -eq 0 -and (Test-Path $memo)) { $p.dossiers = @(([string](Get-Content $memo -TotalCount 1)).Trim()) }
    $p.dossiers = @(@($p.dossiers) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique)
    if (-not $Models.Contains([string]$p.modele)) { $p.modele = $Modele }
    if (@('autoLocal', 'manual', 'acceptEdits', 'plan', 'bypassPermissions') -notcontains $p.permissions) { $p.permissions = 'manual' }
    if (-not $ProfilsContexte.Contains([string]$p.contexte)) { $p.contexte = 65536 }
    $p.contexte = [int]$p.contexte
    $p.niveaux = ConvertTo-Niveaux $p.niveaux
    return $p
}

function Save-Prefs($p) {
    New-Item -ItemType Directory -Force $QwenConfigDir | Out-Null
    [IO.File]::WriteAllText($PrefsFile, ([pscustomobject]$p | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
}

# le projet choisi garde son propre niveau d'autorisation (niveaux.ps1)
function Add-RecentFolder($p, $dossier) {
    if (@($p.dossiers)[0] -ne $dossier) { $p.permissions = Get-NiveauProjet $p $dossier }
    $p.dossiers = @(@($dossier) + @($p.dossiers | Where-Object { $_ -ne $dossier }) | Select-Object -First 8)
}

# Contexte utilise au lancement : celui impose par le lanceur du Bureau, sinon celui du menu (touche C)
function Get-ContexteChoisi($p) { if ($script:CtxImpose) { return [int]$script:CtxImpose } else { return [int]$p.contexte } }

function Get-LibelleContexte([int]$c) {
    $pr = $ProfilsContexte[[string]$c]
    if ($pr) { return @($pr.libelle, $pr.couleur) }
    return @(('{0:N0} tokens (compacte a ~{1:N0})' -f $c, (Get-FenetreCompaction $c)), 'Gray')
}

function Set-Modele($m) {
    if (-not $Models.Contains([string]$m)) { if (-not $Models.Count) { $script:Modele = ''; return }; $m = @($Models.Keys)[0] }
    $script:Modele = $m
    $script:Model = Join-Path $AiDir $Models[$m].file
    $script:ModelLabel = $Models[$m].label
    if ($CacheDemande -lt 0) { $script:CacheExperts = $Models[$m].cache }
}

# Touche suivante. QWEN_MENU_TOUCHES (ex. "W,M,Q") rejoue des touches : sert aux tests sans clavier.
$script:Touches = $null   # (pas de "= if ... { queue }" : PowerShell deroulerait la file)
if ($env:QWEN_MENU_TOUCHES) { $script:Touches = [Collections.Generic.Queue[string]]::new([string[]]($env:QWEN_MENU_TOUCHES -split ',')) }
function Read-Touche {
    if ($null -ne $script:Touches) { if ($script:Touches.Count -gt 0) { return $script:Touches.Dequeue() } else { return 'Q' } }
    $k = [Console]::ReadKey($true)
    if ($k.Key -eq 'Enter') { return 'ENTREE' }
    if ($k.Key -eq 'Escape') { return 'ECHAP' }
    return ([string]$k.KeyChar).ToUpper()
}

function Wait-Touche($msg = 'Appuyez sur une touche pour revenir au menu...') { Say "`n$msg" DarkGray; [void](Read-Touche) }

$LibPerm = @{ autoLocal = @('auto : modifs + commandes courantes', 'Green'); manual = @('demander avant chaque action', 'Cyan'); acceptEdits = @('modifications de fichiers acceptees', 'Yellow')
              plan = @('plan d''abord (lecture seule)', 'Cyan'); bypassPermissions = @('TOUT accepter sans demander', 'Red') }
$LibReflexion = @{ 4096 = @('normale (4 096 tokens max)', 'Green'); 1024 = @('courte (1 024 tokens max)', 'Yellow'); 0 = @('desactivee (reponses directes)', 'Cyan') }

function Write-Ligne($touche, $libelle, $valeur = $null, $couleur = 'White') {
    Write-Host '   ' -NoNewline
    Write-Host (' {0,-7}' -f $touche) -NoNewline -ForegroundColor Black -BackgroundColor DarkCyan
    Write-Host ('  {0,-24}' -f $libelle) -NoNewline -ForegroundColor Gray
    if ($null -ne $valeur) { Write-Host $valeur -ForegroundColor $couleur } else { Write-Host '' }
}

function Show-Cadre($titre) {
    $w = 66
    $h = [string][char]0x2550 * $w
    $pad = [Math]::Max(0, $w - $titre.Length)
    Write-Host ('  ' + [char]0x2554 + $h + [char]0x2557) -ForegroundColor DarkCyan
    Write-Host ('  ' + [char]0x2551) -NoNewline -ForegroundColor DarkCyan
    Write-Host ((' ' * [Math]::Floor($pad / 2)) + $titre + (' ' * [Math]::Ceiling($pad / 2))) -NoNewline -ForegroundColor White
    Write-Host ([char]0x2551) -ForegroundColor DarkCyan
    Write-Host ('  ' + [char]0x255A + $h + [char]0x255D) -ForegroundColor DarkCyan
}

function Show-EtatCourt($p) {
    $props = $null
    try { $props = Invoke-RestMethod "$BaseUrl/props" -TimeoutSec 2 } catch {}
    Write-Host '   Serveur  ' -NoNewline -ForegroundColor DarkGray
    if ($props) {
        $f = [IO.Path]::GetFileName([string]$props.model_path)
        $lab = @($Models.Values | Where-Object { [IO.Path]::GetFileName($_.file) -eq $f } | ForEach-Object { $_.label }) | Select-Object -First 1
        Write-Host "$([char]0x25CF) en marche" -NoNewline -ForegroundColor Green
        Write-Host "  $(if ($lab) { $lab } else { $f })" -NoNewline -ForegroundColor Gray
        if ($f -ne [IO.Path]::GetFileName((Join-Path $AiDir $Models[$p.modele].file))) { Write-Host '  (redemarrera avec le modele choisi)' -NoNewline -ForegroundColor Yellow }
        Write-Host ''
    } elseif (Get-DemarrageEnCours) {
        Write-Host "$([char]0x25D0) demarrage en cours" -NoNewline -ForegroundColor Yellow
        Write-Host '  (en arriere-plan)' -ForegroundColor DarkGray
    } else {
        Write-Host "$([char]0x25CB) arrete" -NoNewline -ForegroundColor DarkYellow
        Write-Host '  (demarre en arriere-plan au lancement : on peut ecrire tout de suite)' -ForegroundColor DarkGray
    }
    try {
        $g = (& nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits | Select-Object -First 1) -split ',\s*'
        Write-Host '   GPU      ' -NoNewline -ForegroundColor DarkGray
        Write-Host ('{0:N1} / {1:N1} Go' -f ([int]$g[0] / 1024), ([int]$g[1] / 1024)) -ForegroundColor Gray
    } catch {}
    $dos = $p.dossiers[0]
    $n = Get-ConversationCount $dos
    Write-Host '   Dossier  ' -NoNewline -ForegroundColor DarkGray
    Write-Host $dos -NoNewline -ForegroundColor White
    Write-Host "  ($n conversation$(if ($n -gt 1) { 's' }))" -ForegroundColor DarkGray
}

function Select-Dossier($p) {
    while ($true) {
        Clear-Host
        Show-Cadre 'CHOISIR LE DOSSIER DU PROJET'
        Write-Host ''
        $i = 1
        foreach ($d in $p.dossiers) { Write-Ligne $i $(if ($i -eq 1) { '(actuel)' } else { '' }) $d $(if ($i -eq 1) { 'White' } else { 'Gray' }); $i++ }
        Write-Host ''
        Write-Ligne 'T' 'Taper un chemin'
        Write-Ligne 'B' 'Bureau'
        Write-Ligne 'Echap' 'Retour'
        $t = Read-Touche
        if ($t -eq 'ECHAP' -or $t -eq 'ENTREE') { return }
        $choix = $null
        if ($t -match '^[1-8]$' -and [int]$t -le @($p.dossiers).Count) { $choix = $p.dossiers[[int]$t - 1] }
        elseif ($t -eq 'B') { $choix = [Environment]::GetFolderPath('Desktop') }
        elseif ($t -eq 'T') {
            $saisie = ([string](Read-Host "`n   Chemin (vous pouvez aussi glisser un dossier dans cette fenetre)")).Trim().Trim('"')
            if (-not $saisie) { continue }
            if (Test-Path -LiteralPath $saisie -PathType Container) { $choix = (Resolve-Path -LiteralPath $saisie).ProviderPath }
            else { Say "   Dossier introuvable : $saisie" Red; Start-Sleep -Seconds 2; continue }
        }
        if ($choix) { Add-RecentFolder $p $choix; return }
    }
}

function Show-AideRaccourcis {
    Clear-Host
    Show-Cadre 'RACCOURCIS DANS CLAUDE CODE'
    Write-Host ''
    foreach ($r in $AideRaccourcis) { Write-Host ("   {0,-20}" -f $r[0]) -NoNewline -ForegroundColor Cyan; Write-Host $r[1] -ForegroundColor Gray }
    Write-Host ''
    Say '   Commandes utiles : /clear  /compact  /context  /resume  /rewind  /rename  /help' Gray
    Say '   Les nouvelles conversations sont nommees "Qwen jj/mm hh:mm" (plus rapide) : /rename pour leur donner un nom.' Gray
    Say '   Barre d''etat en bas : modele | remplissage du contexte avant compaction | vitesse | serveur.' Gray
    Say "   Raccourcis modifiables dans : $(Join-Path $QwenConfigDir 'keybindings.json')" DarkGray
    Wait-Touche
}

function Start-Menu {
    $p = Read-Prefs
    if ($Dossier) {
        $d = $Dossier.Trim().Trim('"')
        if (Test-Path -LiteralPath $d -PathType Container) { Add-RecentFolder $p (Resolve-Path -LiteralPath $d).ProviderPath }
        else { Say "Dossier introuvable : $d" Red; Start-Sleep -Seconds 2 }
    }
    if (@($p.dossiers).Count -eq 0) { $p.dossiers = @([Environment]::GetFolderPath('Desktop')) }
    Save-Prefs $p
    while ($true) {
        try { $Host.UI.RawUI.WindowTitle = 'Qwen local - Claude Code' } catch {}
        Clear-Host
        Show-Cadre 'QWEN LOCAL  -  Claude Code en terminal'
        Show-EtatCourt $p
        Write-Host ''
        Write-Ligne 'Entree' 'Nouvelle conversation'
        $der = Get-DerniereConversation $p.dossiers[0]
        if ($der) {
            $apercu = $der.texte
            if ($apercu.Length -gt 46) { $apercu = $apercu.Substring(0, 45) + '...' }
            Write-Ligne 'R' 'Reprendre la derniere' "$(Format-Depuis $der.quand)$(if ($apercu) { " : $apercu" })" 'DarkGray'
        } else { Write-Ligne 'R' 'Reprendre la derniere' '(aucune dans ce dossier)' 'DarkGray' }
        Write-Ligne 'L' 'Liste des conversations'
        Write-Host ''
        Write-Host '   Reglages (une touche = changer)' -ForegroundColor DarkGray
        Write-Ligne 'D' 'Dossier' ([IO.Path]::GetFileName($p.dossiers[0].TrimEnd('\'))) 'White'
        Write-Ligne 'M' 'Modele' $Models[$p.modele].label $(if ($p.modele -eq 'uncensored') { 'Magenta' } else { 'Cyan' })
        $lp = $LibPerm[$p.permissions]; Write-Ligne 'P' 'Permissions' $lp[0] $lp[1]
        $capacites = Get-CapacitesModele $(if ($p.modele) { Join-Path $AiDir $Models[$p.modele].file })
        Write-Ligne 'W' 'Acces web (WebFetch)' $(if (-not $capacites.tools) { 'outils desactives' } elseif ($p.web) { 'oui' } else { 'non' }) $(if ($capacites.tools -and $p.web) { 'Yellow' } else { 'DarkGray' })
        $lr = $LibReflexion[[int]$p.reflexion]; Write-Ligne 'T' 'Reflexion' $lr[0] $lr[1]
        $lc = Get-LibelleContexte (Get-ContexteChoisi $p)
        Write-Ligne 'C' 'Contexte' $(if ($script:CtxImpose) { "$($lc[0])  (lanceur)" } else { $lc[0] }) $lc[1]
        Write-Ligne 'N' 'Sons' $(if ($p.sons) { 'fin de reponse + demande d''autorisation' } else { 'non' }) $(if ($p.sons) { 'Green' } else { 'DarkGray' })
        Write-Ligne 'I' 'Consignes pour Qwen' "$(if (Test-Path $ConsignesFile) { 'modifier' } else { 'creer' }) (s'ouvre dans le Bloc-notes)" 'Gray'
        Write-Host ''
        Write-Ligne 'E' 'Etat detaille du serveur'
        Write-Ligne 'S' 'Arreter le serveur'
        Write-Ligne 'H' 'Raccourcis clavier'
        Write-Ligne 'Q' 'Quitter' '(le serveur reste pret)' 'DarkGray'
        Write-Ligne 'X' 'Quitter + arret serveur' '(libere carte graphique et RAM)' 'DarkGray'
        if ($p.permissions -eq 'bypassPermissions') { Say "`n   Attention : Qwen pourra executer des commandes et modifier des fichiers sans rien demander." Red }
        $t = Read-Touche
        switch ($t) {
            'ENTREE' { Invoke-Lancement $p 'new' }
            'R'      { Invoke-Lancement $p 'continue' }
            'L'      { Invoke-Lancement $p 'pick' }
            'D'      { Select-Dossier $p; Save-Prefs $p }
            'M'      { $ks = @($Models.Keys); $p.modele = $ks[([Array]::IndexOf($ks, [string]$p.modele) + 1) % $ks.Count]; Save-Prefs $p }
            'P'      { $ordre = @('autoLocal', 'manual', 'acceptEdits', 'plan', 'bypassPermissions'); $p.permissions = $ordre[([Array]::IndexOf($ordre, [string]$p.permissions) + 1) % $ordre.Count]
                       if ($null -ne $p.niveaux) { $p.niveaux[(Get-CleNiveau $p.dossiers[0])] = $p.permissions }; Save-Prefs $p }
            'W'      { if ($capacites.tools) { $p.web = -not $p.web; Save-Prefs $p } }
            'T'      { $ordre = @(4096, 1024, 0); $p.reflexion = $ordre[([Array]::IndexOf($ordre, [int]$p.reflexion) + 1) % 3]; Save-Prefs $p }
            # changer le contexte annule celui impose par le lanceur ; il redemarre le serveur au prochain lancement
            'C'      { $ordre = @($ProfilsContexte.Keys | ForEach-Object { [int]$_ })
                       $p.contexte = $ordre[([Array]::IndexOf($ordre, (Get-ContexteChoisi $p)) + 1) % $ordre.Count]; $script:CtxImpose = 0; Save-Prefs $p }
            'E'      { Clear-Host; try { [void](Show-QwenEtat) } catch { Say "ERREUR : $($_.Exception.Message)" Red }; Wait-Touche }
            'S'      { Clear-Host; try { Stop-QwenServer } catch { Say "ERREUR : $($_.Exception.Message)" Red }; Wait-Touche }
            'H'      { Show-AideRaccourcis }
            'N'      { $p.sons = -not $p.sons; Save-Prefs $p }
            'I'      { New-Item -ItemType Directory -Force $QwenConfigDir | Out-Null
                       if (-not (Test-Path $ConsignesFile) -and (Test-Path $ConsignesModele)) { Copy-Item $ConsignesModele $ConsignesFile }
                       if ($null -eq $script:Touches) { Start-Process notepad.exe -ArgumentList "`"$ConsignesFile`"" } }
            'Q'      { return }
            'X'      { Clear-Host; try { Stop-QwenServer } catch { Say "ERREUR : $($_.Exception.Message)" Red }; Start-Sleep -Seconds 2; return }
            'ECHAP'  { return }
        }
    }
}

function Invoke-Lancement($p, $mode, $finMsg = 'Session terminee. Appuyez sur une touche pour revenir au menu...') {
    Save-Prefs $p
    Clear-Host
    try {
        Set-Location -LiteralPath $p.dossiers[0]
        Set-Modele $p.modele
        Set-Contexte (Get-ContexteChoisi $p)
        $script:ReflexionMax = [int]$p.reflexion
        $script:Appliquer = $true
        if ($mode -eq 'continue' -and (Get-ConversationCount $p.dossiers[0]) -eq 0) { Say "Aucune conversation dans ce dossier : nouvelle conversation." Yellow; $mode = 'new' }
        # un demarrage en arriere-plan est deja en cours (session quittee aussitot) : l'attendre plutot que d'en lancer un 2e
        $bg = Get-DemarrageEnCours
        if ($bg) { Say "Demarrage du serveur Qwen deja en cours, attente..." Cyan; [void]$bg.WaitForExit(330000); Complete-DemarrageArrierePlan }
        # reprise avec un cache sur disque : demarrage au premier plan, pour recharger le cache AVANT le 1er message
        # (en arriere-plan, la requete de Claude pourrait passer avant et tout relire)
        $reprise = $mode -eq 'continue' -and (Test-CacheConversation $p.dossiers[0])
        if ((Test-ServeurAJour) -or $reprise) { Start-QwenServer; if ($reprise) { Restore-CacheConversation $p.dossiers[0] } }
        else { Start-ServeurArrierePlan }
        $debut = Get-Date
        Start-ClaudeTerminal -Mode $mode -Permissions $p.permissions -Web ([bool]$p.web) -Sons ([bool]$p.sons)
        Save-CacheConversation $p.dossiers[0] $debut
    } catch { Say "ERREUR : $($_.Exception.Message)" Red }
    try { Complete-DemarrageArrierePlan } catch {}
    Wait-Touche $finMsg
}

# -Action Lancer : une session avec les reglages retenus, sans le menu (fenetre fermee a la fin)
function Start-SessionDirecte {
    $p = Read-Prefs
    if ($Dossier) {
        $d = $Dossier.Trim().Trim('"')
        if (Test-Path -LiteralPath $d -PathType Container) { Add-RecentFolder $p (Resolve-Path -LiteralPath $d).ProviderPath }
    }
    if (@($p.dossiers).Count -eq 0) { $p.dossiers = @([Environment]::GetFolderPath('Desktop')) }
    try { $Host.UI.RawUI.WindowTitle = "Qwen local - $([IO.Path]::GetFileName($p.dossiers[0].TrimEnd('\')))" } catch {}
    Invoke-Lancement $p $Session 'Session terminee. Appuyez sur une touche pour fermer cette fenetre...'
}
