# Vérifie les deux modes sans modifier le Hub, le serveur ou les droits généraux.
$ErrorActionPreference='Stop'
$hub = Split-Path $PSScriptRoot
. (Join-Path $hub 'Qwen pour Claude\hub\delegation.ps1')
. (Join-Path $hub 'Qwen pour Claude\hub\telemetrie.ps1')
$dir = Join-Path ([IO.Path]::GetTempPath()) ('HubMiniTest-' + [guid]::NewGuid().ToString('N'))
$ai = Join-Path $dir 'GodotLocalAI'
try {
    $ok = @{tools=$true; codeMode=$true}
    if ((Get-DelegationHub $ok $ai).active) { throw 'Activation sans modèle' }
    foreach ($path in 'llama.cpp\llama-completion.exe','HuggingFace\godot-qwen2.5-coder-3b-q4_k_m\qwen2.5-coder-3b-instruct.Q4_K_M.gguf') {
        $p = Join-Path $ai $path
        [void][IO.Directory]::CreateDirectory((Split-Path $p))
        [IO.File]::WriteAllText($p,'')
    }
    $a=Get-DelegationHub $ok $ai
    if (-not $a.auto -or ($a.args -join ' ') -ne '--allowedTools mcp__codemode__mini_agents' -or $a.instruction -notmatch 'Proactively') { throw 'Mode automatique' }
    foreach ($c in @(@{tools=$false; codeMode=$true},@{tools=$true; codeMode=$false})) {
        $off=Get-DelegationHub $c $ai
        if ($off.auto -or $off.active -or $off.args.Count -or $off.instruction) { throw 'Outils désactivés' }
    }
    if ($a.fond) { throw 'Agent de fond sans son modèle' }
    $gros = Join-Path $ai 'HuggingFace\qwen3-coder-30b-a3b-q4_k_m\Qwen3-Coder-30B-A3B-Instruct-Q4_K_M.gguf'
    [void][IO.Directory]::CreateDirectory((Split-Path $gros))
    [IO.File]::WriteAllText($gros,'')
    $f=Get-DelegationHub $ok $ai
    if (-not $f.fond -or ($f.args -join ' ') -ne '--allowedTools mcp__codemode__mini_agents,mcp__codemode__agent_fond' -or $f.instruction -notmatch 'agent_fond') { throw 'Agent de fond' }
    if ((Get-DelegationHub @{tools=$false; codeMode=$true} $ai).fond) { throw 'Agent de fond sans outils' }
    [void][IO.Directory]::CreateDirectory((Join-Path $dir 'MiniAgents\Renfort'))
    [IO.File]::WriteAllText((Join-Path $dir 'MiniAgents\Renfort\off'),'1')
    if ((Get-DelegationHub $ok $ai).fond) { throw 'Agent de fond désactivé' }
    [void][IO.Directory]::CreateDirectory((Join-Path $dir 'MiniAgents'))
    [IO.File]::WriteAllText((Join-Path $dir 'MiniAgents\auto.off'),'manual')
    $manual=Get-DelegationHub $ok $ai
    if ($manual.auto -or -not $manual.active -or $manual.args.Count -or $manual.instruction -notmatch 'explicitly') { throw 'Mode manuel' }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $i=0
    foreach ($phase in 'done','error','queued','expired','invalid') {
        $i++
        $row = @{kind='job';role='plan';phase=$phase;stamp=$now;owner=0;created=$now}
        if ($phase -eq 'expired') { $row.phase='done';$row.stamp=$now-86401 }
        $json = if ($phase -eq 'invalid') { 'xx' } else { $row | ConvertTo-Json }
        [IO.File]::WriteAllText((Join-Path $dir ('job-' + "$i"*32 + '.json')), $json)
    }
    $results = @(Read-SignauxAgents $dir)
    if ($results.Count -ne 2) { throw 'Gestion des activités expirées' }
    Write-Output 'OK : modes, permissions et activités.'
} finally {
    $tmp = [IO.DirectoryInfo]::new($dir)
    if ($tmp.Exists -and $tmp.Parent.FullName -eq ([IO.DirectoryInfo]::new([IO.Path]::GetTempPath())).FullName.TrimEnd('\') -and $tmp.Name -match '^HubMiniTest-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}

