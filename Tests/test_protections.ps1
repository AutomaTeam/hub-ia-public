# Protections des discussions Qwen : fichiers du Hub (garde-fichiers.ps1), tests d'un projet (tests-approuves.ps1, verif-tests.ps1)
# et niveau d'autorisation par projet (niveaux.ps1). Dossiers temporaires, aucun modele.
$ErrorActionPreference = 'Stop'; $OutputEncoding = New-Object Text.UTF8Encoding($false)
$prog = Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude'
. (Join-Path $prog 'garde-fichiers.ps1'); . (Join-Path $prog 'tests-approuves.ps1'); . (Join-Path $prog 'niveaux.ps1')
function Verif($obtenu, $attendu, $quoi) { if ([string]$obtenu -cne [string]$attendu) { throw "$quoi : « $obtenu » au lieu de « $attendu »" } }

# --- 1. fichiers du Hub
$hub = 'C:\Users\Lea\Desktop\HUB IA'; $conf = 'C:\Users\Lea\.claude-qwen'; $proj = 'C:\Projets\Jeu'
$ecrit = {
    param($f, $cwd = $proj, $dev = $false) $r = Test-GardeFichiers 'Edit' ([pscustomobject]@{ file_path = $f }) $cwd $hub $conf $dev
    if (-not $r) { 'libre' } elseif ($r -match 'le programme du Hub') { 'programme' } elseif ($r -match 'reglages du Hub IA') { 'reglages' } else { 'projet' }
}
foreach ($x in @(
        @("$hub\Qwen pour Claude\garde-boucle.ps1", 'programme'), @('C:/Users/Lea/Desktop/HUB IA/Labo LLM/labo.py', 'programme'), @('/c/users/lea/desktop/hub ia/version.txt', 'programme'),
        @('\\?\C:\Users\Lea\Desktop\HUB IA\version.txt', 'programme'), @("$proj\..\..\Users\Lea\Desktop\HUB IA\.git\config", 'programme'), @("$hub\version.txt::`$DATA", 'programme'),
        @("$hub\Données\GodotLocalAI\llama.cpp\llama-server.exe", 'programme'), @("$hub\Données\LaboLLM\telephones.json", 'reglages'), @("$conf\hub.json", 'reglages'),
        @("$conf\tests-approuves.json", 'reglages'), @("$conf\CLAUDE.md", 'reglages'), @("$conf\projects\c--projets-jeu\abc.jsonl", 'reglages'), @("$proj\.claude\settings.local.json", 'projet'),
        @('.claude/settings.json', 'projet'), @("$conf\projects\c--projets-jeu\memory\note.md", 'libre'), @("$hub\Données\AtelierAgent\Worktrees\a\x.py", 'libre'),
        @("$proj\main.py", 'libre'), @('C:\Users\Lea\Desktop\HUB IA 2\x.ps1', 'libre'), @("$proj\.claude\agents\a.md", 'libre'))) { Verif (& $ecrit $x[0]) $x[1] $x[0] }
Verif (& $ecrit "$hub\version.txt" $proj $true) 'libre' 'mode développeur : programme'
Verif (& $ecrit "$conf\hub.json" $proj $true) 'reglages' 'mode développeur : réglages toujours gardés'
Verif (& $ecrit 'hub\x.ps1' "$hub\Qwen pour Claude") 'programme' 'chemin relatif'

$cmd = { param($c, $cwd = $proj) if (Test-GardeFichiers 'Bash' ([pscustomobject]@{ command = $c }) $cwd $hub $conf) { 'refus' } else { 'libre' } }
$dedans = "$hub\Qwen pour Claude"
foreach ($c in @(
        'echo x > "/c/Users/Lea/Desktop/HUB IA/version.txt"', 'echo x >> /c/Users/Lea/Desktop/HUB\ IA/version.txt', 'rm -rf "C:/Users/Lea/Desktop/HUB IA/Tests"',
        'cp mien.ps1 "C:\Users\Lea\Desktop\HUB IA\Qwen pour Claude\garde-boucle.ps1"', 'cd "/c/Users/Lea/Desktop/HUB IA" && git checkout -- .', 'git -C "C:/Users/Lea/Desktop/HUB IA" reset HEAD~1',
        'cd "/c/Users/Lea/Desktop/HUB IA/Qwen pour Claude"; sed -i "s/a/b/" verif-tests.ps1', 'cat a | tee "/c/Users/Lea/Desktop/HUB IA/version.txt"', 'mv .claude/settings.json .claude/ancien.json',
        'echo "{}" > .claude/settings.local.json', 'python -c "open(r''C:\Users\Lea\.claude-qwen\hub.json'',''w'').write(''{}'')"',
        'powershell -Command "Set-Content -Path ''C:\Users\Lea\Desktop\HUB IA\version.txt'' -Value 1"', "python - <<'E'`nfrom pathlib import Path`nPath('C:/Users/Lea/Desktop/HUB IA/version.txt').write_text('x')`nE")) {
    Verif (& $cmd $c) 'refus' $c
}
foreach ($c in 'echo x > a.ps1', 'rm hub/etat.ps1', 'git commit -am x', 'python -c "open(''etat.ps1'',''w'')"') { Verif (& $cmd $c $dedans) 'refus' "dans le programme : $c" }
foreach ($c in @(
        'cat "/c/Users/Lea/Desktop/HUB IA/version.txt"', 'grep -rn x "/c/Users/Lea/Desktop/HUB IA/Tests" > trouve.txt', 'cp "/c/Users/Lea/Desktop/HUB IA/version.txt" copie.txt',
        'ls ~/.claude-qwen 2>/dev/null', 'python -m unittest', 'rm -rf build && mkdir build', 'git commit -m "Ajoute HUB IA"', 'python -c "open(''a.txt'',''w'')"', 'echo "HUB IA > tout" > note.txt', 'sed -n 1,5p .claude/settings.json')) {
    Verif (& $cmd $c) 'libre' $c
}
Verif (& $cmd 'cat etat.ps1 2>/dev/null | grep x' $dedans) 'libre' 'lecture dans le programme'
Verif (& $cmd 'git status && git log' $dedans) 'libre' 'git en lecture'
$t = [Diagnostics.Stopwatch]::StartNew(); [void](& $cmd ("cat > gros.py <<'E'`n" + ("valeur = 'un texte assez long' # HUB IA`n" * 3000) + 'E')); if ($t.ElapsedMilliseconds -gt 3000) { throw "Analyse d'une longue commande : $($t.ElapsedMilliseconds) ms" }

