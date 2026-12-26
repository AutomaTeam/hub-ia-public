# Desinstallation du HUB IA (Parametres > Applications, ou menu Demarrer > HUB IA > Desinstaller HUB IA).
# Demande s'il faut garder les modeles telecharges et les conversations. Claude Code n'est pas retire (il peut servir
# ailleurs ; pour le retirer : supprimer %USERPROFILE%\.local\bin\claude.exe).
#   desinstaller.ps1 [-Dossier <HUB IA>] [-Essai] [-Oui] [-ToutSupprimer]   (-Essai -Oui : sans questions ni registre, tests)
param([string]$Dossier = '', [switch]$Essai, [switch]$Oui, [switch]$ToutSupprimer, [switch]$Copie)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework

if (-not $Dossier) { $Dossier = Split-Path $PSScriptRoot -Parent }
# ce script est dans le dossier a supprimer : il se relance depuis une copie temporaire
if (-not $Copie -and -not $Essai) {
    $tmp = Join-Path $env:TEMP 'hub-ia-desinstaller.ps1'
    Copy-Item -LiteralPath $PSCommandPath -Destination $tmp -Force
    # dossier de travail hors du dossier a supprimer (le raccourci du menu Demarrer demarre dans le dossier du hub)
    Start-Process powershell.exe -WorkingDirectory $env:TEMP -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$tmp`"", '-Dossier', "`"$Dossier`"", '-Copie') -WindowStyle Hidden
    exit 0
}
Set-Location -LiteralPath $env:TEMP; [Environment]::CurrentDirectory = $env:TEMP
function Ask([string]$q, [string]$icone = 'Question') {
    if ($Oui) { return $true }
    return ([Windows.MessageBox]::Show($q, 'Désinstaller le HUB IA', 'YesNo', $icone) -eq 'Yes')
}
if (-not (Test-Path -LiteralPath (Join-Path $Dossier 'Qwen pour Claude\qwen-lanceur.ps1'))) {
    if (-not $Oui) { [void][Windows.MessageBox]::Show("Aucun HUB IA trouvé dans $Dossier.", 'Désinstaller le HUB IA', 'OK', 'Warning') }
    exit 1
}
$Donnees = Join-Path $Dossier ('Donn{0}es' -f [char]0xE9)
$tailleDonnees = [double](Get-ChildItem -LiteralPath $Donnees -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1GB
if (-not (Ask "Désinstaller le HUB IA de ce PC ?`n`n$Dossier")) { exit 0 }
$supprDonnees = if ($Oui) { [bool]$ToutSupprimer } else { Ask ("Supprimer aussi les modèles téléchargés et les résultats du Labo ({0:N1} Go, dossier Données) ?`n`nNon : ils restent sur le disque et serviront si vous réinstallez." -f $tailleDonnees) }
$cfg = Join-Path $env:USERPROFILE '.claude-qwen'
# essai (install.ps1 -Essai <d>) : le profil d'essai <d>\profil, jamais le vrai
if ($Essai) { $cfg = Join-Path (Split-Path $Dossier -Parent) 'profil\.claude-qwen' }
$supprConv = if ($Oui) { [bool]$ToutSupprimer } else { (Test-Path -LiteralPath $cfg) -and (Ask "Supprimer aussi vos conversations avec Qwen et vos réglages ?`n($cfg)`n`nNon : ils restent, et seront repris si vous réinstallez.") }

# arret de ce qui tourne depuis CE dossier : hub, Labo, serveur llama (rien d'autre)
$racine = $Dossier.TrimEnd('\') + '\'
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pythonw.exe' OR Name='python.exe' OR Name='llama-server.exe' OR Name='wscript.exe'" -ErrorAction SilentlyContinue)) {
    if ($p.ProcessId -eq $PID) { continue }
    $ligne = [string]$p.CommandLine; $exe = [string]$p.ExecutablePath
    if (($ligne -and $ligne.IndexOf($racine, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or ($exe -and $exe.StartsWith($racine, [StringComparison]::OrdinalIgnoreCase))) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
}
Start-Sleep -Milliseconds 800

if (-not $Essai) {
    $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'HUB IA'
    if (Test-Path -LiteralPath $menu) { Remove-Item -LiteralPath $menu -Recurse -Force -ErrorAction SilentlyContinue }
    foreach ($l in (Join-Path ([Environment]::GetFolderPath('Desktop')) 'HUB IA.lnk'), (Join-Path ([Environment]::GetFolderPath('Startup')) 'Hub IA.lnk')) {
        # seulement les raccourcis qui menent a CE dossier
        if (Test-Path -LiteralPath $l) {
            $c = (New-Object -ComObject WScript.Shell).CreateShortcut($l)
            if (([string]$c.Arguments + [string]$c.TargetPath).IndexOf($racine, [StringComparison]::OrdinalIgnoreCase) -ge 0) { Remove-Item -LiteralPath $l -Force }
        }
    }
    Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\HubIA' -Recurse -Force -ErrorAction SilentlyContinue
    # Claude Desktop branche sur Qwen par le hub : remis sur le compte Anthropic
    $pol = 'HKCU:\SOFTWARE\Policies\Claude'
    if ((Get-ItemProperty $pol -Name 'inferenceGatewayBaseUrl' -ErrorAction SilentlyContinue).inferenceGatewayBaseUrl -like 'http://127.0.0.1:*') {
        # (memes valeurs que qwen-claude.ps1, $QwenRegValues)
        foreach ($n in 'inferenceProvider', 'inferenceCredentialKind', 'inferenceGatewayBaseUrl', 'inferenceGatewayApiKey',
                       'inferenceGatewayAuthScheme', 'inferenceModels', 'modelDiscoveryEnabled', 'inferenceStreamIdleTimeoutSec') {
            Remove-ItemProperty -Path $pol -Name $n -ErrorAction SilentlyContinue
        }
    }
}
$erreurs = @()
foreach ($sd in 'Qwen pour Claude', 'Labo LLM', 'Installateur') {
    $d = Join-Path $Dossier $sd
    if (Test-Path -LiteralPath $d) { try { Remove-Item -LiteralPath $d -Recurse -Force } catch { $erreurs += $d } }
}
foreach ($f in @(Get-ChildItem -LiteralPath $Dossier -File -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
if ($supprDonnees -and (Test-Path -LiteralPath $Donnees)) {
    # les jonctions eventuelles sont retirees sans toucher a leur cible
    foreach ($j in @(Get-ChildItem -LiteralPath $Donnees -Recurse -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LinkType })) { cmd.exe /c "rmdir `"$($j.FullName)`"" | Out-Null }
    try { Remove-Item -LiteralPath $Donnees -Recurse -Force } catch { $erreurs += $Donnees }
} elseif (Test-Path -LiteralPath $Donnees) {
    # garde : modeles et resultats ; retire : Python et Git embarques, versions de llama.cpp (retelecharges a la reinstallation)
    foreach ($x in @(Get-ChildItem -LiteralPath (Join-Path $Donnees 'GodotLocalAI') -Directory -Filter 'llama.cpp*' -Force -ErrorAction SilentlyContinue)) {
        if ($x.LinkType) { cmd.exe /c "rmdir `"$($x.FullName)`"" | Out-Null } else { Remove-Item -LiteralPath $x.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    }
    foreach ($x in 'Python', 'Git') { Remove-Item -LiteralPath (Join-Path $Donnees $x) -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($supprConv -and (Test-Path -LiteralPath $cfg)) { try { Remove-Item -LiteralPath $cfg -Recurse -Force } catch { $erreurs += $cfg } }
if (-not @(Get-ChildItem -LiteralPath $Dossier -Force -ErrorAction SilentlyContinue).Count) { Remove-Item -LiteralPath $Dossier -Force -ErrorAction SilentlyContinue }

$msg = 'Le HUB IA est désinstallé.' + $(if (-not $supprDonnees -and (Test-Path -LiteralPath $Donnees)) { "`n`nModèles gardés dans : $Donnees" } else { '' }) +
       "`n`nClaude Code reste installé (il peut servir sans le hub)." + $(if ($erreurs.Count) { "`n`nNon supprimé (fichier ouvert ?) :`n" + ($erreurs -join "`n") } else { '' })
if ($Oui) { $msg } else { [void][Windows.MessageBox]::Show($msg, 'Désinstaller le HUB IA', 'OK', 'Information') }
if ($Copie) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
