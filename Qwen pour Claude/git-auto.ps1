# Git automatique des discussions avec Qwen (hook UserPromptSubmit de Claude Code, branche par qwen-claude.ps1).
# Avant que Qwen ne lise un message : le dossier recoit un depot Git s'il n'en a pas (jamais le Bureau, Documents ou un disque
# entier : voir git-projet.ps1), et ce que l'utilisateur a change lui-meme depuis la derniere fois devient une version a part.
# Apres la reponse, verif-tests.ps1 appelle Save-FinReponseGit : une version par reponse, avec la demande comme titre.
# Marche partout ou Claude Code est lance par le Hub : fenetre, terminal et telephone. HUB_GIT_AUTO=0 : desactive (bancs d'essai).
# L'etat est ecrit dans <config>\git-projet\<session>.json : la fenetre du Hub le lit pour dire ce qui a ete fait.
param([switch]$Bibliotheque)
. (Join-Path $PSScriptRoot 'git-projet.ps1')

function Get-FicEtatGit([string]$session) {
    $sid = $session -replace '[^\w-]', ''; if (-not $sid) { return '' }
    $base = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude-qwen' }
    return Join-Path $base "git-projet\$sid.json"
}
function Read-EtatGit([string]$session) {
    $f = Get-FicEtatGit $session
    if (-not $f -or -not (Test-Path -LiteralPath $f)) { return $null }
    try { return [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { return $null }
}
function Write-EtatGit([string]$session, $etat) {
    $f = Get-FicEtatGit $session; if (-not $f) { return }
    $d = Split-Path $f -Parent; [void][IO.Directory]::CreateDirectory($d)
    $tmp = "$f.$PID.tmp"
    [IO.File]::WriteAllText($tmp, ([pscustomobject]$etat | ConvertTo-Json -Depth 5 -Compress), (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $f -Force
    Get-ChildItem -LiteralPath $d -Filter '*.json' -File | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } | Remove-Item -Force -ErrorAction SilentlyContinue
}
function Start-MessageGit($evt) {
    if ($env:HUB_GIT_AUTO -eq '0' -or -not $evt.cwd) { return }
    $dossier = [string]$evt.cwd; $session = [string]$evt.session_id
    $script:GitEcheance = [datetime]::UtcNow.AddSeconds(100)   # le hook a 120 s
    $r = Initialize-GitProjet $dossier
    # nouveau : le Hub ne l'annonce qu'une fois par discussion
    $avant = Read-EtatGit $session
    $etat = [ordered]@{ etat = $r.etat; raison = [string]$r.raison; gere = [bool]$r.gere; ecartes = @($r.ecartes); demande = [string]$evt.prompt
                        nouveau = (-not $avant -or $avant.etat -ne $r.etat); version = $null; heure = (Get-Date -Format s) }
    if ($r.etat -eq 'existant') { [void](Save-VersionProjet $dossier 'Changements faits avant ce message' $session) }
    Write-EtatGit $session $etat
}
function Save-FinReponseGit($evt) {
    if ($env:HUB_GIT_AUTO -eq '0' -or -not $evt.cwd) { return }
    $session = [string]$evt.session_id; $e = Read-EtatGit $session
    if ($e -and $e.etat -notin 'cree', 'existant') { return }
    $script:GitEcheance = [datetime]::UtcNow.AddSeconds(45)    # apres les tests du projet (240 s au plus), dans les 330 s du hook
    $v = Save-VersionProjet ([string]$evt.cwd) $(if ($e) { [string]$e.demande } else { '' }) $session
    if (-not $e) { $e = [pscustomobject]@{ etat = 'existant'; raison = ''; gere = $false; ecartes = @(); demande = ''; nouveau = $false; version = $null; heure = '' } }
    $e.version = [ordered]@{ etat = $v.etat; raison = [string]$v.raison; commit = [string]$v.commit; fichiers = [int]$v.fichiers; ecartes = @($v.ecartes) }
    $e.heure = (Get-Date -Format s)
    Write-EtatGit $session $e
}
if ($Bibliotheque -or $MyInvocation.InvocationName -eq '.') { return }
try {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
    Start-MessageGit ([Console]::In.ReadToEnd() | ConvertFrom-Json)
} catch { }   # un probleme de Git ne doit jamais bloquer un message
exit 0
