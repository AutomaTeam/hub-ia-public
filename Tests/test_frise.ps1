# Frise des versions (git-projet.ps1, versions-projet.ps1) : dépôts temporaires réels. powershell -File Tests\test_frise.ps1
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch {}
$qwen = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude'
. (Join-Path $qwen 'git-projet.ps1')
function Assert($cond, [string]$quoi) { if (-not $cond) { throw "ECHEC : $quoi" } }
function Ecrire([string]$f, [string]$t) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($f)); [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false))) }
function Lire([string]$f) { if ([IO.File]::Exists($f)) { [IO.File]::ReadAllText($f) } else { $null } }
function Outil([string]$quoi, [string]$d, [string]$commit) {
    $a = @('-Quoi', $quoi, '-Dossier', $d); if ($commit) { $a += '-Commit', $commit }
    $t = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $qwen 'versions-projet.ps1') @a
    return ($t -join "`n") | ConvertFrom-Json
}
$T = Join-Path $env:TEMP ("frise é {0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8)); $garde = @{ HOME = $env:HOME; DIR = $env:GIT_DIR }
try {
    $env:HOME = Join-Path $T 'maison'; Ecrire "$env:HOME\.gitconfig" "[core]`n`tautocrlf = false`n"; $env:GIT_DIR = $null
    $d = Join-Path $T 'Mon projet été'
    Ecrire "$d\app.py" "a = 1`nb = 2`n"; Ecrire "$d\à garder.txt" "un`n"
    [void](Initialize-GitProjet $d)
    [void](Save-VersionProjet $d 'État de départ')
    Ecrire "$d\app.py" "a = 1`nb = 3`n"; Ecrire "$d\dossier\nouveau.py" "x = 1`n"
    $v = Save-VersionProjet $d 'Ajoute le calcul'; Assert ($v.etat -eq 'enregistre') "version : $($v.etat) $($v.raison)"
    Ecrire "$d\app.py" "a = 1`nb = 4`n"; Remove-Item -LiteralPath "$d\à garder.txt"; Ecrire "$d\après.py" "z`n"; Ecrire "$d\.env" "CLE=secrete`n"

    $l = @((Outil 'Liste' $d).versions)
    Assert ($l.Count -ge 2 -and $l[0].titre -eq 'Ajoute le calcul' -and $l[0].genre -eq 'qwen' -and $l[0].fichiers -eq 2 -and $l[-1].genre -eq 'depart') "liste : $($l | ConvertTo-Json -Compress)"
    # comparer : ce qui a changé depuis, sans créer de version, fichiers non enregistrés compris
    $avant = Lire "$d\.git\index"
    $c = Outil 'Depuis' $d $l[0].commit
    $e = @{}; foreach ($f in $c.fichiers) { $e[$f.chemin] = $f.etat }
    Assert ($e['app.py'] -eq 'M' -and $e['à garder.txt'] -eq 'D' -and $e['après.py'] -eq 'A' -and -not $e.ContainsKey('.env')) "depuis : $($c | ConvertTo-Json -Compress)"
    Assert ($c.diff.Contains("-b = 3`n+b = 4") -and $c.diff -notmatch 'secrete') 'lignes changées'
    Assert (@((Outil 'Liste' $d).versions).Count -eq $l.Count -and (Lire "$d\.git\index") -eq $avant) 'comparer ne crée rien'
    $c = Outil 'Contenu' $d $l[0].commit
    Assert (@($c.fichiers).Count -eq 2 -and $c.diff.Contains("-b = 2`n+b = 3") -and $c.fichiers[0].plus -eq '1') "contenu : $($c | ConvertTo-Json -Compress)"
    $c = Outil 'Contenu' $d $l[-1].commit; Assert (@($c.fichiers).Count -eq 3) "contenu de la première version : $($c | ConvertTo-Json -Compress)"
    foreach ($mauvais in '--output=x', 'HEAD', ('0' * 40)) { Assert ((Outil 'Depuis' $d $mauvais).erreur) "version refusée : $mauvais" }

    # revenir : tout le projet, l'état actuel gardé, les secrets jamais touchés
    $r = Outil 'Revenir' $d $l[0].commit
    Assert ($r.etat -eq 'fait' -and $r.fichiers -eq 3) "retour : $($r | ConvertTo-Json -Compress)"
    Assert ((Lire "$d\app.py") -eq "a = 1`nb = 3`n" -and (Lire "$d\à garder.txt") -eq "un`n" -and -not (Test-Path -LiteralPath "$d\après.py") -and (Lire "$d\.env") -eq "CLE=secrete`n") 'fichiers remis'
    $n = @((Outil 'Liste' $d).versions); $g = @($n | Where-Object { $_.commit -eq $r.avant })
    Assert ($n[0].genre -eq 'retour' -and $g.Count -eq 1) "frise après retour : $($n | ConvertTo-Json -Compress)"
    # et on peut changer d'avis
    $r2 = Outil 'Revenir' $d $r.avant
    Assert ($r2.etat -eq 'fait' -and (Lire "$d\app.py") -eq "a = 1`nb = 4`n" -and (Lire "$d\après.py") -eq "z`n" -and -not (Test-Path -LiteralPath "$d\à garder.txt")) 'retour annulé'
    # un fichier tenu par un autre programme : les autres sont remis, et on le dit
    $tenu = [IO.File]::Open("$d\après.py", 'Open', 'Read', 'Read')
    try { $r = Outil 'Revenir' $d $l[0].commit } finally { $tenu.Dispose() }
    Assert ($r.etat -eq 'partiel' -and @($r.rates) -contains 'après.py' -and (Lire "$d\app.py") -eq "a = 1`nb = 3`n") "fichier tenu : $($r | ConvertTo-Json -Compress)"

    # repartir d'une version : copie à côté, projet intact
    $r = Outil 'Copier' $d $l[-1].commit
    Assert ($r.etat -eq 'fait' -and (Lire "$($r.dossier)\app.py") -eq "a = 1`nb = 2`n" -and (Lire "$($r.dossier)\à garder.txt") -eq "un`n" -and -not (Test-Path -LiteralPath "$($r.dossier)\.git")) "copie : $($r | ConvertTo-Json -Compress)"
    Assert ((Outil 'Copier' $d $l[-1].commit).dossier -ne $r.dossier -and (Lire "$d\app.py") -eq "a = 1`nb = 3`n") 'deuxième copie, projet intact'

    # projet dans un sous-dossier d'un dépôt : rien n'est touché au-dessus
    $h = Join-Path $T 'depot'; Ecrire "$h\haut.txt" "1`n"; Ecrire "$h\sous\a.txt" "1`n"
    foreach ($a in @('init', '-q'), @('add', '-A'), @('-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-qm', 'base')) { [void](Invoke-GitOk $h $a) }
    $k = (Invoke-GitOk $h @('rev-parse', 'HEAD')).Trim()
    Ecrire "$h\haut.txt" "2`n"; Ecrire "$h\sous\a.txt" "2`n"
    $c = Outil 'Depuis' "$h\sous" $k; Assert (@($c.fichiers).Count -eq 1 -and $c.fichiers[0].chemin -eq 'sous/a.txt') "sous-dossier : $($c | ConvertTo-Json -Compress)"
    $r = Outil 'Revenir' "$h\sous" $k; Assert ($r.etat -eq 'fait' -and (Lire "$h\sous\a.txt") -eq "1`n" -and (Lire "$h\haut.txt") -eq "2`n") "retour en sous-dossier : $($r | ConvertTo-Json -Compress)"
    $vide = Join-Path $T 'vide'; Ecrire "$vide\x.txt" 'x'; Assert ((Outil 'Liste' $vide).erreur -match 'Pas encore') 'dossier sans versions'
    'OK : liste, comparaison, retour, retour du retour, copie, sous-dossier'
} finally { $env:HOME = $garde.HOME; $env:GIT_DIR = $garde.DIR; Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue }
