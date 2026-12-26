# Lecture seule. Le Labo écrit capacites.json, une entrée par dossier de modèle.
# Même résolution pour le serveur, le terminal, le Hub et la préparation des sessions distantes.
function Test-PoidsModele([string]$nom, [switch]$ToutesParties) {
    if ($nom -notmatch '\.gguf$' -or $nom -match 'mmproj|^mtp[-_.]|(?:^|[-_.])dflash(?:[-_.]?2)?[-_.]') { return $false }
    return $ToutesParties -or $nom -notmatch '-(?!0*1-of-)\d+-of-\d+\.gguf$'
}

function Resolve-ProjecteurModele([string]$racine, [string]$dossier, [string]$chemin) {
    if (-not $chemin -or $chemin -notmatch '^[A-Za-z]:[\\/][^:]+$') { return '' }
    try {
        $f = [IO.FileInfo]::new([IO.Path]::GetFullPath($chemin))
        if ($f.Name -notmatch 'mmproj.*\.gguf$' -or $f.Directory.Parent.FullName -ne $racine) { return '' }
        if ($f.Directory.Name -ne $dossier) {
            # Seules ces variantes vérifiées partagent le projecteur du Q4.
            if ($f.Directory.Name -ne 'qwen4-35b-a3b-ud-q4_k_m' -or $f.Name -ne 'mmproj-F16.gguf' -or
                $dossier -notin 'qwen4-35b-a3b-uncensored-q4_k_m','qwen4-35b-a3b-turbo-brilliance-v2.0-200x-neo-q8_0') { return '' }
        }
        foreach ($element in $f.Directory.Parent, $f.Directory, $f) {
            if (-not $element.Exists -or ($element.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return '' }
        }
        return $f.FullName
    } catch { return '' }
}

function Get-CapacitesModele([string]$fichier) {
    $resultat = @{ vision = $false; tools = $true; projector = ''; erreur = $false
                   codeMode = $false; codeConfig = ''; codeOff = '' }
    if (-not $fichier) { $resultat.tools = $false; return $resultat }
    $dir = [IO.DirectoryInfo]::new([IO.Path]::GetDirectoryName($fichier))
    $dossier = $dir.Name.ToLowerInvariant()
    $racine = [IO.Path]::GetFullPath((Join-Path $AiDir 'HuggingFace'))
    $prefs = Join-Path $AiDir 'capacites.json'
    $option = $null
    if ([IO.File]::Exists($prefs)) {
        try {
            $config = [IO.File]::ReadAllText($prefs) | ConvertFrom-Json -ErrorAction Stop
            $option = $config.PSObject.Properties[$dossier].Value
        } catch {
            # Une configuration illisible ne doit pas réactiver les outils par défaut.
            $resultat.erreur = $true; $resultat.tools = $false
            return $resultat
        }
    }
    if ($option -and $option.PSObject.Properties['tools']) { $resultat.tools = ($option.tools -is [bool] -and $option.tools) }
    # La vision et Code Mode sont indépendants. Une préférence par dossier de modèle.
    if ($dir.Parent.FullName -eq $racine -and $dossier -match '^[a-z0-9._-]+$' -and
        $dossier -match '^(qwen4|muse-glimmer)(?:[-_.]|$)') {
        $cm = Join-Path (Split-Path $AiDir -Parent) 'CodeMode'
        $configCm = Join-Path $cm 'mcp.json'
        if ([IO.File]::Exists($configCm) -and [IO.File]::Exists((Join-Path $cm 'lib\_quickjs.pyd'))) {
            $resultat.codeConfig = $configCm
            $resultat.codeOff = Join-Path $cm "$dossier.off"
            $resultat.codeMode = $resultat.tools -and -not [IO.File]::Exists($resultat.codeOff)
        }
    }
    if ($option -and $option.PSObject.Properties['vision'] -and ($option.vision -isnot [bool] -or -not $option.vision)) { return $resultat }
    if ($dir.Parent.FullName -ne $racine) { return $resultat }
    if ($option -and $option.PSObject.Properties['projector']) {
        $candidat = [string]$option.projector
    } elseif ($dossier -in 'qwen4-35b-a3b-ud-q4_k_m','qwen4-35b-a3b-uncensored-q4_k_m') {
        $candidat = Join-Path $racine 'qwen4-35b-a3b-ud-q4_k_m\mmproj-F16.gguf'
    } else {
        $candidat = (Get-ChildItem -LiteralPath $dir.FullName -Filter '*mmproj*.gguf' -File -ErrorAction SilentlyContinue |
                      Sort-Object Name | Select-Object -First 1).FullName
    }
    $resultat.projector = Resolve-ProjecteurModele $racine $dossier $candidat
    $resultat.vision = [bool]$resultat.projector
    return $resultat
}

# Installation Windows ou version autonome dans le profil.
function Find-BlenderHub {
    foreach ($base in (Join-Path $env:ProgramFiles 'Blender Foundation'), (Join-Path $env:LOCALAPPDATA 'Programs\Blender Foundation')) {
        foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -Filter 'Blender *' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
            $exe = Join-Path $d.FullName 'blender.exe'
            if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
        }
    }
}
