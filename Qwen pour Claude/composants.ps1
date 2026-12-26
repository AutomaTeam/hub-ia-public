# Logiciels autour du hub : ce qui est indispensable (installé d'office s'il manque) et ce qui est facultatif (au choix).
# Chargé (dot-source) par l'installateur (install.ps1, travail.ps1), qwen-claude.ps1 et le hub. Rien n'est installé ici.
#   genre  : requis | facultatif
#   taille : téléchargement en Go (ordre de grandeur, décembre 2026)
#   winget : identifiant dans le catalogue officiel de Windows ; url : page officielle, si le catalogue ne répond pas
$Composants = @(
    [pscustomobject]@{ cle = 'vcredist'; genre = 'requis'; nom = 'Visual C++ (Microsoft)'; taille = 0.02; winget = ''; url = 'https://aka.ms/vc14/vc_redist.x64.exe'
        pourquoi = 'Bibliothèques de Windows sans lesquelles le moteur ne démarre pas.' }
    [pscustomobject]@{ cle = 'git'; genre = 'requis'; nom = 'Git'; taille = 0.07; winget = ''; url = 'https://git-scm.com/downloads/win'
        pourquoi = 'Permet à Qwen de lancer des commandes, et de revenir en arrière dans un projet.' }
    [pscustomobject]@{ cle = 'webview2'; genre = 'requis'; nom = 'WebView2 (Microsoft)'; taille = 0.18; winget = ''; url = 'https://go.microsoft.com/fwlink/p/?LinkId=2124703'
        pourquoi = 'Affiche le Labo et les projets dans le hub. Déjà présent sur presque tous les PC.' }

    [pscustomobject]@{ cle = 'python'; genre = 'facultatif'; nom = 'Python'; taille = 0.03; winget = 'Python.Python.3.13'; url = 'https://www.python.org/downloads/windows/'
        pourquoi = 'Pour que Qwen écrive et teste de petits programmes. Utile à presque tout le monde.' }
    [pscustomobject]@{ cle = 'node'; genre = 'facultatif'; nom = 'Node.js'; taille = 0.03; winget = 'OpenJS.NodeJS.LTS'; url = 'https://nodejs.org/'
        pourquoi = 'Pour créer des sites et des applications web.' }
    [pscustomobject]@{ cle = 'blender'; genre = 'facultatif'; nom = 'Blender'; taille = 0.4; winget = 'BlenderFoundation.Blender'; url = 'https://www.blender.org/download/'
        pourquoi = 'Pour la 3D : Qwen peut écrire et lancer des scripts Blender.' }
    [pscustomobject]@{ cle = 'godot'; genre = 'facultatif'; nom = 'Godot'; taille = 0.08; winget = 'GodotEngine.GodotEngine'; url = 'https://godotengine.org/download/windows/'
        pourquoi = 'Pour créer des jeux : léger, gratuit, bien connu de Qwen.' }
    [pscustomobject]@{ cle = 'unity'; genre = 'facultatif'; nom = 'Unity Hub'; taille = 0.2; winget = 'Unity.UnityHub'; url = 'https://unity.com/download'
        pourquoi = 'Pour créer des jeux avec Unity. L''éditeur (plusieurs Go) se choisit ensuite dans Unity Hub, avec un compte Unity.' }
    [pscustomobject]@{ cle = 'tailscale'; genre = 'facultatif'; nom = 'Tailscale'; taille = 0.05; winget = 'Tailscale.Tailscale'; url = 'https://tailscale.com/download/windows'
        pourquoi = 'Pour parler à Qwen depuis un téléphone. Demande un compte Tailscale (gratuit).' }
    [pscustomobject]@{ cle = 'docker'; genre = 'facultatif'; nom = 'Docker Desktop'; taille = 0.6; winget = 'Docker.DockerDesktop'; url = 'https://www.docker.com/products/docker-desktop/'
        pourquoi = 'Seulement pour les tests de programmation isolés du Labo. Lourd : à laisser de côté en cas de doute.' }
)

