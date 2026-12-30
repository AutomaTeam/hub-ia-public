# Git automatique, de bout en bout : les hooks réels (git-auto.ps1 avant un message, verif-tests.ps1 à la fin d'une réponse),
# dans un dossier et une configuration temporaires. Aucun modèle.
$ErrorActionPreference = 'Stop'
$hub = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude'
$dir = Join-Path $env:TEMP ('HubGitAuto-' + [guid]::NewGuid().ToString('N'))
$projet = Join-Path $dir 'Projet été'; $config = Join-Path $dir 'config'
foreach ($d in $projet, $config) { [void][IO.Directory]::CreateDirectory($d) }
$garde = @{}; foreach ($k in 'CLAUDE_CONFIG_DIR', 'HUB_GIT_AUTO', 'TEMP', 'TMP') { $garde[$k] = [Environment]::GetEnvironmentVariable($k) }
$u8 = New-Object Text.UTF8Encoding($false)
function Lancer([string]$script, $evt) {
    $psi = New-Object Diagnostics.ProcessStartInfo 'powershell.exe'
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$hub\$script`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
    $psi.StandardOutputEncoding = $u8
    $p = [Diagnostics.Process]::Start($psi)
    $o = $u8.GetBytes(($evt | ConvertTo-Json -Compress)); $p.StandardInput.BaseStream.Write($o, 0, $o.Length); $p.StandardInput.Close()
    $s = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
    if ($p.ExitCode) { throw "$script : code $($p.ExitCode)" }
    return $s
}
function Etat([string]$id) { [IO.File]::ReadAllText("$config\git-projet\$id.json") | ConvertFrom-Json }
function Git { $ErrorActionPreference = 'Continue'; $r = @(& git.exe -C $projet -c core.quotepath=off @args 2>$null) -join "`n"; return $r }
[Console]::OutputEncoding = $u8
try {
    $env:CLAUDE_CONFIG_DIR = $config; Remove-Item Env:HUB_GIT_AUTO -ErrorAction SilentlyContinue
    $evt = @{ session_id = 'aaaa-1111'; cwd = $projet; prompt = "Ajoute l'été`net le reste" }
    [IO.File]::WriteAllText("$projet\notes.txt", "un`n")
    # désactivé : rien
    $env:HUB_GIT_AUTO = '0'; [void](Lancer 'git-auto.ps1' $evt)
    if ((Test-Path "$projet\.git") -or (Test-Path "$config\git-projet")) { throw 'HUB_GIT_AUTO=0 ignoré' }
    Remove-Item Env:HUB_GIT_AUTO
    # 1er message : dépôt créé, rien sur la sortie (elle serait ajoutée au message)
    $t = [Diagnostics.Stopwatch]::StartNew(); $s = Lancer 'git-auto.ps1' $evt; $creation = $t.Elapsed.TotalSeconds
    if ($s) { throw "Sortie du hook : $s" }
    $e = Etat 'aaaa-1111'
    if ($e.etat -ne 'cree' -or -not $e.nouveau -or (Git rev-list --count HEAD) -ne '1') { throw "Création : $($e | ConvertTo-Json -Compress)" }
    # l'utilisateur change un fichier, puis écrit : sa version est à part de celle de Qwen
    [IO.File]::WriteAllText("$projet\notes.txt", "deux`n")
    $t.Restart(); [void](Lancer 'git-auto.ps1' $evt); $message = $t.Elapsed.TotalSeconds
    if ((Git log -1 --format=%s) -ne 'Changements faits avant ce message') { throw "Changements de l'utilisateur : $(Git log -1 --format=%s)" }
    # réponse de Qwen, avec sa transcription : renvoyé une fois aux cas limites (pas de version), puis fini (une version)
    [IO.File]::WriteAllText("$projet\notes.txt", "trois`n")
    $tr = "$dir\transcription.jsonl"
    [IO.File]::WriteAllText($tr, ((@(@{ type = 'user'; uuid = 'u1'; message = @{ content = 'x' } }, @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 'o'; name = 'Edit' }) } }) | ForEach-Object { $_ | ConvertTo-Json -Depth 6 -Compress }) -join "`n") + "`n")
    $env:TEMP = $dir; $env:TMP = $dir
    $fin = @{ session_id = 'aaaa-1111'; cwd = $projet; transcript_path = $tr }
    if ((Lancer 'verif-tests.ps1' $fin) -notmatch '"block"' -or (Git log -1 --format=%s) -ne 'Changements faits avant ce message') { throw 'Version enregistrée avant la fin du travail' }
    if (Lancer 'verif-tests.ps1' $fin) { throw 'Fin refusée' }
    if ((Git log -1 --format=%s) -ne "Ajoute l'été" -or (Git show HEAD:notes.txt) -ne 'trois' -or (Git log -1 --format=%B) -notmatch 'Hub-Session: aaaa-1111') { throw "Version de la réponse : $(Git log -1 --format=%B)" }
    $e = Etat 'aaaa-1111'
    if ($e.version.etat -ne 'enregistre' -or $e.version.fichiers -ne 1 -or $e.version.commit -ne (Git rev-parse HEAD)) { throw 'État de la version' }
    # dossier protégé : refus clair, aucun dépôt
    $evt.cwd = [Environment]::GetFolderPath('Windows'); $evt.session_id = 'bbbb-2222'; [void](Lancer 'git-auto.ps1' $evt)
    $e = Etat 'bbbb-2222'
    if ($e.etat -ne 'refuse' -or -not $e.raison -or (Test-Path "$($evt.cwd)\.git")) { throw 'Dossier protégé' }
    # entrée illisible : jamais bloquant
    [void](Lancer 'git-auto.ps1' 'abime')
    'OK : dépôt créé en {0:N1} s, message suivant {1:N1} s, une version par réponse, dossier protégé refusé.' -f $creation, $message
} finally {
    foreach ($k in $garde.Keys) { [Environment]::SetEnvironmentVariable($k, $garde[$k]) }
    if ((Split-Path $dir -Leaf) -match '^HubGitAuto-[a-f0-9]{32}$') { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
