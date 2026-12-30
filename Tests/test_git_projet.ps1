# Git automatique (git-projet.ps1) : dépôts temporaires réels, sans serveur ni modèle. powershell -File Tests\test_git_projet.ps1
param([int]$Partie = 0)   # 0 : lance les trois parties en même temps
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude\git-projet.ps1'
. $script
if (-not $Partie) {
    $enfants = foreach ($n in 2, 3) {
        $psi = New-Object Diagnostics.ProcessStartInfo 'powershell', "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Partie $n"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [Diagnostics.Process]::Start($psi)
        @{ n = $n; pr = $pr; o = $pr.StandardOutput.ReadToEndAsync(); e = $pr.StandardError.ReadToEndAsync() }
    }
}
$T = Join-Path $env:TEMP ("test git é {0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
$avantEnv = @{ HOME = $env:HOME; USERPROFILE = $env:USERPROFILE; GIT_DIR = $env:GIT_DIR }
function Assert($cond, [string]$quoi) { if (-not $cond) { throw "ECHEC : $quoi" } }
function Ecrire([string]$chemin, [string]$texte = 'x') {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($chemin))
    [IO.File]::WriteAllText($chemin, $texte, (New-Object Text.UTF8Encoding($false)))
}
function G([string]$d) { $r = Invoke-GitP $d ([string[]]$args); if (-not $r.ok) { throw "git $args : $($r.erreur)" }; $r.texte }
function Fichiers([string]$d, [string]$c) { @((G $d ls-tree -r --name-only $c) -split "`r?`n" | Where-Object { $_ }) }
function Empreinte([string]$f) { (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash }
function Commit([string]$d, [string]$m) { [void](G $d add -A); [void](G $d -c user.name=Moi -c user.email=moi@ex commit -q -m $m) }
function NouveauDepot([string]$nom) {   # dépôt « de l'utilisateur » : préparé une fois, puis copié
    $modele = Join-Path $T 'modele'
    if (-not (Test-Path $modele)) {
        [void][IO.Directory]::CreateDirectory($modele)
        [void](G $modele init -q -b travail)
        Ecrire "$modele\a.txt" "un`n"; Ecrire "$modele\b.txt" "deux`n"; Commit $modele base
    }
    $d = Join-Path $T $nom
    foreach ($f in Get-ChildItem -LiteralPath $modele -Recurse -Force -File) {
        $c = $d + $f.FullName.Substring($modele.Length)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($c)); [IO.File]::Copy($f.FullName, $c)
    }
    foreach ($v in 'objects', 'refs\heads', 'refs\tags') { [void][IO.Directory]::CreateDirectory("$d\.git\$v") }
    $d
}
try {
    # configuration git propre au test : rien de celle de l'utilisateur
    $env:HOME = Join-Path $T 'maison'
    Ecrire "$env:HOME\.gitconfig" "[core]`n`tautocrlf = false`n"

    function Lancer([string]$fichier, [string]$entree) {
        $psi = New-Object Diagnostics.ProcessStartInfo 'powershell', "-NoProfile -ExecutionPolicy Bypass -File `"$fichier`" -Hook"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [Diagnostics.Process]::Start($psi)
        $o = $pr.StandardOutput.ReadToEndAsync(); $er = $pr.StandardError.ReadToEndAsync()
        $octets = [Text.Encoding]::UTF8.GetBytes($entree)
        $pr.StandardInput.BaseStream.Write($octets, 0, $octets.Length); $pr.StandardInput.Close()
        Assert ($pr.WaitForExit(20000)) 'hook en moins de 20 s'
        Assert ($pr.ExitCode -eq 0) "code 0 : $($pr.ExitCode) $($er.Result)"
        $o.Result
    }
    if ($Partie -le 1) {   # protections et dépôt géré
    # ---- aucune commande vers un autre dépôt
    $source = [IO.File]::ReadAllText($script)
    Assert ($source -notmatch '(?i)\b(push|fetch|pull|remote)\b') 'le moteur ne doit contenir ni push, fetch, pull ni remote'

    # ---- dossiers protégés (lecture seule sur les vrais dossiers)
    foreach ($d in $env:USERPROFILE, [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), (Get-DossierTelechargements),
            [IO.Path]::GetPathRoot($env:SystemRoot), $env:SystemRoot, "$env:SystemRoot\System32", $env:ProgramFiles, $env:APPDATA, $env:LOCALAPPDATA, $env:TEMP,
            [IO.Path]::GetDirectoryName($env:USERPROFILE), '\\serveur\partage', (Join-Path $T 'absent')) {
        Assert ((Test-DossierProtege $d) -ne '') "dossier à protéger : $d"
    }
    $sous = Join-Path $T 'mon projet été'; [void][IO.Directory]::CreateDirectory($sous)
    Assert ((Test-DossierProtege $sous) -eq '') "sous-dossier de TEMP permis : $(Test-DossierProtege $sous)"
    $env:USERPROFILE = Join-Path $T 'profil'   # faux profil : rien ne s'écrit dans le vrai même si le moteur se trompe
    [void][IO.Directory]::CreateDirectory("$env:USERPROFILE\Documents\jeu")
    Assert ((Initialize-GitProjet "$env:USERPROFILE\Documents").etat -eq 'refuse') 'Documents refusé'
    Assert (-not (Test-Path "$env:USERPROFILE\Documents\.git")) 'rien créé dans Documents'
    Assert ((Test-DossierProtege "$env:USERPROFILE\Documents\jeu") -eq '') 'sous-dossier de Documents permis'
    cmd /c mklink /J "$T\raccourci" "$env:USERPROFILE\Documents" | Out-Null
    Assert ((Test-DossierProtege "$T\raccourci") -ne '') 'jonction vers Documents refusée'
    [IO.Directory]::Delete("$T\raccourci")
    # un dépôt dont la racine est protégée : refusé, même depuis un sous-dossier
    [void](G "$env:USERPROFILE\Documents" init -q)
    Assert ((Initialize-GitProjet "$env:USERPROFILE\Documents\jeu").etat -eq 'refuse') 'dépôt à la racine protégée refusé'
    Assert ((Save-VersionProjet "$env:USERPROFILE\Documents\jeu").etat -eq 'refuse') 'pas de version dans un dépôt protégé'
    $env:USERPROFILE = $avantEnv.USERPROFILE

    # ---- limites de taille
    $gros = Join-Path $T 'gros'; 1..6 | ForEach-Object { Ecrire "$gros\d\f$_.txt" '0123456789' }
    $GitAutoMaxFichiers = 5
    Assert ((Initialize-GitProjet $gros).etat -eq 'refuse') 'trop de fichiers'
    Assert (-not (Test-Path "$gros\.git") -and -not (Test-Path "$gros\.gitignore")) 'refus sans trace'
    $GitAutoMaxFichiers = 30000; $GitAutoMaxOctets = 40
    Assert ((Test-DossierProtege $gros) -match 'Go') 'trop d''octets'
    Ecrire "$gros\.gitignore" "d/`n"
    Assert ((Test-DossierProtege $gros) -eq '') 'le contenu exclu ne compte pas'
    $GitAutoMaxOctets = 1GB

    # ---- création
    $env:GIT_DIR = Join-Path $T 'ailleurs'   # variable héritée : doit être ignorée
    $p = $sous
    Ecrire "$p\main.py" "print('é')`n"; Ecrire "$p\sous dossier\notes à lire.txt" "bonjour`n"
    Ecrire "$p\.env" 'CLE=1'; Ecrire "$p\.env.example" 'CLE='; Ecrire "$p\serveur.pem" 'x'; Ecrire "$p\id_rsa" 'x'
    Ecrire "$p\config.py" ('T = "hf_' + ('a' * 30) + '"'); Ecrire "$p\__pycache__\m.pyc"
    $f = [IO.File]::Create("$p\video.bin"); $f.SetLength(21MB); $f.Close()
    $i = Initialize-GitProjet $p
    Assert ($i.etat -eq 'cree' -and $i.gere -and $i.commit) "création : $($i.etat) $($i.raison)"
    Assert (-not (Test-Path $env:GIT_DIR)) 'GIT_DIR hérité ignoré'; $env:GIT_DIR = $null
    $suivis = Fichiers $p HEAD
    Assert ((($suivis | Sort-Object) -join '|') -eq ((@('.env.example', '.gitignore', 'main.py', 'sous dossier/notes à lire.txt') | Sort-Object) -join '|')) "contenu initial : $($suivis -join ', ')"
    $e = @($i.ecartes | ForEach-Object { $_.chemin })
    Assert ((($e | Sort-Object) -join '|') -eq ((@('.env', 'config.py', 'id_rsa', 'serveur.pem', 'video.bin') | Sort-Object) -join '|')) "écartés : $($e -join ', ')"
    Assert ((G $p symbolic-ref HEAD) -eq 'refs/heads/main') 'branche main'
    Assert ((G $p log -1 '--format=%s|%an') -eq 'État de départ|HUB IA') 'premier commit'
    Assert ((G $p rev-parse refs/hub/relu) -eq $i.commit -and (G $p rev-parse refs/hub/derniere) -eq $i.commit) 'refs initiales'
    Assert ([IO.File]::ReadAllText("$p\.gitignore") -match '__pycache__') 'gitignore Python'
    $j = Initialize-GitProjet "$p\sous dossier"
    Assert ($j.etat -eq 'existant' -and $j.gere -and -not (Test-Path "$p\sous dossier\.git")) 'déjà dans un dépôt'

    # ---- versions d'un dépôt géré
    $v = Save-VersionProjet $p 'rien'
    Assert ($v.etat -eq 'rien' -and $v.commit -eq $i.commit) "aucun changement -> rien : $($v.etat) $($v.raison)"
    Ecrire "$p\main.py" "print(2)`n"; Remove-Item "$p\.env.example"; Move-Item -LiteralPath "$p\sous dossier\notes à lire.txt" "$p\sous dossier\notes [1].txt"
    $long = "`n  Ajoute   le menu principal avec les réglages de son, la musique et les effets du jeu complet`nsuite"
    $chrono = [Diagnostics.Stopwatch]::StartNew()
    $v = Save-VersionProjet "$p\sous dossier" $long 'abc-123'
    $mesure = $chrono.ElapsedMilliseconds
    Assert ($v.etat -eq 'enregistre' -and $v.ref -eq 'refs/heads/main') "version : $($v.etat) $($v.raison)"
    Assert ($v.fichiers -eq 3) "3 fichiers changés (renommage compté une fois) : $($v.fichiers)"
    Assert ((G $p status --porcelain --untracked-files=no) -eq '') 'index à jour après la version'
    $s = G $p log -1 '--format=%s'
    Assert ($s.Length -le 72 -and $s.StartsWith('Ajoute le menu principal')) "titre : $s"
    Assert ((G $p log -1 '--format=%B') -match 'Hub-Session: abc-123') 'trailer de session'
    Ecrire "$p\main.py" "print(3)`n"
    $v2 = Save-VersionProjet $p ''
    Assert ((G $p log -1 '--format=%s') -eq 'Modifications par Qwen') 'message vide'
    $liste = @(Get-VersionsProjet $p)
    Assert ($liste.Count -eq 3 -and $liste[0].commit -eq $v2.commit -and $liste[1].session -eq 'abc-123' -and $liste[1].fichiers -eq 3 -and $liste[2].message -eq 'État de départ') "liste : $($liste.Count)"

    # ---- crochets de vérification ajoutés plus tard : pas lancés par le commit automatique
    Ecrire "$p\.git\hooks\pre-commit" "#!/bin/sh`necho non > crochet.txt`nexit 1`n"; Ecrire "$p\.git\hooks\commit-msg" "#!/bin/sh`nexit 1`n"
    Ecrire "$p\main.py" "print(4)`n"
    $v2 = Save-VersionProjet $p 'x'
    Assert ($v2.etat -eq 'enregistre' -and -not (Test-Path "$p\crochet.txt")) "crochets de vérification ignorés : $($v2.etat) $($v2.raison)"
    # un commit qui échoue quand même ne laisse rien à moitié
    Ecrire "$p\.git\hooks\prepare-commit-msg" "#!/bin/sh`nexit 1`n"; Ecrire "$p\main.py" "print(5)`n"
    $v3 = Save-VersionProjet $p 'x'
    Assert ($v3.etat -eq 'erreur' -and -not (Test-Path "$p\.git\index.lock") -and (G $p rev-parse HEAD) -eq $v2.commit) "échec propre : $($v3.etat)"
    Remove-Item "$p\.git\hooks\*" -Include pre-commit, commit-msg, prepare-commit-msg

    # ---- dépôt géré : un fichier suivi qui reçoit un jeton ou dépasse la limite garde son ancien contenu
    Ecrire "$p\main.py" "print(6)`n"; [void](Save-VersionProjet $p)
    Ecrire "$p\.gitignore" ([IO.File]::ReadAllText("$p\.gitignore") + '# hf_' + ('b' * 30)); [void](G $p add .gitignore)   # même déjà préparé dans l'index
    Ecrire "$p\main.py" ('T = "hf_' + ('c' * 30) + '"'); Ecrire "$p\sous dossier\notes [1].txt" ('0' * 2MB)
    Ecrire "$p\neuf.txt" 'n'; $GitAutoMaxMo = 1
    $avant = G $p rev-parse 'HEAD:.gitignore'
    $v = Save-VersionProjet $p
    Assert ($v.etat -eq 'enregistre' -and $v.fichiers -eq 1) "jeton et gros fichier écartés : $($v.etat) $($v.fichiers) $($v.raison)"
    Assert ((G $p show HEAD:main.py) -eq 'print(6)' -and (G $p rev-parse 'HEAD:.gitignore') -eq $avant) 'ancien contenu gardé'
    Assert ((G $p show 'HEAD:sous dossier/notes [1].txt') -eq 'bonjour') 'ancien contenu du gros fichier'
    $e = @($v.ecartes | ForEach-Object { $_.chemin })
    Assert (($e -contains 'main.py') -and ($e -contains '.gitignore') -and ($e -contains 'sous dossier/notes [1].txt')) "cités : $($e -join ', ')"
    Assert ((Save-VersionProjet $p).etat -eq 'rien') 'toujours écartés -> rien'
    $GitAutoMaxMo = 20; [void](G $p reset -q --hard)

    # ---- index.lock étranger : erreur claire, verrou conservé
    Ecrire "$p\.git\index.lock" ''
    $GitAttenteVerrouMs = 400
    $v4 = Save-VersionProjet $p 'x'
    Assert ($v4.etat -eq 'erreur' -and $v4.raison -match 'index\.lock' -and (Test-Path "$p\.git\index.lock")) "verrou : $($v4.etat) $($v4.raison)"
    Remove-Item "$p\.git\index.lock"

    }
    if ($Partie -eq 2) {   # dépôts de l'utilisateur
    # ---- dépôt de l'utilisateur : branche, index et fichiers intacts
    $u = NouveauDepot 'perso été'
    Ecrire "$u\.git\hooks\pre-commit" "#!/bin/sh`necho non >> hook.txt`nexit 1`n"
    Ecrire "$u\a.txt" "préparé`n"; [void](G $u add a.txt); Ecrire "$u\a.txt" "puis modifié`n"
    Ecrire "$u\.env" 'S=1'; [void](G $u add -f .env); Ecrire "$u\neuf.txt" 'n'; Remove-Item "$u\b.txt"
    $idx = Empreinte "$u\.git\index"; $tete = G $u rev-parse HEAD
    $v = Save-VersionProjet $u 'chez moi' 's1'
    Assert ($v.etat -eq 'enregistre' -and $v.ref -like 'refs/hub/versions/*') "version hors branche : $($v.etat) $($v.raison)"
    Assert ((Empreinte "$u\.git\index") -eq $idx) 'index inchangé octet pour octet'
    Assert ((G $u rev-parse HEAD) -eq $tete -and (G $u rev-parse "$($v.commit)^") -eq $tete) 'branche intacte'
    Assert (-not (Test-Path "$u\hook.txt") -and [IO.File]::ReadAllText("$u\a.txt") -eq "puis modifié`n") 'aucun hook, fichiers intacts'
    Assert (((Fichiers $u $v.commit) -join '|') -eq 'a.txt|neuf.txt') "contenu : $((Fichiers $u $v.commit) -join ', ')"
    Assert ((G $u show "$($v.commit):a.txt") -eq 'puis modifié') 'contenu du disque'
    Assert ((G $u rev-parse refs/hub/derniere) -eq $v.commit) 'derniere'
    $w = Save-VersionProjet $u
    Assert ($w.etat -eq 'rien' -and $w.commit -eq $v.commit) 'même contenu -> rien, dernière version'
    Assert (@(Get-VersionsProjet $u).Count -eq 1) 'seules nos versions sont listées'
    Assert ((Initialize-GitProjet $u).gere -eq $false) 'dépôt de l''utilisateur non géré'
    # retour à HEAD après une version : c'est bien un changement
    [void](G $u reset -q --hard); Remove-Item "$u\neuf.txt" -ErrorAction SilentlyContinue
    $w = Save-VersionProjet $u
    Assert ($w.etat -eq 'enregistre') "retour à HEAD enregistré : $($w.etat)"

    # ---- version du Hub puis commit manuel : « rien » et HEAD, jamais une version dépassée
    $c = NouveauDepot 'manuel'; Ecrire "$c\a.txt" 'v1'
    $v = Save-VersionProjet $c; Commit $c 'à la main'
    $w = Save-VersionProjet $c
    Assert ($w.etat -eq 'rien' -and $w.commit -eq (G $c rev-parse HEAD)) "commit manuel : $($w.etat) $($w.commit)"
    Ecrire "$c\a.txt" 'v2'; $v = Save-VersionProjet $c; Ecrire "$c\a.txt" 'v3'; Commit $c 'autre'
    $w = Save-VersionProjet $c
    Assert ($w.etat -eq 'rien' -and $w.commit -eq (G $c rev-parse HEAD)) "commit manuel différent : $($w.etat)"

    # un fichier déjà suivi reste suivi, même s'il s'appelle .env ; anciennes versions oubliées
    $s = NouveauDepot 'suivi'; Ecrire "$s\.env" 'A=1'; [void](G $s add -f .env); Commit $s env
    Ecrire "$s\.env" 'A=2'; $v = Save-VersionProjet $s
    Assert ((G $s show "$($v.commit):.env") -eq 'A=2') '.env suivi conservé'
    Ecrire "$s\b.txt" ('hf_' + ('d' * 30)); $v = Save-VersionProjet $s
    Assert ((G $s show "$($v.commit):b.txt") -like 'hf_*') 'dépôt de l''utilisateur : suivi reste suivi'
    $GitVersionsGardees = 2
    foreach ($n in 1..3) { Ecrire "$s\a.txt" "v$n"; $v = Save-VersionProjet $s }
    Assert (@((G $s for-each-ref '--format=%(refname)' refs/hub/versions/) -split "`r?`n").Count -eq 2) 'anciennes versions oubliées'
    $GitVersionsGardees = 100

    }
    if ($Partie -eq 3) {   # cas particuliers, création ratée, hooks
    # ---- dépôt vide sans commit
    $vide = Join-Path $T 'vide'; [void][IO.Directory]::CreateDirectory($vide); [void](G $vide init -q)
    Assert ((Save-VersionProjet $vide).etat -eq 'rien') 'dépôt vide -> rien'
    Ecrire "$vide\z.txt"; $v = Save-VersionProjet $vide
    Assert ($v.etat -eq 'enregistre' -and $v.fichiers -eq 1 -and -not (Invoke-GitP $vide @('rev-parse', '-q', '--verify', 'HEAD')).ok) "sans commit : $($v.etat) $($v.raison)"

    # ---- HEAD détachée
    $h = NouveauDepot 'detache'; [void](G $h checkout -q --detach); Ecrire "$h\a.txt" 'd'; $tete = G $h rev-parse HEAD
    $v = Save-VersionProjet $h
    Assert ($v.ref -like 'refs/hub/versions/*' -and (G $h rev-parse HEAD) -eq $tete) 'HEAD détachée'

    # ---- fusion en cours avec conflit
    $m = NouveauDepot 'fusion'
    [void](G $m checkout -q -b autre); Ecrire "$m\a.txt" "autre`n"; Commit $m autre
    [void](G $m checkout -q travail); Ecrire "$m\a.txt" "ici`n"; Commit $m ici
    Assert (-not (Invoke-GitP $m @('-c', 'user.name=M', '-c', 'user.email=m@e', 'merge', 'autre')).ok) 'conflit attendu'
    $idx = Empreinte "$m\.git\index"; $tete = G $m rev-parse HEAD
    $v = Save-VersionProjet $m
    Assert ($v.etat -eq 'enregistre' -and $v.ref -like 'refs/hub/versions/*') "fusion : $($v.etat) $($v.raison)"
    Assert ((Empreinte "$m\.git\index") -eq $idx -and (Test-Path "$m\.git\MERGE_HEAD") -and (G $m rev-parse HEAD) -eq $tete) 'fusion intacte'
    Assert ((G $m show "$($v.commit):a.txt") -match '<<<<<<<') 'fichier en conflit enregistré tel quel'

    # ---- dépôt inclus
    $inc = NouveauDepot 'parent'
    [void](NouveauDepot 'parent\lib incluse')
    Ecrire "$inc\c.txt"
    $v = Save-VersionProjet $inc
    Assert ($v.etat -eq 'enregistre' -and ((Fichiers $inc $v.commit) -join '|') -eq 'a.txt|b.txt|c.txt') "dépôt inclus : $($v.etat) $($v.raison)"
    Assert (@($v.ecartes | Where-Object { $_.chemin -eq 'lib incluse/' }).Count -eq 1) 'dépôt inclus signalé'

    # ---- échec en cours de création : aucun .git à moitié fait
    $k = Join-Path $T 'rate'; Ecrire "$k\a.txt"
    Ecrire "$env:HOME\hooks\prepare-commit-msg" "#!/bin/sh`nexit 1`n"
    Ecrire "$env:HOME\.gitconfig" ("[core]`n`thooksPath = `"" + "$env:HOME\hooks".Replace('\', '/') + "`"`n")
    $i = Initialize-GitProjet $k
    Assert ($i.etat -eq 'erreur' -and -not (Test-Path "$k\.git") -and -not (Test-Path "$k\.gitignore") -and (Test-Path "$k\a.txt")) "nettoyage : $($i.etat) $($i.raison)"
    Ecrire "$env:HOME\.gitconfig" "[user]`n`tname = Perso`n`temail = perso@ex`n[commit]`n`tgpgsign = true`n"
    $i = Initialize-GitProjet $k
    Assert ($i.etat -eq 'cree' -and (G $k log -1 '--format=%an') -eq 'Perso') "identité de l'utilisateur, sans signature : $($i.raison)"

    # ---- hook, par un vrai processus
    function Hook([string]$cwd, [string]$journal) {
        $sortie = Lancer $script (@{ session_id = 'sess-9'; transcript_path = $journal; cwd = $cwd } | ConvertTo-Json -Compress)
        Assert ($sortie -eq '') "hook muet : $sortie"
    }
    $journal = Join-Path $T 'discussion été.jsonl'
    Ecrire $journal (@(
        '{"type":"user","message":{"role":"user","content":"Répare le héros qui tombe"}}'
        '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"1","name":"Edit"}]}}'
        '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"1","content":"ok"}]}}'
        '{"type":"user","isMeta":true,"message":{"role":"user","content":"meta"}}'
        '{"type":"user","message":{"role":"user","content":"[verif-tests] relis"}}') -join "`n")
    Ecrire "$k\a.txt" 'nouveau'
    Hook $k $journal
    $lu = G $k log -1 '--format=%s|%(trailers:key=Hub-Session,valueonly,separator=)'
    Assert ($lu -eq 'Répare le héros qui tombe|sess-9') "hook : $lu"
    $sans = Join-Path $T 'sans depot'; Ecrire "$sans\a.txt"
    Hook $sans $journal
    Assert (-not (Test-Path "$sans\.git")) 'le hook ne crée pas de dépôt'
    Hook (Join-Path $T 'absent') ''

    # ---- dépôt géré détaché
    Ecrire "$k\a.txt" 'détaché'; $tete = G $k rev-parse HEAD; [void](G $k checkout -q --detach); $v = Save-VersionProjet $k
    Assert ($v.ref -like 'refs/hub/versions/*' -and (G $k rev-parse refs/heads/main) -eq $tete) 'géré et détaché'

    # ---- chargement par « . » : rien n'est exécuté ni changé, même depuis un script lancé avec -Hook
    $appelant = Join-Path $T 'appelant.ps1'
    [IO.File]::WriteAllText($appelant, "`$ErrorActionPreference = 'Inquire'; `$Hook = 'intact'`r`n. '$script'`r`n`"apres|`$ErrorActionPreference|`$Hook`"`r`n", (New-Object Text.UTF8Encoding($true)))
    $sortie = (Lancer $appelant '').Trim()
    Assert ($sortie -eq 'apres|Inquire|intact') "chargement sans effet : $sortie"

    # ---- chargé dans une fonction d'un autre script (verif-tests.ps1) : réglages et filtres restent actifs
    $f1 = Join-Path $T 'dans-fonction.ps1'
    $jeton = 'hf_' + ('e' * 30)
    Ecrire "$T\f\cle.py" $jeton
    $code = "[Console]::OutputEncoding = [Text.Encoding]::UTF8`r`nfunction Essai {`r`n. '$script'`r`n" +
        "(Format-MessageVersion 'Ajoute $jeton au menu' '').Trim()`r`n" +
        "Get-RaisonEcart '$T\f' 'cle.py' `$true`r`n" +
        "Test-DossierProtege '$T\f'`r`n'fin'`r`n}`r`nEssai`r`n"
    [IO.File]::WriteAllText($f1, $code, (New-Object Text.UTF8Encoding($true)))
    $sortie = @((Lancer $f1 '') -split "`r?`n" | Where-Object { $_ })
    Assert ($sortie.Count -eq 3 -and $sortie[0] -match '^Ajoute \S+ au menu$' -and $sortie[0] -notmatch 'hf_' -and $sortie[1] -match 'jeton|secr' -and $sortie[2] -eq 'fin') "chargement dans une fonction : $($sortie -join ' / ')"
    }
    if (-not $Partie) {
        foreach ($c in $enfants) {
            Assert ($c.pr.WaitForExit(60000)) "partie $($c.n) trop longue"
            Assert ($c.pr.ExitCode -eq 0) "partie $($c.n) : $($c.o.Result) $($c.e.Result)"
        }
        "OK : git-projet (version d'un petit projet : $mesure ms)"
    }
} finally {
    foreach ($c in $enfants) { if (-not $c.pr.HasExited) { [void]$c.pr.WaitForExit(30000) } }
    $env:HOME = $avantEnv.HOME; $env:USERPROFILE = $avantEnv.USERPROFILE; $env:GIT_DIR = $avantEnv.GIT_DIR
    if (Test-Path -LiteralPath "$T\raccourci") { [IO.Directory]::Delete("$T\raccourci") }   # la jonction d'abord
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
