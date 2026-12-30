# Ce que le relecteur du Hub recevrait pour ce changement : consigne et texte de chaque lot, en JSON.
param([string]$Dossier, [string]$Base, [string]$Tete)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
. (Join-Path $PSScriptRoot '..\..\Qwen pour Claude\relecture\relecture.ps1')
$p = Get-PlanRelecture $Dossier $Base $Tete; $n = 0; $lots = @($p.lots)
@{ niveau = $p.niveau; lots = @(foreach ($l in $lots) { $n++; @{ texte = $l.texte; consigne = (Get-ConsigneRelecture $p.quoi $p.niveau $p.controles @() $n $lots.Count) } }) } | ConvertTo-Json -Depth 5 -Compress
