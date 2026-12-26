# Statistiques d'utilisation de Qwen (7 derniers jours), pour la carte « Utilisation » de l'onglet Serveur Qwen du hub.
# Lit les conversations de Claude Code sur Qwen (%USERPROFILE%\.claude-qwen\projects\*\*.jsonl) et ecrit un JSON
# sur la sortie standard : jetons ecrits et lus par jour, nombre de demandes, temps de reponse, compactages, projets.
# Lance en arriere-plan par le hub (hub\graphiques.ps1, Start-Cache). Ne modifie rien.
param([int]$Jours = 7)
$ErrorActionPreference = 'Stop'
$racine = Join-Path $env:USERPROFILE '.claude-qwen\projects'
$debut = (Get-Date).Date.AddDays(-($Jours - 1))
$parJour = [ordered]@{}
for ($i = 0; $i -lt $Jours; $i++) { $parJour[$debut.AddDays($i).ToString('yyyy-MM-dd')] = @{ sortie = 0; entree = 0; demandes = 0 } }
$projets = @{}; $durees = New-Object Collections.Generic.List[double]
$compactages = 0; $reponses = 0
$rxId = [regex]'"message":\{[^{]*?"id":"([^"]+)"'
$rxTs = [regex]'"timestamp":"([^"]+)"'
$rxOut = [regex]'"output_tokens":(\d+)'
$rxIn = [regex]'"input_tokens":(\d+)'
$rxCwd = [regex]'"cwd":"((?:[^"\\]|\\.)*)"'
foreach ($f in @(Get-ChildItem -LiteralPath $racine -Filter '*.jsonl' -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $debut })) {
    $vus = @{}; $cwd = ''; $demande = $null; $derniere = $null
    foreach ($l in [IO.File]::ReadLines($f.FullName, [Text.Encoding]::UTF8)) {
        if ($l.Contains('"compact_boundary"')) { $m = $rxTs.Match($l); if ($m.Success -and [datetime]$m.Groups[1].Value -ge $debut) { $compactages++ }; continue }
        $assistant = $l.Contains('"type":"assistant"'); $user = $l.Contains('"type":"user"')
        if (-not ($assistant -or $user) -or $l.Contains('"isSidechain":true')) { continue }
        $m = $rxTs.Match($l); if (-not $m.Success) { continue }
        $t = ([datetime]$m.Groups[1].Value).ToLocalTime()
        if (-not $cwd) { $c = $rxCwd.Match($l); if ($c.Success) { $cwd = [regex]::Unescape($c.Groups[1].Value) } }
        if ($user) {
            # vraie demande (pas un resultat d'outil ni un message interne) : la precedente se termine a la derniere reponse
            if ($l.Contains('"tool_result"') -or $l.Contains('"isMeta":true') -or $l.Contains('"isCompactSummary":true')) { continue }
            if ($demande -and $derniere -and $derniere -gt $demande) { $durees.Add(($derniere - $demande).TotalSeconds) }
            $demande = $t; $derniere = $null
            if ($t -ge $debut) { $k = $t.ToString('yyyy-MM-dd'); if ($parJour.Contains($k)) { $parJour[$k].demandes++ } }
            continue
        }
        $derniere = $t
        if ($t -lt $debut) { continue }
        # une reponse du modele est ecrite en plusieurs lignes (un bloc par ligne), avec le meme id et le meme usage
        $id = $rxId.Match($l); $cle = if ($id.Success) { $id.Groups[1].Value } else { [string]$l.GetHashCode() }
        if ($vus.ContainsKey($cle)) { continue }
        $vus[$cle] = $true
        $o = $rxOut.Match($l); $n = $rxIn.Match($l)
        $sortie = if ($o.Success) { [int64]$o.Groups[1].Value } else { 0 }
        $entree = if ($n.Success) { [int64]$n.Groups[1].Value } else { 0 }
        $k = $t.ToString('yyyy-MM-dd')
        if ($parJour.Contains($k)) { $parJour[$k].sortie += $sortie; $parJour[$k].entree += $entree }
        $reponses++
        $nom = if ($cwd) { Split-Path $cwd -Leaf } else { '?' }
        if ($nom -match '^projet-(chat|test)$|scratchpad') { $nom = '(essais)' }
        $projets[$nom] = [int64]$projets[$nom] + $sortie
    }
    if ($demande -and $derniere -and $derniere -gt $demande) { $durees.Add(($derniere - $demande).TotalSeconds) }
}
$tri = @($durees | Sort-Object)
$med = if ($tri.Count) { $tri[[int][Math]::Floor($tri.Count / 2)] } else { $null }
[pscustomobject]@{
    jours = @($parJour.Keys | ForEach-Object { [pscustomobject]@{ date = $_; sortie = $parJour[$_].sortie; entree = $parJour[$_].entree; demandes = $parJour[$_].demandes } })
    reponses = $reponses; compactages = $compactages; demandes = $tri.Count; dureeMediane = $med
    projets = @($projets.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [pscustomobject]@{ nom = $_.Key; sortie = $_.Value } })
} | ConvertTo-Json -Depth 4 -Compress
