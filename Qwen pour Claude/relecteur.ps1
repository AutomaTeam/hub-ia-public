# Relecteur : changements a relire, relecture par Qwen ou par Claude, rapport
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
# changements a relire : non valides (git diff HEAD) + fichiers nouveaux non suivis ; sinon le dernier commit
# Hors depot, Qwen peut relire le dernier tour suivi. Le Hub deja ouvert ne passe pas
# encore l'identifiant : dans ce cas seulement, chercher le dernier suivi de ce dossier.
function Get-TourRelecture([string]$dir, [string]$suivi, [string]$id, [string]$heure) {
    $repertoire = Join-Path $suivi 'tours'
    if ($id -and $id -notmatch '^[A-Za-z0-9-]{4,80}$') { throw 'Identifiant de conversation invalide.' }
    $fin = [datetime]::UtcNow.AddSeconds($(if ($heure) { 15 } elseif (-not $id) { 2 } else { 0 }))
    do {
        $fichiers = if ($id) {
            Get-Item -LiteralPath (Join-Path $repertoire "$id.json") -ErrorAction SilentlyContinue
        } else {
            Get-ChildItem -LiteralPath $repertoire -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending
        }
        foreach ($f in $fichiers) {
            try { $h = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json -ErrorAction Stop }
            catch { if ($id) { throw }; continue }
            if (-not $h.dossier -or $h.dossier.TrimEnd('\') -ne $dir.TrimEnd('\') -or -not $h.tours) { continue }
            $tour = $h.tours[-1]
            if ($heure -and $tour.heure -ne $heure) { break }
            # Ancienne fenetre : laisser finir une sauvegarde concurrente.
            if (-not $id -and $f.LastWriteTimeUtc -lt $fin.AddSeconds(-5) -and [datetime]::UtcNow -lt $fin) { break }
            return $tour
        }
        if ([datetime]::UtcNow -ge $fin) { break }
        Start-Sleep -Milliseconds 200
    } while ($true)
}
function Get-DiffSuiviRelecture([string]$dir) {
    $suivi = Join-Path $DonneesHub 'Suivi'
    if (-not ('HubRelire.Natif' -as [type])) {
        Add-Type -WarningAction SilentlyContinue -Namespace HubRelire -Name Natif -MemberDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'hub\suivi.cs'))) -ReferencedAssemblies Microsoft.VisualBasic
    }
    $tour = Get-TourRelecture $dir $suivi $SessionId $TourRelecture
    if (-not $tour -or -not $tour.avant -or -not $tour.apres) { return }
    $moteur = New-Object 'HubRelire.Natif+SuiviDossier' $dir, $suivi, (Get-Command git.exe).Source, '', ''
    $texte = $moteur.DiffRelecture($tour.avant, $tour.apres, $RelectureMaxCar)
    if (-not $texte.Trim()) { return }
    if ($texte.Length -gt $RelectureMaxCar) {
        $texte = $texte.Substring(0, $RelectureMaxCar) + "`n`n=== CHANGEMENTS TRONQUES : lis la suite des fichiers concernes avec Read ==="
    }
    return [pscustomobject]@{ quoi = 'les changements du dernier tour suivi par le Hub, entre ses deux captures'; texte = $texte }
}

function Get-ChangementsARelire([string]$dir) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw "git n'est pas installe : le relecteur compare les fichiers avec git." }
    if (-not (Invoke-GitTexte $dir @('rev-parse', '--is-inside-work-tree')).ok) {
        # Les captures du Hub restent locales. La relecture externe garde son perimetre Git.
        if ($Action -eq 'Relire') { return Get-DiffSuiviRelecture $dir }
        throw 'La relecture par Claude requiert un depot Git. Utilise la relecture locale de Qwen pour ce dossier.'
    }
    $aHead = (Invoke-GitTexte $dir @('rev-parse', '--verify', 'HEAD')).ok
    $morceaux = New-Object Collections.Generic.List[string]
    $quoi = 'les changements pas encore valides (git diff HEAD et fichiers nouveaux)'
    if ($aHead) { $d = (Invoke-GitTexte $dir @('diff', 'HEAD', '--no-color', '-U5')).texte; if ($d.Trim()) { $morceaux.Add($d) } }
    $nouveaux = @((Invoke-GitTexte $dir @('ls-files', '--others', '--exclude-standard')).texte -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($f in $nouveaux) {
        $chemin = Join-Path $dir $f
        if (-not (Test-Path -LiteralPath $chemin -PathType Leaf)) { continue }
        if ((Get-Item -LiteralPath $chemin).Length -gt 200KB) { $morceaux.Add("=== NOUVEAU FICHIER $f (trop gros, a lire avec l'outil Read) ==="); continue }
        $t = [IO.File]::ReadAllText($chemin)
        if ($t.IndexOf([char]0) -ge 0) { continue }   # binaire
        $morceaux.Add("=== NOUVEAU FICHIER $f ===`n$t")
    }
    if (-not $morceaux.Count -and $aHead) {
        $quoi = 'le dernier commit (aucun changement en cours)'
        $d = (Invoke-GitTexte $dir @('show', 'HEAD', '--no-color', '-U5', '--format=Commit %h : %s')).texte
        if ($d.Trim()) { $morceaux.Add($d) }
    }
    if (-not $morceaux.Count) { throw 'Rien a relire : aucun changement dans ce dossier.' }
    $texte = $morceaux -join "`n`n"
    if ($texte.Length -gt $RelectureMaxCar) {
        $texte = $texte.Substring(0, $RelectureMaxCar) + "`n`n=== CHANGEMENTS TRONQUES ($($texte.Length) caracteres au total) : lis la suite des fichiers concernes avec Read ==="
    }
    return [pscustomobject]@{ quoi = $quoi; texte = $texte }
}

