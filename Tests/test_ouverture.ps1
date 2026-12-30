# Moteur C# garde en cache : compile une fois, repare s'il est abime, remplace si le code change, secours sans cache.
# La coque de la fenetre est verifiee par les hubs d'essai (test_navigation).
$ErrorActionPreference = 'Stop'
$hub = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude\hub'
$dir = Join-Path $env:TEMP ('HubNatif-' + [guid]::NewGuid().ToString('N')); $cache = Join-Path $dir 'cache été'
[void][IO.Directory]::CreateDirectory($dir)
# chaque ouverture est un vrai processus ; $code : ajoute au C#, pour simuler une nouvelle version
$essai = Join-Path $dir 'essai.ps1'
[IO.File]::WriteAllText($essai, @'
param($Hub, $Cache, $Code)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, Microsoft.VisualBasic
. (Join-Path $Hub 'natif.ps1')
if ($Code) { $membresNatifs += $Code }
Import-Natif $Cache
[QwenUi.Natif]::ActiverTactile()
$r = [QwenUi.Natif+RechercheDiscussions]::new("$Cache\rien", 'x', '', 5); while (-not $r.Finie) { [Threading.Thread]::Sleep(5) }
[string][IO.Path]::GetFileName([QwenUi.Natif].Assembly.Location)
'@, (New-Object Text.UTF8Encoding $true))
function Ouvrir([string]$c, [string]$code = '') { return (@(powershell.exe -NoProfile -ExecutionPolicy Bypass -File $essai $hub $c $code) -join '') }
function Dlls { return @(Get-ChildItem -LiteralPath $cache -Filter *.dll | ForEach-Object Name) }
try {
    $a = Ouvrir $cache
    if ($a -notmatch '^natif-[a-f0-9]{24}\.dll$' -or (Dlls) -join ',' -ne $a) { throw "Premiere ouverture : $a / $((Dlls) -join ',')" }
    $date = (Get-Item -LiteralPath "$cache\$a").LastWriteTimeUtc
    # chemin avec des / : le menage ne doit pas effacer le moteur en service
    if ((Ouvrir $cache.Replace('\', '/')) -ne $a -or (Get-Item -LiteralPath "$cache\$a").LastWriteTimeUtc -ne $date) { throw 'Recompile sans raison' }
    # abime : cette ouverture marche quand meme, la suivante reconstruit
    [IO.File]::WriteAllText("$cache\$a", 'abime')
    [void](Ouvrir $cache); if ((Ouvrir $cache) -ne $a) { throw 'Moteur abime non reconstruit' }
    # nouvelle version : autre fichier, l'ancien est retire
    $b = Ouvrir $cache 'public static int Nouveau() { return 1; }'
    if ($b -eq $a -or (Dlls) -join ',' -ne $b) { throw "Nouvelle version : $b / $((Dlls) -join ',')" }
    # cache impossible (un fichier a la place du dossier) : compile en memoire
    [IO.File]::WriteAllText("$dir\fichier", 'x')
    if (Ouvrir "$dir\fichier") { throw 'Secours en memoire' }
    if ($LASTEXITCODE) { throw 'Le Hub ne s''ouvre pas sans cache' }
    'OK : moteur garde, repare, remplace, et secours sans cache.'
} finally {
    if ((Split-Path $dir -Leaf) -match '^HubNatif-[a-f0-9]{32}$') { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
