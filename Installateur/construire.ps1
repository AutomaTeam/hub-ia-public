# Fabrique « Installer Hub IA.exe » (IExpress, fourni avec Windows) a partir des fichiers suivis par git.
#   construire.ps1 [-Sortie <dossier>] [-Llama b13604] [-SansExe]   -> <dossier>\Installer Hub IA.exe et Hub-IA-update.zip
#   (par defaut : Installateur\sortie ; -SansExe : le paquet de mise a jour seulement, sans IExpress)
# -Llama : version de llama.cpp essayee ; a donner depuis une copie du depot, qui n'a pas le dossier Données.
# Le paquet ne contient que le programme : ni donnees (modeles, resultats, journaux), ni reglages, ni conversations,
# ni l'Atelier Agent. Une verification refuse de construire si un chemin ou un nom personnel s'y trouve.
# L'exe n'est pas signe : Windows SmartScreen affichera « Windows a protege votre ordinateur » > Informations
# complementaires > Executer quand meme.
param([string]$Sortie = '', [string]$Llama = '', [switch]$SansExe)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$Racine = Split-Path $PSScriptRoot -Parent
if (-not $Sortie) { $Sortie = Join-Path $PSScriptRoot 'sortie' }
$Version = (Get-Date).ToString('yyyy.MM.dd')
# version.txt du depot si elle est du jour ou plus recente (2e version du jour, version preparee d'avance)
$f = Join-Path $Racine 'version.txt'
if (Test-Path -LiteralPath $f) {
    $v = [IO.File]::ReadAllText($f).Trim()
    if ($v -match '^\d{4}\.\d{2}\.\d{2}(\.\d+)?$' -and [string]::CompareOrdinal($v.Substring(0, 10), $Version) -ge 0) { $Version = $v }
}
$Travail = Join-Path $env:TEMP ('hub-ia-construction-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$Paquet = Join-Path $Travail 'paquet'
[void](New-Item -ItemType Directory -Path $Paquet -Force)

# 1. fichiers du programme (suivis par git), sans ce qui est propre a ce PC
$exclus = @('\.lnk$', '^Qwen pour Claude/bench-resultats\.txt$', '^Qwen pour Claude/qwen-terminal-settings\.json$',
            '^Labo LLM/outils/', '^Labo LLM/banc_(agent|relecture)/', '^Labo LLM/(GODOT-256K|PLAN-GROS-CONTEXTE)\.md$',   # essais propres a ce PC
            '^Installateur/construire\.ps1$', '^Installateur/tuto/', '^Installateur/(publier\.py|README-public\.md)$', '^Installateur/lisez-moi-public\.txt$')
Push-Location $Racine
try {
    $ancien = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $fichiers = @(& git -c core.quotepath=off ls-files -- 'Qwen pour Claude' 'Labo LLM' 'Installateur' 2>$null)
    $ErrorActionPreference = $ancien
} finally { Pop-Location }
if (-not $fichiers.Count) { throw 'git ls-files ne renvoie rien (dépôt git du HUB IA introuvable ?).' }
$n = 0
foreach ($f in $fichiers) {
    if (@($exclus | Where-Object { $f -match $_ }).Count) { continue }
    $src = Join-Path $Racine $f
    if (-not (Test-Path -LiteralPath $src)) { continue }
    $dst = Join-Path $Paquet $f
    $d = Split-Path $dst -Parent
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    Copy-Item -LiteralPath $src -Destination $dst
    $n++
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lisez-moi-public.txt') -Destination (Join-Path $Paquet 'LISEZ-MOI.txt')
[IO.File]::WriteAllText((Join-Path $Paquet 'version.txt'), $Version)
# version de llama.cpp essayee avec ce hub : c'est elle que l'installateur prend
$j = Get-Item -LiteralPath (Join-Path $Racine ('Donn{0}es\GodotLocalAI\llama.cpp' -f [char]0xE9)) -Force -ErrorAction SilentlyContinue
if (-not $Llama -and $j -and $j.LinkType -and (Split-Path @($j.Target)[0] -Leaf) -match '(b\d+)$') { $Llama = $Matches[1] }
if ($Llama -notmatch '^b\d+$') { throw 'Version de llama.cpp inconnue : ajouter -Llama bNNNN (celle qui a été essayée avec ce hub).' }
[IO.File]::WriteAllText((Join-Path $Paquet 'Qwen pour Claude\llama-version.txt'), $Llama)

# 2. aucune donnee personnelle (nom du compte, du PC, adresses, chemins du profil)
$motifs = @([regex]::Escape($env:USERNAME), [regex]::Escape($env:COMPUTERNAME), [regex]::Escape($env:USERPROFILE.Replace('\', '\\')),
            [regex]::Escape($env:USERPROFILE), '[\w.+-]+@(gmail|outlook|hotmail|yahoo|icloud|proton)\.', 'tail[0-9a-f]{4,}\.ts\.net', '\b100\.\d+\.\d+\.\d+\b')
$ancien = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$mail = (& git -C $Racine config user.email 2>$null); $ErrorActionPreference = $ancien
if ($mail -and $mail -notlike '*@localhost') { $motifs += [regex]::Escape($mail) }
$trouve = @()
foreach ($f in @(Get-ChildItem -LiteralPath $Paquet -Recurse -File)) {
    if ($f.Extension -in '.png', '.ico', '.zip') { continue }
    $t = [IO.File]::ReadAllText($f.FullName)
    foreach ($m in $motifs) {
        # « unite » est aussi un mot courant (unite de temperature...) : seulement dans un chemin
        $re = if ($m -eq [regex]::Escape($env:USERNAME)) { '(?i)[\\/]' + $m + '[\\/]' } else { '(?i)' + $m }
        $x = [regex]::Match($t, $re)
        if ($x.Success) { $trouve += "$($f.FullName.Substring($Paquet.Length + 1)) : « $($x.Value) »" }
    }
}
if ($trouve.Count) { throw "Données personnelles dans le paquet, rien n'est construit :`n" + ($trouve -join "`n") }

# 3. manifeste (verifie par l'assistant et par maj-hub.ps1), puis paquet de mise a jour
$manifeste = @(Get-ChildItem -LiteralPath $Paquet -Recurse -File -Force | ForEach-Object {
    [pscustomobject]@{ chemin = $_.FullName.Substring((Get-Item -LiteralPath $Paquet).FullName.Length + 1); sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
})
[IO.File]::WriteAllText((Join-Path $Paquet 'manifest-sha256.json'), (ConvertTo-Json -InputObject $manifeste -Compress))
if (-not (Test-Path -LiteralPath $Sortie)) { [void](New-Item -ItemType Directory -Path $Sortie -Force) }
$maj = Join-Path (Resolve-Path -LiteralPath $Sortie).ProviderPath 'Hub-IA-update.zip'
if (Test-Path -LiteralPath $maj) { Remove-Item -LiteralPath $maj -Force }
[IO.Compression.ZipFile]::CreateFromDirectory($Paquet, $maj, 'Optimal', $false)
if ($SansExe) {
    Remove-Item -LiteralPath $Travail -Recurse -Force -ErrorAction SilentlyContinue
    "$n fichiers, version $Version -> $maj"
    return
}

# 4. zip du programme + assistant, puis exe IExpress
$exe = Join-Path $Travail 'exe'
[void](New-Item -ItemType Directory -Path $exe -Force)
[IO.Compression.ZipFile]::CreateFromDirectory($Paquet, (Join-Path $exe 'hubia.zip'), 'Optimal', $false)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'install.ps1') -Destination (Join-Path $exe 'install.ps1')
[IO.File]::WriteAllText((Join-Path $exe 'lancer.cmd'),
    "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"%~dp0install.ps1`" -Paquet `"%~dp0hubia.zip`"`r`n",
    (New-Object Text.ASCIIEncoding))
$cible = Join-Path $Sortie 'Installer Hub IA.exe'
$cibleTmp = Join-Path $Travail 'hubia-setup.exe'          # IExpress n'aime pas les espaces dans le nom de sortie
$sed = @"
[Version]
Class=IEXPRESS
SEDVersion=3
[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=1
HideExtractAnimation=1
UseLongFileName=1
InsideCompressed=0
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=%InstallPrompt%
DisplayLicense=%DisplayLicense%
FinishMessage=%FinishMessage%
TargetName=%TargetName%
FriendlyName=%FriendlyName%
AppLaunched=%AppLaunched%
PostInstallCmd=%PostInstallCmd%
AdminQuietInstCmd=%AdminQuietInstCmd%
UserQuietInstCmd=%UserQuietInstCmd%
SourceFiles=SourceFiles
[Strings]
InstallPrompt=
DisplayLicense=
FinishMessage=
TargetName=$cibleTmp
FriendlyName=Installer le HUB IA
AppLaunched=cmd.exe /c lancer.cmd
PostInstallCmd=<None>
AdminQuietInstCmd=
UserQuietInstCmd=
FILE0="hubia.zip"
FILE1="install.ps1"
FILE2="lancer.cmd"
[SourceFiles]
SourceFiles0=$exe\
[SourceFiles0]
%FILE0%=
%FILE1%=
%FILE2%=
"@
$sedF = Join-Path $Travail 'hubia.sed'
[IO.File]::WriteAllText($sedF, ($sed -replace "`r?`n", "`r`n"), (New-Object Text.ASCIIEncoding))   # IExpress veut des fins de ligne Windows
$p = Start-Process (Join-Path $env:WINDIR 'System32\iexpress.exe') -ArgumentList @('/N', '/Q', 'hubia.sed') -WorkingDirectory $Travail -Wait -PassThru -WindowStyle Hidden
if (-not (Test-Path -LiteralPath $cibleTmp)) { throw "IExpress n'a pas produit l'installateur (code $($p.ExitCode)) ; fichiers gardés dans $Travail." }
Move-Item -LiteralPath $cibleTmp -Destination $cible -Force
Remove-Item -LiteralPath $Travail -Recurse -Force -ErrorAction SilentlyContinue
"$n fichiers, version $Version -> $cible ($([Math]::Round((Get-Item -LiteralPath $cible).Length / 1MB, 1)) Mo) et $maj"