# ---------- relecture optimisee (relecture\relecture.ps1) : seulement ce qui n'a pas deja ete relu ----------
# Avant (12/2026) : tout le diff non enregistre a chaque fois, 6 min 36 en mediane. Maintenant : les changements depuis la
# derniere relecture (refs/hub/relu), controles de syntaxe faits d'abord ici, profondeur selon le risque, gros changements en lots.
if ($Action -in 'Relire', 'RelireClaude') {
    . (Join-Path $PSScriptRoot 'git-projet.ps1')
    . (Join-Path $PSScriptRoot 'relecture\relecture.ps1')
}
function Get-TravailRelecture([string]$dir, [string]$source) {
    # l'etat actuel est d'abord range dans Git : un fichier modifie pendant la relecture sera relu la prochaine fois
    $v = Save-VersionProjet $dir 'Avant relecture'
    if ($v.etat -in 'enregistre', 'rien' -and $v.commit) {
        $base = Get-BaseRelecture $dir $source $v.commit
        if ((Invoke-GitTexte $dir @('diff', '--quiet', $base, $v.commit)).ok) { return $null }
        return Get-PlanRelecture $dir $base $v.commit $source
    }
    # hors depot ou dossier protege : comparaison d'avant, en un seul lot
    $chg = Get-ChangementsARelire $dir
    if (-not $chg) { return $null }
    return [pscustomobject]@{ niveau = 'complete'; quoi = $chg.quoi; base = ''; tete = ''; lots = @(@{ texte = $chg.texte; fichiers = @() }); generes = 0; non_relus = @(); controles = @() }
}
# $demander : { param($consigne, $texte, $limiteSec) } ; $insister : { param($sid, $consigne) }, meme session, sans outils
function Invoke-TravailRelecture($plan, [string]$dir, [string]$source, [scriptblock]$demander, [scriptblock]$insister) {
    $debut = Get-Date; $tours = 0; $note = ''; $n = 0
    $listes = New-Object Collections.ArrayList
    if (@($plan.controles).Count) { [void]$listes.Add(@($plan.controles)) }
    $ignores = @((Get-MemoireRelecture $dir).ignores)
    $lots = @($plan.lots)
    # par lot ; au-dela, le relecteur doit rendre ce qu'il a deja verifie
    $minutes = if ($env:HUB_RELECTURE_MINUTES -as [double]) { [double]$env:HUB_RELECTURE_MINUTES } elseif ($plan.niveau -eq 'legere') { 4 } else { 8 }
    foreach ($lot in $lots) {
        $n++
        $r = & $demander (Get-ConsigneRelecture $plan.quoi $plan.niveau $plan.controles $ignores $n $lots.Count @(Get-SoupconsFond $dir $lot.fichiers)) $lot.texte ($minutes * 60)
        $tours += [int]$r.tours; $texte = $r.texte; $constats = $null
        if (-not $texte -and $r.erreur -match '/login|authenticat|OAuth|Invalid API key') { throw "CLAUDE_NON_CONNECTE|$exe|" }   # connexion expiree
        if ($texte) { try { $constats = @(ConvertFrom-RapportRelecture $texte $dir $plan.tete) } catch { $texte = '' } }
        if (-not $texte -and $r.sid -and $insister) {
            $r2 = & $insister $r.sid 'Rends MAINTENANT ta reponse finale, uniquement le bloc ```json demande au depart ({ "constats": [...] }), avec ce que tu as deja verifie ; mets "sur": false pour le reste. Aucun outil.'
            $texte = $r2.texte; $note = ' ; rapport redemande'
            if ($texte) { $constats = @(ConvertFrom-RapportRelecture $texte $dir $plan.tete) }
        }
        # jamais « aucun probleme » a la place d'une relecture qui a echoue
        if (-not $texte) { throw "La relecture n'a pas rendu de rapport. $($r.erreur)" }
        if ($constats.Count) { [void]$listes.Add($constats) }
    }
    $m = Merge-Constats $listes.ToArray() $dir
    $duree = [int]((Get-Date) - $debut).TotalSeconds
    $res = [pscustomobject][ordered]@{ version = 1; source = $source; niveau = $plan.niveau; duree = $duree; quoi = $plan.quoi; constats = @($m.constats)
        ecartes = [ordered]@{ generes = [int]$plan.generes; non_relus = @($plan.non_relus) }; ignores = [int]$m.ignores; dossier = $dir }
    Save-ResultatRelecture $Sortie $res
    $entete = "<!-- relecture$(if ($source -eq 'claude') { ' par Claude' }) $((Get-Date).ToString('s')) ; $duree s ; $tours appels d'outils ; niveau $($plan.niveau), $($lots.Count) lot(s) ; $($plan.quoi)$note -->"
    Save-Relecture $dir $entete (ConvertTo-RapportMarkdown $res) $(if ($source -eq 'claude') { '-claude' } else { '' })
    if ($plan.tete) { Set-MarqueurRelu $dir $plan.tete $source }
}

