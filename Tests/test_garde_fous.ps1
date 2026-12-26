# Garde-fou de fin de réponse (verif-tests.ps1) : ce qui compte comme « Qwen a modifié des fichiers ».
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude\verif-tests.ps1') -Bibliotheque
$f = Join-Path $env:TEMP ("test-garde-fous-{0}.jsonl" -f [guid]::NewGuid().ToString('N'))
function Get-Tour([object[]]$evenements) {
    [IO.File]::WriteAllText($f, ((@(@{ type = 'user'; uuid = 'u1'; message = @{ role = 'user'; content = 'Demande' } }) + $evenements | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 8 }) -join "`n") + "`n")
    return Get-TourCourant $f
}
function New-Appel($id, $outil) { @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = $id; name = $outil; input = @{ file_path = 'x' } }) } } }
function New-Resultat($id, [bool]$erreur) { @{ type = 'user'; uuid = "r$id"; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = $id; is_error = $erreur; content = 'x' }) } } }
try {
    $t = Get-Tour @((New-Appel 'a' 'Write'), (New-Resultat 'a' $false))
    if (-not $t.modifie -or $t.id -ne 'u1') { throw 'ecriture faite : non vue' }
    $t = Get-Tour @((New-Appel 'a' 'Write'), (New-Resultat 'a' $true))
    if ($t.modifie -or $t.id -ne 'u1') { throw 'ecriture refusee : comptee comme une modification' }
    $t = Get-Tour @((New-Appel 'a' 'Write'), (New-Resultat 'a' $true), (New-Appel 'b' 'Edit'), (New-Resultat 'b' $false))
    if (-not $t.modifie) { throw 'une ecriture refusee puis une faite : non vue' }
    $t = Get-Tour @((New-Appel 'a' 'Read'), (New-Resultat 'a' $false))
    if ($t.modifie -or $t.bash) { throw 'lecture seule' }
    'garde-fous : ok'
} finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
