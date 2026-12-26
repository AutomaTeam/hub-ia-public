# Refait la video du tuto : essais de voix, voix choisie (scenario.json), tournage dans le hub d'essai, bande-son, montage. Resultat : Qwen pour Claude\hub\tuto.mp4 et tuto.json.
#   powershell -File Installateur\tuto\fabriquer.ps1 -Travail <dossier temporaire> [-Prise homme-1] [-Etapes essais,voix,film,son,montage]
#   -Scenario bande-annonce : la bande-annonce de 30 s (bande-annonce.json, filmer-annonce.ps1) -> Installateur\tuto\bande-annonce.mp4
param([string]$Travail = (Join-Path $env:TEMP 'hub-ia-tuto'), [string]$Etapes = 'essais,voix,film,son,montage', [string]$Prise = 'homme-1', [ValidateSet('scenario', 'bande-annonce')][string]$Scenario = 'scenario')
$ErrorActionPreference = 'Stop'
$Racine = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
[void](New-Item -ItemType Directory -Force $Travail); $Travail = (Resolve-Path $Travail).ProviderPath
$PS = 'powershell.exe'
$Python = Join-Path $Racine 'Données\Voix\env\Scripts\python.exe'; $env:HF_HUB_OFFLINE = '1'; $env:PYTHONDONTWRITEBYTECODE = '1'
if ($Etapes -match 'voix|son' -and -not (Test-Path $Python)) { throw 'Voix absente : creer Données\Voix\env (torch, qwen-tts) et Données\Voix\modele (Qwen3-TTS-12Hz-1.7B-VoiceDesign)' }
if ($Etapes -match 'essais') { & $Python -X utf8 (Join-Path $PSScriptRoot 'voix.py') essais --travail $Travail --scenario $Scenario; if ($LASTEXITCODE) { throw 'essais de voix' } }
if ($Etapes -match 'voix') { & $Python -X utf8 (Join-Path $PSScriptRoot 'voix.py') decouper --travail $Travail --prise $Prise --scenario $Scenario; if ($LASTEXITCODE) { throw 'voix' } }
if ($Etapes -match 'film') {
    $essai = Join-Path $Travail 'essai'; $images = Join-Path $Travail 'images'
    foreach ($d in $essai, $images) { if (Test-Path $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
    # PC invente : portable de jeu courant ; modeles inventes : fichiers vides
    $modeles = Join-Path $essai 'modeles'; [void](New-Item -ItemType Directory -Force $modeles)
    [IO.File]::WriteAllText((Join-Path $essai 'machine.json'), '{"arch":"x64","gpu":{"nom":"NVIDIA GeForce RTX 4060 Laptop GPU","fabricant":"nvidia","vram":8,"pilote":"566.0","smi":true},"ram":32,"processeur":"Intel Core i7","coeurs":8,"logiques":16,"backend":"cuda"}')
    foreach ($m in @('Qwen3.5-9B-Q4_K_M', 'Qwen3.5 9B'), @('Qwen3.5-4B-Q4_K_M', 'Qwen3.5 4B'), @('gemma-4-26B-A4B-it-UD-Q4_K_M', 'Gemma 4 26B')) {
        $d = Join-Path $modeles $m[0].ToLower(); [void](New-Item -ItemType Directory -Force $d)
        [IO.File]::WriteAllBytes((Join-Path $d "$($m[0]).gguf"), (New-Object byte[] 64)); [IO.File]::WriteAllText((Join-Path $d 'installed.json'), (@{ Name = $m[1] } | ConvertTo-Json))
    }
    $env:HUB_FAUSSE_MACHINE = Join-Path $essai 'machine.json'; $env:HUB_FAUX_MODELES = $modeles; $env:HUB_TUTO = $Travail
    $env:HUB_TUTO_FILM = $(if ($Scenario -eq 'bande-annonce') { Join-Path $PSScriptRoot 'filmer-annonce.ps1' } else { '' })
    $env:HUB_TUTO_TEMPO = ([IO.File]::ReadAllText((Join-Path $PSScriptRoot "$Scenario.json")) | ConvertFrom-Json).tempo.ToString([Globalization.CultureInfo]::InvariantCulture)
    $hub = Start-Process $PS -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $Racine 'Qwen pour Claude\qwen-lanceur.ps1')`" -Test `"$essai`" -TestScript `"$(Join-Path $PSScriptRoot 'filmer.ps1')`"" -WindowStyle Hidden -PassThru
    [void]$hub.Handle
    if (-not $hub.WaitForExit(150000)) { $hub.Kill(); throw 'Tournage trop long' }
    $err = Join-Path $essai 'erreurs.txt'
    if (Test-Path $err) { throw [IO.File]::ReadAllText($err) }
    if (-not (Test-Path (Join-Path $Travail 'film.json'))) { throw 'Tournage sans resultat' }
    "Tournage : $(@(Get-ChildItem $images).Count) images"
}
if ($Etapes -match 'son') { & $Python -X utf8 (Join-Path $PSScriptRoot 'son.py') --travail $Travail --scenario $Scenario; if ($LASTEXITCODE) { throw 'son' } }
if ($Etapes -match 'montage') { & $PS -NoProfile -ExecutionPolicy Bypass -STA -File (Join-Path $PSScriptRoot 'monter.ps1') -Travail $Travail -Scenario $Scenario -Sortie $(if ($Scenario -eq 'scenario') { Join-Path $Racine 'Qwen pour Claude\hub' } else { $PSScriptRoot }); if ($LASTEXITCODE) { throw 'montage' } }
