# Installation du HUB IA : le travail, lance sans fenetre par l'assistant (install.ps1) avec un plan JSON.
# Avance ecrite dans le fichier « avance » du plan (lu par l'assistant toutes les 500 ms).
#   powershell -File travail.ps1 -Plan plan.json
# Plan : source (fichiers du programme decompresses), dossier (destination), modele (cle de machine.ps1 ou ''),
#        logiciels (cles facultatives de composants.ps1), claude (installer|passer), raccourcis, demarrage,
#        ajout (hub deja en place : seulement modele et logiciels), essai (pas de raccourcis ni de registre), profil (essai).
# Ordre : d'abord ce qui peut demander un accord a l'ecran (logiciels), puis les longs telechargements (moteur, modele).
param([Parameter(Mandatory)][string]$Plan)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

$P = [IO.File]::ReadAllText($Plan) | ConvertFrom-Json
if ($P.profil) { $env:USERPROFILE = $P.profil }            # essai : profil a part (reglages Qwen, Claude Code)
$Dossier = $P.dossier
$Donnees = Join-Path $Dossier ('Donn{0}es' -f [char]0xE9)
$IaDir   = Join-Path $Donnees 'GodotLocalAI'
$Qwen    = Join-Path $Dossier 'Qwen pour Claude'
$PythonEmbarque = @{
    x64   = @{ url = 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip'; sha = '4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3' }
    arm64 = @{ url = 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-arm64.zip'; sha = '3065efc3d382d1cda66757ac71ade11904fa6e350f5a97eb74811acd71ba5532' }
}
# Git « portable » (avec bash), dans Données\Git : aucun droit administrateur. Empreintes publiées par GitHub.
$GitPortable = @{
    x64   = @{ url = 'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe'; sha = '61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391' }
    arm64 = @{ url = 'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-arm64.7z.exe'; sha = '6f417e0941afd7fb2db81ffea2984bb77b8df23e595cb183bc38fb3b6d43e30e' }
}

# ---------- avance ----------
$A = [ordered]@{ etape = ''; libelle = ''; fait = 0; total = 0; journal = @(); statut = 'en cours'; erreur = ''; avertissements = @(); pid = $PID }
function Save-Avance {
    $tmp = "$($P.avance).tmp"
    [IO.File]::WriteAllText($tmp, ([pscustomobject]$A | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
    # l'assistant relit ce fichier toutes les 300 ms : s'il l'a ouvert a cet instant, le remplacement echoue (essai du
    # 13/12/2026 : installation arretee sur « Impossible de creer un fichier deja existant ») -> on reessaie
    for ($i = 1; $i -le 40; $i++) {
        try { Move-Item -LiteralPath $tmp -Destination $P.avance -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 50 }
    }
}
function Set-Etape([string]$etape, [string]$libelle) { $A.etape = $etape; $A.libelle = $libelle; $A.fait = 0; $A.total = 0; Save-Avance }
function Add-Journal([string]$t) { $A.journal = @($A.journal) + $t; Save-Avance }
function Add-Avertissement([string]$t) { $A.avertissements = @($A.avertissements) + $t; Add-Journal "⚠ $t" }
function Invoke-Natif([string]$exe, [string[]]$a) {
    $ancien = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { return ((& $exe @a 2>&1 | ForEach-Object { [string]$_ }) -join "`n") } finally { $ErrorActionPreference = $ancien }
}
function Write-Utf8([string]$f, [string]$t) {
    $d = Split-Path $f -Parent
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
}

# telechargement avec reprise (Range), progression et empreinte SHA-256
function Get-Fichier([string]$url, [string]$dest, [string]$sha, [string]$libelle, [double]$dejaFait = 0, [double]$totalGlobal = 0) {
    $part = "$dest.part"
    if ((Test-Path -LiteralPath $dest) -and -not $sha) { return }
    if (Test-Path -LiteralPath $dest) {
        if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLower() -eq $sha) { return }
        Remove-Item -LiteralPath $dest -Force
    }
    $essais = 0
    while ($true) {
        $have = if (Test-Path -LiteralPath $part) { (Get-Item -LiteralPath $part).Length } else { 0 }
        try {
            $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = 'hub-ia-installateur'; $req.Timeout = 60000; $req.ReadWriteTimeout = 120000
            $req.AllowAutoRedirect = $true
            if ($have) { $req.AddRange([long]$have) }
            $rep = $req.GetResponse()
            if ($have -and [int]$rep.StatusCode -ne 206) { $have = 0 }
            $total = $have + [double]$rep.ContentLength
            $in = $rep.GetResponseStream()
            $out = New-Object IO.FileStream($part, $(if ($have) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }))
            $buf = New-Object byte[] 1048576; $fait = [double]$have; $vu = [Diagnostics.Stopwatch]::StartNew()
            try {
                while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                    $out.Write($buf, 0, $n); $fait += $n
                    if ($vu.ElapsedMilliseconds -ge 500) {
                        $vu.Restart()
                        $A.libelle = $libelle
                        if ($totalGlobal) { $A.fait = $dejaFait + $fait; $A.total = $totalGlobal } else { $A.fait = $fait; $A.total = $total }
                        Save-Avance
                    }
                }
            } finally { $out.Close(); $in.Close(); $rep.Close() }
            if ($fait -lt $total) { throw "telechargement interrompu" }
            break
        } catch [Net.WebException] {
            $code = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
            if ($code -eq 416) { break }
            if ($code -in 401, 403, 404) { throw "Téléchargement refusé ($code) : $url" }
            $essais++
            if ($essais -gt 8) { throw "Téléchargement impossible après plusieurs essais : $($_.Exception.Message)" }
            $A.libelle = "$libelle (connexion perdue, nouvel essai $essais/8)"; Save-Avance
            Start-Sleep -Seconds ([Math]::Min(30, [Math]::Pow(2, $essais)))
        }
    }
    if ($sha) {
        $A.libelle = "$libelle : vérification de l'empreinte"; Save-Avance
        if ((Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash.ToLower() -ne $sha.ToLower()) {
            Remove-Item -LiteralPath $part -Force
            throw "Empreinte SHA-256 incorrecte pour $(Split-Path $dest -Leaf) : fichier supprimé. Relancez l'installation."
        }
    }
    Move-Item -LiteralPath $part -Destination $dest -Force
}

# Python 3.10+ deja installe (comme le hub le cherche : hub\labo.ps1) ?
function Find-Python {
    $emb = Join-Path $Donnees 'Python\pythonw.exe'
    if ($P.essai) { if (Test-Path -LiteralPath $emb) { return $emb } else { return $null } }   # essai : comme un PC vierge
    foreach ($c in @($emb, (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe'), (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\pythonw.exe'))) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    $g = Get-Command pythonw.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*WindowsApps*' } | Select-Object -First 1
    if ($g) {
        $v = Invoke-Natif (Join-Path (Split-Path $g.Source -Parent) 'python.exe') @('-c', 'import sys; print(sys.version_info >= (3, 10))')
        if ($v.Trim() -eq 'True') { return $g.Source }
    }
    return $null
}
function Find-Claude {
    $n = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
    if (Test-Path -LiteralPath $n) { return $n }
    if ($P.essai) { return $null }
    $c = Get-Command claude.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*WindowsApps*' } | Select-Object -First 1
    if ($c) { return $c.Source }
    $e = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Claude-Data') -Recurse -Filter 'claude.exe' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like '*\claude-code\*' } | Select-Object -First 1
    if ($e) { return $e.FullName }
    return $null
}
# Programme de Microsoft sans empreinte publiée (l'adresse mène toujours à la dernière version) : signature vérifiée avant de le lancer.
function Install-Microsoft([string]$url, [string]$nom, [string[]]$arguments, [string]$libelle) {
    $exe = Join-Path $Donnees $nom
    Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
    Get-Fichier $url $exe '' "Téléchargement de $libelle"
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $exe
        if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw "$libelle : signature de Microsoft absente, fichier non lancé." }
        $A.libelle = "Installation de $libelle (Windows demande votre accord : regardez la barre des tâches)"; $A.fait = 0; $A.total = 0; Save-Avance
        $pr = Start-Process -FilePath $exe -ArgumentList $arguments -PassThru -Wait
        return $pr.ExitCode
    } finally { Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue }
}
# Logiciel facultatif, par le catalogue officiel de Windows (winget). Un échec n'arrête jamais l'installation du hub.
function Install-Logiciel($x) {
    if (Test-Composant $x.cle $Donnees) { Add-Journal "$($x.nom) : déjà présent."; return }
    $w = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $w) { Add-Avertissement "$($x.nom) : à installer à la main, ce Windows n'a pas le catalogue winget. Page officielle : $($x.url)"; return }
    $A.libelle = "Installation de $($x.nom) (Windows peut demander votre accord : regardez la barre des tâches)"; $A.fait = 0; $A.total = 0; Save-Avance
    $sortie = Invoke-Natif $w.Source @('install', '--id', $x.winget, '-e', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    $code = $LASTEXITCODE
    Update-Chemins $Donnees
    if ($code -eq 0 -or (Test-Composant $x.cle $Donnees)) { Add-Journal "$($x.nom) installé." }
    else {
        $raison = @($sortie -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 12 -and $_ -notmatch '[█▒]' }) | Select-Object -Last 1
        Add-Avertissement "$($x.nom) n'a pas pu être installé$(if ($raison) { " ($raison)" }). Le hub fonctionne sans. Page officielle : $($x.url)"
    }
}
function New-Raccourci([string]$lnk, [string]$cible, [string]$arguments, [string]$icone, [string]$dossierTravail, [string]$desc) {
    $d = Split-Path $lnk -Parent
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    $sh = New-Object -ComObject WScript.Shell
    $l = $sh.CreateShortcut($lnk)
    $l.TargetPath = $cible; $l.Arguments = $arguments; $l.WorkingDirectory = $dossierTravail; $l.Description = $desc
    if ($icone) { $l.IconLocation = "$icone,0" }
    $l.Save()
}

