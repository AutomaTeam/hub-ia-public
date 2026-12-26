# Démarrage du serveur : choix du cache selon la place libre sur la carte (qwen-claude.ps1), sans lancer de serveur
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude\qwen-claude.ps1'
$erreurs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw $erreurs[0].Message }
foreach ($n in 'Read-EssaisVram', 'Select-TaillesCache', 'Add-EssaiVram', 'Save-EssaiVram') {
    $f = $ast.Find({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
    if (-not $f) { throw "Fonction absente : $n" }
    . ([scriptblock]::Create($f.Extent.Text))
}
function Verif($obtenu, $attendu, $quoi) { if ((@($obtenu) -join ',') -ne $attendu) { throw "$quoi : $(@($obtenu) -join ',') au lieu de $attendu" } }
$t = 1536, 1024, 768, 512, 0

Verif (Select-TaillesCache $t @() 'm' 7300) '1536,1024,768,512,0' 'Sans historique'
$e = @(Add-EssaiVram @() 'm' 1536 6900 $false)
Verif (Select-TaillesCache $t $e 'm' 6900) '1024,768,512,0' 'Meme place'
Verif (Select-TaillesCache $t $e 'm' 6500) '1024,768,512,0' 'Moins de place'
Verif (Select-TaillesCache $t $e 'm' 7300) '1536,1024,768,512,0' 'Plus de place : la carte est de nouveau libre'
Verif (Select-TaillesCache $t $e 'autre' 6500) '1536,1024,768,512,0' 'Autre modele ou contexte'
Verif (Select-TaillesCache $t $e 'm' -1) '1536,1024,768,512,0' 'Carte illisible'
foreach ($x in 1024, 768, 512) { $e = @(Add-EssaiVram $e 'm' $x 5000 $false) }
Verif (Select-TaillesCache $t $e 'm' 4900) '0' 'Carte tres occupee : sans cache, jamais vide'
# un nouvel échec remplace l'ancien s'il en dit plus ; une réussite efface les échecs qu'elle contredit
$e = @(Add-EssaiVram @() 'm' 1536 6900 $false); $e = @(Add-EssaiVram $e 'm' 1536 7000 $false)
Verif ($e.Count) '1' 'Echecs regroupes'
Verif ($e[0].libre) '7000' 'Echec le plus instructif garde'
$e = @(Add-EssaiVram $e 'm' 1536 6950 $true)
Verif ($e.Count) '0' 'Reussite avec moins de place'

$EssaisVram = Join-Path ([IO.Path]::GetTempPath()) ("essais-vram-{0}.json" -f [guid]::NewGuid().ToString('N'))
try {
    Verif (@(Read-EssaisVram).Count) '0' 'Fichier absent'
    Save-EssaiVram 'm|131072|4096|13604' 1536 6900 $false
    Verif (@(Read-EssaisVram).Count) '1' 'Un seul echec enregistre'
    Save-EssaiVram 'm|131072|4096|13604' 1024 6000 $false
    Verif (Select-TaillesCache $t (Read-EssaisVram) 'm|131072|4096|13604' 6800) '1024,768,512,0' 'Relecture du fichier'
    Save-EssaiVram 'm|131072|4096|13604' 1536 5000 $true
    Verif (@(Read-EssaisVram).Count) '0' 'Fichier vide apres reussite'
    Save-EssaiVram 'm|131072|4096|13604' 1536 7300 $true
    Verif ([IO.File]::ReadAllText($EssaisVram)) '[]' 'Reussite sans aucun echec connu'
    foreach ($j in @(6, '1'), @(8, '0')) {
        [IO.File]::WriteAllText($EssaisVram, ('[{{"cle":"m","taille":1536,"libre":6900,"jour":"{0}"}}]' -f (Get-Date).AddDays(-$j[0]).ToString('yyyy-MM-dd')))
        Verif (@(Read-EssaisVram).Count) $j[1] "Echec vieux de $($j[0]) jours"
    }
    [IO.File]::WriteAllText($EssaisVram, '{abime')
    Verif (@(Read-EssaisVram).Count) '0' 'Fichier abime'
} finally { Remove-Item -LiteralPath $EssaisVram -Force -ErrorAction SilentlyContinue }
'Demarrage : cache selon la place libre OK'
