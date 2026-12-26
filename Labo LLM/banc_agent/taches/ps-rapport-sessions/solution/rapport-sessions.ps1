# Rapport sur les sessions Claude Code du HUB IA (fichiers .jsonl de .claude-qwen\projects).
# Usage : powershell -NoProfile -File rapport-sessions.ps1 -Dossier <dossier> [-Depuis 2026-12-01] [-Format Json|Texte] [-Sortie fichier]
param(
    [string]$Dossier,
    [datetime]$Depuis,
    [ValidateSet('Json', 'Texte')][string]$Format = 'Texte',
    [string]$Sortie
)
$ErrorActionPreference = 'Stop'

if (-not $Dossier -or -not (Test-Path -LiteralPath $Dossier -PathType Container)) {
    [Console]::Error.WriteLine("Dossier introuvable : $Dossier")
    exit 1
}
$inv = [Globalization.CultureInfo]::InvariantCulture
$styles = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
$limite = $null
if ($PSBoundParameters.ContainsKey('Depuis')) { $limite = [datetime]::SpecifyKind($Depuis, 'Utc') }

$sessions = New-Object System.Collections.ArrayList
$commandes = @{}
foreach ($f in Get-ChildItem -LiteralPath $Dossier -Filter *.jsonl -Recurse -File) {
    $s = [ordered]@{ fichier = $f.Name; id = $null; debut = $null; fin = $null; duree_min = 0; messages_utilisateur = 0
        messages_assistant = 0; outils = @{}; erreurs_outils = 0; lignes_invalides = 0 }
    $cmds = New-Object System.Collections.ArrayList
    foreach ($l in [IO.File]::ReadLines($f.FullName, [Text.Encoding]::UTF8)) {
        $l = $l.Trim([char]0xFEFF, ' ', "`t", "`r")
        if (-not $l) { continue }
        try { $o = $l | ConvertFrom-Json } catch { $s.lignes_invalides++; continue }
        if ($null -eq $o -or $o -isnot [pscustomobject]) { $s.lignes_invalides++; continue }
        if ($o.timestamp) {
            $t = [datetime]::MinValue
            if ([datetime]::TryParse([string]$o.timestamp, $inv, $styles, [ref]$t)) {
                if (-not $s.debut -or $t -lt $s.debut) { $s.debut = $t }
                if (-not $s.fin -or $t -gt $s.fin) { $s.fin = $t }
            }
        }
        if (-not $s.id -and $o.sessionId) { $s.id = [string]$o.sessionId }
        $contenu = @()
        if ($o.message -and $o.message.content -and $o.message.content -isnot [string]) { $contenu = @($o.message.content) }
        if ($o.type -eq 'user') {
            $resultats = @($contenu | Where-Object { $_.type -eq 'tool_result' })
            if ($resultats.Count -eq 0) { $s.messages_utilisateur++ }
            $s.erreurs_outils += @($resultats | Where-Object { $_.is_error -eq $true }).Count
        } elseif ($o.type -eq 'assistant') {
            $s.messages_assistant++
            foreach ($c in $contenu) {
                if ($c.type -ne 'tool_use') { continue }
                $n = [string]$c.name
                $s.outils[$n] = 1 + [int]$s.outils[$n]
                if ($n -eq 'Bash' -and $c.input.command) { [void]$cmds.Add((([string]$c.input.command).Trim() -replace '\s+', ' ')) }
            }
        }
    }
    if (-not $s.debut) { continue }
    if ($limite -and $s.debut -lt $limite) { continue }
    if (-not $s.id) { $s.id = $f.BaseName }
    $s.duree_min = [math]::Round(($s.fin - $s.debut).TotalMinutes, 1)
    foreach ($c in $cmds) { $commandes[$c] = 1 + [int]$commandes[$c] }
    [void]$sessions.Add($s)
}

$liste = @($sessions | Sort-Object { $_.debut })
$total = [ordered]@{ sessions = $liste.Count; duree_min = 0; outils = @{}; erreurs_outils = 0 }
foreach ($s in $liste) {
    $total.duree_min += $s.duree_min
    $total.erreurs_outils += $s.erreurs_outils
    foreach ($k in $s.outils.Keys) { $total.outils[$k] = $s.outils[$k] + [int]$total.outils[$k] }
}
$total.duree_min = [math]::Round($total.duree_min, 1)
$top = @($commandes.GetEnumerator() | Sort-Object @{ e = { $_.Value }; Descending = $true }, @{ e = { $_.Key } } |
    Select-Object -First 5 | ForEach-Object { [ordered]@{ commande = $_.Key; nombre = $_.Value } })

if ($Format -eq 'Json') {
    $sortieSessions = @($liste | ForEach-Object {
        $x = [ordered]@{}
        foreach ($k in $_.Keys) { $x[$k] = $_[$k] }
        $x.debut = $_.debut.ToString('yyyy-MM-ddTHH:mm:ssZ', $inv)
        $x.fin = $_.fin.ToString('yyyy-MM-ddTHH:mm:ssZ', $inv)
        $x
    })
    $texte = ConvertTo-Json -InputObject ([ordered]@{ sessions = $sortieSessions; total = $total; top_commandes = $top }) -Depth 8
} else {
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine("Sessions : $($total.sessions)")
    [void]$sb.AppendLine("Duree totale : $($total.duree_min) min")
    [void]$sb.AppendLine("Erreurs d'outils : $($total.erreurs_outils)")
    foreach ($k in ($total.outils.Keys | Sort-Object)) { [void]$sb.AppendLine("  $k : $($total.outils[$k])") }
    if ($top.Count) {
        [void]$sb.AppendLine('Commandes les plus lancees :')
        foreach ($c in $top) { [void]$sb.AppendLine("  $($c.nombre) x $($c.commande)") }
    }
    $texte = $sb.ToString()
}
if ($Sortie) { [IO.File]::WriteAllText($Sortie, $texte, (New-Object Text.UTF8Encoding($false))) }
else { $texte }
exit 0
