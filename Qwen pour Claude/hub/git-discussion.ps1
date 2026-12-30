# Git automatique et relecture, vus depuis la discussion : ce que le Hub annonce, et les actions des cartes de constats.
# Le travail lui-meme est fait par les hooks de Claude Code (git-auto.ps1) et par qwen-claude.ps1 -Action Relire.
# (charge par qwen-lanceur.ps1, dans son etendue)

function Get-EtatGitChat {
    $c = $script:Chat
    if (-not $c -or [string]$c.SessionId -notmatch '^[A-Za-z0-9-]{4,80}$') { return $null }
    $f = Join-Path $QwenConfigDir "git-projet\$($c.SessionId).json"
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { return [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { return $null }
}
# Au debut d'une reponse : dit une seule fois par discussion que Git a ete cree, ou pourquoi il ne l'est pas
function Show-DebutGitChat {
    $c = $script:Chat
    if ($c.GitAnnonce -eq $c.SessionId) { return }
    $e = Get-EtatGitChat; if (-not $e) { return }
    $c.GitAnnonce = $c.SessionId
    if (-not $e.nouveau) { return }
    if ($e.etat -eq 'cree') {
        [void](Add-Note "Git est maintenant actif dans ce dossier. L'état de départ est enregistré, et chaque réponse qui change des fichiers deviendra une version. Tout reste sur ce PC." '#Menthe')
    } elseif ($e.etat -in 'refuse', 'erreur') {
        [void](Add-Note "Pas de versions Git ici. $($e.raison)" '#Ambre')
    }
    Show-EcartesGit $e.ecartes
}
function Show-EcartesGit($ecartes) {
    # chaque fichier n'est signale qu'une fois par discussion
    $c = $script:Chat; if (-not $c.GitEcartes -or $c.GitEcartesDe -ne $c.SessionId) { $c.GitEcartes = @{}; $c.GitEcartesDe = $c.SessionId }
    $l = @($ecartes | Where-Object { $_ -and $_.chemin -and -not $c.GitEcartes["$($_.chemin)|$($_.raison)"] }); if (-not $l.Count) { return }
    foreach ($x in $l) { $c.GitEcartes["$($x.chemin)|$($x.raison)"] = $true }
    $noms = @($l | Select-Object -First 4 | ForEach-Object { "$($_.chemin) ($($_.raison))" }) -join ', '
    [void](Add-Note "Laissé hors des versions Git : $noms$(if ($l.Count -gt 4) { " et $($l.Count - 4) autres" })." '#Ambre')
}
# A la fin d'une reponse : complete la ligne « terminé en ... »
function Get-NoteVersionGit {
    $c = $script:Chat; $e = Get-EtatGitChat
    if (-not $e -or -not $e.version -or $c.GitVersion -eq $e.heure) { return '' }
    $c.GitVersion = $e.heure
    Show-EcartesGit $e.version.ecartes
    if ($e.version.etat -eq 'erreur') { return "  ·  version Git non enregistrée : $($e.version.raison)" }
    if ($e.version.etat -ne 'enregistre') { return '' }
    $n = [int]$e.version.fichiers
    return "  ·  version Git enregistrée ($n fichier$(if ($n -gt 1) { 's' }))"
}

# ---------- actions des cartes de constats (constats.ps1) ----------
function Invoke-CorrectionConstats([object[]]$constats) {
    $c = $script:Chat
    if ($c.Occupe -or $c.EnAttente) { return }
    if ($c.Ui.CSaisie.Text.Trim() -or @($c.Images).Count -or @($c.Fichiers).Count) {
        [void](Add-Note 'Envoie ou efface d''abord ton brouillon, puis clique de nouveau sur « Corriger ».' '#Ambre'); return
    }
    $c.Ui.CSaisie.Text = Get-MessageCorrection $constats $(if ($c.RelecteurClaude) { 'claude' } else { 'qwen' })
    $c.SuiteRelecture = $true   # la reponse qui corrige ne relance pas une relecture automatique (pas de boucle)
    Send-MessageChat
}
function Set-ConstatIgnoreChat($constat, [bool]$ignore) {
    . (Join-Path (Split-Path $HubDir) 'relecture\relecture.ps1')
    if ($ignore) { Add-ConstatIgnore $script:Chat.Dossier $constat } else { Remove-ConstatIgnore $script:Chat.Dossier ([string]$constat.id) }
}
# Montre le passage, en lecture seule. Le chemin vient du modele : jamais ouvert par Windows (un .py ou .cmd se lancerait),
# et jamais hors du projet.
function Open-ConstatChat($constat) {
    # chemins relatifs a la racine du depot, qui peut etre au-dessus du dossier ouvert
    $base = [IO.Path]::GetFullPath($script:Chat.Dossier).TrimEnd('\'); $p = $base
    while ($p) { if (Test-Path -LiteralPath (Join-Path $p '.git')) { $base = $p; break }; $p = [IO.Path]::GetDirectoryName($p) }
    $base = $base.TrimEnd('\') + '\'
    try { $f = [IO.Path]::GetFullPath((Join-Path $base ([string]$constat.fichier).Replace('/', '\'))) } catch { return }
    if (-not $f.StartsWith($base, 'OrdinalIgnoreCase') -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { Show-Toast 'Ce fichier n''existe plus dans le projet.' 'Jaune'; return }
    if ((Get-Item -LiteralPath $f).Length -gt 5MB) { Show-Toast 'Ce fichier est trop gros pour être montré ici.' 'Jaune'; return }
    $l = [IO.File]::ReadAllLines($f); $n = [Math]::Max(1, [Math]::Min([int]$constat.ligne, $l.Count))
    $de = [Math]::Max(1, $n - 25); $a = [Math]::Min($l.Count, $n + 40)
    $t = for ($i = $de; $i -le $a; $i++) { '{0} {1,5}  {2}' -f $(if ($i -eq [int]$constat.ligne) { '>' } else { ' ' }), $i, $l[$i - 1] }
    Show-Texte "$($constat.fichier), ligne $n" ("$($constat.titre)`n$($constat.probleme)`n`n" + (@($t) -join "`n"))
}
