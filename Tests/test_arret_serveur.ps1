# Arret du serveur Qwen (qwen-claude.ps1) : couper un demarrage en cours sans attendre le verrou qu'il tient, et ne pas laisser
# son llama-server en memoire. Aucun vrai serveur : verrou, port et processus sont ceux du test.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'fonctions-qwen.ps1')
$verrou = 'Local\HubTestArret' + [guid]::NewGuid().ToString('N')
foreach ($n in 'Invoke-ServeurExclusif', 'Get-DemarrageEnCours', 'Stop-DemarrageEnCours', 'Stop-QwenServer', 'Stop-QwenSousVerrou', 'Get-Signature') {
    . ([scriptblock]::Create((Get-FonctionQwen $n).Replace('Local\HubIA_Llama_127_0_0_1_8080_v1', $verrou)))
}
$dir = Join-Path $env:TEMP ('hub-arret-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($dir)
$DemarrageEtat = Join-Path $dir 'demarrage.txt'; $SrvState = Join-Path $dir 'etat.txt'; $pris = Join-Path $dir 'pris.txt'
$script:Dits = @(); function Say($t) { $script:Dits += $t }
$script:Port = 1; $script:Demande = 0
function Get-ServerProcess { $script:Demande++; return $null }
$script:Moteur = $null
function Get-MoteursEnChargement { if ($script:Moteur -and -not $script:Moteur.HasExited) { return [pscustomobject]@{ ProcessId = $script:Moteur.Id } } }
$porteur = $null
try {
    # un faux demarrage tient le verrou pendant 60 s, avec un faux moteur a cote
    $code = "`$m = New-Object Threading.Mutex(`$false, '$verrou'); [void]`$m.WaitOne(); [IO.File]::WriteAllText('$pris', 'x'); Start-Sleep 60"
    $porteur = Start-Process powershell.exe -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -WindowStyle Hidden -PassThru
    $script:Moteur = Start-Process powershell.exe -ArgumentList '-NoProfile', '-Command', 'Start-Sleep 60' -WindowStyle Hidden -PassThru
    for ($i = 0; $i -lt 100 -and -not (Test-Path $pris); $i++) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-Path $pris)) { throw 'Le faux demarrage ne tient pas le verrou' }
    [IO.File]::WriteAllText($DemarrageEtat, [string]$porteur.Id); [IO.File]::WriteAllText($SrvState, '1')
    $t = [Diagnostics.Stopwatch]::StartNew(); Stop-QwenServer
    if ($t.Elapsed.TotalSeconds -gt 10) { throw "Arret trop long : $($t.Elapsed.TotalSeconds) s" }
    if (-not $porteur.HasExited) { throw 'Demarrage encore actif' }
    if (-not $script:Moteur.WaitForExit(3000)) { throw 'Moteur en chargement laisse en memoire' }
    if ((Test-Path $DemarrageEtat) -or (Test-Path $SrvState)) { throw 'Etat du serveur laisse' }
    $duree = $t.Elapsed.TotalSeconds
    # verrou du serveur : pendant qu'un demarrage le tient, aucun second modele ; s'il meurt en le tenant, le suivant passe
    Remove-Item -LiteralPath $pris -Force
    $porteur = Start-Process powershell.exe -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -WindowStyle Hidden -PassThru
    for ($i = 0; $i -lt 100 -and -not (Test-Path $pris); $i++) { Start-Sleep -Milliseconds 100 }
    $script:Lances = 0; $refus = ''
    try { Invoke-ServeurExclusif { $script:Lances++ } 300 } catch { $refus = $_.Exception.Message }
    if ($script:Lances -or $refus -notmatch 'Aucun second modele') { throw "Verrou : second demarrage passe ($refus)" }
    $porteur.Kill(); [void]$porteur.WaitForExit(5000)
    Invoke-ServeurExclusif { $script:Lances++ } 3000
    try { Invoke-ServeurExclusif { throw 'panne' } 3000 } catch { if ($_.Exception.Message -ne 'panne') { throw } }
    Invoke-ServeurExclusif { $script:Lances++ } 300
    if ($script:Lances -ne 2) { throw 'Verrou : non rendu apres un arret brutal ou une panne' }
    # sans demarrage en cours : chemin normal, aucun moteur n'est touche
    Stop-QwenServer
    if ($script:Demande -ne 1 -or ($script:Dits -join ' ') -notmatch 'Aucun serveur Qwen en marche') { throw 'Arret normal' }
    # empreinte : inchangee sans module de vision (sinon le serveur redemarre pour rien), marquee avec lui
    $VersionMoteur = 13604
    function Get-ReglagesMoteur { @{ cache = 1536; part = '0'; graphe = '' } }
    $script:Vision = $null; function Get-VisionHub { $script:Vision }
    if ((Get-Signature @('--a', '--no-mmproj-offload')) -cne '--a --no-mmproj-offload cache=1536 part=0 graphe= moteur=b13604') { throw 'Empreinte sans vision' }
    $script:Vision = 'A' * 64
    if ((Get-Signature @('--no-mmproj-offload')) -notmatch ' vision=([0-9A-F]{64}) ') { throw 'Empreinte avec vision' }
    'OK : demarrage coupe en {0:N1} s, moteur retire, arret normal, empreinte stable.' -f $duree
} finally {
    foreach ($p in $porteur, $script:Moteur) { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
