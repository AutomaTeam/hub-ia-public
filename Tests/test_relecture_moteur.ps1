# Windows PowerShell 5.1. Moteur de relecture sur de vrais dépôts temporaires, sans contacter de modèle.
$ErrorActionPreference = 'Stop'
$root = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude'
$travail = Join-Path $env:TEMP ('HubRelectureMoteur-' + [guid]::NewGuid().ToString('N'))
$QwenConfigDir = Join-Path $travail 'config'
$utf8 = New-Object Text.UTF8Encoding($false)
function Verifier($condition, [string]$message) { if (-not $condition) { throw "ECHEC : $message" } }
function Echoue([scriptblock]$b, [string]$message) { $ok = $false; try { & $b | Out-Null } catch { $ok = $true }; Verifier $ok $message }
function Git-Test([string]$depot) {
    $r = Invoke-GitRelecture $depot (@('-c', 'user.name=Test', '-c', 'user.email=t@local', '-c', 'core.autocrlf=false') + $args)
    if (-not $r.ok) { throw "git $args : $($r.erreur)" }
    return $r.texte.Trim()
}
function Ecrire([string]$depot, [string]$f, [string]$texte) {
    $c = Join-Path $depot $f; [void][IO.Directory]::CreateDirectory((Split-Path $c)); [IO.File]::WriteAllText($c, $texte, $utf8)
}
function Valider([string]$depot, [string]$msg) { [void](Git-Test $depot add -A); [void](Git-Test $depot commit -q --allow-empty -m $msg); return Git-Test $depot rev-parse HEAD }
function Nouveau([string]$nom) { $d = Join-Path $travail $nom; [void][IO.Directory]::CreateDirectory($d); [void](Git-Test $d init -q); return $d }
function Lignes([int]$n, [string]$p = 'valeur') { return ((1..$n | ForEach-Object { "    $p$_ = $_" }) -join "`n") + "`n" }

