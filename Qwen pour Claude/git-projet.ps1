# Git automatique du Hub IA : chaque projet a ses versions, sans jamais abîmer le travail de l'utilisateur.
# Se charge avec « . git-projet.ps1 » (aucun effet) ou se lance en hook Stop de Claude Code : -Hook (JSON sur stdin).
# Tout reste sur ce PC : aucune commande ne parle à un autre dépôt.
# Pas de param() : chargé avec « . », il écraserait une variable $Hook de l'appelant.

# $script: partout : chargé par « . » depuis une fonction, une variable simple disparaîtrait avec elle (filtres inactifs)
$script:GitAutoMaxFichiers = 30000     # au-delà, ce n'est pas un projet : refus
$script:GitAutoMaxOctets = 1GB
$script:GitAutoMaxMo = 20              # un fichier plus gros n'est pas enregistré
$script:GitVersionsGardees = 100
$script:GitAttenteVerrouMs = 3000      # index.lock d'un autre programme : attendu, jamais supprimé
# mêmes motifs que JETONS dans Installateur\publier.py
$script:GitJetons = 'hf_[A-Za-z0-9]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|sk-ant-[\w-]{10,}|sk-[A-Za-z0-9]{32,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY|tskey-\w{6,}'
$script:GitEcheance = $null            # le hook pose une heure limite pour l'ensemble des commandes

