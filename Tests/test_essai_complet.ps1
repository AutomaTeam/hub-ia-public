param([string]$Dossier = '')
# Essai complet de la mise à jour, avec le vrai programme : paquet fabriqué, installation dans un dossier temporaire, panne
# provoquée, retour arrière, puis vraie mise à jour. Après chaque étape, un hub d'essai s'ouvre depuis ce dossier, sans modèle
# ni voix installés. Rien ne vient d'Internet. (lancé par lancer.py --tout)
$ErrorActionPreference = 'Stop'
$depot = Split-Path $PSScriptRoot -Parent
$T = if ($Dossier) { $Dossier } else { Join-Path $env:TEMP ('hub-complet-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
[void][IO.Directory]::CreateDirectory($T); $T = (Resolve-Path -LiteralPath $T).ProviderPath
. (Join-Path $depot 'Qwen pour Claude\maj-hub.ps1')
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }
function Invoke-GitTest([string]$d) { $a = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; $r = & git.exe -C $d -c core.autocrlf=false -c core.quotepath=off @args 2>$null; $ErrorActionPreference = $a; if ($LASTEXITCODE) { throw "git $args" }; return $r }
function New-Paquet([string]$version) {
    [IO.File]::WriteAllText("$T\source\version.txt", $version); Invoke-GitTest "$T\source" add -A | Out-Null
    $s = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$T\source\Installateur\construire.ps1" -SansExe -Sortie "$T\paquet-$version" -Llama b1
    Assert-Vrai ($LASTEXITCODE -eq 0) "construire $version : $($s -join ' ')"
    $zip = "$T\paquet-$version\Hub-IA-update.zip"
    Expand-ReleaseHub @{ version = $version; hash = (Get-EmpreinteHub $zip); taille = (Get-Item -LiteralPath $zip).Length } $zip "$T\ouvert-$version"
    return "$T\ouvert-$version"
}
function Get-EtatDossier([string]$d) { return (Get-ChildItem -LiteralPath $d -Recurse -File | Where-Object { $_.FullName -notmatch '\\Données\\|\.log$' } | Sort-Object FullName | ForEach-Object { $_.FullName + (Get-EmpreinteHub $_.FullName) }) -join "`n" }
function Open-HubInstalle([string]$nom, [string]$attendu) {
    $d = Join-Path $T "ecran-$nom"; [void][IO.Directory]::CreateDirectory("$d\modeles")
    [IO.File]::WriteAllText("$d\suite.ps1", @"
if (`$Ici -ne '$("$T\installe\Qwen pour Claude".Replace("'", "''"))') { throw "Mauvais dossier : `$Ici" }
if (@(`$Modeles.Keys).Count) { throw 'Modèle inattendu' }
if (`$Ui.IndiceVocalLocal.Text -notlike 'Installer la voix*') { throw "Voix absente : `$(`$Ui.IndiceVocalLocal.Text)" }
if (`$MarqueEssai -ne '$attendu') { throw "Version ouverte : `$MarqueEssai" }
Select-PageHub 'serveur'; Select-PageHub 'claude'
"@, (New-Object Text.UTF8Encoding($true)))
    $env:HUB_FAUX_MODELES = "$d\modeles"
    $p = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$T\installe\Qwen pour Claude\qwen-lanceur.ps1`" -Test `"$d`" -TestScript `"$d\suite.ps1`"" -WindowStyle Hidden -PassThru; [void]$p.Handle
    if (-not $p.WaitForExit(90000)) { $p.Kill(); throw "ECHEC : hub $nom trop long" }
    $err = if (Test-Path "$d\erreurs.txt") { [IO.File]::ReadAllText("$d\erreurs.txt") } else { '' }
    Assert-Vrai ($p.ExitCode -eq 0 -and -not $err -and (Test-Path "$d\fini.txt")) "hub $nom : code $($p.ExitCode) $err"
}
try {
    # la source : les fichiers du programme, tels qu'ils sont ici (même pas encore enregistrés)
    foreach ($f in (Invoke-GitTest $depot ls-files -c -o --exclude-standard -- 'Qwen pour Claude' 'Labo LLM' 'Installateur')) {
        $src = Join-Path $depot $f; if (-not [IO.File]::Exists($src)) { continue }
        $dst = Join-Path "$T\source" $f; [void][IO.Directory]::CreateDirectory((Split-Path $dst -Parent)); [IO.File]::Copy($src, $dst)
    }
    Invoke-GitTest "$T\source" init -q | Out-Null
    $marque = "$T\source\Qwen pour Claude\hub\tests-projet.ps1"; $avant = [IO.File]::ReadAllText($marque); $bom = New-Object Text.UTF8Encoding($true)
    [IO.File]::WriteAllText($marque, $avant + "`$MarqueEssai = 'ancienne'`r`n", $bom); $v1 = New-Paquet '2099.01.01'
    [IO.File]::WriteAllText($marque, $avant + "`$MarqueEssai = 'neuve'`r`n", $bom); $v2 = New-Paquet '2099.01.02'
    Copy-Item -LiteralPath $v1 -Destination "$T\installe" -Recurse
    [void][IO.Directory]::CreateDirectory("$T\installe\Données\LaboLLM"); [IO.File]::WriteAllText("$T\installe\Données\LaboLLM\temoin.json", '{"a":1}')

    # 1. panne au milieu : un fichier tenu par un autre programme ; tout revient, et l'ancien Hub s'ouvre
    $etat = Get-EtatDossier "$T\installe"
    $tenu = [IO.File]::Open("$T\installe\version.txt", 'Open', 'Read', 'Read')
    $e = ''; try { [void](Install-PaquetHub "$T\installe" $v2 '2099.01.02') } catch { $e = $_.Exception.Message } finally { $tenu.Dispose() }
    Assert-Vrai ($e -like 'Mise à jour annulée.*' -and $e -notlike '*incomplet*') "panne : $e"
    Assert-Vrai ((Get-EtatDossier "$T\installe") -eq $etat) 'panne : l''ancien programme n''est pas revenu à l''identique'
    Open-HubInstalle 'apres-panne' 'ancienne'

    # 2. la même mise à jour, sans panne : la nouvelle version s'ouvre, les données restent
    $r = Install-PaquetHub "$T\installe" $v2 '2099.01.02'
    Assert-Vrai ($r -like 'Hub 2099.01.02 installé. 1 fichiers*') "mise à jour : $r"
    Assert-Vrai ([IO.File]::ReadAllText("$T\installe\Données\LaboLLM\temoin.json") -eq '{"a":1}') 'données touchées'
    Open-HubInstalle 'apres-maj' 'neuve'
    'OK : paquet, panne, retour arrière, mise à jour, et le Hub s''ouvre après chacun'
} finally {
    $env:HUB_FAUX_MODELES = $null
    if (-not $Dossier) { Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue }
}