try {
    if ($P.programmeSeul) {
        Set-Etape 'programme' 'Mise à jour du programme uniquement'
        $outil = Join-Path $P.source 'Qwen pour Claude\maj-hub.ps1'
        $resultat = Invoke-Natif 'powershell.exe' @('-NoProfile','-ExecutionPolicy','Bypass','-File',$outil,'-Action','Migration','-Destination',$Dossier)
        if ($LASTEXITCODE -ne 0 -or $resultat -notlike 'Hub *') { throw "Échec de la mise à jour : $resultat" }
        Add-Journal 'Programme mis à jour. Modèles et réglages conservés.'
        $A.etape = 'fini'; $A.libelle = 'Terminé'; $A.statut = 'termine'; Save-Avance
        exit 0
    }
    # ---------- 1. programme ----------
    Set-Etape 'programme' $(if ($P.ajout) { 'Vérification' } else { 'Copie du programme' })
    if (-not (Test-Path -LiteralPath $Dossier)) { [void](New-Item -ItemType Directory -Path $Dossier -Force) }
    # mise a jour : les fichiers du programme sont remplaces, les donnees (Donnees\) jamais touchees
    if (-not $P.ajout) { foreach ($sd in 'Qwen pour Claude', 'Labo LLM', 'Installateur') {
        $src = Join-Path $P.source $sd
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $Dossier $sd
        [void](Invoke-Natif 'robocopy.exe' @($src, $dst, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:2', '/W:1', '/XD', '__pycache__'))
        if ($LASTEXITCODE -ge 8) { throw "Copie impossible vers $dst (robocopy $LASTEXITCODE)." }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $P.source -File)) { Copy-Item -LiteralPath $f.FullName -Destination $Dossier -Force } }
    foreach ($d in $Donnees, $IaDir, (Join-Path $IaDir 'HuggingFace'), (Join-Path $Donnees 'LaboLLM')) {
        if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    }
    if (-not $P.ajout) { Add-Journal 'Programme copié.' }
    # materiel de cette machine (le hub le releve aussi a chaque demarrage)
    [void](Invoke-Natif 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Qwen 'machine.ps1'), '-MachineEcrire'))
    . (Join-Path $Qwen 'machine.ps1')
    . (Join-Path $Qwen 'composants.ps1')
    $M = Read-Machine
    Add-Journal "Machine : $(Format-Machine $M)."

    # ---------- 2. indispensables et logiciels choisis ----------
    # (d'abord : c'est là que Windows peut demander un accord, la suite se fait toute seule)
    Set-Etape 'logiciels' 'Ce qui manque à Windows'
    if (Test-Composant 'vcredist') { Add-Journal 'Visual C++ : déjà présent.' }
    else {
        $code = Install-Microsoft "https://aka.ms/vc14/vc_redist.$($M.arch).exe" 'vc_redist.exe' @('/install', '/passive', '/norestart') 'Visual C++'
        if (Test-Composant 'vcredist') { Add-Journal 'Visual C++ installé.' }
        elseif ($code -eq 3010) { Add-Avertissement 'Visual C++ installé : redémarrez le PC avant d''ouvrir le hub.' }
        else { throw "Visual C++ (Microsoft) n'a pas été installé (code $code). Le moteur en a besoin : relancez l'installateur et acceptez la demande de Windows." }
    }
    if (Test-Composant 'git' $Donnees -SeulementHub:([bool]$P.essai)) { Add-Journal 'Git : déjà présent.' }
    else {
        $gp = $GitPortable[[string]$M.arch]
        $arc = Join-Path $Donnees 'git-portable.exe'
        Get-Fichier $gp.url $arc $gp.sha 'Téléchargement de Git'
        $A.libelle = 'Installation de Git'; $A.fait = 0; $A.total = 0; Save-Avance
        $dg = Join-Path $Donnees 'Git'
        if (Test-Path -LiteralPath $dg) { Remove-Item -LiteralPath $dg -Recurse -Force }
        $pr = Start-Process -FilePath $arc -ArgumentList @('-y', "-o`"$dg`"") -WindowStyle Hidden -PassThru -Wait
        Remove-Item -LiteralPath $arc -Force
        if (-not (Test-Composant 'git' $Donnees -SeulementHub)) { throw "Git ne s'est pas installé (code $($pr.ExitCode))." }
        Add-Journal 'Git installé (dans Données\Git, sans toucher au système).'
    }
    if (Test-Composant 'webview2') { Add-Journal 'WebView2 : déjà présent.' }
    else {
        try {
            $code = Install-Microsoft 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' 'webview2.exe' @('/silent', '/install') 'WebView2'
            if (Test-Composant 'webview2') { Add-Journal 'WebView2 installé.' } else { Add-Avertissement "WebView2 n'a pas pu être installé (code $code) : le Labo s'ouvrira dans une fenêtre d'Edge." }
        } catch { Add-Avertissement "WebView2 : $($_.Exception.Message) Le Labo s'ouvrira dans une fenêtre d'Edge." }
    }
    foreach ($cle in @($P.logiciels | Where-Object { $_ })) {
        $x = @($Composants | Where-Object { $_.cle -eq $cle -and $_.genre -eq 'facultatif' })[0]
        if ($x) { try { Install-Logiciel $x } catch { Add-Avertissement "$($x.nom) : $($_.Exception.Message)" } }
    }

    # ---------- 3. Python (Labo LLM) ----------
    Set-Etape 'python' 'Python (pour le Labo LLM)'
    $py = Find-Python
    if ($py) { Add-Journal "Python déjà présent : $py" }
    else {
        $pe = $PythonEmbarque[[string]$M.arch]
        $zip = Join-Path $Donnees 'python-embarque.zip'
        Get-Fichier $pe.url $zip $pe.sha 'Téléchargement de Python 3.12'
        $dp = Join-Path $Donnees 'Python'
        if (Test-Path -LiteralPath $dp) { Remove-Item -LiteralPath $dp -Recurse -Force }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dp)
        Remove-Item -LiteralPath $zip -Force
        $v = Invoke-Natif (Join-Path $dp 'python.exe') @('-c', "import sqlite3, ssl, ctypes; print('ok')")
        if ($v.Trim() -ne 'ok') { throw "Python ne démarre pas : $v" }
        Add-Journal 'Python 3.12 installé (dans Données\Python, sans toucher au système).'
    }

    # ---------- 4. llama.cpp ----------
    Set-Etape 'llama' 'llama.cpp (le moteur qui fait tourner les modèles)'
    if (Test-Path -LiteralPath (Join-Path $IaDir 'llama.cpp\llama-server.exe')) { Add-Journal 'llama.cpp déjà présent.' }
    else {
        $etat = Join-Path $IaDir 'maj-llama.etat.json'
        Remove-Item -LiteralPath $etat -Force -ErrorAction SilentlyContinue
        $pr = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Qwen 'maj-llama.ps1')`"", '-Action', 'Premiere') -WindowStyle Hidden -PassThru
        while (-not $pr.HasExited) {
            Start-Sleep -Milliseconds 700
            try { $e = [IO.File]::ReadAllText($etat) | ConvertFrom-Json; $A.libelle = "llama.cpp : $($e.phase)"; $A.fait = [double]$e.fait; $A.total = [double]$e.total; Save-Avance } catch {}
        }
        $e = $null; try { $e = [IO.File]::ReadAllText($etat) | ConvertFrom-Json } catch {}
        if (-not $e -or $e.statut -ne 'termine') { throw "llama.cpp n'a pas pu être installé : $(if ($e) { $e.message } else { 'raison inconnue' })" }
        Add-Journal $e.message
        Remove-Item -LiteralPath $etat -Force -ErrorAction SilentlyContinue
    }
    # la carte graphique est-elle vue par llama.cpp ?
    if ($M.backend -ne 'cpu') {
        $dev = Invoke-Natif (Join-Path $IaDir 'llama.cpp\llama-server.exe') @('--list-devices')
        if ($dev -notmatch '(CUDA|Vulkan)\d+\s*:') { Add-Avertissement 'llama.cpp ne voit pas la carte graphique : les modèles tourneront sur le processeur (plus lent). Mettre à jour le pilote de la carte graphique peut corriger cela.' }
        else { Add-Journal "Carte graphique reconnue : $((($dev -split "`n") | Where-Object { $_ -match '(CUDA|Vulkan)\d+\s*:' } | Select-Object -First 1).Trim())" }
    }

    # La voix dispose de son propre Python x64, y compris sous émulation Windows 11 ARM.
    if (-not $P.ajout) {
        $mode = if ($M.backend -eq 'cuda' -and $M.arch -eq 'x64') { 'cuda' } else { 'cpu' }
        $voix = Join-Path $Donnees 'AssistantVocal'
        $runtime = Join-Path $voix 'runtime'
        $pret = Join-Path $runtime 'pret.txt'
        $scriptVoix = Join-Path $Qwen 'voix\installer.py'
        $revision = "$mode-" + (Get-FileHash -LiteralPath (Join-Path $Qwen 'voix\versions.json')).Hash.ToLowerInvariant()
        $pythonVoix = Join-Path $runtime 'python.exe'
        Set-Etape 'voix' "Assistant vocal local ($mode)"
        if ((Test-Path -LiteralPath $pret) -and [IO.File]::ReadAllText($pret) -eq $revision -and
            (Test-Path -LiteralPath $pythonVoix) -and (Test-Path -LiteralPath (Join-Path $runtime 'whisper\engine\Release\whisper-server.exe')) -and
            (Test-Path -LiteralPath (Join-Path $runtime 'whisper\models\ggml-large-v3-turbo-q5_0.bin')) -and
            (Test-Path -LiteralPath (Join-Path $runtime 'supertonic3\onnx\vocoder.onnx'))) {
            Add-Journal 'Voix locale déjà installée.'
        } else {
            [void](New-Item -ItemType Directory -Path $voix -Force)
            $zipVoix = Join-Path $voix 'python-3.13.12.zip'
            Get-Fichier 'https://www.python.org/ftp/python/3.13.12/python-3.13.12-embed-amd64.zip' $zipVoix '76f238f606250c87c6beac75dccd35ee99070a13490555936abb6cb64ecce3d0' 'Python pour la voix'
            [void](New-Item -ItemType Directory -Path $runtime -Force)
            Expand-Archive -LiteralPath $zipVoix -DestinationPath $runtime -Force
            $journalVoix = Join-Path $voix 'installation.log'
            $erreurVoix = Join-Path $voix 'installation-erreur.log'
            Set-Etape 'voix' 'Téléchargement de Whisper, Supertonic et des bibliothèques'
            $processVoix = Start-Process -FilePath $pythonVoix -ArgumentList @('-X','utf8',('"'+$scriptVoix+'"'),$mode) -WorkingDirectory $runtime -WindowStyle Hidden -PassThru -RedirectStandardOutput $journalVoix -RedirectStandardError $erreurVoix
            # PowerShell 5.1 perd ExitCode si le handle est ouvert après la fin du processus.
            $handleVoix = $processVoix.Handle
            while (-not $processVoix.WaitForExit(1000)) {
                $ligne = Get-Content -LiteralPath $journalVoix -Tail 1 -ErrorAction SilentlyContinue
                if ($ligne -match '^(\d+)/(\d+) ') {
                    $A.libelle = if ($Matches[1] -eq $Matches[2]) { 'Installation et test de la voix française' } else { "Voix locale · $($Matches[1])/$($Matches[2]) fichiers vérifiés" }
                    Save-Avance
                }
            }
            if ($processVoix.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $pret) -or [IO.File]::ReadAllText($pret) -ne $revision) {
                throw "Installation vocale incomplète. Relancez pour reprendre. Voir $erreurVoix"
            }
            Add-Journal "Voix locale installée et testée : Supertonic 3, dix timbres et Whisper ($mode)."
        }
    }


    # ---------- 5. Claude Code ----------
    Set-Etape 'claude' 'Claude Code (l''agent qui travaille dans vos dossiers)'
    $cl = Find-Claude
    if ($cl) { Add-Journal "Claude Code déjà présent : $cl" }
    elseif ($P.claude -eq 'installer') {
        $A.libelle = 'Installation de Claude Code (méthode officielle, claude.ai/install.ps1)'; Save-Avance
        $sortie = Invoke-Natif 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
            "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm https://claude.ai/install.ps1 | iex")
        $cl = Find-Claude
        if (-not $cl) { Add-Avertissement "Claude Code n'a pas pu être installé ($((($sortie -split "`n") | Select-Object -Last 2) -join ' ')). Le hub le dira ; commande pour l'installer plus tard : irm https://claude.ai/install.ps1 | iex" }
        else { Add-Journal "Claude Code installé : $cl" }
    } else { Add-Avertissement 'Claude Code non installé (choix de l''essai) : les conversations Qwen en ont besoin.' }

    # ---------- 6. modele ----------
    Set-Etape 'modele' 'Modèle'
    $cleModele = ''
    if ($P.modele) {
        $x = @($ModelesConseilles | Where-Object { $_.cle -eq $P.modele })[0]
        if (-not $x) { throw "Modèle inconnu : $($P.modele)" }
        $dest = Join-Path $IaDir "HuggingFace\$($x.cle)"
        if (-not (Test-Path -LiteralPath $dest)) { [void](New-Item -ItemType Directory -Path $dest -Force) }
        # tailles et empreintes publiees par Hugging Face (fichiers LFS)
        $A.libelle = "Recherche de $($x.nom) sur Hugging Face"; Save-Avance
        # (PowerShell 5 rend le tableau JSON comme un seul objet dans un pipeline : foreach l'enumere)
        $rep = Invoke-RestMethod "https://huggingface.co/api/models/$($x.repo)/tree/main?recursive=true" -Headers @{ 'User-Agent' = 'hub-ia-installateur' } -TimeoutSec 60
        $arbre = @(foreach ($e in $rep) { $e })
        $parts = @()
        foreach ($f in $x.fichiers) {
            $e = $null; foreach ($y in $arbre) { if ($y.path -eq $f) { $e = $y; break } }
            if (-not $e) { throw "Fichier absent du dépôt $($x.repo) : $f" }
            $parts += [pscustomobject]@{ path = $f; nom = (Split-Path $f -Leaf); taille = [double]$e.size; sha = $(if ($e.lfs) { [string]$e.lfs.oid } else { '' }) }
        }
        $total = ($parts | Measure-Object taille -Sum).Sum
        $libre = (Get-PSDrive ($IaDir.Substring(0, 1))).Free
        $deja = ($parts | ForEach-Object { $f = Join-Path $dest $_.nom; if (Test-Path -LiteralPath $f) { (Get-Item -LiteralPath $f).Length } elseif (Test-Path -LiteralPath "$f.part") { (Get-Item -LiteralPath "$f.part").Length } else { 0 } } | Measure-Object -Sum).Sum
        if ($total - $deja -gt $libre - 2GB) { throw ("Pas assez de place : {0:N1} Go nécessaires, {1:N1} Go libres." -f (($total - $deja) / 1GB), ($libre / 1GB)) }
        $fait = 0.0
        foreach ($pt in $parts) {
            $url = "https://huggingface.co/$($x.repo)/resolve/main/$(($pt.path -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')"
            Get-Fichier $url (Join-Path $dest $pt.nom) $pt.sha "Téléchargement de $($x.nom)" $fait $total
            $fait += $pt.taille
        }
        # installed.json au format du Labo LLM (labo\downloads.py)
        $mod = @($parts | Where-Object { $_.nom -notmatch 'mmproj' })
        $proj = @($parts | Where-Object { $_.nom -match 'mmproj' })
        $meta = [ordered]@{ Path = (Join-Path $dest $mod[0].nom); Projector = $(if ($proj.Count) { Join-Path $dest $proj[0].nom } else { $null })
            Name = $x.nom; Bytes = $total; Alias = $x.cle
            Parts = @($parts | ForEach-Object { [ordered]@{ Sha = $_.sha; Bytes = $_.taille; Path = $_.nom } })
            Context = 0; Repo = $x.repo; Quant = $x.quant; Source = 'Installateur HUB IA' }
        Write-Utf8 (Join-Path $dest 'installed.json') ([pscustomobject]$meta | ConvertTo-Json -Depth 5)
        # cle utilisee par le hub : les deux Qwen4 35B ont une cle a eux, les autres « hf-<dossier> »
        $cleModele = if ($x.cle -eq 'qwen4-35b-a3b-ud-q4_k_m') { 'q4' } else { "hf-$($x.cle)" }
        Add-Journal "$($x.nom) installé ($([Math]::Round($total / 1GB, 1)) Go)."
    } elseif (-not $P.ajout) { Add-Journal 'Pas de modèle pour l''instant : le hub proposera d''en ajouter un.' }

    # ---------- 7. reglages ----------
    Set-Etape 'reglages' 'Réglages'
    $cfg = Join-Path $env:USERPROFILE '.claude-qwen'
    $prefs = Join-Path $cfg 'lanceur.json'
    if ($P.ajout) {
        # le hub (ouvert ou au prochain lancement) lit ce fichier et choisit le nouveau modele
        if ($cleModele) { Write-Utf8 (Join-Path $cfg 'lanceur-graphique.modele.txt') $cleModele }
    } elseif (-not (Test-Path -LiteralPath $prefs)) {
        # prudents : Claude Code demande avant chaque modification ou commande ; contexte selon la machine
        $ctx = if ($P.modele) { Get-ContexteConseille $M $x } else { 65536 }
        Write-Utf8 $prefs ([pscustomobject][ordered]@{ modele = $cleModele; permissions = 'manual'; web = $false; reflexion = $(if ((Get-NiveauMachine $M) -eq 'legere') { 1024 } else { 4096 }); sons = $true; contexte = $ctx; dossiers = @() } | ConvertTo-Json)
        Add-Journal "Réglages de départ : permissions « Demander », contexte $([int]($ctx / 1024))k."
    } else {
        if ($cleModele) {
            $o = [IO.File]::ReadAllText($prefs) | ConvertFrom-Json
            $o.modele = $cleModele
            Write-Utf8 $prefs ($o | ConvertTo-Json -Depth 4)
        }
        Add-Journal 'Réglages existants gardés.'
    }

    # ---------- 8. raccourcis et desinstallation ----------
    Set-Etape 'raccourcis' 'Raccourcis'
    if ($P.ajout) { }
    elseif (-not $P.essai) {
        $vbs = Join-Path $Qwen 'qwen-lanceur.vbs'; $ico = Join-Path $Qwen 'qwen-lanceur.ico'
        $wscript = Join-Path $env:WINDIR 'System32\wscript.exe'
        $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'HUB IA'
        New-Raccourci (Join-Path $menu 'HUB IA.lnk') $wscript "`"$vbs`"" $ico $Qwen 'Qwen en local avec Claude Code'
        New-Raccourci (Join-Path $menu 'Labo LLM.lnk') $wscript "`"$(Join-Path $Dossier 'Labo LLM\Labo LLM.vbs')`"" (Join-Path $Dossier 'Labo LLM\ui\icone.ico') (Join-Path $Dossier 'Labo LLM') 'Tester et comparer des modèles'
        $desins = Join-Path $Dossier 'Installateur\desinstaller.ps1'
        $ps = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        New-Raccourci (Join-Path $menu 'Désinstaller HUB IA.lnk') $ps "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$desins`"" $ico $Dossier 'Désinstaller le HUB IA'
        if ($P.raccourcis) { New-Raccourci (Join-Path ([Environment]::GetFolderPath('Desktop')) 'HUB IA.lnk') $wscript "`"$vbs`"" $ico $Qwen 'Qwen en local avec Claude Code' }
        if ($P.demarrage) { New-Raccourci (Join-Path ([Environment]::GetFolderPath('Startup')) 'Hub IA.lnk') $wscript "`"$vbs`" -Reduit" $ico $Qwen 'HUB IA (zone de notification)' }
        # « Applications installees » de Windows (sans droits administrateur : HKCU)
        $cle = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\HubIA'
        if (-not (Test-Path $cle)) { [void](New-Item -Path $cle -Force) }
        $taille = [int](((Get-ChildItem -LiteralPath $Dossier -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1KB)
        $vals = @{ DisplayName = 'HUB IA'; DisplayVersion = [string]$P.version; Publisher = 'HUB IA'; InstallLocation = $Dossier
                   DisplayIcon = $ico; UninstallString = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$desins`"" }
        foreach ($k in $vals.Keys) { Set-ItemProperty -Path $cle -Name $k -Value $vals[$k] }
        foreach ($k in 'NoModify', 'NoRepair') { Set-ItemProperty -Path $cle -Name $k -Value 1 -Type DWord }
        Set-ItemProperty -Path $cle -Name 'EstimatedSize' -Value $taille -Type DWord
        Add-Journal ('Raccourcis créés (menu Démarrer' + $(if ($P.raccourcis) { ', Bureau' } else { '' }) + $(if ($P.demarrage) { ', démarrage de Windows' } else { '' }) + ').')
    } else { Add-Journal 'Essai : ni raccourcis ni inscription dans Windows.' }

    $A.etape = 'fini'; $A.libelle = 'Terminé'; $A.statut = 'termine'; $A.modele = $cleModele; Save-Avance
} catch {
    $A.statut = 'erreur'; $A.erreur = $_.Exception.Message
    Add-Journal "ERREUR : $($_.Exception.Message)"
    exit 1
}