# copie gardee (historique des relectures, pour mesurer ce qu'elles trouvent)
function Save-Relecture([string]$dir, [string]$entete, [string]$rapport, [string]$suffixe = '') {
    [IO.File]::WriteAllText($Sortie, "$entete`n$rapport", (New-Object System.Text.UTF8Encoding($false)))
    New-Item -ItemType Directory -Force $RelectureDir | Out-Null
    $nom = '{0}-{1}{2}.md' -f (Get-Date).ToString('yyyy-MM-dd_HH-mm'), (([IO.Path]::GetFileName($dir)) -replace '[^\w.-]', '_'), $suffixe
    [IO.File]::WriteAllText((Join-Path $RelectureDir $nom), "# Relecture de $dir`n$entete`n`n$rapport", (New-Object System.Text.UTF8Encoding($false)))
}

# -Action RelireClaude : la meme relecture, faite par Claude avec le compte Anthropic de l'utilisateur (bouton « Faire
# relire par Claude »). Essais VIDEOTHEQUE de 12/2026 : Qwen se relisant lui-meme laissait 4 failles sur 7, que Claude trouvait.
# Lecture seule ; ni serveur Qwen, ni reglages, extensions ou MCP de l'utilisateur (moins de jetons, et un reglage qui
# enverrait Claude Code vers Qwen ne s'applique pas). Rien n'est garde comme conversation.
$RelectureModeleClaude = 'opus'
function Test-ClaudeConnecte([string]$exe) {
    try { return [bool]((((& $exe auth status) -join "`n") | ConvertFrom-Json).loggedIn) } catch { return $false }
}
function Start-RelectureClaude {
    if (-not $Sortie) { throw '-Sortie (fichier du rapport) est obligatoire avec -Action RelireClaude.' }
    $dir = $Dossier.Trim().Trim('"')
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { throw "Dossier introuvable : $dir" }
    $dir = (Resolve-Path -LiteralPath $dir).ProviderPath
    $plan = Get-TravailRelecture $dir 'claude'
    if (-not $plan) { Say 'HUB_RIEN_A_RELIRE|Claude a deja relu tous les changements de ce dossier.' Yellow; return }
    $exe = Find-ClaudeExe
    foreach ($k in @([Environment]::GetEnvironmentVariables().Keys)) { if ($k -match '^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)') { [Environment]::SetEnvironmentVariable($k, $null) } }
    if (-not (Test-ClaudeConnecte $exe)) { throw "CLAUDE_NON_CONNECTE|$exe|" }
    Invoke-TravailRelecture $plan $dir 'claude' {
        param($consigne, $texte, $limite)
        Invoke-ClaudeRelecture @{ exe = $exe; env = @{} } @('--tools', 'Read,Grep,Glob', '--strict-mcp-config', '--setting-sources', '',
            '--disable-slash-commands', '--no-session-persistence', '--model', $RelectureModeleClaude, '-p', $consigne) $dir $texte $limite
    } $null
}

