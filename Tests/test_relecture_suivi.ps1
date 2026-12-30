# Windows PowerShell 5.1. Deux conversations d'un même projet hors Git, sans contacter de modèle.
$ErrorActionPreference = 'Stop'
$root = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude'
$travail = Join-Path $env:TEMP ('HubRelectureSuivi-' + [guid]::NewGuid().ToString('N'))
$projet = Join-Path $travail 'Projet été'
$DonneesHub = Join-Path $travail 'Données'
$suivi = Join-Path $DonneesHub 'Suivi'
$tours = Join-Path $suivi 'tours'
$RelectureDir = Join-Path $travail 'rapports'
$Sortie = Join-Path $travail 'resultat.md'
$RelectureMaxCar = 180000
$RelectureMinutes = 1
$Dossier = $projet
$Action = 'Relire'
$lieu = Get-Location
try {
    foreach ($rep in $projet, $tours, "$travail\hub", "$projet\inclus") { [void][IO.Directory]::CreateDirectory($rep) }
    Copy-Item -LiteralPath "$root\hub\suivi.cs" -Destination "$travail\hub"
    # Isoler les fonctions du lanceur pour ne jamais démarrer le vrai serveur.
    . (Join-Path $PSScriptRoot 'fonctions-qwen.ps1')
    $source = foreach ($nom in 'Invoke-GitTexte','Get-TourRelecture','Get-DiffSuiviRelecture','Get-ChangementsARelire','Get-TravailRelecture','Invoke-TravailRelecture','Write-ReglagesRelecture','Start-Relecture','Save-Relecture') {
        Get-FonctionQwen $nom
    }
    $source | Set-Content -LiteralPath "$travail\fonctions.ps1" -Encoding UTF8
    . "$root\git-projet.ps1"
    . "$root\relecture\relecture.ps1"
    $QwenConfigDir = Join-Path $travail 'config'
    . "$travail\fonctions.ps1"
    function Read-Prefs { @{ reflexion = 4096 } }
    function Set-Modele {}
    function Set-Contexte {}
    function Get-ContexteChoisi { 131072 }
    function Get-DemarrageEnCours { $false }
    function Test-ServeurAJour { $true }
    function Start-ClaudeTerminal { @{args=@('--tools','Write','--name','faux'); env=[ordered]@{}} }
    function Invoke-ClaudeRelecture($d,$options,$dir,$entree,$limite) {
        if ($options -contains 'Write' -or $options -notcontains 'Read,Grep,Glob') { throw 'Outils de relecture' }
        $script:diff = $entree
        return @{texte='```json {"constats":[{"titre":"Rapport témoin","gravite":"mineur","fichier":"notes.txt","ligne":1,"probleme":"p","correction":"c","sur":true}]} ```';tours=0}
    }
    function Say($texte) { $script:note = $texte }
    $SessionId = 'vide'
    Start-Relecture
    if ($note -notmatch 'HUB_RIEN_A_RELIRE' -or (Test-Path $Sortie)) { throw 'Historique vide' }
    $git = (Get-Command git.exe).Source
    & $git -C "$projet\inclus" init -q
    $s = New-Object 'HubRelire.Natif+SuiviDossier' $projet, $suivi, $git, '', ''
    [IO.File]::WriteAllText("$projet\notes.txt","avant A`n")
    [IO.File]::WriteAllText("$projet\inclus\été.txt","texte`n")
    $p1 = $s.Photo().Result
    [IO.File]::WriteAllText("$projet\notes.txt","après A`n")
    [IO.File]::WriteAllText("$projet\inclus\été.txt","texte modifié`n")
    $p2 = $s.Photo().Result
    [IO.File]::WriteAllText("$projet\notes.txt","après B`n")
    $p3 = $s.Photo().Result
    function Tour($a,$b,$date) { @{ dossier=$projet; tours=@(@{avant=$a;apres=$b;heure=$date}) } | ConvertTo-Json -Depth 4 }
    $date1='2026-03-01T10:00:00'; $date2='2026-03-01T10:15:00'
    [IO.File]::WriteAllText("$tours\aaaa.json",(Tour $p1 $p2 $date1))
    [IO.File]::WriteAllText("$tours\bbbb.json",(Tour $p2 $p3 $date2))
    [IO.File]::SetLastWriteTimeUtc("$tours\aaaa.json",[datetime]::UtcNow.AddMinutes(-1))
    $SessionId = 'aaaa'; $TourRelecture=$date1
    Start-Relecture
    if ($diff -notmatch '\+après A' -or $diff -match 'après B' -or $diff -notmatch 'inclus/été.txt' -or $diff -notmatch '\+texte modifié') { throw "Mauvaise comparaison : $diff" }
    if ([IO.File]::ReadAllText($Sortie) -notmatch 'Rapport témoin') { throw 'Rapport absent' }
    $SessionId=''; $TourRelecture=''
    Start-Relecture
    if ($diff -notmatch '\+après B') { throw 'Ancienne fenêtre du Hub' }
    $SessionId='aaaa'; $TourRelecture=$date2
    $json = Tour $p2 $p3 $date2
    $job = Start-Job -ScriptBlock {param($f,$j) Start-Sleep -Milliseconds 500; [IO.File]::WriteAllText("$f.tmp",$j); Move-Item -LiteralPath "$f.tmp" -Destination $f -Force} -ArgumentList "$tours\aaaa.json",$json
    $script:diff = ''
    Start-Relecture
    Receive-Job $job -Wait -AutoRemoveJob
    if ($diff -notmatch '\+après B') { throw 'Capture asynchrone' }
    if (Test-Path "$projet\.git") { throw 'Dépôt créé dans le projet' }
    if ($s.DiffRelecture($p1,$p2,30).Length -ne 31) { throw 'Troncature' }
    if ($s.DiffRelecture($p1,$p1,30)) { throw 'Captures identiques' }
    if (Get-TourRelecture "$projet\inclus" $suivi 'aaaa' '') { throw 'Autre dossier' }
    'OK : relecture locale sans dépôt, session, ancienne fenêtre, capture retardée, sous-dépôt, rapport et limites.'
} finally {
    Set-Location -LiteralPath $lieu.Path
    if ((Split-Path $travail -Parent) -eq $env:TEMP -and (Split-Path $travail -Leaf) -match '^HubRelectureSuivi-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $travail -Recurse -Force
    }
}
