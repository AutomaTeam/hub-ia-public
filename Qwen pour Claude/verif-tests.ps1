# Verification avant conclusion des sessions Qwen (hook Stop de Claude Code, branche par qwen-claude.ps1).
#
# Pourquoi : au banc agent du 17-18/12/2026, Qwen a annonce 4 fois avoir reussi alors que des tests echouaient,
# et a laisse 3 fois en echec des tests qu'il avait lui-meme ajoutes. Les consignes ("lance les tests avant
# d'annoncer") ne suffisent pas : ce hook lance les tests du projet quand Qwen veut terminer et, s'ils echouent,
# le renvoie corriger avec la liste des erreurs.
#
# Commande de tests, dans l'ordre :
#   1. fichier .qwen-tests a la racine du projet : 1re ligne non vide et sans # (lancee avec cmd /c) ;
#   2. Godot : project.godot + tests/lancer_tests.gd -> Godot en mode console --headless ;
#   3. Python : dossier tests/ avec des test_*.py -> python -B -m unittest discover -s tests ;
#              sinon des test_*.py a la racine -> python -B -m unittest discover -s . ;
#   pas de tests trouves -> pas de lancement de tests.
# Accord (tests-approuves.ps1) : la commande du fichier .qwen-tests est toujours montree avant, une fois par projet ; les
# tests Godot et Python le sont aussi, sauf si le niveau choisi laisse deja Qwen lancer ces commandes. Sans accord, rien n'est lance.
# Au plus $MaxRenvois renvois par message de l'utilisateur (etat dans %TEMP%\qwen-verif-tests\<session>.json) :
# ensuite Qwen peut terminer, avec un avertissement. Chaque renvoi est ajoute a verif-tests.log et commence par [verif-tests].
# Quand les tests passent (ou qu'il n'y en a pas) et que Qwen a modifie des fichiers dans ce tour, il est renvoye UNE
# fois relire les cas limites (QWEN_REVUE_CAS_LIMITES=0 pour la desactiver). Une reponse sans outil n'est pas verifiee.

param([switch]$Bibliotheque)   # -Bibliotheque : charge seulement les fonctions (tests)

$MaxRenvois = 3
$DelaiSec = 240     # le hook a 300 s dans les reglages

# Qwen a vraiment fini (rien ne le renvoie au travail) : ses changements deviennent une version Git (git-auto.ps1)
function Save-FinTour($evt) {
    $f = Join-Path $PSScriptRoot 'git-auto.ps1'
    if (-not (Test-Path -LiteralPath $f)) { return }
    try { . $f -Bibliotheque; Save-FinReponseGit $evt } catch { }
}

$TestsApprouvesScript = Join-Path $PSScriptRoot 'tests-approuves.ps1'
if (Test-Path -LiteralPath $TestsApprouvesScript) { . $TestsApprouvesScript }
# 'oui', 'non' ou 'demander'
function Get-DroitTests($c, [string]$dossier, [string]$niveau) {
    if (-not $c.fichier -and $niveau -notin 'manual', 'acceptEdits', 'plan') { return 'oui' }
    return Get-AccordTests $dossier $c.texte
}

