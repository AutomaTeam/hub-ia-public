# Tests d'un projet : les lancer a la fin des reponses de Qwen demande un accord, une fois par projet et par commande.
# Un projet telecharge peut contenir un .qwen-tests qui lance n'importe quoi. (charge par verif-tests.ps1 et hub\tests-projet.ps1)
# Fichier : <config Qwen>\tests-approuves.json  { "<dossier>": { empreinte, commande, oui, le } } ; hors de portee de Qwen (garde-fichiers.ps1)
function Get-FichierTestsApprouves {
    return (Join-Path $(if ($env:HUB_TESTS_CONFIG) { $env:HUB_TESTS_CONFIG } elseif ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude-qwen' }) 'tests-approuves.json')
}
function Get-CleTests([string]$dossier) { return $dossier.TrimEnd('\', '/').Replace('/', '\').ToLowerInvariant() }
function Get-EmpreinteTests([string]$commande) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { return -join ($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($commande)) | ForEach-Object { $_.ToString('x2') }) } finally { $h.Dispose() }
}
function Read-TestsApprouves {
    $r = @{}; $f = Get-FichierTestsApprouves
    if (Test-Path -LiteralPath $f) { try { foreach ($p in ([IO.File]::ReadAllText($f) | ConvertFrom-Json).PSObject.Properties) { $r[$p.Name] = $p.Value } } catch { } }
    return $r
}
# 'oui', 'non' ou 'demander' ; une commande changee est redemandee
function Get-AccordTests([string]$dossier, [string]$commande) {
    $a = (Read-TestsApprouves)[(Get-CleTests $dossier)]
    if (-not $a -or [string]$a.empreinte -ne (Get-EmpreinteTests $commande)) { return 'demander' }
    return $(if ($a.oui -eq $true) { 'oui' } else { 'non' })
}
function Set-AccordTests([string]$dossier, [string]$commande, [bool]$oui) {
    $t = Read-TestsApprouves
    $t[(Get-CleTests $dossier)] = [ordered]@{ empreinte = Get-EmpreinteTests $commande; commande = $commande; oui = $oui; le = (Get-Date).ToString('s') }
    $f = Get-FichierTestsApprouves
    [IO.File]::WriteAllText("$f.tmp", ([pscustomobject]$t | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath "$f.tmp" -Destination $f -Force
}