try {
    . "$root\relecture\relecture.ps1"
    # doublures : controles.ps1 est testé à part
    function Get-NatureFichier([string]$chemin) {
        if ($chemin -like '*.png') { return 'binaire' }
        if ($chemin -like 'dist/*') { return 'genere' }
        if ($chemin -like '*.md') { return 'texte' }
        return 'code'
    }
    $script:controlesFaux = @()
    function Invoke-ControlesRelecture([string]$dir, [string[]]$fichiers, [int]$limiteSec = 20) { $script:controles_vus = $fichiers; $script:controlesFaux }
    [void][IO.Directory]::CreateDirectory($travail)
    $env:GIT_DIR = Join-Path $travail 'leurre'   # héritée d'un crochet git : doit être ignorée

    # ---- base de départ ----
    $d = Nouveau 'Projet été'
    Ecrire $d 'a.py' "x = 1`n"; $c1 = Valider $d un
    Verifier ((Get-BaseRelecture $d 'qwen' $c1) -eq $ArbreVide) 'base : un seul commit'
    Ecrire $d 'a.py' "x = 2`n"; $c2 = Valider $d deux
    Verifier ((Get-BaseRelecture $d 'qwen' $c2) -eq $c1) 'base : parent de HEAD'
    $photo = Git-Test $d commit-tree "$c2^{tree}" -p $c2 -m photo
    Verifier ((Get-BaseRelecture $d 'qwen' $photo) -eq $c2) 'base : HEAD quand la tête diffère'
    [void](Git-Test $d config hub.gere true)
    Ecrire $d 'a.py' "x = 3`n"; $c3 = Valider $d trois
    Verifier ((Get-BaseRelecture $d 'qwen' $c3) -eq $c1) 'base : premier commit du dépôt géré'
    Set-MarqueurRelu $d $c2 'qwen'
    Verifier ((Get-BaseRelecture $d 'qwen' $c3) -eq $c2) 'base : marqueur relu'
    Verifier ((Get-BaseRelecture $d 'claude' $c3) -eq $c1) 'base : marqueurs séparés'
    Verifier ((Git-Test $d rev-parse refs/hub/relu) -eq $c2) 'refs/hub/relu posé'
    $orphelin = Git-Test $d commit-tree "$c2^{tree}" -m orphelin
    Set-MarqueurRelu $d $orphelin 'claude'
    Verifier ((Get-BaseRelecture $d 'claude' $c3) -eq $c1) 'base : marqueur sans histoire commune écarté'
    Echoue { Set-MarqueurRelu $d 'inexistant' 'qwen' } 'marqueur sur version inconnue'

    # ---- plan : renommage, accents, nouveau, supprimé, généré, binaire, numéros ----
    $d = Nouveau 'plan'
    $corps = "def calcul():`n" + (Lignes 30) + "    return 0`n"
    Ecrire $d 'src/gros été.py' $corps
    Ecrire $d 'src/vieux.py' (Lignes 12 'stable')
    Ecrire $d 'src/mort.py' "a = 1`nb = 2`n"
    $b = Valider $d base
    Ecrire $d 'src/gros été.py' ($corps.Replace('return 0', 'return 1'))
    [void](Git-Test $d mv src/vieux.py src/neuf.py)
    Remove-Item -LiteralPath "$d\src\mort.py"
    Ecrire $d 'src/créé.py' "print('été')`n"
    Ecrire $d 'dist/app.js' "var a;`n"
    Ecrire $d 'image.png' "png`n"
    Ecrire $d 'blob.py' "a$([char]0)b"
    $t = Valider $d suite
    $p = Get-PlanRelecture $d $b $t
    $texte = ($p.lots | ForEach-Object { $_.texte }) -join "`n"
    Verifier ($p.generes -eq 3) "générés/binaires comptés ($($p.generes))"
    Verifier ($texte -notmatch 'dist/app\.js|image\.png|blob\.py') 'généré absent du diff'
    Verifier ($texte.Contains('=== src/neuf.py (renommé depuis src/vieux.py) ===')) 'renommage'
    Verifier ($texte -notmatch 'stable5') 'renommage pur : contenu non recopié'
    Verifier ($texte.Contains('=== src/mort.py (supprimé) ===') -and $texte.Contains("`n-b = 2")) 'supprimé'
    Verifier ($texte.Contains("=== src/créé.py (nouveau) ===`n@@`n1 +print('été')")) 'nouveau, accents, numéro'
    Verifier ($texte.Contains("32 +    return 1`n") -and $texte.Contains("1  def calcul():") -and $texte.Contains("-    return 0")) "contexte de fonction et numéros : $texte"
    Verifier ($controles_vus -notcontains 'src/mort.py' -and $controles_vus -contains 'src/gros été.py') 'fichiers donnés aux contrôles'
    Verifier ($p.niveau -eq 'complete') 'code supprimé : complète'

    # ---- niveaux ----
    $d = Nouveau 'niveaux'
    Ecrire $d 'a.py' "x = 1`n"; Ecrire $d 'l.md' "a`n"; $b = Valider $d base
    Ecrire $d 'l.md' "mot de passe`n"; $t = Valider $d doc
    $p = Get-PlanRelecture $d $b $t
    Verifier ($p.niveau -eq 'aucune' -and $p.lots.Count -eq 0) 'texte seul : aucune'
    $p = Get-PlanRelecture $d $b $t 'claude'
    Verifier ($p.niveau -eq 'legere' -and $p.lots.Count -eq 1 -and $p.lots[0].fichiers -contains 'l.md' -and $p.lots[0].texte.Contains('+mot de passe')) 'demande à Claude : texte relu'
    Verifier ((Get-PlanRelecture $d $t $t 'claude').niveau -eq 'aucune') 'rien : aucune'
    $script:controlesFaux = @(@{ titre = 'Clé en clair'; gravite = 'bloquant'; fichier = 'l.md'; ligne = 1; origine = 'controle'; sur = $true })
    $p = Get-PlanRelecture $d $b $t
    Verifier ($p.niveau -eq 'legere' -and $p.controles.Count -eq 1 -and $p.lots.Count -eq 1 -and $p.controles[0].id.Length -eq 16) 'contrôle présent : jamais aucune'
    $script:controlesFaux = @()
    Ecrire $d 'a.py' "x = 2`n"; $t2 = Valider $d petit
    Verifier ((Get-PlanRelecture $d $t $t2).niveau -eq 'legere') 'petit code : légère'
    Ecrire $d 'a.py' "password = input()`n"; $t3 = Valider $d sensible
    Verifier ((Get-PlanRelecture $d $t2 $t3).niveau -eq 'complete') 'mot sensible : complète'
    Ecrire $d 'a.py' (Lignes 80); $t4 = Valider $d gros
    Verifier ((Get-PlanRelecture $d $t3 $t4).niveau -eq 'complete') 'gros changement : complète'

    # ---- lots ----
    $d = Nouveau 'lots'
    Ecrire $d 'z.txt0' "0`n"; $b = Valider $d base
    Ecrire $d 'calc/somme.py' (Lignes 1000 'somme')
    Ecrire $d 'tests/test_somme.py' (Lignes 1000 'essai')
    Ecrire $d 'web/page.py' (Lignes 1500 'page')
    Ecrire $d 'zz/auth.py' "token = 1`n"
    $t = Valider $d suite
    $p = Get-PlanRelecture $d $b $t
    Verifier ($p.lots.Count -ge 2 -and -not $p.non_relus.Count) "plusieurs lots ($($p.lots.Count))"
    foreach ($l in $p.lots) { Verifier ($l.texte.Length -le 60000) "lot trop gros : $($l.texte.Length)" }
    Verifier ($p.lots[0].fichiers[0] -eq 'zz/auth.py') 'le plus risqué d''abord'
    $avec = @($p.lots | Where-Object { $_.fichiers -contains 'calc/somme.py' })
    Verifier ($avec.Count -eq 1 -and $avec[0].fichiers -contains 'tests/test_somme.py') 'test avec son code'
    foreach ($i in 1..8) { Ecrire $d "mas/f$i.py" (Lignes 2000 "masse$i") }
    $t2 = Valider $d masse
    $p = Get-PlanRelecture $d $t $t2
    Verifier ($p.lots.Count -eq 4 -and $p.non_relus.Count -ge 1 -and $p.niveau -eq 'complete') "4 lots au plus, reste nommé ($($p.lots.Count), $($p.non_relus.Count))"
    foreach ($i in 1..8) { Verifier (@($p.non_relus) -contains "mas/f$i.py" -or @($p.lots | ForEach-Object { $_.fichiers }) -contains "mas/f$i.py") "f$i ni relu ni nommé" }
    # -W dépasse le plafond : retour à -U8
    $d = Nouveau 'plafond'
    $corps = "def long():`n" + (Lignes 2500)
    Ecrire $d 'long.py' $corps; $b = Valider $d base
    Ecrire $d 'long.py' $corps.Replace('valeur1200 = 1200', 'valeur1200 = 0'); $t = Valider $d suite
    $p = Get-PlanRelecture $d $b $t
    Verifier ($p.lots[0].texte.Length -lt 2000 -and $p.lots[0].texte.Contains('1201 +    valeur1200 = 0')) "repli -U8 ($($p.lots[0].texte.Length))"

    # ---- contexte : ce qui est hors du changement mais lié à lui ----
    $d = Nouveau 'contexte'
    Ecrire $d 'outils/calcul.py' "def remise(prix, taux):`n    # taux entre 0 et 1`n    return prix * (1 - taux)`n`n`ndef autre():`n    return 3`n"
    Ecrire $d 'outils/a.ps1' "function Get-Total([int]`$n) {`n    return `$n`n}`n"
    Ecrire $d 'vente.py' "from outils.calcul import remise`n`n`ndef total(l):`n    return sum(l)`n"
    Ecrire $d 'page.py' "from vente import total`n`nprint(total([1]))`n"
    Ecrire $d 'note.md' "total(1)`n"
    $b = Valider $d base
    Ecrire $d 'vente.py' "from outils.calcul import remise`n`n`ndef total(l, client):`n    return remise(sum(l), 20)`n"
    Ecrire $d 'b.ps1' "Get-Total 'x'`n"
    $t = Valider $d suite
    $x = (Get-PlanRelecture $d $b $t).lots[0].texte
    $x = $x.Substring($x.IndexOf('=== CONTEXTE'))
    Verifier ($x.Contains("-- outils/calcul.py`n1  def remise(prix, taux):`n2      # taux entre 0 et 1`n3      return prix * (1 - taux)`n")) "définition appelée : $x"
    Verifier ($x.Contains("-- outils/a.ps1`n1  function Get-Total") -and -not $x.Contains('autre')) "définition PowerShell : $x"
    Verifier ($x.Contains('page.py:3  print(total([1]))') -and -not $x.Contains('note.md') -and -not $x.Contains('import total')) "appel ailleurs : $x"
    Verifier ($x.Length -le 6200) 'contexte borné'
    foreach ($i in 1..60) { Ecrire $d "u/m$i.py" ("def aide$i(x):`n" + (Lignes 30)) }
    [void](Valider $d base2); Ecrire $d 'vente.py' ("def total(l):`n" + ((1..60 | ForEach-Object { "    aide$_(1)" }) -join "`n") + "`n"); $t2 = Valider $d suite2
    $x = (Get-PlanRelecture $d "$t2~1" $t2).lots[0].texte; $x = $x.Substring($x.IndexOf('=== CONTEXTE'))
    Verifier ($x.Length -le 6200 -and $x.Contains('page.py:3')) "contexte borné, appels gardés ($($x.Length))"
    $env:HUB_ETAT_FOND = Join-Path $d 'etat.json'
    [IO.File]::WriteAllText($env:HUB_ETAT_FOND, '{"version":{"constats":[{"fichier":"vente.py","ligne":2,"titre":"Taux faux"},{"fichier":"autre.py","titre":"Ailleurs"}]}}')
    try { $s = @(Get-SoupconsFond $d @('vente.py')) } finally { $env:HUB_ETAT_FOND = $null }
    Verifier ($s.Count -eq 1 -and (Get-ConsigneRelecture 'x' 'legere' @() @() 1 1 $s) -match 'Soupçons[^\n]+\n- vente\.py:2 - Taux faux') 'soupçons de l''agent de fond'
    Verifier (@(Get-SoupconsFond $d @('vente.py')).Count -eq 0) 'pas d''agent de fond'

    # ---- consigne ----
    $k = Get-ConsigneRelecture 'essai' 'legere' @(@{ fichier = 'a.py'; ligne = 3; titre = 'Syntaxe' }) @(@{ fichier = 'b.py'; titre = 'Vieux souci' }) 2 3
    Verifier ($k -match 'au plus 3 appels' -and $k.Contains('a.py:3 - Syntaxe') -and $k.Contains('b.py - Vieux souci') -and $k.Contains('Lot 2 sur 3') -and $k.Contains('```json')) 'consigne légère'
    Verifier ((Get-ConsigneRelecture 'essai' 'complete' @() @()) -match 'au plus 8 appels') 'budget complet'

    # ---- lecture du rapport ----
    $d = Nouveau 'rapport'
    Ecrire $d 'src/App.py' "a`nb`nc`n"; $t = Valider $d base
    $propre = "Voici :`n``````json`n{ `"constats`": [ { `"titre`": `"Été cassé`", `"gravite`": `"bloquant`", `"fichier`": `"SRC\\app.py`", `"ligne`": 2, `"probleme`": `"p {[`", `"correction`": `"c`", `"sur`": true } ] }`n```````nFin."
    $r = @(ConvertFrom-RapportRelecture $propre $d $t)
    Verifier ($r.Count -eq 1 -and $r[0].fichier -ceq 'src/App.py' -and $r[0].ligne -eq 2 -and $r[0].sur -and $r[0].probleme -eq 'p {[') 'JSON propre, casse tolérée'
    Verifier ($r[0].id -eq (Get-Empreinte 'src/app.py|etecasse')) 'identifiant'
    $abime = "``````json`n{ `"constats`": [ { `"titre`": `"Un`", `"fichier`": `"App.py`", `"ligne`": 99, `"probleme`": `"C:\dossier`", },`n { `"titre`": `"Deux`", `"fichier`": `"../secret`", `"ligne`": 1 }, { `"titre`": `"Trois`", `"fichier`": `"src/App.py`", `"ligne`": 3 }, { `"titre`": `"Coupé`", `"fich"
    $r = @(ConvertFrom-RapportRelecture $abime $d $t)
    Verifier ($r.Count -eq 2 -and $r[0].ligne -eq 0 -and -not $r[0].sur -and $r[1].titre -eq 'Trois') "JSON abîmé ($($r.Count))"
    $md = "## Problemes confirmes`n**Total faux** (gravité : important) - ``src/App.py:2`` - la somme - en trop - corriger.`n## A verifier`nPeut-être src/App.py:3 déborde`n"
    $r = @(ConvertFrom-RapportRelecture $md $d $t)
    Verifier ($r.Count -eq 2 -and $r[0].titre -eq 'Total faux' -and $r[0].ligne -eq 2 -and $r[0].correction -eq 'corriger.' -and -not $r[1].sur -and $r[1].ligne -eq 3) 'ancien format Markdown'
    Verifier (@(ConvertFrom-RapportRelecture '{ "constats": [] }' $d $t).Count -eq 0) 'liste vide légitime'
    Verifier (@(ConvertFrom-RapportRelecture "AUCUN PROBLEME CONFIRME" $d $t).Count -eq 0) 'ancien rapport vide'
    foreach ($mauvais in 'Je n''ai pas fini de relire.', '', '{ "constats": [ { "titre": "coup', '{ "constats": [', '{ "constats": [ {"titre":"x","fichier":"nulle.py"} ] }', 'Je ne peux pas écrire AUCUN PROBLEME CONFIRME ici.') {
        Echoue { ConvertFrom-RapportRelecture $mauvais $d $t } "illisible accepté : $mauvais"
    }

    # ---- sans version git : validation sur le disque, sans sortir du dossier ----
    $nu = Join-Path $travail 'sans git'
    Ecrire $nu 'sous/Outil.py' "a`nb`n"; Ecrire $travail 'dehors.py' "secret`n"
    [void](New-Item -ItemType Junction -Path "$nu\lien" -Target "$d\src")
    $rap = '{ "constats": [ {"titre":"Un","fichier":"SOUS\\outil.py","ligne":2}, {"titre":"Deux","fichier":"sous/Outil.py","ligne":9}, {"titre":"Trois","fichier":"../dehors.py","ligne":1}, {"titre":"Quatre","fichier":"' + "$travail\dehors.py".Replace('\', '/') + '","ligne":1}, {"titre":"Cinq","fichier":"lien/App.py","ligne":1} ] }'
    $r = @(ConvertFrom-RapportRelecture $rap $nu '')
    Verifier ($r.Count -eq 2 -and $r[0].fichier -ceq 'sous/Outil.py' -and $r[0].ligne -eq 2 -and $r[0].sur -and $r[1].ligne -eq 0 -and -not $r[1].sur) "tête vide : disque ($($r.Count))"
    [IO.Directory]::Delete("$nu\lien")

    # ---- mémoire, fusion, Markdown ----
    $d = Join-Path $travail 'rapport'
    $ctl = @{ titre = 'Erreur de syntaxe'; gravite = 'bloquant'; fichier = 'src/App.py'; ligne = 2; origine = 'controle'; sur = $true }
    $mod = @{ titre = 'Syntaxe : erreur à la ligne'; gravite = 'mineur'; fichier = 'src/App.py'; ligne = 3; probleme = 'detail'; origine = 'modele'; sur = $false }
    $autre = @{ titre = 'Division par zéro'; gravite = 'important'; fichier = 'src/App.py'; ligne = 2; origine = 'modele'; sur = $true }
    $m = Merge-Constats @(@($mod, $autre), @($ctl)) $d
    Verifier ($m.constats.Count -eq 2 -and $m.ignores -eq 0) "fusion ($($m.constats.Count))"
    Verifier ($m.constats[0].origine -eq 'controle' -and $m.constats[0].probleme -eq 'detail' -and $m.constats[0].gravite -eq 'bloquant') 'contrôle prioritaire'
    Add-ConstatIgnore $d $m.constats[1]
    $m2 = Merge-Constats @(, @($autre, $ctl)) $d
    Verifier ($m2.constats.Count -eq 1 -and $m2.ignores -eq 1) 'constat ignoré retiré'
    Verifier ((Get-MemoireRelecture "$($d.ToUpper())\").ignores.Count -eq 1) 'même mémoire quelle que soit la casse'
    Remove-ConstatIgnore $d $m.constats[1].id
    Verifier ((Merge-Constats @(, @($autre)) $d).constats.Count -eq 1) 'constat rétabli'
    $fm = Get-CheminMemoire $d
    Verifier ($fm.StartsWith($QwenConfigDir)) 'mémoire dans la config de test'
    [IO.File]::WriteAllText($fm, '{ abîmé', $utf8)
    Verifier ((Get-MemoireRelecture $d 3>$null).ignores.Count -eq 0) 'mémoire abîmée tolérée'
    Add-ConstatIgnore $d $ctl 3>$null
    Verifier ((Get-MemoireRelecture $d).ignores.Count -eq 1 -and (Test-Path -LiteralPath "$fm.abime")) 'mémoire réparée, ancienne gardée'

    $sortie = Join-Path $travail 'sortie.md'
    $res = @{ source = 'qwen'; niveau = 'legere'; duree = 12; quoi = 'essai'; constats = @($m.constats[0]); ecartes = @{ generes = 3; non_relus = @('gros.py') }; ignores = 2; dossier = $d }
    Save-ResultatRelecture $sortie $res
    $md = [IO.File]::ReadAllText($sortie); $json = [IO.File]::ReadAllText("$sortie.json")
    Verifier ($md.Contains('**Erreur de syntaxe** (gravité : bloquant) - src/App.py:2') -and $md -notmatch 'AUCUN PROBLEME' -and $md.Contains('- gros.py')) 'Markdown'
    Verifier ($json -match '"constats":\s*\[' -and $json -match '"non_relus":\s*\[' -and [IO.File]::ReadAllBytes("$sortie.json")[0] -eq 123) 'JSON : tableaux à un élément, sans BOM'
    Verifier ((Get-MemoireRelecture $d).derniers.Count -eq 1) 'derniers constats retenus'
    Verifier (@(ConvertFrom-RapportRelecture $md $d $t).Count -eq 1) 'Markdown rendu relisible'
    $res.constats = @()
    Verifier ((ConvertTo-RapportMarkdown $res).Contains('AUCUN PROBLEME CONFIRME')) 'rapport vide'
    Save-ResultatRelecture $sortie $res
    Verifier ([IO.File]::ReadAllText("$sortie.json") -match '"constats":\s*\[\s*\]') 'tableau vide'

    'OK : moteur de relecture (base, plan, niveaux, lots, consigne, rapport, mémoire)'
} finally {
    Remove-Item Env:GIT_DIR -ErrorAction SilentlyContinue
    # la jonction d'abord : Remove-Item -Recurse de PowerShell 5.1 pourrait la suivre
    if (Test-Path -LiteralPath "$travail\sans git\lien") { [IO.Directory]::Delete("$travail\sans git\lien") }
    Remove-Item -LiteralPath $travail -Recurse -Force -ErrorAction SilentlyContinue
}
