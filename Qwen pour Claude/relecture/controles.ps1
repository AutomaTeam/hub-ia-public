# Contrôles de syntaxe lancés avant la relecture par modèle. Rien du projet n'est exécuté ni écrit :
# Python compile les octets (sans exécuter le code), node fait --check, PowerShell et XML sont analysés sans exécution.
# Chargeable sans effet : « . controles.ps1 ».

$script:ControlesGenereDossiers = @('node_modules', 'dist', 'build', 'out', 'vendor', '__pycache__', '.godot', '.import', 'bin', 'obj', '.next')
$script:ControlesGenereFichiers = @('package-lock.json', 'yarn.lock', 'pnpm-lock.yaml', 'poetry.lock', 'cargo.lock', 'uv.lock')
$script:ControlesBinaires = @('.png', '.jpg', '.jpeg', '.gif', '.bmp', '.webp', '.ico', '.tif', '.tiff', '.psd', '.wav', '.mp3', '.ogg', '.flac', '.m4a', '.aac', '.mp4', '.mkv', '.avi', '.mov', '.webm', '.ttf', '.otf', '.woff', '.woff2', '.zip', '.7z', '.rar', '.tar', '.gz', '.tgz', '.bz2', '.xz', '.exe', '.dll', '.so', '.dylib', '.msi', '.bin', '.pdf', '.gguf', '.safetensors', '.onnx', '.pt', '.pth', '.res', '.scn')
$script:ControlesTextes = @('.md', '.txt', '.rst')
$script:ControlesDonnees = @('.json', '.csv', '.yaml', '.yml', '.toml', '.ini', '.xml', '.tscn', '.tres')
# Commentaires et virgules finales retirés des JSON tolérés ; les chaînes sont gardées telles quelles.
$script:ControlesJsonTolere = '"(?:\\.|[^"\\])*"|//[^\r\n]*|/\*[\s\S]*?\*/|,(?=\s*[}\]])'
# Code Python passé par -c : il lit la liste sur stdin et compile sans exécuter. Pas de guillemet double (il passe en argument).
$script:ControlesCodePython = @'
import json,re,sys
Q=chr(34)
P=Q+r'(?:\\.|[^'+Q+r'\\])*'+Q+r'|//[^\r\n]*|/\*[\s\S]*?\*/|,(?=\s*[}\]])'
def cut(m):
    return m.group(0) if m.group(0)[0]==Q else ''
fs=json.loads(sys.stdin.buffer.read().decode('utf-8'))
if isinstance(fs,dict):
    fs=[fs]
out=[]
for f in fs:
    try:
        h=open(f['p'],'rb')
        s=h.read()
        h.close()
        if f['m']=='py':
            compile(s,f['f'],'exec',dont_inherit=True)
        else:
            t=s.decode('utf-8-sig')
            if f['c']:
                t=re.sub(P,cut,t)
            json.loads(t)
    except Exception as e:
        out.append({'f':f['f'],'l':getattr(e,'lineno',None) or 1,'m':str(getattr(e,'msg',None) or e)})
sys.stdout.write(json.dumps(out))
'@
$script:ControlesCodePython = $script:ControlesCodePython -replace "`r", ''

function Get-NatureFichier([string]$chemin) {
    $morceaux = @(($chemin -replace '\\', '/').Split('/') | Where-Object { $_ -ne '' } | ForEach-Object { $_.ToLowerInvariant() })
    if (-not $morceaux.Count) { return 'code' }
    $nom = $morceaux[-1]
    $ext = [IO.Path]::GetExtension($nom)
    $dossiers = @($morceaux | Select-Object -SkipLast 1)
    if (@($dossiers | Where-Object { $ControlesGenereDossiers -contains $_ }).Count -or $nom -match '\.min\.(js|css)$' -or $ControlesGenereFichiers -contains $nom -or @('.map', '.import', '.uid') -contains $ext) { return 'genere' }
    if ($ControlesBinaires -contains $ext) { return 'binaire' }
    if ($ControlesTextes -contains $ext -or @('license', 'changelog') -contains $nom) { return 'texte' }
    if ($ControlesDonnees -contains $ext) { return 'donnees' }
    return 'code'
}

function Add-ConstatControle($liste, [string]$titre, [string]$fichier, [int]$ligne, [string]$probleme, [string]$correction) {
    if ($liste.Count -ge 20) { return }
    if (-not $probleme) { $probleme = $titre }
    [void]$liste.Add([pscustomobject]@{ titre = $titre; gravite = 'bloquant'; fichier = $fichier; ligne = [Math]::Max(1, $ligne); probleme = $probleme; correction = $correction; sur = $true; origine = 'controle' })
}

