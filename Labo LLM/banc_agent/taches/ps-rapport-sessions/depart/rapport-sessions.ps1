# Rapport sur les sessions Claude Code du HUB IA (fichiers .jsonl de .claude-qwen\projects).
# Usage : powershell -NoProfile -File rapport-sessions.ps1 -Dossier <dossier> [-Depuis 2026-12-01] [-Format Json|Texte] [-Sortie fichier]
param(
    [string]$Dossier,
    [datetime]$Depuis,
    [ValidateSet('Json', 'Texte')][string]$Format = 'Texte',
    [string]$Sortie
)

$sessions = @()
foreach ($f in Get-ChildItem $Dossier -Filter *.jsonl | Sort-Object Name) {
    $lignes = Get-Content $f.FullName
    $s = @{ fichier = $f.Name; id = $f.BaseName; outils = @{}; messages_utilisateur = 0; messages_assistant = 0; erreurs_outils = 0 }
    foreach ($l in $lignes) {
        $o = $l | ConvertFrom-Json
        if (-not $s.debut) { $s.debut = $o.timestamp }
        $s.fin = $o.timestamp
        if ($o.type -eq 'user') { $s.messages_utilisateur++ }
        if ($o.type -eq 'assistant') {
            $s.messages_assistant++
            $c = $o.message.content[0]
            if ($c.type -eq 'tool_use') { $s.outils[$c.name] = 1 + $s.outils[$c.name] }
        }
    }
    $s.duree_min = ([datetime]$s.fin - [datetime]$s.debut).TotalMinutes
    $sessions += $s
}

$total = @{ sessions = $sessions.Count; duree_min = 0; outils = @{} }
foreach ($s in $sessions) {
    $total.duree_min += $s.duree_min
    foreach ($k in $s.outils.Keys) { $total.outils[$k] = $s.outils[$k] + $total.outils[$k] }
}
$rapport = @{ sessions = $sessions; total = $total }

if ($Format -eq 'Json') { $texte = $rapport | ConvertTo-Json }
else {
    $texte = "Sessions : $($total.sessions)`nDuree totale : $([math]::Round($total.duree_min)) min`n"
    foreach ($k in $total.outils.Keys) { $texte += "  $k : $($total.outils[$k])`n" }
}
if ($Sortie) { $texte | Out-File $Sortie } else { $texte }