# Reglages a part pour le relecteur : ni sons, ni tests, ni Git automatique, et une reflexion plus courte. Le fichier partage
# avec la conversation n'est pas touche ; son bloc env passe avant l'environnement, d'ou la copie.
function Write-ReglagesRelecture([string]$source, [int]$reflexion) {
    $o = [IO.File]::ReadAllText($source) | ConvertFrom-Json
    if ($o.PSObject.Properties['hooks']) { $o.PSObject.Properties.Remove('hooks') }
    if ($o.env) { $o.env | Add-Member -NotePropertyName MAX_THINKING_TOKENS -NotePropertyValue ([string]$reflexion) -Force }
    [void][IO.Directory]::CreateDirectory($RelectureDir)
    $f = Join-Path $RelectureDir ('reglages-{0}.json' -f [guid]::NewGuid().ToString('N'))
    [IO.File]::WriteAllText($f, ($o | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
    return $f
}

function Start-Relecture {
    if (-not $Sortie) { throw '-Sortie (fichier du rapport) est obligatoire avec -Action Relire.' }
    $p = Read-Prefs
    $dir = if ($Dossier) { $Dossier.Trim().Trim('"') } else { [string]$p.dossiers[0] }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "Dossier introuvable : $dir" }
    $dir = (Resolve-Path -LiteralPath $dir).ProviderPath
    $plan = Get-TravailRelecture $dir 'qwen'
    if (-not $plan) {
        Say 'HUB_RIEN_A_RELIRE|Tous les changements de ce dossier ont deja ete relus.' Yellow
        return
    }
    # rien a donner au modele (textes seulement, controles compris) : reponse immediate, sans demarrer Qwen
    if (-not @($plan.lots).Count) { Invoke-TravailRelecture $plan $dir 'qwen' $null $null; return }
    Set-Location -LiteralPath $dir
    Set-Modele $p.modele
    Set-Contexte (Get-ContexteChoisi $p)
    $script:ReflexionMax = [int]$p.reflexion
    $script:Appliquer = $true
    # serveur : on attend un demarrage deja en cours, sinon on le (re)demarre ici (meme reglages que la conversation)
    if (Get-DemarrageEnCours) {
        $fin = (Get-Date).AddMinutes(15)
        while ((Get-DemarrageEnCours) -and (Get-Date) -lt $fin) { Start-Sleep -Seconds 3 }
    }
    if (-not (Test-ServeurAJour)) { Start-QwenServer }
    # memes permissions/sons que le hub : le fichier de reglages partage avec la conversation est reecrit a l'identique
    $d = Start-ClaudeTerminal -Mode 'new' -Permissions $p.permissions -Web $false -Sons ([bool]$p.sons) -Decrire
    # memes arguments que la conversation, mais : outils de lecture seuls, pas de nom (la session est effacee a la fin)
    $base = New-Object Collections.Generic.List[string]
    $src = @($d.args)
    for ($i = 0; $i -lt $src.Count; $i++) {
        if ($src[$i] -in '--tools', '--name', '--permission-mode') { $i++; continue }
        $base.Add([string]$src[$i])
    }
    # essai du 29/12/2026 (5 bugs connus, 2 passages) : 1024 les trouve tous en ~130 s, 512 en rate un une fois sur deux
    $reflexion = [Math]::Min([int]$p.reflexion, 1024)
    $sessions = New-Object Collections.Generic.List[string]
    $k = $base.IndexOf('--settings'); $reglages = ''
    try {
        if ($k -ge 0) { $reglages = Write-ReglagesRelecture $base[$k + 1] $reflexion; $base[$k + 1] = $reglages }
        $d.env['MAX_THINKING_TOKENS'] = [string]$reflexion; $d.env['HUB_GIT_AUTO'] = '0'
        # relecture limitee dans le temps. Essai du 17/12/2026 : sans limite, 29 tours et 46 000 jetons ecrits (surtout de la
        # reflexion) en 45 min sans rapport. Temps ecoule : meme session reprise, sans outils, pour rendre ce qui est verifie.
        Invoke-TravailRelecture $plan $dir 'qwen' {
            param($consigne, $texte, $limite)
            $r = Invoke-ClaudeRelecture $d (@($base) + @('--tools', 'Read,Grep,Glob', '-p', $consigne)) $dir $texte $limite
            if ($r.sid) { $sessions.Add([string]$r.sid) }
            $r
        } {
            param($sid, $consigne)
            Invoke-ClaudeRelecture $d (@($base) + @('--tools', '', '--resume', $sid, '-p', $consigne)) $dir '' (3 * 60)
        }
    } finally {
        if ($reglages) { Remove-Item -LiteralPath $reglages -Force -ErrorAction SilentlyContinue }
        # la session du relecteur n'a pas a apparaitre dans les conversations du dossier (ni dans "reprendre la derniere")
        $projet = Join-Path $QwenConfigDir ('projects\' + ($dir -replace '[^A-Za-z0-9]', '-'))
        foreach ($sid in $sessions) { Remove-Item -LiteralPath (Join-Path $projet "$sid.jsonl"), (Join-Path $projet $sid) -Recurse -Force -ErrorAction SilentlyContinue }
        if ((Test-Path -LiteralPath $projet) -and -not (Get-ChildItem -LiteralPath $projet -Force)) { Remove-Item -LiteralPath $projet -Force }
    }
}
