# Session du relecteur : lancement de Claude Code en lecture seule
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
# ---------------- Relecteur ----------------
# -Action Relire (bouton "Relire" et relecture automatique de la fenetre de conversation du hub) : une 2e session
# Claude Code sur Qwen, a contexte NEUF et en lecture seule (Read, Grep, Glob), relit les changements git du dossier
# et ecrit son rapport (Markdown) dans -Sortie. Pourquoi : essai du 17/12/2026 (VIDEOTHEQUE, 1 h 50) :
# l'auteur avait laisse 7 bugs (3 de securite, noms differents entre front et serveur...) qu'il ne voyait plus.
$RelectureMaxCar = 180000     # ~50 000 jetons de changements au plus (lecture ~2 min a 500 tok/s)
$RelectureDir = Join-Path $QwenConfigDir 'relectures'

# Claude Code (flux JSON) pour le relecteur : renvoie l'id de session, le texte du resultat, le nombre d'outils appeles.
# Arrete au bout de $limiteSec (le texte est alors vide : l'appelant reprend la session pour obtenir le rapport).
function Invoke-ClaudeRelecture($d, [string[]]$claudeArgs, [string]$dir, [string]$entree, [int]$limiteSec) {
    $all = @($claudeArgs) + @('--output-format', 'stream-json', '--verbose')
    $psi = New-Object Diagnostics.ProcessStartInfo $d.exe
    $psi.Arguments = ($all | ForEach-Object { $x = [string]$_; if ($x -and $x -notmatch '[\s"]') { $x } else { '"' + ($x -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' } }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.WorkingDirectory = $dir
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -match '^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)') { $psi.EnvironmentVariables.Remove($k) } }
    foreach ($k in $d.env.Keys) { $psi.EnvironmentVariables[$k] = [string]$d.env[$k] }
    $pr = [Diagnostics.Process]::Start($psi)
    $errT = $pr.StandardError.ReadToEndAsync()
    $w = New-Object IO.StreamWriter($pr.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false)))
    if ($entree) { $w.Write($entree) }
    $w.Close()
    $res = [ordered]@{ sid = ''; texte = ''; tours = 0; erreur = '' }
    $limite = (Get-Date).AddSeconds($limiteSec)
    $lecture = $null
    while ($true) {
        if (-not $lecture) { $lecture = $pr.StandardOutput.ReadLineAsync() }
        if (-not $lecture.Wait(1000)) {
            if ((Get-Date) -gt $limite) { & taskkill.exe /PID $pr.Id /T /F 2>$null | Out-Null; $res.erreur = 'limite de temps atteinte'; break }
            continue
        }
        $l = $lecture.Result; $lecture = $null
        if ($null -eq $l) { break }
        try { $o = $l | ConvertFrom-Json } catch { continue }
        switch ([string]$o.type) {
            'system' { if ($o.subtype -eq 'init' -and $o.session_id) { $res.sid = [string]$o.session_id } }
            'assistant' { foreach ($x in @($o.message.content)) { if ($x.type -eq 'tool_use') { $res.tours++ } } }
            'result' { if ($o.subtype -eq 'success' -and -not $o.is_error) { $res.texte = ([string]$o.result).Trim() } else { $res.erreur = "$($o.subtype) $($o.result)".Trim() } }
        }
    }
    if (-not $pr.HasExited) { [void]$pr.WaitForExit(5000) }
    if (-not $res.texte -and -not $res.erreur) { $res.erreur = (($errT.Result -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 4) -join ' ') }
    return [pscustomobject]$res
}

function Invoke-GitTexte([string]$dir, [string[]]$gitArgs) {
    $psi = New-Object Diagnostics.ProcessStartInfo 'git'
    $psi.Arguments = (@('-C', $dir, '-c', 'core.quotepath=off') + $gitArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $pr = [Diagnostics.Process]::Start($psi)
    $errT = $pr.StandardError.ReadToEndAsync()
    $out = $pr.StandardOutput.ReadToEnd(); $pr.WaitForExit(); [void]$errT.Result
    return [pscustomobject]@{ ok = ($pr.ExitCode -eq 0); texte = $out }
}
