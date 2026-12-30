param([string]$Dossier = '')
# Assistant vocal : état du moteur (absent, incomplet, pret), libellés, installation avec accord.
# Dossiers temporaires, pas d'Internet : Confirm-Action, Show-Toast et Start-Process sont remplacés.
$ErrorActionPreference = 'Stop'
$Racine = Split-Path $PSScriptRoot -Parent
if (-not $Dossier) { $Dossier = Join-Path $env:TEMP ('hub-voix-' + [guid]::NewGuid().ToString('N')) }
$T = Join-Path $Dossier 'Test Été'
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }

# Doublures : la confirmation répond selon $script:Reponse, Start-Process enregistre ses arguments
$script:Reponse = $false; $script:Questions = @(); $script:Lances = @()
function Confirm-Action([string]$msg, [string]$titre = 'HUB IA') { $script:Questions += $msg; return $script:Reponse }
function Show-Toast([string]$msg, [string]$couleur = 'Texte') { }
function Start-Process($FilePath, $ArgumentList, $WindowStyle, $WorkingDirectory, [switch]$PassThru, $ErrorAction) {
    $script:Lances += , @($FilePath, @($ArgumentList))
    return [pscustomobject]@{ HasExited = $false }
}
. (Join-Path $Racine 'Qwen pour Claude\hub\voix.ps1')

try {
    $voix = Join-Path $T 'Qwen pour Claude\voix'
    $base = Join-Path $T 'Données\AssistantVocal'
    $runtime = Join-Path $base 'runtime'
    [void](New-Item -ItemType Directory -Force $voix)
    # versions.json réduit : une entrée de chaque sorte (les wheels et zips ne doivent pas compter)
    $lock = Join-Path $voix 'versions.json'
    '{ "wheels/x.whl": ["u", "h"], "supertonic3/onnx/a.onnx": ["u", "h"], "whisper/models/m.bin": ["u", "h"], "cpu.zip": ["u", "h"] }' |
        Set-Content -LiteralPath $lock -Encoding UTF8
    $empreinte = (Get-FileHash -LiteralPath $lock -Algorithm SHA256).Hash.ToLowerInvariant()

    # 1. absent : pas de dossier runtime
    Assert-Vrai ((Get-EtatVoix $voix $base) -eq 'absent') 'sans runtime : absent'
    Assert-Vrai ((Get-LibelleVoix 'absent') -eq 'Installer la voix (~2 Go)') 'libellé absent'
    Assert-Vrai ((Get-LibelleVoix 'incomplet') -eq 'Réparer la voix') 'libellé incomplet'
    Assert-Vrai ((Get-LibelleVoix 'pret') -eq 'Assistant vocal') 'libellé pret'

    # 2. incomplet : runtime présent, pret.txt absent, puis fichiers manquants
    [void](New-Item -ItemType Directory -Force $runtime)
    Assert-Vrai ((Get-EtatVoix $voix $base) -eq 'incomplet') 'runtime sans pret.txt : incomplet'
    $fichiers = @('python.exe', 'pythonw.exe', 'python313._pth', 'whisper\engine\Release\whisper-server.exe',
        'whisper\models\m.bin', 'supertonic3\onnx\a.onnx')
    foreach ($f in $fichiers) {
        $chemin = Join-Path $runtime $f
        [void](New-Item -ItemType Directory -Force (Split-Path $chemin -Parent))
        'x' | Set-Content -LiteralPath $chemin -Encoding ASCII
    }
    Set-Content -LiteralPath (Join-Path $runtime 'pret.txt') -Value "cpu-$('0' * 64)" -Encoding ASCII
    Assert-Vrai ((Get-EtatVoix $voix $base) -eq 'incomplet') 'empreinte de versions.json fausse : incomplet'
    Set-Content -LiteralPath (Join-Path $runtime 'pret.txt') -Value "cuda-$empreinte" -Encoding ASCII
    Assert-Vrai ((Get-EtatVoix $voix $base) -eq 'pret') 'tous les fichiers et pret.txt : pret'
    Remove-Item -LiteralPath (Join-Path $runtime 'supertonic3\onnx\a.onnx') -Force
    Assert-Vrai ((Get-EtatVoix $voix $base) -eq 'incomplet') 'un modèle manquant : incomplet'
    'x' | Set-Content -LiteralPath (Join-Path $runtime 'supertonic3\onnx\a.onnx') -Encoding ASCII

    # 3. refus : rien n'est lancé
    $script:Lances = @(); $script:Questions = @(); $script:Reponse = $false
    Remove-Item -LiteralPath (Join-Path $runtime 'pret.txt') -Force
    $r = Start-InstallationVoix $voix $base 'cpu'
    Assert-Vrai ($r -eq 'refus') "refus : résultat $r"
    Assert-Vrai ($script:Lances.Count -eq 0) 'refus : aucun processus lancé'
    Assert-Vrai ($script:Questions.Count -eq 1 -and $script:Questions[0] -match 'Internet' -and $script:Questions[0] -match '1,2 Go' -and $script:Questions[0] -match [regex]::Escape($base)) 'refus : le texte annonce Internet, la taille et le dossier'

    # 4. accord : une seule commande, chemins à espaces et accents passés intacts
    $script:Reponse = $true
    $r = Start-InstallationVoix $voix $base 'cuda'
    Assert-Vrai ($r -eq 'lance') "accord : résultat $r"
    Assert-Vrai ($script:Lances.Count -eq 1) 'accord : un seul processus'
    $programme = $script:Lances[0][0]; $pa = $script:Lances[0][1]
    Assert-Vrai ($programme -like '*\System32\WindowsPowerShell\v1.0\powershell.exe') "accord : programme $programme"
    Assert-Vrai ($pa -contains '-EncodedCommand') 'accord : commande encodée'
    $code = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($pa[$pa.IndexOf('-EncodedCommand') + 1]))
    Assert-Vrai ($code.Contains("'$base'") -and $code.Contains("'$voix'")) 'accord : dossiers exacts dans la commande'
    Assert-Vrai ($code.Contains("'cuda'")) 'accord : mode cuda'
    Assert-Vrai ($code.Contains("(Join-Path `$voix 'installer.py')")) 'accord : installer.py du dossier voix'
    Assert-Vrai ($code -match 'Test Été') 'accord : accents et espaces conservés'

    # 5. installation déjà lancée : pas de second processus
    $r = Start-InstallationVoix $voix $base 'cpu'
    Assert-Vrai ($r -eq 'en-cours') "en cours : résultat $r"
    Assert-Vrai ($script:Lances.Count -eq 1) 'en cours : aucun nouveau lancement'

    # 6. apostrophe dans un chemin : doublée dans le script encodé
    $script:ProcessusVoix = $null
    $r = Start-InstallationVoix $voix "$base'x" 'cpu'
    Assert-Vrai ($r -eq 'lance') 'apostrophe : lancement'
    $code2 = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($script:Lances[1][1][$script:Lances[1][1].IndexOf('-EncodedCommand') + 1]))
    Assert-Vrai ($code2 -match [regex]::Escape("AssistantVocal''x'")) 'apostrophe : doublée dans la commande'

    Write-Host 'OK : état de la voix (absent, incomplet, pret), libellés, refus sans lancement, accord avec chemins à espaces et accents.'
} finally {
    if (Test-Path -LiteralPath $Dossier) { Remove-Item -LiteralPath $Dossier -Recurse -Force -ErrorAction SilentlyContinue }
}