function Get-ProgrammesWindows { return @($env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs')) | Where-Object { $_ } }
# le bash de Git (Claude Code en a besoin pour lancer des commandes) : celui du hub, sinon celui du PC
function Get-GitBash([string]$donnees = '', [switch]$SeulementHub) {
    $racines = @()
    if ($donnees) { $racines += Join-Path $donnees 'Git' }
    if (-not $SeulementHub) {
        foreach ($g in @(Get-Command git.exe -All -ErrorAction SilentlyContinue)) {
            $d = Split-Path $g.Source -Parent                                   # ...\Git\cmd, ...\Git\bin ou ...\Git\mingw64\bin
            $racines += (Split-Path $d -Parent); $racines += (Split-Path (Split-Path $d -Parent) -Parent)
        }
        foreach ($d in Get-ProgrammesWindows) { $racines += Join-Path $d 'Git' }
    }
    foreach ($r in $racines) { if ($r) { $b = Join-Path $r 'bin\bash.exe'; if (Test-Path -LiteralPath $b) { return $b } } }
    return ''
}
function Find-UnityHub {
    foreach ($d in Get-ProgrammesWindows) { $e = Join-Path $d 'Unity Hub\Unity Hub.exe'; if (Test-Path -LiteralPath $e) { return $e } }
    $e = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\UnityHub.exe'
    if (Test-Path -LiteralPath $e) { return $e }
    return ''
}
# éditeur Unity le plus récent (installé par Unity Hub)
function Find-UnityEditeur {
    $d = @(Get-ChildItem -LiteralPath (Join-Path $env:ProgramFiles 'Unity\Hub\Editor') -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($x in $d) { $e = Join-Path $x.FullName 'Editor\Unity.exe'; if (Test-Path -LiteralPath $e) { return $e } }
    return ''
}
function Test-Composant([string]$cle, [string]$donnees = '', [switch]$SeulementHub) {
    switch ($cle) {
        'git' { return [bool](Get-GitBash $donnees -SeulementHub:$SeulementHub) }
        'vcredist' {
            # le moteur est compilé avec un Visual C++ récent : une version plus ancienne que 14.40 le fait planter
            $f = Get-Item -LiteralPath (Join-Path $env:WINDIR 'System32\msvcp140.dll') -ErrorAction SilentlyContinue
            return [bool]($f -and (Test-Path -LiteralPath (Join-Path $env:WINDIR 'System32\vcruntime140_1.dll')) -and
                          [version]"$($f.VersionInfo.FileMajorPart).$($f.VersionInfo.FileMinorPart)" -ge [version]'14.40')
        }
        'webview2' {
            $id = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
            foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\$id", "HKLM:\SOFTWARE\$id", "HKCU:\Software\$id") {
                $v = (Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue).pv
                if ($v -and $v -ne '0.0.0.0') { return $true }
            }
            return $false
        }
        'python' { return [bool]@(Get-Command python.exe, py.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*\WindowsApps\*' }).Count }
        'node' { return [bool](Get-Command node.exe -ErrorAction SilentlyContinue) }
        'blender' {
            foreach ($d in Get-ProgrammesWindows) { if (Get-ChildItem -Path (Join-Path $d 'Blender Foundation\*\blender.exe') -ErrorAction SilentlyContinue) { return $true } }
            return $false
        }
        'godot' { return [bool]@(Get-Command 'godot*.exe' -ErrorAction SilentlyContinue).Count }
        'unity' { return [bool]((Find-UnityHub) -or (Find-UnityEditeur)) }
        'tailscale' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe')) }
        'docker' { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe')) }
    }
    return $false
}

# Chemins de recherche des programmes : un logiciel installé pendant que le hub (ou l'explorateur) tourne n'est visible
# que dans le registre. On ajoute ce qui manque, et le Git du hub quand le PC n'en a pas. Ne change que ce processus.
function Update-Chemins([string]$donnees = '') {
    $vus = @{}; foreach ($x in $env:Path -split ';') { if ($x) { $vus[$x.TrimEnd('\').ToLowerInvariant()] = $true } }
    $plus = @()
    foreach ($portee in 'Machine', 'User') {
        foreach ($x in ([string][Environment]::GetEnvironmentVariable('Path', $portee)) -split ';') {
            $c = $x.Trim().TrimEnd('\')
            if ($c -and -not $vus[$c.ToLowerInvariant()]) { $vus[$c.ToLowerInvariant()] = $true; $plus += $x.Trim() }
        }
    }
    if ($plus.Count) { $env:Path = $env:Path.TrimEnd(';') + ';' + ($plus -join ';') }
    if ($donnees -and -not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
        $g = Join-Path $donnees 'Git\cmd'
        if (Test-Path -LiteralPath (Join-Path $g 'git.exe')) { $env:Path = $env:Path.TrimEnd(';') + ';' + $g }
    }
}
