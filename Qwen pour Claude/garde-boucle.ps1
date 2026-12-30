# Surveillant anti-boucle des sessions Qwen (hook PreToolUse de Claude Code, branche par qwen-claude.ps1).
#
# Pourquoi : aux deux essais VIDEOTHEQUE (12/2026), Qwen a perdu ~35 puis ~43 min a relancer presque la meme
# commande (~145 fois au 2e essai) malgre la consigne "3 echecs -> arrete". Un modele en boucle ne relit pas ses
# consignes : ce hook l'arrete de l'exterieur. Un refus ("deny") s'applique dans tous les modes de permission.
#
# Regles (par session, etat dans %TEMP%\qwen-garde-boucle\<session>.json) :
#   A. une commande Bash presque identique a 3 autres lancees SANS modification de fichier entre elles
#      -> refusee (tant que Qwen ne change pas d'approche ou ne modifie pas un fichier) ;
#   B. une commande qui revient 7 fois dans les 12 dernieres, meme avec des modifications entre elles
#      (boucle "je corrige, je teste, ca rate") -> refusee UNE fois, avec un rappel de soupconner le test ;
#   C. une commande qui arrete des programmes par NOM (taskkill /IM, Stop-Process -Name, pkill...) -> refusee ;
#   D. une ecriture dans le programme du Hub ou ses reglages -> refusee (garde-fichiers.ps1).
# "Presque identique" : memes mots a 70 % au moins (Jaccard), une fois retire le "cd <dossier> &&" du debut.
# Chaque refus est ajoute a garde-boucle.log (a cote de ce script) et commence par [garde-boucle] : la fenetre
# de chat du hub le repere pour l'afficher.

param([switch]$Bibliotheque)   # -Bibliotheque : charge seulement les fonctions (tests)

$GardeSeuil = 0.70        # similarite a partir de laquelle deux commandes sont "presque identiques"
$GardeMaxA = 3            # regle A : nombre de semblables deja lancees sans modification
$GardeFenetreB = 12       # regle B : fenetre de commandes Bash examinees
$GardeMaxB = 6            # regle B : semblables deja presentes dans la fenetre (la 7e est refusee)
$GardeHist = 24           # entrees gardees par session

function Get-GardeMots([string]$cmd) {
    $c = $cmd -replace '^\s*cd\s+("[^"]*"|''[^'']*''|\S+)\s*(&&|;)\s*', ''
    $mots = [regex]::Matches($c.ToLowerInvariant(), '[\p{L}\p{N}_]{2,}') | ForEach-Object Value
    return @($mots | Sort-Object -Unique)
}

function Get-GardeSimilarite($a, $b) {
    if (-not $a.Count -or -not $b.Count) { return $(if (-not $a.Count -and -not $b.Count) { 1 } else { 0 }) }
    $set = [Collections.Generic.HashSet[string]]::new([string[]]@($a))
    $inter = 0
    foreach ($m in $b) { if ($set.Contains($m)) { $inter++ } }
    return $inter / ($a.Count + $b.Count - $inter)
}

# Regle C : arret de programmes par NOM (au 3e essai, Qwen a lance "taskkill //F //IM python.exe" pour nettoyer
# ses serveurs de debug : cela a tue le lanceur de la session et aurait pu tuer les serveurs Python de l'utilisateur).
# L'arret par PID reste permis.
function Test-GardeArretParNom([string]$cmd) {
    $c = $cmd.ToLowerInvariant()
    foreach ($motif in @(
        '\btaskkill\b[^|;&\r\n]*\s[/-]{1,2}im\b',
        '\b(stop-process|spps)\b[^|;&\r\n]*\s-(process)?name\b',
        '\bget-process\b(?![^|\r\n]*\s-id\b)[^|\r\n]*\|\s*(stop-process|spps|kill)\b',
        '\b(pkill|killall)\b',
        '\bpgrep\b[^;&\r\n]*\|\s*xargs\s+kill\b',
        '\bkill\b[^;&\r\n]*\$\(\s*pgrep\b',
        '\bwmic\b[^;&\r\n]*\bprocess\b[^;&\r\n]*\bname\s*=[^;&\r\n]*\b(delete|terminate)\b'
    )) { if ($c -match $motif) { return $true } }
    return $false
}