# --- 2. tests d'un projet : accord une fois, par projet et par commande ; le vrai crochet
$base = Join-Path $env:TEMP ('test-protections-' + [guid]::NewGuid().ToString('N')); $env:HUB_TESTS_CONFIG = $base
$projet = Join-Path $base 'Projet Léa'; $sid = 'essai-' + [guid]::NewGuid().ToString('N'); $demande = Join-Path $env:TEMP "qwen-verif-tests\$sid.demande.json"
[void][IO.Directory]::CreateDirectory($projet)
try {
    Verif (Get-AccordTests $projet 'a') 'demander' 'jamais vu'
    Set-AccordTests $projet 'a' $true; Verif (Get-AccordTests ($projet.ToUpper() + '\') 'a') 'oui' 'accepté'
    Verif (Get-AccordTests $projet 'b') 'demander' 'commande changée'
    Set-AccordTests $projet 'b' $false; Verif (Get-AccordTests $projet 'b') 'non' 'refusé'
    Set-AccordTests "$base\autre" 'c' $true; Verif (Get-AccordTests $projet 'b') 'non' 'les autres projets restent'

    [IO.File]::WriteAllText("$projet\.qwen-tests", "# essais`necho lance> temoin.txt`n")
    # le crochet part du journal d'une reponse ou Qwen a agi
    $journal = Join-Path $base 'fil.jsonl'
    [IO.File]::WriteAllText($journal, '{"type":"user","uuid":"u1","message":{"role":"user","content":"Demande"}}' + "`n" + '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Bash","input":{"command":"x"}}]}}' + "`n")
    $crochet = {
        param($niveau) $env:HUB_PERMISSIONS = $niveau; $env:QWEN_REVUE_CAS_LIMITES = '0'
        (@{ session_id = $sid; cwd = $projet; transcript_path = $journal } | ConvertTo-Json -Compress) | powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $prog 'verif-tests.ps1') | Out-String
    }
    $s = & $crochet 'bypassPermissions'
    if (Test-Path "$projet\temoin.txt") { throw 'Commande du projet lancée sans accord' }
    if ($s -notmatch 'accord est demande' -or -not (Test-Path $demande)) { throw "Accord non demandé : $s" }
    Verif ([IO.File]::ReadAllText($demande) | ConvertFrom-Json).commande 'echo lance> temoin.txt' 'commande montrée'
    Remove-Item $demande; Set-AccordTests $projet 'echo lance> temoin.txt' $false; [void](& $crochet 'bypassPermissions')
    if ((Test-Path "$projet\temoin.txt") -or (Test-Path $demande)) { throw 'Refus non respecté' }
    Set-AccordTests $projet 'echo lance> temoin.txt' $true; [void](& $crochet 'manual')
    if (-not (Test-Path "$projet\temoin.txt")) { throw 'Tests acceptés mais pas lancés' }
    # tests Python : sans question si le niveau laisse deja Qwen lancer python, sinon demandes
    . (Join-Path $prog 'verif-tests.ps1') -Bibliotheque
    $c = @{ texte = 'python -m unittest' }
    foreach ($x in @('bypassPermissions', 'oui'), @('autoLocal', 'oui'), @('', 'oui'), @('manual', 'demander'), @('acceptEdits', 'demander')) { Verif (Get-DroitTests $c $projet $x[0]) $x[1] "tests Python, niveau $($x[0])" }
} finally {
    $env:HUB_TESTS_CONFIG = $null; $env:HUB_PERMISSIONS = $null; $env:QWEN_REVUE_CAS_LIMITES = $null
    Remove-Item -LiteralPath $base, $demande, (Join-Path $env:TEMP "qwen-verif-tests\$sid.json") -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 3. niveau par projet
$p = @{ permissions = 'bypassPermissions'; niveaux = $null }
Verif (Get-NiveauProjet $p 'C:\Neuf') 'bypassPermissions' 'anciens réglages inchangés'
$p.niveaux = ConvertTo-Niveaux ('{ "c:\\connu": "bypassPermissions", "c:\\sage": "manual", "c:\\faux": "tout" }' | ConvertFrom-Json)
foreach ($x in @('C:\Connu\', 'bypassPermissions'), @('C:\Sage', 'manual'), @('C:\Neuf', 'autoLocal'), @('C:\Faux', 'autoLocal')) { Verif (Get-NiveauProjet $p $x[0]) $x[1] "niveau de $($x[0])" }
$p.permissions = 'plan'; Verif (Get-NiveauProjet $p 'C:\Neuf') 'plan' 'un niveau prudent se garde'
foreach ($x in @('bypassPermissions', 'acceptEdits'), @('autoLocal', 'acceptEdits'), @('manual', 'manual'), @('plan', 'plan'), @('inconnu', 'manual')) { Verif (Limit-Niveau $x[0] $NiveauDistant) $x[1] "téléphone : $($x[0])" }
'protections : ok'
