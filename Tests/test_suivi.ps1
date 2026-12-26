# Suivi des modifications (hub\suivi.cs), sans le Hub : photos, comparaisons, contenu, remise en etat. Dossier invente.
param([string]$Travail = (Join-Path $env:TEMP ("hub-suivi-" + [guid]::NewGuid().ToString('N').Substring(0, 8))))
$ErrorActionPreference = 'Stop'
$racine = if ($env:HUB_RACINE) { $env:HUB_RACINE } else { Split-Path $PSScriptRoot -Parent }
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, Microsoft.VisualBasic
Add-Type -Namespace EssaiSuivi -Name Natif -MemberDefinition ([IO.File]::ReadAllText((Join-Path $racine 'Qwen pour Claude\hub\suivi.cs'))) -ReferencedAssemblies Microsoft.VisualBasic
$script:n = 0
function Verifier([bool]$ok, [string]$quoi) { $script:n++; if (-not $ok) { throw "ECHEC : $quoi" } }
function Attendre($t) { if (-not $t.Wait(60000)) { throw 'trop long' }; return $t.Result }
$u8 = New-Object Text.UTF8Encoding($false)
function Ecrire([string]$rel, [string]$texte) { $p = Join-Path $d $rel; [void][IO.Directory]::CreateDirectory((Split-Path $p)); [IO.File]::WriteAllText($p, $texte, $u8) }
$d = Join-Path $Travail 'Projet été'; $m = Join-Path $Travail 'Suivi'
[void][IO.Directory]::CreateDirectory($d)
$git = (Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $git) { 'Git absent : essai non fait'; exit 0 }
try {
    Ecrire 'notes.txt' "un`r`ndeux`r`ntrois`r`nquatre`r`ncinq`r`n"
    Ecrire 'à renommer.txt' ("ligne à garder`n" * 20)
    Ecrire 'à supprimer.md' "# Fini`n"
    Ecrire 'sous dossier\code.py' "def total(a, b):`n    return a - b`n"
    Ecrire 'node_modules\x\index.js' 'ignore'
    Ecrire 'journal.log' 'ignore aussi'
    Ecrire '.gitignore' "*.log`n"
    [IO.File]::WriteAllBytes((Join-Path $d 'données.bin'), [byte[]](0, 1, 2, 3, 0, 255))
    [IO.File]::WriteAllBytes((Join-Path $d 'ancien.txt'), [Text.Encoding]::GetEncoding(1252).GetBytes("été`n"))
    $gros = New-Object byte[] (11MB); [IO.File]::WriteAllBytes((Join-Path $d 'film.mp4'), $gros)
    # un depot git dans le dossier : suivi aussi, sans rien ecrire dans son .git
    Ecrire 'depot\a.txt' "a`n"
    & $git -C (Join-Path $d 'depot') init -q
    $avantGit = (Get-ChildItem (Join-Path $d 'depot\.git') -Recurse -File -Force | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" }) -join ';'

    $s = New-Object EssaiSuivi.Natif+SuiviDossier($d, $m, $git, '', '')
    $avant = $s.Photo()
    $p1 = Attendre $avant
    $rien = Attendre ($s.ComparerActuel($avant))
    Verifier ($rien.Fichiers.Count -eq 0) 'aucun changement : liste vide'

    Ecrire 'notes.txt' "un`r`ndeux et demi`r`ntrois`r`nquatre`r`ncinq`r`nsix`r`n"
    Move-Item -LiteralPath (Join-Path $d 'à renommer.txt') (Join-Path $d 'sous dossier\renommé.txt')
    Remove-Item -LiteralPath (Join-Path $d 'à supprimer.md')
    Ecrire 'sous dossier\code.py' "def total(a, b):`n    return a + b`n"
    Ecrire 'nouveau.html' "<p>bonjour</p>`n"
    Ecrire 'journal.log' 'change mais ignore'
    Ecrire 'depot\a.txt' "a`nb`n"
    [IO.File]::WriteAllBytes((Join-Path $d 'données.bin'), [byte[]](0, 9, 9))
    [IO.File]::WriteAllBytes((Join-Path $d 'ancien.txt'), [Text.Encoding]::GetEncoding(1252).GetBytes("été à la mer`n"))
    $gros[5] = 1; [IO.File]::WriteAllBytes((Join-Path $d 'film.mp4'), $gros); (Get-Item -LiteralPath (Join-Path $d 'film.mp4')).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(3)

    $c = Attendre ($s.ComparerActuel($avant))
    $f = @{}; foreach ($x in $c.Fichiers) { $f[$x.Chemin] = $x }
    $attendus = 'notes.txt', 'sous dossier/renommé.txt', 'à supprimer.md', 'sous dossier/code.py', 'nouveau.html', 'depot/a.txt', 'données.bin', 'ancien.txt', 'film.mp4'
    Verifier ((($f.Keys | Sort-Object) -join '|') -eq (($attendus | Sort-Object) -join '|')) ("fichiers trouves : " + ($f.Keys -join ', '))
    Verifier ($f['notes.txt'].Etat -eq 'M' -and $f['notes.txt'].Plus -eq 2 -and $f['notes.txt'].Moins -eq 1) 'compte des lignes'
    Verifier ($f['sous dossier/renommé.txt'].Etat -eq 'R' -and $f['sous dossier/renommé.txt'].Ancien -eq 'à renommer.txt') 'renommage reconnu'
    Verifier ($f['à supprimer.md'].Etat -eq 'D' -and $f['nouveau.html'].Etat -eq 'A') 'cree et supprime'
    Verifier ($f['depot/a.txt'].Etat -eq 'M' -and $f['depot/a.txt'].Plus -eq 1) 'depot inclus'
    Verifier ($f['film.mp4'].Lourd -and $f['film.mp4'].Etat -eq 'M') 'gros fichier signale'
    $apresGit = (Get-ChildItem (Join-Path $d 'depot\.git') -Recurse -File -Force | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" }) -join ';'
    Verifier ($avantGit -eq $apresGit -and -not (Test-Path (Join-Path $d '.git'))) 'rien ecrit dans le projet'

    $v = Attendre ($s.Voir($c.Avant, $c.Apres, $f['notes.txt']))
    Verifier ($v.Genre -eq 'texte' -and (($v.Lignes | ForEach-Object { $_.Genre }) -join '') -eq ' -+   +') ("lignes : " + (($v.Lignes | ForEach-Object { $_.Genre }) -join ''))
    $l = @($v.Lignes | Where-Object { $_.Genre -eq '+' })[0]
    Verifier ($l.Debut -eq 'deux' -and $l.Milieu -eq ' et demi' -and $l.NumApres -eq '2') 'partie changee de la ligne'
    Verifier ($v.TexteApres -like "un`ndeux et demi*") 'texte complet'
    $v = Attendre ($s.Voir($c.Avant, $c.Apres, $f['ancien.txt']))
    Verifier ($v.TexteApres -eq "été à la mer`n") 'ancien codage Windows'
    $v = Attendre ($s.Voir($c.Avant, $c.Apres, $f['données.bin'])); Verifier ($v.Genre -eq 'message') 'binaire'
    $v = Attendre ($s.Voir($c.Avant, $c.Apres, $f['film.mp4'])); Verifier ($v.Genre -eq 'message') 'gros fichier'
    $v = Attendre ($s.Voir($c.Avant, $c.Apres, $f['sous dossier/renommé.txt'])); Verifier ($v.Lignes.Count -eq 0 -and $v.Message -like 'Même contenu*') 'renomme sans changement'

    # annuler, puis annuler l'annulation, au caractere pres
    $avantAnnul = [IO.File]::ReadAllText((Join-Path $d 'notes.txt'))
    $secours = Attendre ($s.Etablir($c.Avant, $f['notes.txt']))
    Verifier ([IO.File]::ReadAllText((Join-Path $d 'notes.txt')) -ceq "un`r`ndeux`r`ntrois`r`nquatre`r`ncinq`r`n") 'annuler rend le fichier exact'
    [void](Attendre ($s.Etablir($secours, $f['notes.txt'])))
    Verifier ([IO.File]::ReadAllText((Join-Path $d 'notes.txt')) -ceq $avantAnnul) 'retablir rend le fichier exact'
    [void](Attendre ($s.Etablir($c.Avant, $f['à supprimer.md']))); Verifier (Test-Path -LiteralPath (Join-Path $d 'à supprimer.md')) 'fichier supprime revenu'
    [void](Attendre ($s.Etablir($c.Avant, $f['sous dossier/renommé.txt'])))
    Verifier ((Test-Path -LiteralPath (Join-Path $d 'à renommer.txt')) -and -not (Test-Path -LiteralPath (Join-Path $d 'sous dossier\renommé.txt'))) 'renommage annule'
    [void](Attendre ($s.Etablir($c.Avant, $f['depot/a.txt']))); Verifier ([IO.File]::ReadAllText((Join-Path $d 'depot\a.txt')) -eq "a`n") 'depot inclus remis'
    $refus = $false; try { [void](Attendre ($s.Etablir($c.Avant, $f['film.mp4']))) } catch { $refus = $true }; Verifier $refus 'gros fichier : refus clair'

    # Hub ferme pendant une photo : le verrou oublie par git ne bloque pas la suite
    $mag = (Get-ChildItem $m -Directory -Filter *.git | Where-Object { [IO.File]::ReadAllText((Join-Path $_.FullName 'dossier.txt')) -eq $d }).FullName
    Verifier ($s.DejaVu) 'dossier deja vu'
    [IO.File]::WriteAllText((Join-Path $mag 'index.lock'), ''); Ecrire 'apres.txt' "x`n"; $etat = $s.Photo(); [void](Attendre $etat); Ecrire 'apres.txt' "x`ny`n"
    $c3 = Attendre ($s.ComparerActuel($etat)); Verifier ($c3.Fichiers.Count -eq 1 -and $c3.Fichiers[0].Nom -eq 'apres.txt') 'verrou oublie'

    # derniere ligne sans saut de ligne : ajouter une ligne ensuite n'en change qu'une
    Ecrire 'liste.txt' "lait`npain"; $etat = $s.Photo(); [void](Attendre $etat); Ecrire 'liste.txt' "lait`npain`nsel"
    $c4 = Attendre ($s.ComparerActuel($etat)); $v = Attendre ($s.Voir($c4.Avant, $c4.Apres, $c4.Fichiers[0]))
    Verifier ((($v.Lignes | ForEach-Object { $_.Genre }) -join '') -eq '  +') 'fin de fichier sans saut de ligne'

    # une ancienne comparaison se relit sans le dossier actuel
    $c2 = Attendre ($s.ComparerPhotos($c.Avant, $c.Apres)); Verifier ($c2.Fichiers.Count -eq $c.Fichiers.Count) 'comparaison relue'
    # menage : un dossier oublie depuis longtemps part, un recent reste
    [IO.File]::SetLastWriteTimeUtc((Join-Path $mag 'dossier.txt'), [datetime]::UtcNow.AddDays(-60)); [EssaiSuivi.Natif+SuiviDossier]::Menage($m, 45, 5000)
    for ($i = 0; $i -lt 100 -and (Test-Path $mag); $i++) { Start-Sleep -Milliseconds 100 }
    Verifier (-not (Test-Path $mag) -and @(Get-ChildItem $m -Directory -Filter *.git).Count -eq 1) 'menage'
    "Suivi des modifications : $($script:n) controles reussis"
} finally {
    if (-not $PSBoundParameters.ContainsKey('Travail') -and (Test-Path $Travail)) {
        Get-ChildItem $Travail -Recurse -File -Force | ForEach-Object { $_.Attributes = 'Normal' }
        Remove-Item -LiteralPath $Travail -Recurse -Force
    }
}