# ---------------- Lancement de git ----------------
function ConvertTo-ArgumentGit([string]$a) {   # règles de Windows : \ doublés avant un guillemet et en fin
    if ($a -ne '' -and $a -notmatch '[\s"]') { return $a }
    return '"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}
function Invoke-GitP([string]$dir, [string[]]$gitArgs, [string]$index = '', [string]$entree = '', [int]$sec = 60) {
    $ms = $sec * 1000
    if ($script:GitEcheance) {
        $reste = [int]($script:GitEcheance - [datetime]::UtcNow).TotalMilliseconds
        if ($reste -le 0) { return [pscustomobject]@{ ok = $false; texte = ''; erreur = 'délai dépassé' } }
        $ms = [Math]::Min($ms, $reste)
    }
    $psi = New-Object Diagnostics.ProcessStartInfo 'git'
    # gc.auto : un ménage détaché garderait les tuyaux ouverts ; safecrlf : un fichier CRLF ne doit pas faire échouer
    $tous = @('-C', $dir, '-c', 'core.quotepath=off', '-c', 'core.safecrlf=false', '-c', 'core.fsmonitor=false',
        '-c', 'gc.auto=0', '-c', 'maintenance.auto=false', '-c', 'core.longpaths=true', '-c', 'commit.gpgsign=false') + $gitArgs
    $psi.Arguments = ($tous | ForEach-Object { ConvertTo-ArgumentGit $_ }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    # un GIT_DIR ou GIT_INDEX_FILE hérité ferait écrire ailleurs que dans le projet
    foreach ($v in @($psi.EnvironmentVariables.Keys)) { if ($v -like 'GIT_*') { $psi.EnvironmentVariables.Remove($v) } }
    $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $psi.EnvironmentVariables['GIT_OPTIONAL_LOCKS'] = '0'    # lire ne doit pas réécrire l'index de l'utilisateur
    $psi.EnvironmentVariables['GIT_EDITOR'] = 'true'
    if ($index) { $psi.EnvironmentVariables['GIT_INDEX_FILE'] = $index }
    # console en UTF-8 : .NET écrirait d'abord une marque invisible, collée au premier mot reçu par git
    if ($entree) { try { if ([Console]::InputEncoding.GetPreamble().Length) { [Console]::InputEncoding = New-Object Text.UTF8Encoding($false) } } catch {} }
    $pr = [Diagnostics.Process]::Start($psi)
    try {
        # les deux sorties lues en même temps : sinon un tuyau plein bloque tout
        $sortie = $pr.StandardOutput.ReadToEndAsync(); $erreurs = $pr.StandardError.ReadToEndAsync()
        if ($entree) {
            $octets = (New-Object Text.UTF8Encoding($false)).GetBytes($entree)
            try { $pr.StandardInput.BaseStream.Write($octets, 0, $octets.Length) } catch {}
        }
        try { $pr.StandardInput.Close() } catch {}
        if (-not $pr.WaitForExit($ms)) {
            try { & taskkill.exe /T /F /PID $pr.Id 2>&1 | Out-Null } catch {}   # git.exe est souvent un relais : tout l'arbre
            return [pscustomobject]@{ ok = $false; texte = ''; erreur = 'git n''a pas répondu à temps' }
        }
        if (-not $sortie.Wait(5000) -or -not $erreurs.Wait(5000)) { return [pscustomobject]@{ ok = $false; texte = ''; erreur = 'sortie de git incomplète' } }
        return [pscustomobject]@{ ok = ($pr.ExitCode -eq 0); texte = $sortie.Result.TrimEnd("`r", "`n"); erreur = $erreurs.Result.Trim() }
    } finally { $pr.Dispose() }
}
function Invoke-GitOk([string]$dir, [string[]]$gitArgs, [string]$index = '', [string]$entree = '') {   # échec = exception
    $r = Invoke-GitP $dir $gitArgs $index $entree
    if (-not $r.ok) { throw "git $($gitArgs -join ' ') : $($r.erreur) $($r.texte)".Trim() }
    return $r.texte
}

# ---------------- Dossiers protégés ----------------
function Get-CheminComplet([string]$dir) {   # chemin absolu, jonctions suivies (une jonction vers le Bureau reste le Bureau)
    $p = [IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($dir))
    for ($tour = 0; $tour -lt 10; $tour++) {
        $courant = $p; $change = $false
        while ($courant -and $courant -ne [IO.Path]::GetPathRoot($courant)) {
            $i = Get-Item -LiteralPath $courant -Force -ErrorAction SilentlyContinue
            if ($i -and $i.LinkType -in 'Junction', 'SymbolicLink' -and $i.Target) {
                $cible = ([string]@($i.Target)[0]) -replace '^\\\?\?\\', ''
                if (-not [IO.Path]::IsPathRooted($cible)) { $cible = Join-Path (Split-Path $courant) $cible }
                $p = [IO.Path]::GetFullPath($cible + $p.Substring($courant.Length)); $change = $true; break
            }
            $courant = [IO.Path]::GetDirectoryName($courant)
        }
        if (-not $change) { break }
    }
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    return $p
}
function Test-Dedans([string]$p, [string]$base) { return $p.StartsWith($base.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }
function Get-DossierTelechargements {
    try {
        $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    } catch {}
    return (Join-Path $env:USERPROFILE 'Downloads')
}
function Test-CheminProtege([string]$dir) {   # emplacement seul : '' si permis
    if (-not $dir) { return 'Aucun dossier.' }
    if ($dir -match '^[\\/]{2}') { return 'Dossier sur le réseau : pas de Git automatique.' }
    $p = Get-CheminComplet $dir
    if ($p -match '^\\\\') { return 'Dossier sur le réseau : pas de Git automatique.' }
    if (-not [IO.Directory]::Exists($p)) { return 'Ce dossier n''existe pas.' }
    $disque = [IO.Path]::GetPathRoot($p)
    if ($p.TrimEnd('\') -eq $disque.TrimEnd('\')) { return 'Racine d''un disque : trop large pour un projet.' }
    try { if ((New-Object IO.DriveInfo $disque).DriveType -eq 'Network') { return 'Dossier sur le réseau : pas de Git automatique.' } } catch {}
    $profil = $env:USERPROFILE
    $exacts = @($profil, (Get-DossierTelechargements), $env:OneDrive, $env:PUBLIC)
    foreach ($n in 'Desktop', 'MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos', 'CommonDesktopDirectory', 'CommonDocuments') { $exacts += [Environment]::GetFolderPath($n) }
    foreach ($n in 'Desktop', 'Documents', 'Downloads', 'Pictures', 'Music', 'Videos') { $exacts += (Join-Path $profil $n) }
    foreach ($e in $exacts) {
        if (-not $e) { continue }
        $e = [IO.Path]::GetFullPath($e).TrimEnd('\')
        if ($p -eq $e) { return "Dossier personnel ($([IO.Path]::GetFileName($e))) : choisis un sous-dossier pour ton projet." }
        if (Test-Dedans $e $p) { return 'Ce dossier contient tes dossiers personnels : trop large pour un projet.' }
    }
    if ([IO.Path]::GetDirectoryName($p) -eq [IO.Path]::GetDirectoryName($profil)) { return 'Profil d''utilisateur : pas de Git automatique.' }
    if ($env:TEMP -and (Test-Dedans $p ([IO.Path]::GetFullPath($env:TEMP)))) { return '' }
    $arbres = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData, (Join-Path $profil 'AppData'), $env:APPDATA, $env:LOCALAPPDATA)
    foreach ($a in $arbres) {
        if (-not $a) { continue }
        $a = [IO.Path]::GetFullPath($a).TrimEnd('\')
        if ($p -eq $a -or (Test-Dedans $p $a)) { return "Dossier du système ou des applications ($([IO.Path]::GetFileName($a))) : pas de Git automatique." }
    }
    return ''
}
function Get-ModeleIgnore([string]$dir) {
    $a = { param($n) Test-Path -LiteralPath (Join-Path $dir $n) }
    $noms = @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $commun = @('Thumbs.db', 'desktop.ini', '.DS_Store', '*.tmp', '*.log')
    if (& $a 'project.godot') { $propre = @('.godot/', '.import/', '*.translation', 'export_presets.cfg', 'build/') }
    elseif ((& $a 'ProjectSettings') -and (& $a 'Assets')) { $propre = @('Library/', 'Temp/', 'Obj/', 'Build/', 'Builds/', 'Logs/', 'UserSettings/', '*.csproj', '*.sln', '.vs/') }
    elseif (& $a 'package.json') { $propre = @('node_modules/', 'dist/', 'build/', '.next/', 'coverage/', '.cache/') }
    elseif (@($noms -match '\.(sln|csproj|fsproj|vbproj)$').Count) { $propre = @('bin/', 'obj/', '.vs/', '*.user', 'packages/') }
    elseif (@($noms -match '(\.py|^requirements\.txt|^pyproject\.toml)$').Count) { $propre = @('__pycache__/', '*.pyc', '.venv/', 'venv/', '.pytest_cache/', 'dist/', 'build/', '*.egg-info/') }
    else { $propre = @('node_modules/', '__pycache__/', '.venv/', 'venv/') }
    return @($propre + $commun)
}
function Test-TailleProjet([string]$dir) {   # parcours arrêté dès qu'une limite est dépassée
    $ignore = Join-Path $dir '.gitignore'
    $lignes = if (Test-Path -LiteralPath $ignore) { [IO.File]::ReadAllLines($ignore) } else { Get-ModeleIgnore $dir }
    # lecture simplifiée du .gitignore : au pire on compte trop, jamais on n'enregistre plus
    $motifs = @($lignes | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^[#!]' } | ForEach-Object {
        [pscustomobject]@{ dossier = $_.EndsWith('/'); motif = ($_.Trim('/') -replace '^\*\*/', '') } })
    $file = New-Object Collections.Generic.Queue[string]; $file.Enqueue($dir)
    $n = 0; $octets = 0L
    while ($file.Count) {
        try {
            foreach ($e in (New-Object IO.DirectoryInfo($file.Dequeue())).EnumerateFileSystemInfos()) {
                if ($e.Name -eq '.git') { continue }
                $estDossier = [bool]($e.Attributes -band [IO.FileAttributes]::Directory)
                $rel = $e.FullName.Substring($dir.TrimEnd('\').Length + 1).Replace('\', '/')
                $exclu = $false
                foreach ($m in $motifs) { if (($estDossier -or -not $m.dossier) -and ($e.Name -like $m.motif -or $rel -like $m.motif)) { $exclu = $true; break } }
                if ($exclu) { continue }
                if ($estDossier) {
                    if (-not (Test-Path -LiteralPath (Join-Path $e.FullName '.git'))) { $file.Enqueue($e.FullName) }
                    continue
                }
                $n++
                if ($e.Length -le $script:GitAutoMaxMo * 1MB) { $octets += $e.Length }
                if ($n -gt $script:GitAutoMaxFichiers) { return "Plus de $($script:GitAutoMaxFichiers) fichiers : trop gros pour le Git automatique." }
                if ($octets -gt $script:GitAutoMaxOctets) { return "Plus de $([Math]::Round($script:GitAutoMaxOctets / 1GB, 2)) Go de fichiers : trop gros pour le Git automatique." }
            }
        } catch {}   # sous-dossier interdit ou trop long : git ne le lira pas non plus
    }
    return ''
}
function Test-DossierProtege([string]$dir) {
    try {
        $r = Test-CheminProtege $dir
        if ($r) { return $r }
        return (Test-TailleProjet (Get-CheminComplet $dir))
    } catch { return "Dossier impossible à vérifier : $($_.Exception.Message)" }
}

# ---------------- Dépôt ----------------
function Find-DepotGit([string]$dir) {   # premier parent qui contient .git (dossier ou fichier)
    $p = $dir
    while ($p) {
        if (Test-Path -LiteralPath (Join-Path $p '.git')) { return $p }
        $p = [IO.Path]::GetDirectoryName($p)
    }
    return ''
}
function Get-InfoDepot([string]$dir) {
    $r = Invoke-GitP $dir @('rev-parse', '--show-toplevel', '--absolute-git-dir')
    if (-not $r.ok) { throw "Dépôt Git illisible : $($r.erreur)" }
    $l = $r.texte -split "`r?`n"
    $info = [pscustomobject]@{ racine = [IO.Path]::GetFullPath($l[0]); gitdir = [IO.Path]::GetFullPath($l[1]); gere = $false; identite = @() }
    $nom = $false; $mail = $false
    foreach ($c in ((Invoke-GitP $info.racine @('config', '--show-scope', '--get-regexp', '^(user\.name|user\.email|hub\.gere)$')).texte -split "`r?`n")) {
        if ($c -match '^local\s+hub\.gere\s+true$') { $info.gere = $true }
        elseif ($c -match '\suser\.name\s+\S') { $nom = $true }
        elseif ($c -match '\suser\.email\s+\S') { $mail = $true }
    }
    # l'identité de l'utilisateur d'abord ; la nôtre seulement pour ce qui manque
    if (-not $nom) { $info.identite += '-c', 'user.name=HUB IA' }
    if (-not $mail) { $info.identite += '-c', 'user.email=hub-ia@local' }
    return $info
}
function Invoke-SousVerrou([string]$cle, [scriptblock]$action) {   # un seul à la fois par dépôt
    $sha = [Security.Cryptography.SHA256]::Create()
    $h = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($cle.ToLowerInvariant().TrimEnd('\')))).Replace('-', '').Substring(0, 32)
    $m = New-Object Threading.Mutex($false, "Local\HubIA-Git-$h")
    $pris = $false
    try {
        try { $pris = $m.WaitOne(15000) } catch [Threading.AbandonedMutexException] { $pris = $true }
        if (-not $pris) { throw 'Un autre enregistrement de ce projet est encore en cours.' }
        return (& $action)
    } finally { if ($pris) { $m.ReleaseMutex() }; $m.Dispose() }
}
function Wait-VerrouIndex([string]$gitdir) {   # jamais supprimé : il appartient peut-être à un git au travail
    $verrou = Join-Path $gitdir 'index.lock'
    $t = [Diagnostics.Stopwatch]::StartNew()
    while (Test-Path -LiteralPath $verrou) {
        if ($t.ElapsedMilliseconds -gt $script:GitAttenteVerrouMs) { throw "Un autre programme utilise ce dépôt ($verrou). S'il n'y en a aucun, supprime ce fichier à la main." }
        Start-Sleep -Milliseconds 100
    }
}

# ---------------- Version ----------------
function Get-RaisonEcart([string]$racine, [string]$rel, [bool]$nouveau, [bool]$gere = $false) {   # '' = à enregistrer
    # le nom ne compte que pour un nouveau fichier ; taille et jetons aussi pour un suivi, dans un dépôt du Hub
    try {
        $chemin = [IO.Path]::Combine($racine, $rel.Replace('/', '\'))
        $nom = [IO.Path]::GetFileName($chemin)
        if ($nouveau) {
            if ($nom -match '(^\.env(\..+)?|\.env)$' -and $nom -notmatch '\.(example|sample|template)$') { return 'fichier de secrets (.env)' }
            if ($nom -match '\.(pem|key|pfx|p12|ppk|jks|keystore)$' -or $nom -match '^id_(rsa|dsa|ecdsa|ed25519)$') { return 'clé privée' }
        }
        if (-not [IO.File]::Exists($chemin)) { return '' }
        $fs = [IO.File]::Open($chemin, 'Open', 'Read', 'ReadWrite, Delete')
    } catch { return 'fichier illisible (ouvert par un autre programme, ou chemin trop long)' }
    try {
        if (-not $nouveau -and -not $gere) { return '' }
        if ($fs.Length -gt $script:GitAutoMaxMo * 1MB) { return "plus de $($script:GitAutoMaxMo) Mo" }
        $octets = New-Object byte[] ([int]$fs.Length)
        $lu = 0
        while ($lu -lt $octets.Length) { $k = $fs.Read($octets, $lu, $octets.Length - $lu); if ($k -le 0) { break }; $lu += $k }
        if ($lu -ge 2 -and $octets[0] -eq 0xFF -and $octets[1] -eq 0xFE) { $texte = [Text.Encoding]::Unicode.GetString($octets) }
        elseif ([Array]::IndexOf($octets, [byte]0, 0, [Math]::Min($lu, 8000)) -ge 0) { return '' }   # binaire
        else { $texte = [Text.Encoding]::GetEncoding(28591).GetString($octets) }
        if ($texte -cmatch $script:GitJetons) { return 'contient un jeton ou une clé secrète' }
        return ''
    } finally { $fs.Dispose() }
}
function Get-ListeGit([string]$racine, [string[]]$gitArgs, [string]$index) {
    return @((Invoke-GitOk $racine $gitArgs $index) -split "`0" | Where-Object { $_ })
}
function Update-IndexCopie([string]$racine, [string]$index, [string]$tete, [bool]$gere) {   # met la copie au niveau des fichiers
    $ecartes = New-Object Collections.ArrayList
    $nouveaux = New-Object Collections.ArrayList; $modifies = New-Object Collections.ArrayList
    foreach ($l in (Get-ListeGit $racine @('ls-files', '-z', '-t', '-o', '-m', '--exclude-standard') $index)) {   # « ? chemin » : nouveau
        if ($l[0] -eq '?') { [void]$nouveaux.Add($l.Substring(2)) } else { [void]$modifies.Add($l.Substring(2)) }
    }
    # préparés dans l'index mais jamais enregistrés : encore « nouveaux » pour les secrets
    $prepares = New-Object Collections.ArrayList; $changes = New-Object Collections.ArrayList
    if ($tete) {   # « A » puis chemin : ajouté ; « M » : suivi mais déjà modifié dans l'index
        $l = Get-ListeGit $racine @('diff-index', '--cached', '--name-status', '--no-renames', '-z', $tete) $index
        for ($i = 0; $i + 1 -lt $l.Count; $i += 2) { if ($l[$i] -eq 'A') { [void]$prepares.Add($l[$i + 1]) } elseif ($gere) { [void]$changes.Add($l[$i + 1]) } }
    } else { foreach ($f in (Get-ListeGit $racine @('ls-files', '-z') $index)) { [void]$prepares.Add($f) } }
    $jamais = New-Object Collections.Generic.HashSet[string]
    foreach ($f in $nouveaux) { [void]$jamais.Add($f) }
    $dansIndex = New-Object Collections.Generic.HashSet[string]
    foreach ($f in $prepares) { [void]$dansIndex.Add($f) }
    $vus = New-Object Collections.Generic.HashSet[string]
    $ajouts = New-Object Collections.ArrayList; $retraits = New-Object Collections.ArrayList; $anciens = New-Object Collections.ArrayList
    foreach ($f in @($nouveaux) + @($prepares) + @($changes) + @($modifies)) {
        if (-not $f -or -not $vus.Add($f)) { continue }
        if ($f.EndsWith('/')) { [void]$ecartes.Add([pscustomobject]@{ chemin = $f; raison = 'autre dépôt Git inclus' }); continue }
        $nouveau = $jamais.Contains($f) -or $dansIndex.Contains($f)
        $raison = Get-RaisonEcart $racine $f $nouveau $gere
        if ($raison) {
            [void]$ecartes.Add([pscustomobject]@{ chemin = $f; raison = $raison })
            if ($dansIndex.Contains($f)) { [void]$retraits.Add($f) }
            elseif (-not $nouveau -and $changes.Contains($f)) { [void]$anciens.Add($f) }   # préparé : revenir à HEAD
        } else { [void]$ajouts.Add($f) }
    }
    if ($retraits.Count) { [void](Invoke-GitOk $racine @('update-index', '--force-remove', '-z', '--stdin') $index (($retraits -join "`0") + "`0")) }
    for ($i = 0; $i -lt $anciens.Count; $i += 50) {   # par paquets : la ligne de commande est limitée
        $lot = @($anciens[$i..([Math]::Min($i + 49, $anciens.Count - 1))])
        $entrees = Invoke-GitOk $racine (@('--literal-pathspecs', 'ls-tree', '-z', '--full-tree', $tete, '--') + $lot)
        [void](Invoke-GitOk $racine @('update-index', '-z', '--index-info') $index $entrees)
    }
    if ($ajouts.Count) { [void](Invoke-GitOk $racine @('update-index', '--add', '--remove', '--replace', '-z', '--stdin') $index (($ajouts -join "`0") + "`0")) }
    return , @($ecartes)
}
function Format-MessageVersion([string]$message, [string]$session) {
    $l = @($message -split "`r?`n" | ForEach-Object { (($_ -replace '[\x00-\x1F\x7F]', ' ') -replace '\s+', ' ').Trim() } | Where-Object { $_ })
    $titre = if ($l.Count) { $l[0] -creplace $script:GitJetons, '***' } else { 'Modifications par Qwen' }
    if ($titre.Length -gt 72) {
        $n = 71; if ([char]::IsHighSurrogate($titre[$n - 1])) { $n-- }
        $titre = $titre.Substring(0, $n).TrimEnd() + [char]0x2026
    }
    $id = $session -replace '[^A-Za-z0-9._-]', ''
    if ($id) { return "$titre`n`nHub-Session: $id`n" }
    return "$titre`n"
}
function Save-VersionInterne($info, [string]$message, [bool]$premier) {   # sous le verrou du dépôt
    $r = [pscustomobject]@{ etat = 'rien'; raison = ''; commit = ''; ref = ''; fichiers = 0; ecartes = @() }
    $racine = $info.racine; $gitdir = $info.gitdir
    Wait-VerrouIndex $gitdir
    # HEAD, son arbre et sa branche en une seule commande : chaque git lancé coûte près de 0,1 s
    $h = Invoke-GitP $racine @('rev-parse', 'HEAD', 'HEAD^{tree}', '--symbolic-full-name', 'HEAD')
    $tete = ''; $arbreTete = ''; $branche = ''
    if ($h.ok) {
        $tete, $arbreTete, $branche = $h.texte -split "`r?`n"
        if ($branche -notlike 'refs/*') { $branche = '' }   # HEAD détachée
    } else { $branche = (Invoke-GitP $racine @('symbolic-ref', '-q', 'HEAD')).texte }   # dépôt sans commit
    $enCours = @('MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'BISECT_LOG', 'rebase-merge', 'rebase-apply', 'sequencer' | Where-Object { Test-Path -LiteralPath (Join-Path $gitdir $_) })
    $direct = $info.gere -and $branche -and -not $enCours.Count
    # tout se prépare dans une copie de l'index : celui de l'utilisateur ne bouge pas
    $index = Join-Path $env:TEMP ("hub-git-{0}.idx" -f [guid]::NewGuid().ToString('N'))
    $verrou = ''; $flux = $null
    try {
        $vrai = Join-Path $gitdir 'index'
        if (Test-Path -LiteralPath $vrai) { [IO.File]::Copy($vrai, $index) }   # garde les dates : seuls les changements sont relus
        elseif ($tete) { [void](Invoke-GitOk $racine @('read-tree', $tete) $index) }
        $r.ecartes = Update-IndexCopie $racine $index $tete $info.gere
        $arbre = Invoke-GitOk $racine @('write-tree') $index
        if ($direct) {
            if ($arbre -eq $arbreTete -and -not $premier) { $r.commit = $tete; return $r }
            # on tient le verrou de git pendant que la branche et l'index changent ensemble
            $verrou = Join-Path $gitdir 'index.lock'
            try { $flux = [IO.File]::Open($verrou, 'CreateNew', 'Write', 'None') } catch { $verrou = ''; throw 'Un autre programme utilise ce dépôt (index.lock).' }
            $vide = if ($premier) { @('--allow-empty') } else { @() }
            # --no-verify : un crochet ajouté plus tard (husky...) lancerait des minutes de tests à chaque réponse
            [void](Invoke-GitOk $racine ($info.identite + @('commit', '-q', '--no-verify', '--cleanup=whitespace', '-F', '-') + $vide) $index $message)
            $r.commit = Invoke-GitOk $racine @('rev-parse', 'HEAD')
            $r.ref = $branche
            if (Test-Path -LiteralPath $index) {
                $octets = [IO.File]::ReadAllBytes($index)
                $flux.Write($octets, 0, $octets.Length); $flux.Dispose(); $flux = $null
                if (Test-Path -LiteralPath $vrai) { [IO.File]::Replace($verrou, $vrai, [NullString]::Value) } else { [IO.File]::Move($verrou, $vrai) }
                $verrou = ''
            }
        } else {
            # « rien » : commit doit montrer l'état actuel (la relecture s'en sert), jamais une version dépassée
            $d = (Invoke-GitP $racine @('for-each-ref', '--format=%(objectname) %(tree)', 'refs/hub/derniere')).texte
            $der = if ($d) { $d -split ' ' } else { $null }
            if ($der -and $der[1] -eq $arbre) { $r.commit = if ($arbre -eq $arbreTete) { $tete } else { $der[0] }; return $r }
            # identique à HEAD : nouveau seulement si la dernière version partait de ce HEAD (retour en arrière)
            if ($arbre -eq $arbreTete -and (-not $der -or (Invoke-GitP $racine @('rev-parse', '-q', '--verify', "$($der[0])^")).texte -ne $tete)) { $r.commit = $tete; return $r }
            if (-not $tete -and -not $der -and -not (Invoke-GitP $racine @('ls-files') $index).texte) { return $r }
            $parent = if ($tete) { @('-p', $tete) } else { @() }
            $r.commit = Invoke-GitOk $racine ($info.identite + @('commit-tree', $arbre) + $parent + @('-F', '-')) '' $message
            $base = 'refs/hub/versions/' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
            $r.ref = $base
            for ($i = 2; (Invoke-GitP $racine @('rev-parse', '-q', '--verify', $r.ref)).ok; $i++) { $r.ref = "$base-$i" }
            [void](Invoke-GitOk $racine @('update-ref', $r.ref, $r.commit))
            $vieux = @((Invoke-GitOk $racine @('for-each-ref', '--sort=-refname', '--format=%(refname)', 'refs/hub/versions/')) -split "`r?`n" | Where-Object { $_ } | Select-Object -Skip $script:GitVersionsGardees)
            if ($vieux.Count) { [void](Invoke-GitP $racine @('update-ref', '--stdin') '' ((($vieux | ForEach-Object { "delete $_" }) -join "`n") + "`n")) }
        }
        [void](Invoke-GitOk $racine @('update-ref', 'refs/hub/derniere', $r.commit))
        $r.fichiers = [int]@((Invoke-GitOk $racine @('diff-tree', '-r', '-M', '--root', '--no-commit-id', '--name-only', $r.commit)) -split "`r?`n" | Where-Object { $_ }).Count
        $r.etat = 'enregistre'
        return $r
    } finally {
        if ($flux) { $flux.Dispose() }
        if ($verrou) { Remove-Item -LiteralPath $verrou -Force -ErrorAction SilentlyContinue }   # le nôtre seulement
        Remove-Item -LiteralPath $index, "$index.lock" -Force -ErrorAction SilentlyContinue
    }
}

function Save-VersionProjet([string]$dir, [string]$message = '', [string]$session = '') {
    $r = [pscustomobject]@{ etat = 'rien'; raison = ''; commit = ''; ref = ''; fichiers = 0; ecartes = @() }
    try {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git n''est pas installé.' }
        $p = Get-CheminComplet $dir
        if (-not [IO.Directory]::Exists($p) -or -not (Find-DepotGit $p)) { $r.raison = 'Pas de dépôt Git dans ce dossier.'; return $r }
        $info = Get-InfoDepot $p
        $refus = Test-CheminProtege $info.racine
        if ($refus) { $r.etat = 'refuse'; $r.raison = $refus; return $r }
        $texte = Format-MessageVersion $message $session
        return (Invoke-SousVerrou $info.racine { Save-VersionInterne $info $texte $false })
    } catch { $r.etat = 'erreur'; $r.raison = $_.Exception.Message; return $r }
}

function Initialize-GitProjet([string]$dir) {
    $r = [pscustomobject]@{ etat = 'erreur'; raison = ''; racine = ''; gere = $false; commit = ''; ecartes = @() }
    try {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git n''est pas installé.' }
        if (-not $dir -or $dir -match '^[\\/]{2}') { $r.etat = 'refuse'; $r.raison = Test-CheminProtege $dir; return $r }
        $p = Get-CheminComplet $dir
        if (-not [IO.Directory]::Exists($p)) { $r.etat = 'refuse'; $r.raison = 'Ce dossier n''existe pas.'; return $r }
        return (Invoke-SousVerrou $p {
            if (Find-DepotGit $p) {   # déjà dans un dépôt : on regarde, on ne touche à rien
                $info = Get-InfoDepot $p
                $r.racine = $info.racine; $r.gere = $info.gere
                $r.raison = Test-CheminProtege $info.racine
                if ($r.raison) { $r.etat = 'refuse' } else { $r.etat = 'existant' }
                return $r
            }
            $r.raison = Test-DossierProtege $p
            if ($r.raison) { $r.etat = 'refuse'; return $r }
            $ignore = Join-Path $p '.gitignore'
            $ecritIgnore = $false; $fini = $false
            try {
                if (-not (Test-Path -LiteralPath $ignore)) {
                    [IO.File]::WriteAllText($ignore, ((Get-ModeleIgnore $p) -join "`n") + "`n", (New-Object Text.UTF8Encoding($false)))
                    $ecritIgnore = $true
                }
                if (-not (Invoke-GitP $p @('init', '-q', '-b', 'main')).ok) {   # git d'avant 2.28
                    [void](Invoke-GitOk $p @('init', '-q'))
                    [void](Invoke-GitOk $p @('symbolic-ref', 'HEAD', 'refs/heads/main'))
                }
                [void](Invoke-GitOk $p @('config', '--local', 'hub.gere', 'true'))
                $info = Get-InfoDepot $p
                $v = Save-VersionInterne $info (Format-MessageVersion 'État de départ' '') $true
                [void](Invoke-GitOk $p @('update-ref', 'refs/hub/relu', $v.commit))
                $r.etat = 'cree'; $r.racine = $info.racine; $r.gere = $true; $r.commit = $v.commit; $r.ecartes = $v.ecartes
                $fini = $true
                return $r
            } finally {
                if (-not $fini) {   # pas de dépôt à moitié fait ; il n'y avait pas de .git avant nous
                    Remove-Item -LiteralPath (Join-Path $p '.git') -Recurse -Force -ErrorAction SilentlyContinue
                    if ($ecritIgnore) { Remove-Item -LiteralPath $ignore -Force -ErrorAction SilentlyContinue }
                }
            }
        })
    } catch { $r.etat = 'erreur'; $r.raison = $_.Exception.Message; return $r }
}

function Get-VersionsProjet([string]$dir, [int]$max = 50) {
    try {
        $p = Get-CheminComplet $dir
        if (-not (Find-DepotGit $p)) { return @() }
        $info = Get-InfoDepot $p
        # dépôt du Hub : toute son histoire ; dépôt de l'utilisateur : seulement nos versions, pas ses commits
        $quoi = if ($info.gere -and (Invoke-GitP $info.racine @('rev-parse', '-q', '--verify', 'HEAD')).ok) { @('--date-order', '--glob=refs/hub/versions', 'HEAD') }
                else { @('--no-walk=sorted', '--glob=refs/hub/versions') }
        $log = Invoke-GitP $info.racine (@('log', "--max-count=$max", '-M', '--name-only', '--diff-merges=first-parent',
            '--format=%x01%H%x02%cI%x02%s%x02%(trailers:key=Hub-Session,valueonly,separator=%x2C)%x02') + $quoi)
        if (-not $log.ok) { return @() }
        return @($log.texte -split [string][char]1 | Where-Object { $_ } | ForEach-Object {
            $c = $_ -split [string][char]2
            [pscustomobject]@{ commit = $c[0]; date = [datetime]::Parse($c[1]); message = $c[2]; session = $c[3].Trim()
                               fichiers = [int]@($c[4] -split "`r?`n" | Where-Object { $_ }).Count }
        })
    } catch { return @() }
}

# ---------------- Frise des versions ----------------
function Get-PartieDepot($info, [string]$dir) {   # dossier du projet dans le dépôt, '' si c'est la racine
    $p = (Get-CheminComplet $dir).TrimEnd('\'); $r = $info.racine.TrimEnd('\')
    if ($p.Length -le $r.Length) { return '' }
    return $p.Substring($r.Length + 1).Replace('\', '/')
}
# les versions du Hub, et les photos prises avant chaque session ; la plus récente d'abord
function Get-FriseProjet([string]$dir, [int]$max = 80) {
    $l = @(Get-VersionsProjet $dir $max | ForEach-Object { [pscustomobject]@{ commit = $_.commit; date = $_.date.ToString('s'); titre = $_.message.TrimStart([char]0xFEFF); fichiers = $_.fichiers
        genre = $(if ($_.message -eq 'État de départ') { 'depart' } elseif ($_.message -like 'Retour à la version*') { 'retour' } elseif ($_.message -in 'Changements faits avant ce message', 'Avant relecture', 'Avant un retour en arrière') { 'toi' } else { 'qwen' }) } })
    $info = Get-InfoDepot (Get-CheminComplet $dir)
    $r = Invoke-GitP $info.racine @('for-each-ref', '--sort=-refname', '--count=30', '--format=%(refname:lstrip=2)|%(objectname)', 'refs/qwen-photos/')
    foreach ($x in ($r.texte -split "`r?`n")) {
        if ($x -match '^(\d{8}-\d{6})\|([0-9a-f]{40,64})$') {
            $l += [pscustomobject]@{ commit = $Matches[2]; date = [datetime]::ParseExact($Matches[1], 'yyyyMMdd-HHmmss', $null).ToString('s'); titre = 'Photo avant la session'; fichiers = -1; genre = 'photo' }
        }
    }
    return @($l | Sort-Object date -Descending | Select-Object -First $max)
}
function Get-ArbreActuel($info) {   # les fichiers tels qu'ils sont, sans créer de version
    $index = Join-Path $env:TEMP ("hub-git-{0}.idx" -f [guid]::NewGuid().ToString('N'))
    try {
        $vrai = Join-Path $info.gitdir 'index'; $h = Invoke-GitP $info.racine @('rev-parse', '-q', '--verify', 'HEAD^{commit}')
        $tete = if ($h.ok) { $h.texte.Trim() } else { '' }
        if (Test-Path -LiteralPath $vrai) { [IO.File]::Copy($vrai, $index) } elseif ($tete) { [void](Invoke-GitOk $info.racine @('read-tree', $tete) $index) }
        [void](Update-IndexCopie $info.racine $index $tete $info.gere)
        return (Invoke-GitOk $info.racine @('write-tree') $index).Trim()
    } finally { Remove-Item -LiteralPath $index, "$index.lock" -Force -ErrorAction SilentlyContinue }
}
function Get-CommitFrise($info, [string]$commit) {   # seulement une version de ce projet, jamais un texte libre
    if ($commit -notmatch '^[0-9a-f]{7,64}$') { throw 'Version inconnue.' }
    $r = Invoke-GitP $info.racine @('rev-parse', '-q', '--verify', "$commit^{commit}")
    if (-not $r.ok) { throw 'Cette version n''existe plus.' }
    return $r.texte.Trim()
}
# -Avant : ce que cette version avait changé ; sinon, ce qui a changé depuis elle
function Compare-VersionProjet([string]$dir, [string]$commit, [switch]$Avant, [int]$maxCar = 600000) {
    $info = Get-InfoDepot (Get-CheminComplet $dir); $k = Get-CommitFrise $info $commit; $partie = Get-PartieDepot $info $dir
    if ($Avant) { $p = Invoke-GitP $info.racine @('rev-parse', '-q', '--verify', "$k^1"); $de = $(if ($p.ok) { $p.texte.Trim() } else { '4b825dc642cb6eb9a060e54bf8d69288fbee4904' }); $a = $k }
    else { $de = $k; $a = Get-ArbreActuel $info }
    $ou = @('--') + $(if ($partie) { @($partie) } else { @() })
    $base = @('--literal-pathspecs', 'diff', '-M', '--no-color', '--no-ext-diff', '--no-textconv')
    $noms = @((Invoke-GitOk $info.racine ($base + @('--name-status', '-z', $de, $a) + $ou)) -split "`0" | Where-Object { $_ })
    $nombres = @{}
    foreach ($x in ((Invoke-GitOk $info.racine (($base -ne '-M') + @('--no-renames', '--numstat', '-z', $de, $a) + $ou)) -split "`0")) { if ($x -match '^(\d+|-)\t(\d+|-)\t(.+)$') { $nombres[$Matches[3]] = @($Matches[1], $Matches[2]) } }
    $fichiers = @(for ($i = 0; $i -lt $noms.Count; $i++) {
        $s = $noms[$i].Substring(0, 1); $ancien = ''; if ($s -in 'R', 'C') { $ancien = $noms[++$i] }; $f = $noms[++$i]; $n = $nombres[$f]
        [pscustomobject]@{ etat = $s; chemin = $f; ancien = $ancien; plus = $(if ($n) { [string]$n[0] } else { '' }); moins = $(if ($n) { [string]$n[1] } else { '' }) } })
    $d = Invoke-GitOk $info.racine ($base + @('-U3', '--src-prefix=a/', '--dst-prefix=b/', $de, $a) + $ou)
    return [pscustomobject]@{ commit = $k; fichiers = $fichiers; coupe = $d.Length -gt $maxCar; diff = $(if ($d.Length -gt $maxCar) { $d.Substring(0, $maxCar) } else { $d }) }
}
# Tout le projet revient à cette version. L'état actuel est d'abord enregistré : le retour s'annule comme il s'est fait.
# Les fichiers que Git ne garde pas (secrets, trop gros, ignorés) ne sont jamais touchés.
function Restore-VersionProjet([string]$dir, [string]$commit) {
    $r = [pscustomobject]@{ etat = 'erreur'; raison = ''; avant = ''; fichiers = 0; rates = @() }
    try {
        $info = Get-InfoDepot (Get-CheminComplet $dir); $k = Get-CommitFrise $info $commit; $partie = Get-PartieDepot $info $dir
        $v = Save-VersionProjet $dir 'Avant un retour en arrière'
        if ($v.etat -notin 'enregistre', 'rien' -or -not $v.commit) { throw "L'état actuel n'a pas pu être gardé, rien n'est changé. $($v.raison)" }
        $r.avant = $v.commit
        $l = @((Invoke-GitOk $info.racine (@('--literal-pathspecs', 'diff', '--no-renames', '--name-status', '-z', $k, $v.commit, '--') + $(if ($partie) { @($partie) } else { @() }))) -split "`0" | Where-Object { $_ })
        $remettre = New-Object Collections.Generic.List[string]; $rates = New-Object Collections.Generic.List[string]; $retires = 0
        for ($i = 0; $i + 1 -lt $l.Count; $i += 2) {
            if ($l[$i] -ne 'A') { $remettre.Add($l[$i + 1]); continue }
            $f = [IO.Path]::Combine($info.racine, $l[$i + 1].Replace('/', '\'))
            try { if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }; $retires++ } catch { $rates.Add($l[$i + 1]) }
        }
        if ($remettre.Count) {
            $g = Invoke-GitP $info.racine @('--literal-pathspecs', 'restore', "--source=$k", '--worktree', '--pathspec-from-file=-', '--pathspec-file-nul') '' (($remettre -join "`0") + "`0")
            if (-not $g.ok) {   # un par un : un seul fichier ouvert ailleurs ne bloque pas les autres
                foreach ($f in $remettre) { if (-not (Invoke-GitP $info.racine @('--literal-pathspecs', 'restore', "--source=$k", '--worktree', '--', $f)).ok) { $rates.Add($f) } }
            }
        }
        $quand = [datetime]::Parse((Invoke-GitOk $info.racine @('show', '-s', '--format=%cI', $k)).Trim())
        [void](Save-VersionProjet $dir "Retour à la version du $($quand.ToString('dd/MM à HH:mm'))")
        $r.rates = @($rates); $r.fichiers = $remettre.Count + $retires - $rates.Count
        $r.etat = $(if ($rates.Count) { 'partiel' } else { 'fait' })
    } catch { $r.raison = $_.Exception.Message }
    return $r
}
# Repartir d'une version sans toucher au projet : une copie à côté, qui aura ses propres versions
function Copy-VersionProjet([string]$dir, [string]$commit) {
    $r = [pscustomobject]@{ etat = 'erreur'; raison = ''; dossier = '' }
    $index = Join-Path $env:TEMP ("hub-git-{0}.idx" -f [guid]::NewGuid().ToString('N'))
    try {
        $p = Get-CheminComplet $dir; $info = Get-InfoDepot $p; $k = Get-CommitFrise $info $commit; $partie = Get-PartieDepot $info $p
        $quand = [datetime]::Parse((Invoke-GitOk $info.racine @('show', '-s', '--format=%cI', $k)).Trim())
        $nom = "$p - version du $($quand.ToString('dd-MM HH\hmm'))"; $cible = $nom; for ($i = 2; Test-Path -LiteralPath $cible; $i++) { $cible = "$nom ($i)" }
        [void](Invoke-GitOk $info.racine @('read-tree', $(if ($partie) { "${k}:$partie" } else { $k })) $index)
        [void][IO.Directory]::CreateDirectory($cible)
        [void](Invoke-GitOk $info.racine @('checkout-index', '-a', '-f', "--prefix=$($cible.Replace('\', '/'))/") $index)
        $r.etat = 'fait'; $r.dossier = $cible
    } catch { $r.raison = $_.Exception.Message } finally { Remove-Item -LiteralPath $index, "$index.lock" -Force -ErrorAction SilentlyContinue }
    return $r
}

# ---------------- Hook Stop ----------------
function Get-DemandeUtilisateur([string]$transcription) {   # dernier message tapé, pas un résultat d'outil ni un rappel
    if (-not $transcription -or -not (Test-Path -LiteralPath $transcription)) { return '' }
    $fs = [IO.File]::Open($transcription, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -gt 4MB) { [void]$fs.Seek(-4MB, 'End') }
        $texte = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd()
    } finally { $fs.Dispose() }
    $lignes = $texte -split "`n"
    for ($i = $lignes.Count - 1; $i -ge 0; $i--) {
        if ($lignes[$i] -notmatch '"type"\s*:\s*"user"') { continue }
        try { $o = $lignes[$i] | ConvertFrom-Json } catch { continue }
        if ($o.type -ne 'user' -or $o.isMeta -or $o.isCompactSummary -or $o.isSidechain) { continue }
        $c = $o.message.content
        if ($c -isnot [string]) {
            if (@($c) | Where-Object { $_.type -eq 'tool_result' }) { continue }
            $c = (@($c) | Where-Object { $_.type -eq 'text' } | ForEach-Object { [string]$_.text }) -join "`n"
        }
        $c = ($c -replace '(?s)<(system-reminder|local-command-\w+|command-\w+)[^>]*>.*?</\1[^>]*>', '' -replace '</?pasted_content[^>]*>', '').Trim()
        if ($c -and $c -notmatch '^\[verif-tests\]|Stop hook feedback|^\[Request interrupted') { return $c }
    }
    return ''
}
function Invoke-HookGit {
    $script:GitEcheance = [datetime]::UtcNow.AddSeconds(18)   # 20 s en comptant le démarrage de PowerShell
    $lu = New-Object IO.StreamReader([Console]::OpenStandardInput(), (New-Object Text.UTF8Encoding($false)))
    $evt = $lu.ReadToEnd() | ConvertFrom-Json
    $dossier = [string]$evt.cwd
    if (-not $dossier) { return }
    [void](Save-VersionProjet $dossier (Get-DemandeUtilisateur ([string]$evt.transcript_path)) ([string]$evt.session_id))
}

if ($MyInvocation.InvocationName -ne '.' -and $args -contains '-Hook') {
    try { Invoke-HookGit *> $null } catch {}
    exit 0
}