# Lance un programme sans shell, entrée sur stdin, délai maximal ; rend $null si le délai est dépassé.
function Invoke-ProcessControle([string]$exe, [string]$arguments, [string]$entree, [int]$ms) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $u8 = [Text.UTF8Encoding]::new($false)
    $psi.StandardOutputEncoding = $u8; $psi.StandardErrorEncoding = $u8
    $psi.WorkingDirectory = [IO.Path]::GetTempPath()
    $p = [Diagnostics.Process]::Start($psi)
    try {
        $sortie = $p.StandardOutput.ReadToEndAsync(); $erreur = $p.StandardError.ReadToEndAsync()
        $octets = $u8.GetBytes($entree); $p.StandardInput.BaseStream.Write($octets, 0, $octets.Length); $p.StandardInput.Close()
        if (-not $p.WaitForExit($ms)) { try { $p.Kill() } catch { }; return $null }
        $p.WaitForExit()
        return [pscustomobject]@{ code = $p.ExitCode; out = $sortie.Result; err = $erreur.Result }
    } finally { $p.Dispose() }
}

function Invoke-ControlesRelecture([string]$dir, [string[]]$fichiers, [int]$limiteSec = 20) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $limite = $limiteSec * 1000
    $constats = New-Object System.Collections.ArrayList
    try { $racine = [IO.Path]::GetFullPath($dir).TrimEnd('\') } catch { return @() }
    if (-not $racine -or -not (Test-Path -LiteralPath $racine -PathType Container)) { return @() }

    # Tri par type. Hors du dossier, chemins absolus, absents, vides, > 2 Mo et fichiers générés : ignorés.
    $groupes = @{ ps = @(); xml = @(); json = @(); py = @(); js = @() }
    $vus = @{}
    foreach ($f in @($fichiers | Where-Object { $_ })) {
        if ([IO.Path]::IsPathRooted($f) -or (($f -replace '\\', '/').Split('/') -contains '..')) { continue }
        try { $full = [IO.Path]::GetFullPath((Join-Path $racine $f)) } catch { continue }
        if (-not $full.StartsWith($racine + '\', [StringComparison]::OrdinalIgnoreCase) -or $vus.ContainsKey($full)) { continue }
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
        $info = Get-Item -LiteralPath $full
        if ($info.Length -eq 0 -or $info.Length -gt 2MB) { continue }
        $rel = $full.Substring($racine.Length + 1).Replace('\', '/')
        if ((Get-NatureFichier $rel) -eq 'genere') { continue }
        $vus[$full] = $true
        $ext = [IO.Path]::GetExtension($full).ToLowerInvariant()
        # JSON à commentaires connus : tsconfig, .vscode, .jsonc
        $tol = ($ext -eq '.jsonc') -or ($info.Name -like 'tsconfig*.json') -or ($rel -match '(^|/)\.vscode/')
        $o = [pscustomobject]@{ full = $full; rel = $rel; tol = [bool]$tol }
        if ($ext -in '.ps1', '.psm1') { $groupes.ps += $o }
        elseif ($ext -in '.xml', '.xaml', '.svg') { $groupes.xml += $o }
        elseif ($ext -in '.json', '.jsonc') { $groupes.json += $o }
        elseif ($ext -eq '.py') { $groupes.py += $o }
        elseif ($ext -in '.js', '.mjs', '.cjs') { $groupes.js += $o }
    }

    # Chaque type a son propre try : une panne n'empêche pas les autres.
    foreach ($o in $groupes.ps) {
        if ($sw.ElapsedMilliseconds -ge $limite) { break }
        try {
            $tok = $null; $err = $null
            [void][Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($o.full, [Text.Encoding]::UTF8), [ref]$tok, [ref]$err)
            if ($err.Count) { Add-ConstatControle $constats 'Erreur de syntaxe PowerShell' $o.rel $err[0].Extent.StartLineNumber $err[0].Message 'Corriger la syntaxe à cette ligne.' }
        } catch { }
    }

    foreach ($o in $groupes.xml) {
        if ($sw.ElapsedMilliseconds -ge $limite) { break }
        try {
            $st = New-Object System.Xml.XmlReaderSettings
            # un DOCTYPE est courant dans un SVG : saute, jamais lu (ni entites, ni acces reseau), sans en faire une erreur
            $st.DtdProcessing = [System.Xml.DtdProcessing]::Ignore
            $st.XmlResolver = $null
            $rd = [System.Xml.XmlReader]::Create($o.full, $st)
            try { $doc = New-Object System.Xml.XmlDocument; $doc.XmlResolver = $null; $doc.Load($rd) } finally { $rd.Close() }
        } catch [System.Xml.XmlException] {
            Add-ConstatControle $constats 'XML invalide' $o.rel $_.Exception.LineNumber $_.Exception.Message 'Corriger le XML à cette ligne.'
        } catch { }
    }

    # Python et JSON passent par un seul processus python ; sans python, JSON est lu par PowerShell.
    $mode = @{}; $lot = @()
    foreach ($o in $groupes.py) { $mode[$o.rel] = 'py'; $lot += [pscustomobject]@{ f = $o.rel; p = $o.full; m = 'py'; c = $false } }
    foreach ($o in $groupes.json) { $mode[$o.rel] = 'json'; $lot += [pscustomobject]@{ f = $o.rel; p = $o.full; m = 'json'; c = $o.tol } }
    $py = Get-Command python -ErrorAction SilentlyContinue | Select-Object -First 1
    $pyFait = $false
    if ($lot.Count -and $py -and ($limite - $sw.ElapsedMilliseconds) -gt 0) {
        try {
            $entree = ConvertTo-Json -InputObject @($lot) -Compress
            $r = Invoke-ProcessControle $py.Source ('-I -B -c "' + $script:ControlesCodePython + '"') $entree ($limite - $sw.ElapsedMilliseconds)
            if ($r -and $r.code -eq 0) {
                $items = ConvertFrom-Json -InputObject $r.out
                foreach ($it in $items) {
                    if (-not $it.f) { continue }
                    if ($mode[$it.f] -eq 'py') { Add-ConstatControle $constats 'Erreur de syntaxe Python' $it.f $it.l $it.m 'Corriger la syntaxe à cette ligne.' }
                    else { Add-ConstatControle $constats 'JSON invalide' $it.f $it.l $it.m 'Corriger le JSON à cette ligne.' }
                }
                $pyFait = $true
            }
        } catch { }
    }
    if (-not $pyFait) {
        foreach ($o in $groupes.json) {
            if ($sw.ElapsedMilliseconds -ge $limite) { break }
            try {
                $t = [IO.File]::ReadAllText($o.full, [Text.Encoding]::UTF8)
                if ($o.tol) { $t = [regex]::Replace($t, $script:ControlesJsonTolere, [Text.RegularExpressions.MatchEvaluator]{ param($m) if ($m.Value[0] -eq '"') { $m.Value } else { '' } }) }
                [void](ConvertFrom-Json -InputObject $t)
            } catch {
                if ($_.Exception.Message -match '(?i)dupli|doubl|cl[ée]|\bkeys?\b|propri') { continue }   # limites de ConvertFrom-Json 5.1, pas du fichier
                $ligne = 1; if ($_.Exception.Message -match '(?i)(?:ligne|line) (\d+)') { $ligne = [int]$matches[1] }
                Add-ConstatControle $constats 'JSON invalide' $o.rel $ligne $_.Exception.Message 'Corriger le JSON à cette ligne.'
            }
        }
    }

    # Un processus node --check par fichier, 15 fichiers au plus.
    $node = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1
    foreach ($o in @($groupes.js | Select-Object -First 15)) {
        $reste = $limite - $sw.ElapsedMilliseconds
        if (-not $node -or $reste -le 0) { break }
        try {
            $r = Invoke-ProcessControle $node.Source ('--check "' + $o.full + '"') '' $reste
            # module ES dans un .js, ou JSX : juste, mais refuse par --check selon la version de node. Jamais un « bloquant » a tort
            $faux = $r -and $r.err -match "outside a module|Unexpected token '(export|<)'|await is only valid|Unexpected strict mode"
            if ($r -and $r.code -ne 0 -and -not $faux) {
                $ligne = 1; if ($r.err -match ':(\d+)\r?\n') { $ligne = [int]$matches[1] }
                $msg = 'Erreur de syntaxe.'; if ($r.err -match '(?m)^(\w*Error[^\r\n]*)') { $msg = $matches[1] }
                Add-ConstatControle $constats 'Erreur de syntaxe JavaScript' $o.rel $ligne $msg 'Corriger la syntaxe à cette ligne.'
            }
        } catch { }
    }

    return @($constats.ToArray())
}