# $etat : @{ hist = liste de @{ t='b'|'e'; mots=@(...) } ; dernierB = index de commande du dernier refus B ; n = nb de commandes }
# Renvoie $null (laisser passer) ou le texte du refus. Met $etat a jour.
function Test-GardeBoucle($etat, [string]$outil, $entree) {
    if ($outil -in 'Edit', 'Write', 'MultiEdit', 'NotebookEdit') {
        [void]$etat.hist.Add(@{ t = 'e'; mots = @() })
    } elseif ($outil -eq 'Bash') {
        if (Test-GardeArretParNom ([string]$entree.command)) {
            return "[garde-boucle] Commande refusee (arret par nom) : elle arrete des programmes par leur NOM (taskkill /IM, Stop-Process -Name, pkill, killall...). Cela tue aussi les programmes de l'utilisateur et le lanceur de cette session. Arrete seulement les processus que TU as lances, par leur PID : note le PID au lancement (`$! en Bash), puis kill <pid>, taskkill //PID <pid> //F ou Stop-Process -Id <pid>."
        }
        $mots = Get-GardeMots ([string]$entree.command)
        $etat.n++
        # regle A : semblables depuis la derniere modification de fichier
        $a = 0
        for ($i = $etat.hist.Count - 1; $i -ge 0; $i--) {
            $h = $etat.hist[$i]
            if ($h.t -eq 'e') { break }
            if ((Get-GardeSimilarite $h.mots $mots) -ge $GardeSeuil) { $a++ }
        }
        # regle B : semblables parmi les dernieres commandes Bash
        $b = 0; $vues = 0
        for ($i = $etat.hist.Count - 1; $i -ge 0 -and $vues -lt $GardeFenetreB; $i--) {
            $h = $etat.hist[$i]
            if ($h.t -ne 'b') { continue }
            $vues++
            if ((Get-GardeSimilarite $h.mots $mots) -ge $GardeSeuil) { $b++ }
        }
        [void]$etat.hist.Add(@{ t = 'b'; mots = $mots })
        while ($etat.hist.Count -gt $GardeHist) { $etat.hist.RemoveAt(0) }
        if ($a -ge $GardeMaxA) {
            return "[garde-boucle] Commande refusee : c'est la $($a + 1)e commande presque identique sans aucune modification de fichier entre elles. Tu tournes en rond. Arrete de sonder : relis la demande et ce qui echoue, soupconne le TEST autant que le code, puis ecris en une phrase ce que tu as appris et ce que tu vas faire de DIFFERENT. Une commande vraiment differente, ou une modification de fichier, sera acceptee."
        }
        if ($b -ge $GardeMaxB -and ($etat.n - $etat.dernierB) -gt $GardeFenetreB) {
            $etat.dernierB = $etat.n
            return "[garde-boucle] Commande refusee une fois : cette commande revient $($b + 1) fois dans tes $($GardeFenetreB + 1) dernieres, malgre des modifications. Avant de la relancer : verifie que le test lui-meme est juste (relis la demande), et resume en une phrase ce qui a change depuis le dernier essai. Tu pourras la relancer ensuite."
        }
    }
    return $null
}

function New-GardeEtat { return @{ hist = (New-Object Collections.ArrayList); dernierB = -1000; n = 0 } }

$GardeFichiersScript = Join-Path $PSScriptRoot 'garde-fichiers.ps1'
if (Test-Path -LiteralPath $GardeFichiersScript) { . $GardeFichiersScript }

if ($Bibliotheque) { return }

# ------------------------------------------------------------------ hook
try {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
    $evt = [Console]::In.ReadToEnd() | ConvertFrom-Json
    $session = ([string]$evt.session_id) -replace '[^\w-]', ''
    if (-not $session) { exit 0 }
    $dir = Join-Path $env:TEMP 'qwen-garde-boucle'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir -Force | Out-Null }
    $fichier = Join-Path $dir "$session.json"
    $etat = New-GardeEtat
    if (Test-Path $fichier) {
        try {
            $lu = [IO.File]::ReadAllText($fichier) | ConvertFrom-Json
            foreach ($h in @($lu.hist)) { [void]$etat.hist.Add(@{ t = [string]$h.t; mots = @($h.mots) }) }
            $etat.dernierB = [int]$lu.dernierB; $etat.n = [int]$lu.n
        } catch { }
    } else {
        # menage : etats des sessions de plus de 2 jours
        Get-ChildItem $dir -Filter *.json -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-2) } | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $refus = $null
    if (Get-Command Test-GardeFichiers -ErrorAction SilentlyContinue) {
        $config = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude-qwen' }
        try { $refus = Test-GardeFichiers ([string]$evt.tool_name) $evt.tool_input ([string]$evt.cwd) (Split-Path $PSScriptRoot -Parent) $config ($env:HUB_DEVELOPPEUR -eq '1') } catch { }
    }
    if (-not $refus) { $refus = Test-GardeBoucle $etat ([string]$evt.tool_name) $evt.tool_input }
    [IO.File]::WriteAllText($fichier, ($etat | ConvertTo-Json -Depth 5 -Compress))
    if ($refus) {
        $log = Join-Path $PSScriptRoot 'garde-boucle.log'
        $cmd = ([string]$(if ($evt.tool_input.command) { $evt.tool_input.command } else { $evt.tool_input.file_path })) -replace '\s+', ' '
        if ($cmd.Length -gt 160) { $cmd = $cmd.Substring(0, 160) + '...' }
        Add-Content -Path $log -Encoding UTF8 -Value ("{0}  {1}  {2}  {3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $session.Substring(0, [Math]::Min(8, $session.Length)), $refus.Substring(15, 40), $cmd)
        $sortie = @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = 'deny'; permissionDecisionReason = $refus } } | ConvertTo-Json -Depth 4 -Compress
        $octets = (New-Object Text.UTF8Encoding($false)).GetBytes($sortie)
        $out = [Console]::OpenStandardOutput(); $out.Write($octets, 0, $octets.Length); $out.Flush()
    }
} catch { }
exit 0
