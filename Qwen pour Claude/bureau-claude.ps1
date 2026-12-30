# Claude Desktop branche sur Qwen, et mode leger de Claude Code
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
function Set-ClaudeToQwen {
    New-Item -Path $RegPath -Force | Out-Null
    $models = '[{"name":"' + $ModelId + '","labelOverride":"' + $ModelLabel + '"}]'
    $values = [ordered]@{
        inferenceProvider          = 'gateway'
        inferenceCredentialKind    = 'static'
        inferenceGatewayBaseUrl    = $BaseUrl
        inferenceGatewayApiKey     = 'local'
        inferenceGatewayAuthScheme = 'bearer'
        inferenceModels            = $models
    }
    foreach ($k in $values.Keys) { New-ItemProperty -Path $RegPath -Name $k -Value $values[$k] -PropertyType String -Force | Out-Null }
    New-ItemProperty -Path $RegPath -Name 'modelDiscoveryEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $RegPath -Name 'inferenceStreamIdleTimeoutSec' -Value 1800 -PropertyType DWord -Force | Out-Null
    Say "Claude Desktop est configure pour utiliser Qwen local." Green
}

# valeurs posees par Set-ClaudeToQwen : seules celles-ci sont retirees (les autres strategies Claude restent intactes)
$QwenRegValues = @('inferenceProvider', 'inferenceCredentialKind', 'inferenceGatewayBaseUrl', 'inferenceGatewayApiKey',
                   'inferenceGatewayAuthScheme', 'inferenceModels', 'modelDiscoveryEnabled', 'inferenceStreamIdleTimeoutSec')

function Set-ClaudeToAnthropic {
    if (-not (Test-Path $RegPath)) { Say "Claude Desktop n'etait pas branche sur Qwen." Green; return }
    foreach ($name in $QwenRegValues) { Remove-ItemProperty -Path $RegPath -Name $name -ErrorAction SilentlyContinue }
    $key = Get-Item $RegPath
    if ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0) { Remove-Item -Path $RegPath -Force }
    Say "Configuration Qwen retiree de Claude Desktop." Green
}

function Read-CcSettings {
    if (Test-Path $CcSettings) {
        $raw = [IO.File]::ReadAllText($CcSettings)
        if ($raw.Trim()) { return ($raw | ConvertFrom-Json) }
    }
    return [pscustomobject]@{}
}

function Write-CcSettings($obj) {
    $json = $obj | ConvertTo-Json -Depth 30
    [IO.File]::WriteAllText($CcSettings, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-LeanState {
    $st = [pscustomobject]@{ added = @(); env = [pscustomobject]@{}; keys = [pscustomobject]@{} }
    if (Test-Path $LeanState) {
        $old = Get-Content $LeanState -Raw | ConvertFrom-Json
        if ($old.PSObject.Properties['added']) { $st.added = @($old.added) }
        if ($old.PSObject.Properties['env'])   { $st.env = $old.env }
        if ($old.PSObject.Properties['keys'])  { $st.keys = $old.keys }
    }
    return $st
}

# Pose $valeurs dans $obj ; note dans $trace la valeur d'origine (absente ou non) de chaque nom la 1re fois.
function Set-Tracked($obj, $valeurs, $trace) {
    $n = 0
    foreach ($k in $valeurs.Keys) {
        $cur = $obj.PSObject.Properties[$k]
        if (-not $trace.PSObject.Properties[$k]) {
            $trace | Add-Member $k ([pscustomobject]@{ had = [bool]$cur; value = $(if ($cur) { $cur.Value } else { $null }) })
        }
        if (-not $cur -or $cur.Value -ne $valeurs[$k]) { $obj | Add-Member $k $valeurs[$k] -Force; $n++ }
    }
    return $n
}

# Remet chaque nom de $trace a sa valeur d'origine (ou le retire s'il n'existait pas).
function Restore-Tracked($obj, $trace) {
    foreach ($p in $trace.PSObject.Properties) {
        if ($p.Value.had) { $obj | Add-Member $p.Name $p.Value.value -Force }
        else { $obj.PSObject.Properties.Remove($p.Name) }
    }
}

function Enable-LeanMode {
    $s = Read-CcSettings
    $st = Read-LeanState
    if (-not $s.PSObject.Properties['permissions']) { $s | Add-Member permissions ([pscustomobject]@{}) }
    if (-not $s.permissions.PSObject.Properties['deny']) { $s.permissions | Add-Member deny @() }
    $deny = @($s.permissions.deny)
    $added = @($LeanDeny | Where-Object { $deny -notcontains $_ })
    if ($added.Count -gt 0) { $s.permissions.deny = @($deny + $added) }
    if (-not $s.PSObject.Properties['env']) { $s | Add-Member env ([pscustomobject]@{}) }
    $nEnv = Set-Tracked $s.env $LeanEnv $st.env
    $nKeys = Set-Tracked $s $LeanKeys $st.keys
    if ($added.Count + $nEnv + $nKeys -gt 0) {
        # copie de securite des reglages d'origine, seulement a la 1re activation (pas d'un etat deja "leger")
        if (-not (Test-Path $LeanState)) { Copy-Item $CcSettings "$CcSettings.avant-mode-leger" -Force -ErrorAction SilentlyContinue }
        Write-CcSettings $s
    }
    # garde la trace de tout ce que ce script a pose (y compris lors d'un Connect precedent)
    $st.added = @((@($st.added) + $added) | Where-Object { $_ } | Select-Object -Unique)
    [IO.File]::WriteAllText($LeanState, ($st | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Say "Mode leger actif : $($LeanDeny.Count) outils/MCP masques, $($LeanEnv.Count) variables et $($LeanKeys.Count) reglages pour Qwen ($($added.Count + $nEnv + $nKeys) changements)." Green
}

function Disable-LeanMode {
    if (-not (Test-Path $LeanState)) { Say "Mode leger deja inactif." Green; return }
    $st = Read-LeanState
    $mine = @($st.added)
    $s = Read-CcSettings
    if ($s.PSObject.Properties['permissions'] -and $s.permissions.PSObject.Properties['deny']) {
        $rest = @($s.permissions.deny | Where-Object { $mine -notcontains $_ })
        if ($rest.Count -gt 0) { $s.permissions.deny = $rest } else { $s.permissions.PSObject.Properties.Remove('deny') }
        if (@($s.permissions.PSObject.Properties).Count -eq 0) { $s.PSObject.Properties.Remove('permissions') }
    }
    # recree le bloc env s'il a ete supprime entre-temps, pour y remettre les valeurs d'origine de l'utilisateur
    if (-not $s.PSObject.Properties['env']) { $s | Add-Member env ([pscustomobject]@{}) }
    Restore-Tracked $s.env $st.env
    if (@($s.env.PSObject.Properties).Count -eq 0) { $s.PSObject.Properties.Remove('env') }
    Restore-Tracked $s $st.keys
    Write-CcSettings $s
    Remove-Item $LeanState -Force
    Say "Mode leger retire : tous les outils et reglages d'origine sont revenus." Green
}
