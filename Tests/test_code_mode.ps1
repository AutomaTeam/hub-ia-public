# Test autonome des preferences. Aucun changement dans le profil ou le Hub actif.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude\hub\capacites.ps1')
$base = Join-Path ([IO.Path]::GetTempPath()) ("HubCodeMode-" + [guid]::NewGuid().ToString('N'))
$AiDir = Join-Path $base 'GodotLocalAI'
$cm = Join-Path $base 'CodeMode'
$models = Join-Path $AiDir 'HuggingFace'
$one = Join-Path $models 'muse-glimmer-1.5-30b-q4_k_m\muse.gguf'
$two = Join-Path $models 'qwen4-35b-a3b-uncensored-q4_k_m\qwen.gguf'
$other = Join-Path $models 'qwen3-8b\qwen.gguf'
$pref = Join-Path $AiDir 'capacites.json'
try {
    [void][IO.Directory]::CreateDirectory((Join-Path $cm 'lib'))
    [void][IO.Directory]::CreateDirectory($models)
    if ((Get-CapacitesModele $one).codeMode) { throw 'Code Mode sans moteur' }
    [IO.File]::WriteAllText((Join-Path $cm 'lib\_quickjs.pyd'),'')
    [IO.File]::WriteAllText((Join-Path $cm 'mcp.json'),'{}')
    if (-not (Get-CapacitesModele $one).codeMode -or -not (Get-CapacitesModele $two).codeMode) {throw 'Activation'}
    if ((Get-CapacitesModele $other).codeMode) {throw 'Autre famille'}
    [IO.File]::WriteAllText((Get-CapacitesModele $one).codeOff,'')
    if ((Get-CapacitesModele $one).codeMode -or -not (Get-CapacitesModele $two).codeMode) {throw 'Isolation'}
    [IO.File]::WriteAllText($pref,'{"qwen4-35b-a3b-uncensored-q4_k_m":{"tools":false}}')
    if ((Get-CapacitesModele $two).codeMode) {throw 'Outils inactifs'}
    [IO.File]::WriteAllText($pref,'{')
    if ((Get-CapacitesModele $two).codeMode) {throw 'Configuration invalide'}
    Write-Output 'Code Mode : activation, isolation et permissions OK'
} finally {
    $dir = [IO.DirectoryInfo]::new($base)
    if ($dir.Exists -and $dir.Parent.FullName -eq ([IO.DirectoryInfo]::new([IO.Path]::GetTempPath())).FullName.TrimEnd('\') -and $dir.Name -match '^HubCodeMode-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $dir.FullName -Recurse -Force
    }
}