function Get-VerifCommande([string]$dossier) {
    $f = Join-Path $dossier '.qwen-tests'
    if (Test-Path -LiteralPath $f) {
        $l = Get-Content -LiteralPath $f -Encoding UTF8 | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') } | Select-Object -First 1
        if ($l) { return @{ exe = 'cmd.exe'; args = @('/d', '/c', $l.Trim()); texte = $l.Trim(); fichier = $true } }
    }
    $gd = Join-Path $dossier 'tests\lancer_tests.gd'
    if ((Test-Path -LiteralPath (Join-Path $dossier 'project.godot')) -and (Test-Path -LiteralPath $gd)) {
        $godot = Get-Command 'Godot*console*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($godot) {
            return @{ exe = $godot.Source; args = @('--headless', '--path', $dossier, '-s', 'res://tests/lancer_tests.gd')
                      texte = "$($godot.Name) --headless --path . -s res://tests/lancer_tests.gd" }
        }
    }
    $py = Get-Command python -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($py) {
        $td = Join-Path $dossier 'tests'
        if ((Test-Path -LiteralPath $td) -and (Get-ChildItem -LiteralPath $td -Filter 'test_*.py' -File -ErrorAction SilentlyContinue)) {
            return @{ exe = $py.Source; args = @('-B', '-m', 'unittest', 'discover', '-s', 'tests', '-p', 'test_*.py'); texte = 'python -B -m unittest discover -s tests -p "test_*.py"' }
        }
        if (Get-ChildItem -LiteralPath $dossier -Filter 'test_*.py' -File -ErrorAction SilentlyContinue) {
            return @{ exe = $py.Source; args = @('-B', '-m', 'unittest', 'discover', '-s', '.', '-p', 'test_*.py'); texte = 'python -B -m unittest discover -s . -p "test_*.py"' }
        }
    }
    return $null
}

function Invoke-VerifTests($c, [string]$dossier) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $c.exe
    $psi.Arguments = ($c.args | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.WorkingDirectory = $dossier
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
    $psi.EnvironmentVariables['PYTHONDONTWRITEBYTECODE'] = '1'
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($DelaiSec * 1000)) {
        & taskkill /PID $p.Id /T /F 2>&1 | Out-Null
        return @{ code = -1; sortie = "Les tests n'ont pas fini en $DelaiSec s (blocage ou boucle infinie ?)." + "`n" + $o.Result + $e.Result }
    }
    return @{ code = $p.ExitCode; sortie = ($o.Result + "`n" + $e.Result) }
}

# Garde l'essentiel d'une sortie de tests : lignes d'echec et leur contexte, puis la fin.
function Get-VerifResume([string]$sortie, [int]$max = 3500) {
    $lignes = $sortie -split "`r?`n"
    $garde = New-Object Collections.Generic.List[string]
    for ($i = 0; $i -lt $lignes.Count; $i++) {
        if ($lignes[$i] -match '^(FAIL|ERROR):|^(AssertionError|Traceback)|Error:|ECHEC|KO\b|FAILED') {
            for ($j = $i; $j -lt [Math]::Min($i + 6, $lignes.Count); $j++) { $garde.Add($lignes[$j]) }
        }
    }
    $fin = $lignes | Where-Object { $_.Trim() } | Select-Object -Last 6
    $txt = (($garde | Select-Object -Unique) + '...' + $fin) -join "`n"
    if ($txt.Length -gt $max) { $txt = $txt.Substring(0, $max) + "`n[...]" }
    return $txt
}

function Write-VerifSortie($obj) {
    $json = $obj | ConvertTo-Json -Depth 4 -Compress
    $octets = (New-Object Text.UTF8Encoding($false)).GetBytes($json)
    $out = [Console]::OpenStandardOutput(); $out.Write($octets, 0, $octets.Length); $out.Flush()
}

