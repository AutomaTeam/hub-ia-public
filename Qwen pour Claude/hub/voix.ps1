# Assistant vocal : état du moteur, libellé du bouton, installation avec accord.
# Charge par qwen-lanceur.ps1 avant actions.ps1 (dans son étendue : Confirm-Action, Show-Toast, Ici).
# Rien n'est téléchargé sans un clic et un accord ; l'installation tourne dans une fenêtre visible.

# Le moteur est complet quand installer.py a écrit pret.txt (cpu-ou-cuda + empreinte de versions.json)
# et que les fichiers que l'assistant lit (voix\assistant.py) sont là.
function Get-EtatVoix([string]$voixDir, [string]$baseVoix) {
    $runtime = Join-Path $baseVoix 'runtime'
    if (-not (Test-Path -LiteralPath $runtime -PathType Container)) { return 'absent' }
    try {
        $lock = Join-Path $voixDir 'versions.json'
        $pret = [IO.File]::ReadAllText((Join-Path $runtime 'pret.txt')).Trim()
        $empreinte = (Get-FileHash -LiteralPath $lock -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($pret -ne "cpu-$empreinte" -and $pret -ne "cuda-$empreinte") { return 'incomplet' }
        # Modèles de versions.json (les wheels et zips sont supprimés après installation)
        $modeles = @((Get-Content -LiteralPath $lock -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties.Name |
            Where-Object { $_ -match '^(supertonic3|whisper/models)/' } | ForEach-Object { $_ -replace '/', '\' })
        foreach ($rel in @('python.exe', 'pythonw.exe', 'python313._pth', 'whisper\engine\Release\whisper-server.exe') + $modeles) {
            if (-not (Test-Path -LiteralPath (Join-Path $runtime $rel) -PathType Leaf)) { return 'incomplet' }
        }
        return 'pret'
    } catch { return 'incomplet' }
}

function Get-LibelleVoix([string]$etat) {
    switch ($etat) {
        'pret' { 'Assistant vocal' }
        'absent' { 'Installer la voix (~2 Go)' }
        default { 'Réparer la voix' }
    }
}

function Get-ModeVoix($machine) {
    if ($machine -and $machine.backend -eq 'cuda' -and $machine.arch -eq 'x64') { 'cuda' } else { 'cpu' }
}

# Lance installer.py avec le Python embarqué (le télécharge d'abord si runtime\python.exe manque),
# dans une fenêtre PowerShell visible. Renvoie 'lance', 'refus' ou 'en-cours'.
function Start-InstallationVoix([string]$voixDir, [string]$baseVoix, [string]$mode = 'cpu') {
    if ($mode -notin 'cpu', 'cuda') { throw "Mode de voix inconnu : $mode" }
    if ($script:ProcessusVoix -and -not $script:ProcessusVoix.HasExited) { return 'en-cours' }
    $etat = Get-EtatVoix $voixDir $baseVoix
    $accord = "« $(Get-LibelleVoix $etat) » va :`n" +
        "- télécharger depuis Internet Python 3.13 embarqué, les bibliothèques, Whisper large-v3-turbo et Supertonic 3 : environ 1,2 Go (processeur) ou 1,8 Go (carte NVIDIA) ;`n" +
        "- installer le tout dans $baseVoix ;`n" +
        "- demander environ 4 Go libres sur le disque.`n`n" +
        "L'installation s'affiche dans une fenêtre. Elle peut durer plusieurs minutes et reprend là où elle s'est arrêtée.`n`nContinuer ?"
    if (-not (Confirm-Action $accord 'Assistant vocal')) { return 'refus' }

    # Le script reçoit les chemins en clair : un remplacement littéral évite tout piège de guillemets ou d'accents.
    $modele = @'
$ErrorActionPreference = 'Stop'
$base = '__BASE__'; $voix = '__VOIX__'; $mode = '__MODE__'
$runtime = Join-Path $base 'runtime'
try {
    if (-not (Test-Path -LiteralPath (Join-Path $runtime 'python.exe'))) {
        [void][IO.Directory]::CreateDirectory($runtime)
        $zip = Join-Path $base 'python-3.13.12.zip'
        Invoke-WebRequest -Uri 'https://www.python.org/ftp/python/3.13.12/python-3.13.12-embed-amd64.zip' -OutFile $zip -UseBasicParsing
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ne '76f238f606250c87c6beac75dccd35ee99070a13490555936abb6cb64ecce3d0') { throw 'Empreinte du Python embarqué incorrecte.' }
        Expand-Archive -LiteralPath $zip -DestinationPath $runtime -Force
        Remove-Item -LiteralPath $zip -Force
    }
    & (Join-Path $runtime 'python.exe') -X utf8 (Join-Path $voix 'installer.py') $mode
    if ($LASTEXITCODE -ne 0) { throw "installer.py a échoué (code $LASTEXITCODE)." }
    Write-Host 'Voix installée et testée. Vous pouvez fermer cette fenêtre.' -ForegroundColor Green
} catch {
    Write-Host "Échec : $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Relancez « Installer la voix » depuis le Hub : l'installation reprend là où elle s'est arrêtée. Journal : $(Join-Path $base 'installation.log')"
}
Read-Host 'Entrée pour fermer'
'@
    $code = $modele.Replace('__BASE__', $baseVoix.Replace("'", "''")).Replace('__VOIX__', $voixDir.Replace("'", "''")).Replace('__MODE__', $mode)
    $encode = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $script:ProcessusVoix = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encode) -WindowStyle Normal -PassThru -ErrorAction Stop
    return 'lance'
}
