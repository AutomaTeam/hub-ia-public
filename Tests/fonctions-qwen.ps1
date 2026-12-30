# Texte d'une fonction de qwen-claude.ps1 ou d'un des scripts qu'il charge, pour l'essayer seule (. par les tests)
$script:ScriptsQwen = @(Get-ChildItem -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude') -Filter *.ps1 -File | ForEach-Object {
    $e = $null; $a = [Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$e); if ($e) { throw "$($_.Name) : $($e[0].Message)" }; $a })
function Get-FonctionQwen([string]$nom) {
    foreach ($a in $script:ScriptsQwen) {
        $f = $a.Find({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $nom }, $true)
        if ($f) { return $f.Extent.Text }
    }
    throw "Fonction absente : $nom"
}
