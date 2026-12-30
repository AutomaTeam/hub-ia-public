# Photos git du projet, avant chaque session
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
# ---------------- Photos du projet (git) ----------------
# Avant chaque session Qwen, si le dossier est suivi par git : une "photo" de tous ses fichiers (modifies et nouveaux
# compris, sauf ignores par .gitignore et fichiers non suivis de plus de $PhotoMaxMo Mo), rangee dans
# refs/qwen-photos/<date>. Sans toucher a l'index, aux branches ni aux fichiers : un commit hors branche, invisible
# dans git log. -Action Restaurer remet les fichiers dans l'etat de la photo (en prenant d'abord une photo de l'etat
# actuel, pour pouvoir annuler). Les fichiers crees apres la photo et jamais suivis par git ne sont pas supprimes.
$PhotoMaxMo = 20
$PhotosGardees = 30
function Invoke-GitPhoto([string]$dir, [string[]]$gitArgs, [string]$index = '', [string]$entree = $null) {
    $psi = New-Object Diagnostics.ProcessStartInfo 'git'
    $psi.Arguments = (@('-C', $dir, '-c', 'core.quotepath=off', '-c', 'user.name=HUB IA', '-c', 'user.email=hub-ia@local') + $gitArgs |
        ForEach-Object { if ($_ -match '[\s"]' -or $_ -eq '') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = ($null -ne $entree)
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    if ($index) { $psi.EnvironmentVariables['GIT_INDEX_FILE'] = $index }
    $pr = [Diagnostics.Process]::Start($psi)
    if ($null -ne $entree) { $w = New-Object IO.StreamWriter($pr.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false))); $w.Write($entree); $w.Close() }
    $errT = $pr.StandardError.ReadToEndAsync()
    $out = $pr.StandardOutput.ReadToEnd(); $pr.WaitForExit()
    return [pscustomobject]@{ ok = ($pr.ExitCode -eq 0); texte = $out.Trim(); erreur = $errT.Result.Trim() }
}
function Save-PhotoProjet([string]$dir, [string]$motif = 'avant session Qwen') {
    if (-not $dir -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    if ((Invoke-GitPhoto $dir @('rev-parse', '--is-inside-work-tree')).texte -ne 'true') { return $null }
    $racine = (Invoke-GitPhoto $dir @('rev-parse', '--show-toplevel')).texte
    $head = Invoke-GitPhoto $racine @('rev-parse', '--verify', '-q', 'HEAD')
    $index = Join-Path $env:TEMP ("qwen-photo-{0}.idx" -f [guid]::NewGuid().ToString('N'))
    try {
        if ($head.ok) { [void](Invoke-GitPhoto $racine @('read-tree', 'HEAD') $index) } else { [void](Invoke-GitPhoto $racine @('read-tree', '--empty') $index) }
        [void](Invoke-GitPhoto $racine @('add', '-u', '--', '.') $index)
        $nouveaux = @((Invoke-GitPhoto $racine @('ls-files', '-o', '--exclude-standard', '-z')).texte -split "`0" | Where-Object { $_ } | Where-Object {
            $f = Join-Path $racine $_; (Test-Path -LiteralPath $f -PathType Leaf) -and (Get-Item -LiteralPath $f).Length -le ($PhotoMaxMo * 1MB) })
        if ($nouveaux.Count) { [void](Invoke-GitPhoto $racine @('add', '--pathspec-from-file=-', '--pathspec-file-nul') $index (($nouveaux -join "`0") + "`0")) }
        $arbre = Invoke-GitPhoto $racine @('write-tree') $index
        if (-not $arbre.ok) { return $null }
    } finally { Remove-Item -LiteralPath $index -Force -ErrorAction SilentlyContinue }
    # meme contenu que la derniere photo : on ne la double pas
    $derniere = @(Get-PhotosProjet $racine) | Select-Object -First 1
    if ($derniere -and $derniere.arbre -eq $arbre.texte) { return @(Get-PhotosProjet $racine 1) | Select-Object -First 1 }
    $parent = if ($head.ok) { @('-p', $head.texte) } else { @() }
    $commit = Invoke-GitPhoto $racine (@('commit-tree', $arbre.texte) + $parent + @('-m', "Photo HUB IA ($motif) $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')"))
    if (-not $commit.ok) { return $null }
    $nom = Get-Date -Format 'yyyyMMdd-HHmmss'
    [void](Invoke-GitPhoto $racine @('update-ref', "refs/qwen-photos/$nom", $commit.texte))
    # les plus anciennes au-dela de $PhotosGardees sont oubliees (git les effacera a son prochain menage)
    @(Get-PhotosProjet $racine) | Select-Object -Skip $PhotosGardees | ForEach-Object { [void](Invoke-GitPhoto $racine @('update-ref', '-d', "refs/qwen-photos/$($_.nom)")) }
    return @(Get-PhotosProjet $racine 1) | Select-Object -First 1
}
function Get-PhotosProjet([string]$dir, [int]$Compter = 0) {   # -Compter n : nombre de fichiers des n plus recentes
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return @() }
    $r = Invoke-GitPhoto $dir @('for-each-ref', '--sort=-refname', '--format=%(refname:lstrip=2)|%(objectname)|%(tree)|%(contents:subject)', 'refs/qwen-photos/')
    if (-not $r.ok -or -not $r.texte) { return @() }
    $i = 0
    return @($r.texte -split "`n" | Where-Object { $_ } | ForEach-Object {
        $p = $_ -split '\|', 4
        $dt = [datetime]::ParseExact($p[0], 'yyyyMMdd-HHmmss', $null)
        [pscustomobject]@{ nom = $p[0]; commit = $p[1]; arbre = $p[2]; date = $dt.ToString('dd/MM/yyyy HH:mm:ss'); motif = $p[3]
                           fichiers = $(if ($i++ -lt $Compter) { [int]@((Invoke-GitPhoto $dir @('ls-tree', '-r', '--name-only', $p[1])).texte -split "`n" | Where-Object { $_ }).Count } else { $null }) }
    })
}
function Restore-PhotoProjet([string]$dir, [string]$nom = '') {
    $photos = @(Get-PhotosProjet $dir)
    $cible = if ($nom) { $photos | Where-Object { $_.nom -eq $nom } | Select-Object -First 1 } else { $photos | Select-Object -First 1 }
    if (-not $cible) { return @{ ok = $false; message = "Aucune photo$(if ($nom) { " '$nom'" }) pour ce dossier." } }
    $racine = (Invoke-GitPhoto $dir @('rev-parse', '--show-toplevel')).texte
    $avant = Save-PhotoProjet $racine 'avant restauration'
    # fichiers apparus depuis la photo (non suivis par git) : laisses en place, mais signales
    $dansPhoto = @{}; (Invoke-GitPhoto $racine @('ls-tree', '-r', '--name-only', $cible.commit)).texte -split "`n" | Where-Object { $_ } | ForEach-Object { $dansPhoto[$_] = $true }
    $apres = @((Invoke-GitPhoto $racine @('ls-files', '-o', '--exclude-standard', '-z')).texte -split "`0" | Where-Object { $_ -and -not $dansPhoto.ContainsKey($_) })
    $r = Invoke-GitPhoto $racine @('restore', "--source=$($cible.commit)", '--worktree', '--', '.')
    if (-not $r.ok) { return @{ ok = $false; message = "Restauration impossible : $($r.erreur)" } }
    $msg = "Fichiers remis comme sur la photo du $($cible.date)."
    if ($avant -and $avant.nom -ne $cible.nom) { $msg += " L'etat d'avant est garde dans la photo $($avant.nom) (pour annuler)." }
    if ($apres.Count) { $msg += " $($apres.Count) fichier(s) cree(s) depuis la photo, laisses en place : " + (($apres | Select-Object -First 8) -join ', ') + $(if ($apres.Count -gt 8) { '...' } else { '' }) }
    return @{ ok = $true; message = $msg; photo = $cible.nom; annulation = $(if ($avant) { $avant.nom } else { '' }); nouveaux = $apres }
}
