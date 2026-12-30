# Mise a jour de llama.cpp (moteur du serveur Qwen, du Labo et de l'Atelier), lancee sans fenetre par le HUB IA.
#   -Action Verifier  : derniere version Windows pour cette machine (CUDA 12.4, Vulkan ou processeur : machine.ps1)
#                       sur GitHub (ggml-org/llama.cpp) -> maj-llama.verif.json
#   -Action Installer : telecharge cette version (empreinte SHA-256 verifiee), l'installe a cote de l'actuelle
#                       (llama.cpp-bNNNNN, DLL CUDA reprises de l'actuelle), verifie qu'elle accepte toutes les options
#                       du serveur Qwen, puis mesure les deux versions avec llama-bench sur le modele du serveur.
#                       Elle n'est adoptee (jonction llama.cpp repointee) que si elle est au moins aussi rapide.
#   -Action Basculer -Version bNNNNN : utiliser une version deja installee (retour arriere).
#   -Action Premiere  : premiere installation (installateur du hub) : telecharge et adopte la version testee avec ce hub
#                       (llama-version.txt, ecrit par construire.ps1), sinon la derniere, sans mesure.
#   Sur une autre machine que celle des mesures, pas de comparaison llama-bench : la version est adoptee si elle accepte
#   toutes les options du serveur.
# Etat suivi par le hub : maj-llama.etat.json (phase, progression, resultat), dans Donnees\GodotLocalAI.
# La carte graphique doit etre libre pour la mesure : le hub arrete le serveur Qwen avant (avec confirmation).
param(
    [ValidateSet('Verifier', 'Installer', 'Basculer', 'Premiere')]
    [string]$Action = 'Verifier',
    [string]$Version = '',
    [string]$Modele = 'uncensored'
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

$IaDir   = Join-Path (Split-Path $PSScriptRoot -Parent) ('Donn{0}es\GodotLocalAI' -f [char]0xE9)   # chemin reel (pas la jonction)
$Lien    = Join-Path $IaDir 'llama.cpp'
if (-not (Test-Path -LiteralPath $IaDir)) { [void](New-Item -ItemType Directory -Path $IaDir -Force) }   # installation neuve
$Verif   = Join-Path $IaDir 'maj-llama.verif.json'
$EtatFic = Join-Path $IaDir 'maj-llama.etat.json'
. (Join-Path $PSScriptRoot 'machine.ps1')
$Machine  = Read-Machine
$Variante = Get-VarianteLlama $Machine
$NomVariante = @{ cuda = 'CUDA 12.4'; vulkan = 'Vulkan'; cpu = 'processeur' }[[string]$Machine.backend]
$Fichiers = @{ q4 = 'HuggingFace\qwen4-35b-a3b-ud-q4_k_m\Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf'
               uncensored = 'HuggingFace\qwen4-35b-a3b-uncensored-q4_k_m\OpenUncensored_Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf' }
# options passees a llama-server par qwen-claude.ps1 (et le Labo) : une version qui en refuse une n'est pas adoptee
$Options = @('--model', '--alias', '--host', '--port', '--jinja', '--flash-attn', '--cache-type-k', '--cache-type-v', '--ctx-size',
    '--parallel', '--batch-size', '--cache-ram', '--threads', '--ubatch-size', '--load-mode', '--reasoning', '--reasoning-budget',
    '--log-file', '--slot-save-path', '--fit', '--fit-target', '-ngl', '--n-cpu-moe', '--spec-type', '--spec-draft-n-max',
    '--spec-draft-n-ubatch', '-ctkd', '-ctvd', '--mmproj', '--no-mmproj-offload', '--reasoning-effort', '--ui-config-file',
    '--moe-cache-mib', '--moe-cache-cpu-share', '--spec-ngram-mod-n-min', '--spec-ngram-mod-n-max', '--image-max-tokens')

# programme en ligne de commande : sortie et erreurs en texte (en PowerShell 5, 2>&1 avec 'Stop' ferait de stderr une erreur)
function Invoke-Natif([string]$exe, [string[]]$a) {
    $ancien = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { return ((& $exe @a 2>&1 | ForEach-Object { [string]$_ }) -join "`n") } finally { $ErrorActionPreference = $ancien }
}
function Write-Json([string]$fic, $obj) {
    $tmp = "$fic.tmp"
    [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
    # le hub (ou l'installateur) peut lire le fichier au meme instant : le remplacement echoue alors, on reessaie
    for ($i = 1; ; $i++) {
        try { Move-Item -LiteralPath $tmp -Destination $fic -Force -ErrorAction Stop; return }
        catch { if ($i -ge 40) { throw }; Start-Sleep -Milliseconds 50 }
    }
}
$script:Etat = [ordered]@{ action = $Action; phase = ''; fait = 0; total = 0; statut = 'en cours'; message = ''; debut = (Get-Date).ToString('s'); pid = $PID }
function Set-Etat([string]$phase, [double]$fait = 0, [double]$total = 0) {
    $script:Etat.phase = $phase; $script:Etat.fait = $fait; $script:Etat.total = $total
    Write-Json $EtatFic $script:Etat
}
function Get-VersionActuelle {
    $j = Get-Item -LiteralPath $Lien -Force -ErrorAction SilentlyContinue
    if ($j -and $j.LinkType) { return (Split-Path @($j.Target)[0] -Leaf) -replace '^llama\.cpp-', '' }
    return ''
}
function Get-Derniere([string]$tag = '') {
    $adresse = 'https://api.github.com/repos/ggml-org/llama.cpp/releases' + $(if ($tag) { "/tags/$tag" } else { '?per_page=10' })
    $rel = Invoke-RestMethod $adresse -Headers @{ 'User-Agent' = 'hub-ia' } -TimeoutSec 30
    foreach ($r in @($rel)) {
        if ([string]$r.tag_name -notmatch '^b\d+$') { continue }
        $a = @($r.assets | Where-Object { $_.name -eq "llama-$($r.tag_name)-$Variante.zip" })[0]
        if ($a) {
            $d = [ordered]@{ version = [string]$r.tag_name; url = [string]$a.browser_download_url; taille = [double]$a.size; empreinte = [string]$a.digest; publie = [string]$r.published_at; variante = $Variante }
            # NVIDIA : les DLL CUDA (cudart, cublas) sont publiees a part
            $cu = @($r.assets | Where-Object { $_.name -eq "cudart-llama-$($Variante).zip" })[0]
            if ($cu) { $d.cudart = [ordered]@{ url = [string]$cu.browser_download_url; taille = [double]$cu.size; empreinte = [string]$cu.digest } }
            return $d
        }
    }
    throw "Aucune version Windows $NomVariante trouvee dans les dernieres publications."
}
# telechargement avec progression et empreinte SHA-256 publiee par GitHub ; une coupure reprend ou elle en etait (6 essais)
function Get-Telechargement([string]$url, [string]$dest, [string]$empreinte, [string]$libelle) {
    Remove-Item -LiteralPath "$dest.part" -Force -ErrorAction SilentlyContinue
    for ($essai = 1; ; $essai++) {
        try { Receive-Fichier $url "$dest.part" $libelle; break }
        catch {
            if ($essai -ge 6) { throw "Téléchargement interrompu : $($_.Exception.Message)" }
            Set-Etat "$libelle : connexion coupée, nouvel essai"; Start-Sleep -Seconds (3 * $essai)
        }
    }
    $total = [double](Get-Item -LiteralPath "$dest.part").Length
    Set-Etat "Vérification de l'empreinte" $total $total
    if ($empreinte -match '^sha256:([0-9a-f]{64})$') {
        $h = (Get-FileHash -LiteralPath "$dest.part" -Algorithm SHA256).Hash.ToLower()
        if ($h -ne $Matches[1]) { Remove-Item "$dest.part" -Force; throw "Empreinte SHA-256 differente de celle publiee : fichier supprime." }
    }
    Move-Item "$dest.part" $dest -Force
}
function Receive-Fichier([string]$url, [string]$part, [string]$libelle) {
    $deja = if (Test-Path -LiteralPath $part) { (Get-Item -LiteralPath $part).Length } else { 0 }
    $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = 'hub-ia'; $req.Timeout = 60000; $req.ReadWriteTimeout = 120000
    if ($deja) { $req.AddRange([long]$deja) }
    $rep = $req.GetResponse()
    $suite = $deja -and [int]$rep.StatusCode -eq 206
    $fait = [double]$(if ($suite) { $deja } else { 0 }); $total = $fait + [double]$rep.ContentLength
    $in = $rep.GetResponseStream(); $out = New-Object IO.FileStream($part, $(if ($suite) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }))
    $buf = New-Object byte[] 1048576; $vu = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n); $fait += $n
            if ($vu.ElapsedMilliseconds -ge 1000) { $vu.Restart(); Set-Etat $libelle $fait $total }
        }
    } finally { $out.Close(); $in.Close(); $rep.Close() }
    if ($fait -lt $total) { throw "connexion coupée à $([int]($fait / 1MB)) Mo" }
}
# telecharge et decompresse une version dans llama.cpp-bNNNNN (DLL CUDA reprises de $actuelle, sinon telechargees)
function Install-Version($d, [string]$actuelle) {
    $dest = Join-Path $IaDir "llama.cpp-$($d.version)"
    if (Test-Path -LiteralPath (Join-Path $dest 'llama-server.exe')) { return $dest }
    if (-not (Test-Path -LiteralPath $IaDir)) { [void](New-Item -ItemType Directory -Path $IaDir -Force) }
    $libre = (Get-PSDrive ($IaDir.Substring(0, 1))).Free
    if ($libre -lt 3GB) { throw ("Pas assez de place sur le disque ({0:N1} Go libres, 3 Go necessaires)." -f ($libre / 1GB)) }
    $zip = Join-Path $IaDir "llama-$($d.version)-$Variante.zip"
    Get-Telechargement $d.url $zip $d.empreinte "Téléchargement de llama.cpp $($d.version)"
    Set-Etat 'Installation'
    $tmp = "$dest.part"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
    # le zip peut contenir un sous-dossier : on prend celui qui a llama-server.exe
    $exe = @(Get-ChildItem -LiteralPath $tmp -Filter 'llama-server.exe' -Recurse -File)[0]
    if (-not $exe) { throw 'llama-server.exe absent du zip.' }
    $src = $exe.DirectoryName
    if ($Machine.backend -eq 'cuda') {
        # DLL CUDA (cudart, cublas) : identiques d'une version a l'autre, reprises de la version actuelle ou telechargees
        $avant = if ($actuelle) { @(Get-ChildItem -LiteralPath (Join-Path $IaDir "llama.cpp-$actuelle") -Filter 'cu*64_*.dll' -File -ErrorAction SilentlyContinue) } else { @() }
        foreach ($f in $avant) { if (-not (Test-Path -LiteralPath (Join-Path $src $f.Name))) { Copy-Item -LiteralPath $f.FullName -Destination $src } }
        if (-not @(Get-ChildItem -LiteralPath $src -Filter 'cudart64_*.dll' -File).Count -and $d.cudart) {
            $cz = Join-Path $IaDir "cudart-$Variante.zip"
            Get-Telechargement $d.cudart.url $cz $d.cudart.empreinte 'Téléchargement des DLL CUDA'
            $ct = "$tmp-cudart"
            [IO.Compression.ZipFile]::ExtractToDirectory($cz, $ct)
            foreach ($f in @(Get-ChildItem -LiteralPath $ct -Filter '*.dll' -Recurse -File)) { Copy-Item -LiteralPath $f.FullName -Destination $src -Force }
            Remove-Item -LiteralPath $ct -Recurse -Force; Remove-Item -LiteralPath $cz -Force
        }
    }
    Move-Item -LiteralPath $src -Destination $dest
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    Remove-Item -LiteralPath $zip -Force
    return $dest
}
function Set-Jonction([string]$version) {
    $cible = Join-Path $IaDir "llama.cpp-$version"
    if (-not (Test-Path -LiteralPath (Join-Path $cible 'llama-server.exe'))) { throw "Version absente : $cible" }
    $j = Get-Item -LiteralPath $Lien -Force -ErrorAction SilentlyContinue
    if ($j -and -not $j.LinkType) { throw "$Lien est un vrai dossier, pas une jonction : rien n'est change." }
    # (une jonction ne demande pas de droits administrateur, meme sur une installation neuve)
    # rmdir de cmd retire la jonction seule (Remove-Item de PowerShell 5 peut vider la cible)
    if ($j) { [void](Invoke-Natif 'cmd.exe' @('/c', "rmdir `"$Lien`"")) }
    [void](Invoke-Natif 'cmd.exe' @('/c', "mklink /J `"$Lien`" `"$cible`""))
    if ((Get-VersionActuelle) -ne $version) { throw "La jonction llama.cpp n'a pas pu etre recreee vers $cible." }
}
function Test-Options([string]$dossier) {
    $aide = Invoke-Natif (Join-Path $dossier 'llama-server.exe') @('--help')
    return @($Options | Where-Object { $aide -notmatch ('(^|[\s,])' + [regex]::Escape($_) + '([\s,=]|$)') })
}
# llama-bench sur le modele du serveur (experts sur le processeur, comme le serveur) : vitesses de lecture et d'ecriture
function Measure-Version([string]$dossier) {
    $m = Join-Path $IaDir $(if ($Fichiers.ContainsKey($Modele)) { $Fichiers[$Modele] } else { $Fichiers.uncensored })
    $a = @('-m', "`"$m`"", '-o', 'json', '-r', '2', '-p', '2048', '-n', '64', '-fa', '1', '-t', '10', '-ngl', '99', '-ncmoe', '41',
           '-ub', '1024', '-ctk', 'q8_0', '-ctv', 'q8_0')
    $sortie = Join-Path $env:TEMP ("maj-llama-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $p = Start-Process (Join-Path $dossier 'llama-bench.exe') -ArgumentList $a -WorkingDirectory $dossier -WindowStyle Hidden -PassThru -RedirectStandardOutput $sortie -RedirectStandardError "$sortie.err"
    if (-not $p.WaitForExit(1200000)) { Stop-Process -Id $p.Id -Force; throw 'llama-bench trop long (20 min)' }
    $txt = [IO.File]::ReadAllText($sortie)
    $err = if (Test-Path "$sortie.err") { [IO.File]::ReadAllText("$sortie.err") } else { '' }
    Remove-Item $sortie, "$sortie.err" -Force -ErrorAction SilentlyContinue
    if ($txt.IndexOf('[') -lt 0) { throw "llama-bench a echoue : $(($err -split "`n" | Select-Object -Last 4) -join ' / ')" }
    $r = @{ pp = 0.0; tg = 0.0 }
    foreach ($x in @($txt.Substring($txt.IndexOf('[')) | ConvertFrom-Json)) {
        if ([int]$x.n_gen -gt 0) { $r.tg = [double]$x.avg_ts } else { $r.pp = [double]$x.avg_ts }
    }
    return $r
}

try {
    switch ($Action) {
        'Verifier' {
            $d = Get-Derniere
            $d.actuelle = Get-VersionActuelle
            $d.verifie = (Get-Date).ToString('s')
            Write-Json $Verif $d
            "Version installee : $($d.actuelle) ; derniere : $($d.version)"
        }
        'Basculer' {
            Set-Etat "Passage a $Version"
            $avant = Get-VersionActuelle
            Set-Jonction $Version
            $script:Etat.statut = 'termine'; $script:Etat.message = "llama.cpp $Version utilise (au lieu de $avant). Le serveur Qwen le prendra a son prochain demarrage."
            $script:Etat.adoptee = $true; $script:Etat.ancienne = $avant; $script:Etat.nouvelle = $Version
            Set-Etat 'Termine'
        }
        'Premiere' {
            Set-Etat 'Recherche de la version'
            $testee = Join-Path $PSScriptRoot 'llama-version.txt'; $d = $null
            if (Test-Path -LiteralPath $testee) { try { $d = Get-Derniere ([IO.File]::ReadAllText($testee).Trim()) } catch {} }   # retiree de GitHub : la derniere
            if (-not $d) { $d = Get-Derniere }
            $script:Etat.nouvelle = $d.version
            $dest = Install-Version $d ''
            $v = Invoke-Natif (Join-Path $dest 'llama-server.exe') @('--version')
            if ($v -notmatch 'build\s+(\d+)') { throw "llama.cpp ne demarre pas sur cette machine : $(($v.Trim() -split "`n" | Select-Object -Last 3) -join ' / ')" }
            Set-Jonction $d.version
            $script:Etat.adoptee = $true; $script:Etat.statut = 'termine'
            $script:Etat.message = "llama.cpp $($d.version) ($NomVariante) installé."
            Set-Etat 'Terminé'
            $d.actuelle = $d.version; $d.verifie = (Get-Date).ToString('s'); Write-Json $Verif $d
        }
        'Installer' {
            $actuelle = Get-VersionActuelle
            if (-not $actuelle) { throw "Version actuelle introuvable (jonction $Lien)." }
            Set-Etat 'Recherche de la derniere version'
            $d = Get-Derniere
            $script:Etat.ancienne = $actuelle; $script:Etat.nouvelle = $d.version
            $dest = Join-Path $IaDir "llama.cpp-$($d.version)"
            if ($d.version -eq $actuelle) { throw "La derniere version ($($d.version)) est deja celle utilisee." }
            $dest = Install-Version $d $actuelle
            Set-Etat 'Vérification des options du serveur'
            $v = Invoke-Natif (Join-Path $dest 'llama-server.exe') @('--version')
            if ($v -notmatch 'build\s+(\d+)') { throw "La nouvelle version ne demarre pas : $($v.Trim())" }
            $manque = @(Test-Options $dest)
            if ($manque.Count) {
                $script:Etat.adoptee = $false
                throw "Options du serveur Qwen refusees par $($d.version) : $($manque -join ', '). Version gardee : $actuelle."
            }
            if (-not (Test-MachineRegleeQwen35 $Machine) -or -not (Test-Path -LiteralPath (Join-Path $IaDir $Fichiers[$Modele]))) {
                # autre machine (ou modele de mesure absent) : pas de comparaison, la version accepte toutes les options
                Set-Jonction $d.version
                $script:Etat.adoptee = $true; $script:Etat.statut = 'termine'
                $script:Etat.message = "llama.cpp $($d.version) adopté. $actuelle reste sur le disque pour revenir en arrière."
                Set-Etat 'Terminé'
                $d.actuelle = Get-VersionActuelle; $d.verifie = (Get-Date).ToString('s'); Write-Json $Verif $d
                break
            }
            if (Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue) {
                throw "Le serveur Qwen tourne : la mesure a besoin de la carte graphique libre. $($d.version) est installee mais pas adoptee."
            }
            Set-Etat "Mesure de $actuelle (version actuelle)" 0 2
            $mAvant = Measure-Version (Join-Path $IaDir "llama.cpp-$actuelle")
            Set-Etat "Mesure de $($d.version) (nouvelle version)" 1 2
            $mApres = Measure-Version $dest
            $script:Etat.mesures = [ordered]@{ avant = $mAvant; apres = $mApres; modele = $Modele }
            # au moins aussi rapide (a l'erreur de mesure pres) en ecriture, pas nettement plus lent en lecture
            $ok = $mApres.tg -ge 0.97 * $mAvant.tg -and $mApres.pp -ge 0.92 * $mAvant.pp
            $txt = 'écriture {0:N1} -> {1:N1} tok/s, lecture {2:N0} -> {3:N0} tok/s' -f $mAvant.tg, $mApres.tg, $mAvant.pp, $mApres.pp
            if ($ok) {
                Set-Jonction $d.version
                $script:Etat.adoptee = $true
                $script:Etat.message = "llama.cpp $($d.version) adopté ($txt). $actuelle reste sur le disque pour revenir en arrière."
            } else {
                $script:Etat.adoptee = $false
                $script:Etat.message = "$($d.version) est plus lent ($txt) : $actuelle est gardé. La nouvelle version reste sur le disque (Libérer de la place)."
            }
            $script:Etat.statut = 'termine'
            Set-Etat 'Terminé'
            # la verification du jour est a jour
            $d.actuelle = Get-VersionActuelle; $d.verifie = (Get-Date).ToString('s'); Write-Json $Verif $d
        }
    }
} catch {
    $script:Etat.statut = 'erreur'; $script:Etat.message = $_.Exception.Message
    if ($Action -ne 'Verifier') { Set-Etat 'Erreur' }
    Write-Output "ERREUR : $($_.Exception.Message)"
    exit 1
}
