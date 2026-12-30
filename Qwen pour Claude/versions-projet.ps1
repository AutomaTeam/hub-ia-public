# Frise des versions d'un projet, pour la fenêtre du Hub (hub\versions.ps1) : une action, une ligne de JSON.
param([ValidateSet('Liste', 'Depuis', 'Contenu', 'Revenir', 'Copier')][string]$Quoi, [string]$Dossier, [string]$Commit = '')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
. (Join-Path $PSScriptRoot 'git-projet.ps1')
try {
    $r = switch ($Quoi) {
        'Liste' {
            if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git n''est pas installé.' }
            if (-not (Find-DepotGit (Get-CheminComplet $Dossier))) { throw 'Pas encore de versions ici. Elles commencent à ton premier message à Qwen dans ce dossier.' }
            [pscustomobject]@{ versions = @(Get-FriseProjet $Dossier) } }
        'Depuis' { Compare-VersionProjet $Dossier $Commit }
        'Contenu' { Compare-VersionProjet $Dossier $Commit -Avant }
        'Revenir' { Restore-VersionProjet $Dossier $Commit }
        'Copier' { Copy-VersionProjet $Dossier $Commit }
    }
    $r | Add-Member -NotePropertyName demande -NotePropertyValue "$Quoi $Commit" -Force   # la fenêtre reconnaît la réponse à sa dernière question
    $r | ConvertTo-Json -Depth 5 -Compress
} catch { @{ erreur = $_.Exception.Message; demande = "$Quoi $Commit" } | ConvertTo-Json -Compress }