# Le tour en cours (depuis le dernier message de l'utilisateur) d'apres la transcription de Claude Code :
# id de ce message, et si Qwen a modifie des fichiers (Write/Edit...) ou lance des commandes (Bash) depuis.
# Lit seulement la fin du fichier (4 Mo) : une longue conversation peut peser des dizaines de Mo.
function Get-TourCourant([string]$transcription) {
    $t = @{ id = ''; modifie = $false; bash = $false }
    if (-not $transcription -or -not (Test-Path -LiteralPath $transcription)) { return $t }
    $fs = [IO.File]::Open($transcription, 'Open', 'Read', 'ReadWrite')
    try {
        $taille = 4MB
        if ($fs.Length -gt $taille) { [void]$fs.Seek(-$taille, 'End') }
        $lu = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $texte = $lu.ReadToEnd()
    } finally { $fs.Dispose() }
    $lignes = $texte -split "`n"
    $rates = @{}   # outils refusés ou en erreur (lus avant leur appel : on remonte le fichier) : ils n'ont rien modifié
    for ($i = $lignes.Count - 1; $i -ge 0; $i--) {
        $l = $lignes[$i].Trim()
        if (-not $l.StartsWith('{')) { continue }
        try { $o = $l | ConvertFrom-Json } catch { continue }
        if ($o.type -eq 'assistant') {
            foreach ($x in @($o.message.content)) {
                if ($x.type -eq 'tool_use') {
                    if ($rates[[string]$x.id]) { continue }
                    if ([string]$x.name -in 'Write', 'Edit', 'MultiEdit', 'NotebookEdit') { $t.modifie = $true }
                    elseif ([string]$x.name -eq 'Bash') { $t.bash = $true }
                }
            }
        } elseif ($o.type -eq 'user' -and -not $o.isMeta -and -not $o.isCompactSummary) {
            $cont = $o.message.content
            if ($cont -isnot [string]) { foreach ($x in @($cont)) { if ($x.type -eq 'tool_result' -and $x.is_error) { $rates[[string]$x.tool_use_id] = $true } } }
            $txt = if ($cont -is [string]) { $cont } else { (@($cont) | Where-Object { $_.type -eq 'text' } | ForEach-Object { [string]$_.text }) -join ' ' }
            $resultat = ($cont -isnot [string]) -and (@($cont) | Where-Object { $_.type -eq 'tool_result' })
            if ($txt.Trim() -and -not $resultat -and $txt -notmatch '\[verif-tests\]|Stop hook feedback') { $t.id = [string]$o.uuid; break }
        }
    }
    return $t
}

# Relecture des cas limites : une fois par tour ou Qwen a modifie des fichiers, quand les tests passent.
# Banc agent 18/12/2026 (128k) : les dernieres erreurs etaient des cas limites que Qwen n'avait pas testes
# (releve CSV avec BOM, total par outil), annonces reussis alors que ses propres tests passaient.
$TexteCasLimites = "[verif-tests] Avant de conclure, relis la demande de l'utilisateur point par point et vérifie les cas limites. " +
    "Pour chaque cas qui s'applique à ce que tu viens de faire, ajoute un test ou vérifie-le réellement (pas de tête) :`n" +
    "- chaque point explicitement demandé (relis la consigne : rien d'oublié, rien de mal compris) ;`n" +
    "- entrées vides, absentes ou invalides ; lignes abîmées au milieu de données correctes ;`n" +
    "- fichiers texte avec BOM UTF-8, accents, fins de ligne CRLF, lignes vides ;`n" +
    "- nombres : grands montants, séparateurs de milliers, négatifs, arrondis, totaux et sommes par catégorie ;`n" +
    "- chemins avec espaces ou accents, sous-dossiers ; doublons, ordre de tri, égalités ;`n" +
    "- formats réels du projet (vrais noms de champs, vraies données) plutôt qu'exemples inventés.`n" +
    "Si un cas n'est pas géré, corrige-le et relance la suite complète des tests. " +
    "Si tout est déjà couvert, ne refais rien : réponds en listant brièvement ce que tu as vérifié."

if ($Bibliotheque) { return }

