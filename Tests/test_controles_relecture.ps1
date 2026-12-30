# Tests des contrôles de syntaxe de la relecture. Rien n'est exécuté ni écrit hors du dossier temporaire du test.
# Lancer seul : powershell -NoProfile -File Tests\test_controles_relecture.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\Qwen pour Claude\relecture\controles.ps1')
$u8 = [Text.UTF8Encoding]::new($false)
$bom = [Text.UTF8Encoding]::new($true)
$racine = Join-Path ([IO.Path]::GetTempPath()) ('essai controles é ' + [guid]::NewGuid().ToString('N'))
$pyPresent = [bool](Get-Command python -ErrorAction SilentlyContinue)
$nodePresent = [bool](Get-Command node -ErrorAction SilentlyContinue)
function Set-Fichier([string]$chemin, [string]$texte, $enc = $u8) { New-Item -ItemType Directory -Force (Split-Path $chemin) | Out-Null; [IO.File]::WriteAllText($chemin, $texte, $enc) }
function Test-Ok([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Contrôles : $quoi" } }

try {
    $projet = Join-Path $racine 'Mon projet é'
    New-Item -ItemType Directory -Force $projet | Out-Null

    # 1. Nature d'après le chemin seul
    $cas = @{ 'src/app.py' = 'code'; 'node_modules/x/a.js' = 'genere'; 'dist\a.js' = 'genere'; 'web/app.min.js' = 'genere'; 'a.map' = 'genere'
        'package-lock.json' = 'genere'; 'x/__pycache__/m.pyc' = 'genere'; 'a.uid' = 'genere'; 'bin/tool.py' = 'genere'
        'img/Logo.PNG' = 'binaire'; 'modele/m.gguf' = 'binaire'; 'Assets/x.res' = 'binaire'
        'doc/Guide é.md' = 'texte'; 'LICENSE' = 'texte'; 'CHANGELOG' = 'texte'; 'lib/bin.txt' = 'texte'
        'data/config.json' = 'donnees'; 'scene.tscn' = 'donnees'; 'ressource.tres' = 'donnees'; 'scripts/main.gd' = 'code' }
    foreach ($k in $cas.Keys) { $n = Get-NatureFichier $k; Test-Ok ($n -eq $cas[$k]) "nature de $k : $n au lieu de $($cas[$k])" }

    # 2. Fichiers justes et faux, avec accents, espaces, BOM
    Set-Fichier (Join-Path $projet 'ok.py') "def f(x):`n    return x + 1`n"
    Set-Fichier (Join-Path $projet 'bom.py') "# é`nprint('ok')`n" $bom
    Set-Fichier (Join-Path $projet 'bad.py') "x = 1`ny = (2`nz = 3`n"
    Set-Fichier (Join-Path $projet 'bombad.py') "a = 1`nb = 2`nif a`n    pass`n" $bom
    Set-Fichier (Join-Path $projet 'sous dossier é\x y.py') "print(`n"
    $marque = Join-Path $projet 'execute.txt'
    Set-Fichier (Join-Path $projet 'side.py') "open(r'$marque', 'w').write('execute')`n"
    Set-Fichier (Join-Path $projet 'ok.ps1') "function Get-Essai { 'a' }`n"
    Set-Fichier (Join-Path $projet 'bom.ps1') "# é`n'ok'`n" $bom
    Set-Fichier (Join-Path $projet 'bad.ps1') "'a'`n'b'`nif (`n"
    Set-Fichier (Join-Path $projet 'ok.json') '{"a": 1, "b": [1, 2]}'
    Set-Fichier (Join-Path $projet 'bad.json') "{`n  ""a"": 1`n  ""b"": 2`n}"
    Set-Fichier (Join-Path $projet 'commentaire.json') "{ // c`n}"
    Set-Fichier (Join-Path $projet '.vscode\settings.json') "{`n // c`n ""a"": 1, /* x */`n ""b"": [1,],`n}"
    Set-Fichier (Join-Path $projet 'tsconfig.base.json') "{`n // c`n ""a"": 1,`n}"
    Set-Fichier (Join-Path $projet 'tsconfig.bad.json') "{`n // c`n ""a"": 1`n"
    if ($pyPresent) { Set-Fichier (Join-Path $projet 'cles.json') '{"": 1, "a": 1, "a": 2}' }
    Set-Fichier (Join-Path $projet 'ok.xml') '<?xml version="1.0"?><a><b/></a>'
    Set-Fichier (Join-Path $projet 'bad.xml') "<a>`n<b>`n</a>"
    Set-Fichier (Join-Path $projet 'dtd.xml') '<!DOCTYPE a [<!ENTITY e SYSTEM "file:///C:/Windows/win.ini">]><a>&e;</a>'
    Set-Fichier (Join-Path $projet 'ok.svg') '<svg xmlns="http://www.w3.org/2000/svg"/>'
    if ($nodePresent) {
        Set-Fichier (Join-Path $projet 'ok.js') "var a = 1;`n"
        Set-Fichier (Join-Path $projet 'bad.js') "var a = 1;`nconst = ;`n"
    }

    # 3. Ignorés : générés, vides, trop gros, hors du dossier, absolus
    Set-Fichier (Join-Path $projet 'node_modules\paquet\bad.py') "(`n"
    Set-Fichier (Join-Path $projet 'vide.py') ''
    Set-Fichier (Join-Path $projet 'gros.py') ('(' * (2MB + 1))
    Set-Fichier (Join-Path $racine 'hors.py') "(`n"

    $attendus = @{ 'bad.py' = 2; 'bombad.py' = 3; 'sous dossier é/x y.py' = 1; 'bad.ps1' = 3; 'bad.json' = 3; 'commentaire.json' = 1
        'tsconfig.bad.json' = -1; 'bad.xml' = 3; 'dtd.xml' = 1 }
    if ($nodePresent) { $attendus['bad.js'] = 2 }
    $liste = @('bad.py', 'bombad.py', 'sous dossier é\x y.py', 'side.py', 'bom.py', 'ok.py', 'ok.ps1', 'bom.ps1', 'bad.ps1', 'ok.json', 'bad.json', 'commentaire.json',
        '.vscode/settings.json', 'tsconfig.base.json', 'tsconfig.bad.json', 'ok.xml', 'bad.xml', 'dtd.xml', 'ok.svg', 'node_modules/paquet/bad.py', 'vide.py', 'gros.py',
        '..\hors.py', (Join-Path $racine 'hors.py'), 'inexistant.py', 'bad.py')
    if ($pyPresent) { $liste += 'cles.json' }
    if ($nodePresent) { $liste += @('ok.js', 'bad.js') }
    $res = @(Invoke-ControlesRelecture $projet $liste 20)

    Test-Ok ($res.Count -eq $attendus.Count) "$($res.Count) constats au lieu de $($attendus.Count) : $(($res | ForEach-Object { $_.fichier + ':' + $_.ligne }) -join ', ')"
    foreach ($k in $attendus.Keys) {
        $c = @($res | Where-Object { $_.fichier -eq $k })
        Test-Ok ($c.Count -eq 1) "constat attendu pour $k"
        if ($attendus[$k] -gt 0) { Test-Ok ($c[0].ligne -eq $attendus[$k]) "$k : ligne $($c[0].ligne) au lieu de $($attendus[$k])" }
    }
    $c = @($res | Where-Object { $_.fichier -eq 'bad.py' })[0]
    Test-Ok ($c.titre -eq 'Erreur de syntaxe Python' -and $c.gravite -eq 'bloquant' -and $c.origine -eq 'controle' -and $c.sur -eq $true -and $c.probleme -and $c.correction) 'forme du constat'
    Test-Ok (-not (Test-Path -LiteralPath $marque)) 'un .py a été exécuté (execute.txt créé)'
    Test-Ok (-not (Get-ChildItem -LiteralPath $racine -Recurse -Force -Directory -Filter '__pycache__')) '__pycache__ créé'
    if (-not $pyPresent) { Write-Output 'Note : python absent, contrôles Python et JSON-python non exécutés' }
    if (-not $nodePresent) { Write-Output 'Note : node absent, contrôle JavaScript non exécuté' }

    # 4. Budget : 0 seconde, rien ; plus de 20 constats, 20 au plus
    Test-Ok (@(Invoke-ControlesRelecture $projet @('bad.py') 0).Count -eq 0) 'budget nul : un contrôle a tourné'
    Set-Fichier (Join-Path $projet 'lot\b.py') ''
    1..25 | ForEach-Object { Set-Fichier (Join-Path $projet "beaucoup\b$_.py") "(`n" }
    $beaucoup = @(1..25 | ForEach-Object { "beaucoup/b$_.py" })
    Test-Ok (@(Invoke-ControlesRelecture $projet $beaucoup 20).Count -eq 20) 'plus de 20 constats'

    # 5. Temps : 20 fichiers Python valides
    1..20 | ForEach-Object { Set-Fichier (Join-Path $projet "vingt\f$_.py") "x = $_`n" }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r20 = @(Invoke-ControlesRelecture $projet @(1..20 | ForEach-Object { "vingt/f$_.py" }) 20)
    $t20 = $sw.ElapsedMilliseconds
    Test-Ok ($r20.Count -eq 0) '20 fichiers valides : constat faux'
    Write-Output "Temps 20 fichiers Python : $t20 ms"

    Write-Output "OK : contrôles de relecture ($($res.Count) constats attendus et trouvés, 20 fichiers Python en $t20 ms)"
} finally {
    Remove-Item -LiteralPath $racine -Recurse -Force -ErrorAction SilentlyContinue
}