try {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
    $evt = [Console]::In.ReadToEnd() | ConvertFrom-Json
    $dossier = if ($evt.cwd) { [string]$evt.cwd } else { (Get-Location).Path }
    $tour = Get-TourCourant ([string]$evt.transcript_path)
    $transcriptionLue = [bool]$tour.id
    # reponse sans action (question, explication) : rien a verifier
    if ($transcriptionLue -and -not $tour.modifie -and -not $tour.bash) { exit 0 }

    $etatDir = Join-Path $env:TEMP 'qwen-verif-tests'
    New-Item -ItemType Directory -Force $etatDir | Out-Null
    $sid = ([string]$evt.session_id) -replace '[^\w-]', ''
    if (-not $sid) { $sid = 'sans-session' }
    $fichier = Join-Path $etatDir "$sid.json"
    $etat = @{ tour = ''; renvois = 0; revue = '' }
    if (Test-Path -LiteralPath $fichier) {
        $e = Get-Content -LiteralPath $fichier -Raw | ConvertFrom-Json
        $etat = @{ tour = [string]$e.tour; renvois = [int]$e.renvois; revue = [string]$e.revue }
    }
    # renvois comptes par tour : un nouveau message de l'utilisateur repart de zero
    if ($tour.id -and $etat.tour -ne $tour.id) { $etat.tour = $tour.id; $etat.renvois = 0 }
    $journal = Join-Path $PSScriptRoot 'verif-tests.log'

    $c = Get-VerifCommande $dossier
    $avis = @{}
    if ($c) {
        $droit = Get-DroitTests $c $dossier ([string]$env:HUB_PERMISSIONS)
        if ($droit -eq 'demander') {
            # la fenetre de discussion lit cette demande a la fin de la reponse (hub\tests-projet.ps1)
            [IO.File]::WriteAllText((Join-Path $etatDir "$sid.demande.json"), (@{ dossier = $dossier; commande = $c.texte } | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
            $avis = @{ systemMessage = "[verif-tests] Tests du projet non lances, ton accord est demande dans le Hub : $($c.texte)" }
        }
        if ($droit -ne 'oui') { Add-Content -LiteralPath $journal -Encoding UTF8 -Value "$(Get-Date -Format s) $sid $dossier : tests non lances, accord : $droit ($($c.texte))"; $c = $null }
    }
    $r = if ($c) { Invoke-VerifTests $c $dossier } else { @{ code = 0 } }
    if ($r.code -eq 0) {
        if ($c) { Add-Content -LiteralPath $journal -Encoding UTF8 -Value "$(Get-Date -Format s) $sid $dossier : tests OK ($($c.texte))" }
        $revueActive = $env:QWEN_REVUE_CAS_LIMITES -ne '0'
        if ($revueActive -and $tour.modifie -and $tour.id -and $etat.revue -ne $tour.id) {
            $etat.revue = $tour.id
            [IO.File]::WriteAllText($fichier, ($etat | ConvertTo-Json -Compress))
            Add-Content -LiteralPath $journal -Encoding UTF8 -Value "$(Get-Date -Format s) $sid $dossier : relecture des cas limites demandee"
            Write-VerifSortie (@{ decision = 'block'; reason = $TexteCasLimites } + $avis)
            exit 0
        }
        Save-FinTour $evt
        if ($avis.Count) { Write-VerifSortie $avis }
        exit 0
    }

    $renvois = $etat.renvois
    $resume = Get-VerifResume $r.sortie
    if ($renvois -ge $MaxRenvois) {
        Add-Content -LiteralPath $journal -Encoding UTF8 -Value "$(Get-Date -Format s) $sid $dossier : tests toujours en echec apres $MaxRenvois renvois, fin acceptee"
        Save-FinTour $evt
        Write-VerifSortie @{ systemMessage = "[verif-tests] Attention : les tests du projet echouent toujours ($($c.texte)) apres $MaxRenvois tentatives de correction. Le travail n'est pas termine." }
        exit 0
    }
    $renvois++
    $etat.renvois = $renvois
    [IO.File]::WriteAllText($fichier, ($etat | ConvertTo-Json -Compress))
    Add-Content -LiteralPath $journal -Encoding UTF8 -Value "$(Get-Date -Format s) $sid $dossier : renvoi $renvois/$MaxRenvois ($($c.texte), code $($r.code))"
    $raison = "[verif-tests] Avant de conclure, j'ai lancé les tests du projet ($($c.texte)) : ils ÉCHOUENT (renvoi $renvois/$MaxRenvois). " +
        "Ne conclus pas et n'annonce pas de réussite : corrige le code jusqu'à ce que toute la suite passe, puis relance-la toi-même. " +
        "Si un test que TU as ajouté est faux, corrige ce test ; ne supprime ni n'affaiblis les tests existants. " +
        "Si c'est impossible, explique précisément ce qui échoue et pourquoi.`n`nExtrait de la sortie :`n$resume"
    Write-VerifSortie @{ decision = 'block'; reason = $raison }
    exit 0
} catch {
    exit 0   # un probleme du hook ne doit jamais bloquer la session
}
