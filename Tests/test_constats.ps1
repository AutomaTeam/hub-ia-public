param([string]$Captures = $env:HUB_CAPTURES)
if (-not $ModeTest) { throw 'Test requis' }
# Constats de relecture : lecture du JSON, carte dans le fil, boutons, message envoyé. Constats inventés, sans Qwen.
. (Join-Path $HubDir 'constats.ps1')
$u8 = [Text.UTF8Encoding]::new($false)
$script:Corrections = @(); $script:Ignores = @(); $script:Ouverts = @()
function Invoke-CorrectionConstats([object[]]$constats) { $script:Corrections += , @($constats) }
function Set-ConstatIgnoreChat($constat, [bool]$ignore) { $script:Ignores += "$($constat.id):$ignore" }
function Open-ConstatChat($constat) { $script:Ouverts += "$($constat.fichier):$($constat.ligne)" }
function Test-Constats([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Constats : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-ClicConstat($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
function New-ConstatEssai([int]$n, [string]$gravite, [bool]$sur, [string]$titre, [string]$fichier = 'src/café.py', [string]$probleme = 'Le total est faux.', [string]$correction = 'Additionner aussi la TVA.') {
    return [pscustomobject]@{ id = ('{0:x16}' -f $n); titre = $titre; gravite = $gravite; fichier = $fichier; ligne = 10 + $n; probleme = $probleme; correction = $correction; sur = $sur; origine = 'modele' }
}
function New-ResultatEssai($constats, $nonRelus = @(), [int]$generes = 0, [int]$ignores = 0, [string]$source = 'qwen') {
    return [pscustomobject]@{ version = 1; source = $source; constats = @($constats); ecartes = [pscustomobject]@{ generes = $generes; non_relus = @($nonRelus) }; ignores = $ignores }
}
function Get-TextesElement($el) {
    if ($el -is [Windows.Controls.TextBlock]) { $el.Text }
    elseif ($el -is [Windows.Controls.TextBox]) { $el.Text }
    foreach ($e in [Windows.LogicalTreeHelper]::GetChildren($el)) { if ($e -is [Windows.DependencyObject]) { Get-TextesElement $e } }
}
function Get-DernierFil { $f = $script:Chat.Ui.CFil.Children; return $f[$f.Count - 1] }
function Save-CaptureConstats($elements, [string]$nom) {
    if (-not $Captures) { return }
    New-Item -ItemType Directory -Force $Captures | Out-Null
    $Win.UpdateLayout(); Wait-Rendu
    $w = 0.0; $h = 12.0
    foreach ($e in $elements) { $w = [Math]::Max($w, $e.ActualWidth); $h += $e.ActualHeight + 12 }
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $dc.DrawRectangle((Get-Brosse '#0F1214'), $null, (New-Object Windows.Rect(0, 0, ($w + 24), $h)))
    $y = 12.0
    foreach ($e in $elements) {
        $vb = New-Object Windows.Media.VisualBrush $e; $vb.Stretch = 'None'; $vb.AlignmentX = 'Left'; $vb.AlignmentY = 'Top'
        $dc.DrawRectangle($vb, $null, (New-Object Windows.Rect(12, $y, $e.ActualWidth, $e.ActualHeight))); $y += $e.ActualHeight + 12
    }
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]($w + 24), [int][Math]::Ceiling($h), 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $Captures $nom)); $enc.Save($fs); $fs.Close()
}

$oldLargeur = $Win.Width; $dossier = Join-Path $Test 'constats'
try {
    New-Item -ItemType Directory -Force $dossier | Out-Null

    # ---------- lecture du JSON ----------
    $md = Join-Path $dossier 'relecture.md'
    Test-Constats ($null -eq (Read-ResultatRelecture $md)) 'fichier absent'
    foreach ($abime in '{ "version": 1, "constats": [', '{ "version": 2, "constats": [] }', '{ "version": 1 }', '{ "version": 1, "constats": [ { "gravite": "mineur" } ] }', '') {
        [IO.File]::WriteAllText("$md.json", $abime, $u8)
        Test-Constats ($null -eq (Read-ResultatRelecture $md)) "abîmé accepté : $abime"
    }
    [IO.File]::WriteAllText("$md.json", '{ "version": 1, "source": "claude", "constats": [ { "id": "a", "titre": "Été oublié", "gravite": "inconnue", "fichier": "é.py", "ligne": 3, "sur": false } ], "ecartes": { "generes": 2, "non_relus": ["gros.bin"] }, "ignores": 1 }', $u8)
    $r = Read-ResultatRelecture $md
    Test-Constats ($r.constats.Count -eq 1 -and $r.constats[0].titre -eq 'Été oublié' -and $r.constats[0].gravite -eq 'important' -and -not $r.constats[0].sur) 'lecture et accents'
    Test-Constats ($r.ecartes.generes -eq 2 -and $r.ecartes.non_relus[0] -eq 'gros.bin' -and $r.ignores -eq 1 -and $r.source -eq 'claude') 'écartés'
    [IO.File]::WriteAllText("$md.json", '{ "version": 1, "constats": [] }', $u8)
    $r = Read-ResultatRelecture "$md.json"
    Test-Constats ($null -ne $r -and @($r.constats).Count -eq 0) 'aucun constat'

    $script:Chat = $null; New-FilChat; Reset-Chat 'new' ''; $c = $script:Chat; $Win.Width = 1100
    Select-PageHub 'claude'; Wait-Rendu
    $fil = $c.Ui.CFil.Children

    # ---------- 0 constat : une ligne ----------
    $avant = $fil.Count
    Show-ConstatsChat (New-ResultatEssai @()) '12 s'
    $vide = Get-DernierFil
    Test-Constats ($fil.Count -eq $avant + 1 -and $vide -is [Windows.Controls.TextBlock] -and $vide.Text -eq '🔎 Relecture terminée en 12 s : aucun problème confirmé.') "ligne vide : $($vide.Text)"
    Show-ConstatsChat (New-ResultatEssai @() @('données/énorme.csv') 3) '5 s'
    Test-Constats ((Get-DernierFil).Text -like '*Non relu : données/énorme.csv*3 fichiers générés non relus') "non relu dans la ligne : $((Get-DernierFil).Text)"

    # ---------- 1 constat ----------
    Show-ConstatsChat (New-ResultatEssai (New-ConstatEssai 1 'bloquant' $true 'Division par zéro <Button/> & {0}')) '1 min 40 s'
    $un = Get-DernierFil; $k = $un.Tag.Constats; $t = @(Get-TextesElement $un)
    Test-Constats ($t[0] -eq '🔎 Relecture terminée en 1 min 40 s : 1 problème') "en-tête : $($t[0])"
    Test-Constats ($t -contains 'Bloquant' -and $t -contains 'Division par zéro <Button/> & {0}' -and $t -contains 'src/café.py:11' -and $t -contains 'Le total est faux.') 'contenu en texte brut'
    Test-Constats ($k.tout.Content -eq 'Corriger le problème' -and -not $k.lignes[0].plier -and $k.lignes[0].detail.Visibility -eq 'Visible') 'un seul : ouvert'
    Invoke-ClicConstat $k.lignes[0].lien
    Test-Constats ($script:Ouverts[-1] -eq 'src/café.py:11') 'lien vers le fichier'

    # ---------- 12 constats ----------
    $liste = @(
        New-ConstatEssai 1 'mineur' $true 'Nom de variable trompeur'
        New-ConstatEssai 2 'important' $false 'Accès concurrent possible'
        New-ConstatEssai 3 'bloquant' $true 'L''échéance « à l''été » plante'
        foreach ($i in 4..12) { New-ConstatEssai $i 'important' $true "Problème numéro $i" }
    )
    Show-ConstatsChat (New-ResultatEssai $liste @('a.py', 'b.py', 'c.py', 'd.py', 'e.py', 'f.py') 0 2 'claude') '3 min 02 s'
    $carte = Get-DernierFil; $k = $carte.Tag.Constats; $t = @(Get-TextesElement $carte)
    Test-Constats ($t[0] -eq '🔎 Relecture de Claude terminée en 3 min 02 s : 11 problèmes, 1 à vérifier') "en-tête : $($t[0])"
    Test-Constats ($t[1] -eq 'Non relu : a.py, b.py, c.py, d.py et 2 autres  ·  2 constats déjà ignorés, non réaffichés') "non relu : $($t[1])"
    Test-Constats ($k.lignes.Count -eq 12 -and $k.lignes[0].constat.gravite -eq 'bloquant' -and $k.lignes[10].constat.gravite -eq 'mineur' -and -not $k.lignes[11].constat.sur -and $t -contains 'À vérifier') 'ordre'
    Test-Constats (@($k.lignes | Where-Object { $_.detail.Visibility -eq 'Visible' }).Count -eq 3 -and -not $k.lignes[2].plier -and $k.lignes[3].plier) 'repliés au-delà du 3e'
    Invoke-ClicConstat $k.lignes[3].plier
    Test-Constats ($k.lignes[3].detail.Visibility -eq 'Visible' -and $k.lignes[3].plier.Content -eq 'Masquer le détail') 'dépliage'
    Invoke-ClicConstat $k.lignes[3].plier
    Test-Constats ($k.lignes[3].detail.Visibility -eq 'Collapsed') 'repliage'
    Test-Constats ($k.tout.Content -eq 'Corriger les 11 problèmes') "pied : $($k.tout.Content)"

    Invoke-ClicConstat $k.lignes[0].corriger
    Test-Constats ($script:Corrections.Count -eq 1 -and $script:Corrections[0].Count -eq 1 -and $script:Corrections[0][0].id -eq $k.lignes[0].constat.id) 'corriger un constat'
    Invoke-ClicConstat $k.lignes[1].ignorer
    Test-Constats ($script:Ignores[-1] -eq "$($k.lignes[1].constat.id):True" -and $k.lignes[1].corps.Opacity -lt 1 -and $k.lignes[1].ignorer.Content -eq 'Annuler' -and $k.lignes[1].corriger.Visibility -eq 'Collapsed') 'ignorer'
    Test-Constats ($k.tout.Content -eq 'Corriger les 10 problèmes') 'pied sans l''ignoré'
    Invoke-ClicConstat $k.tout
    $envoi = $script:Corrections[-1]
    Test-Constats ($envoi.Count -eq 10 -and @($envoi | Where-Object { $_.id -eq $k.lignes[1].constat.id -or -not $_.sur }).Count -eq 0) 'tout corriger : sûrs non ignorés'
    Invoke-ClicConstat $k.lignes[1].ignorer
    Test-Constats ($script:Ignores[-1] -eq "$($k.lignes[1].constat.id):False" -and $k.lignes[1].corps.Opacity -eq 1 -and $k.lignes[1].ignorer.Content -eq 'Ignorer' -and $k.lignes[1].corriger.Visibility -eq 'Visible' -and $k.tout.Content -eq 'Corriger les 11 problèmes') 'annuler'

    # Qwen travaille : rien ne part
    $c.Occupe = $true; Update-ConstatsChat
    Test-Constats (-not $k.tout.IsEnabled -and -not $k.lignes[0].corriger.IsEnabled -and -not $k.lignes[0].ignorer.IsEnabled -and -not $un.Tag.Constats.tout.IsEnabled -and $k.lignes[0].lien.IsEnabled) 'boutons désactivés'
    $n = $script:Corrections.Count; $m = $script:Ignores.Count
    Invoke-ClicConstat $k.tout; Invoke-ClicConstat $k.lignes[0].corriger; Invoke-ClicConstat $k.lignes[0].ignorer
    Test-Constats ($script:Corrections.Count -eq $n -and $script:Ignores.Count -eq $m) 'aucune action pendant le travail'
    Show-ConstatsChat (New-ResultatEssai (New-ConstatEssai 1 'mineur' $true 'Arrivée pendant le travail')) '1 s'
    Test-Constats (-not (Get-DernierFil).Tag.Constats.tout.IsEnabled) 'carte créée pendant le travail'
    $c.Occupe = $false; Update-ConstatsChat
    Test-Constats ($k.tout.IsEnabled -and $k.lignes[0].corriger.IsEnabled) 'boutons rendus'

    # que des soupçons : pas de bouton principal
    Show-ConstatsChat (New-ResultatEssai (New-ConstatEssai 1 'mineur' $false 'Peut-être')) '2 s'
    $x = Get-DernierFil
    Test-Constats ($x.Tag.Constats.tout.Visibility -eq 'Collapsed' -and @(Get-TextesElement $x)[0] -eq '🔎 Relecture terminée en 2 s : 1 à vérifier') 'que des soupçons'

    # accessibilité : nom sur chaque bouton, clavier, texte 12 au moins
    foreach ($l in $k.lignes) { foreach ($b in $l.lien, $l.corriger, $l.ignorer, $l.plier) { if ($b) { Test-Constats ([Windows.Automation.AutomationProperties]::GetName($b) -and $b.Focusable -and $b.IsTabStop) 'bouton nommé et au clavier' } } }
    Test-Constats ([Windows.Automation.AutomationProperties]::GetName($k.tout) -eq 'Corriger les 11 problèmes') 'nom du bouton principal'
    function Get-Tailles($el) { if ($el -is [Windows.Controls.TextBlock] -or $el -is [Windows.Controls.TextBox]) { $el.FontSize }; foreach ($e in [Windows.LogicalTreeHelper]::GetChildren($el)) { if ($e -is [Windows.DependencyObject]) { Get-Tailles $e } } }
    Test-Constats ((@(Get-Tailles $carte) | Measure-Object -Minimum).Minimum -ge 12) 'texte trop petit'

    # textes très longs : coupés, rien ne dépasse
    $long = 'Très long énoncé répété ' * 300
    Show-ConstatsChat (New-ResultatEssai (New-ConstatEssai 7 'important' $true $long ('dossier_très_profond/' * 12 + 'fichier_au_nom_interminable.py') ('x' * 3000) $long)) '9 s'
    $grand = Get-DernierFil; $l = $grand.Tag.Constats.lignes[0]; $Win.UpdateLayout(); Wait-Rendu
    Test-Constats (@(Get-TextesElement $grand | Where-Object { $_.Length -gt 1201 }).Count -eq 0) 'textes bornés'
    foreach ($e in $l.lien, $l.corriger, $l.ignorer, $l.detail) { Test-Constats ($e.ActualWidth -gt 0 -and $e.TranslatePoint((New-Object Windows.Point($e.ActualWidth, 0)), $grand).X -le $grand.ActualWidth + 0.5) "dépasse de la carte : $($e.GetType().Name)" }

    # ---------- message à Qwen ----------
    $msg = Get-MessageCorrection @($liste[2], $liste[1]) 'claude'
    Test-Constats ($msg -like '*Claude, plus fort que toi*' -and $msg -like "*1. ?bloquant? L'échéance*Où : src/café.py:13*2. ?important, soupçon à vérifier? Accès concurrent*" -and $msg -like '*Correction proposée : Additionner aussi la TVA.*') "message : $msg"
    Test-Constats ($msg -like "*vérifie-le d'abord dans le code*ajoute ou corrige un test*TOUS les tests*corrigé / rejeté / non vérifié*") 'consignes'
    Test-Constats ((Get-MessageCorrection @($liste[0]) 'qwen') -like '*une autre session, à contexte neuf*') 'source Qwen'

    # ---------- images ----------
    $ex = @(
        New-ConstatEssai 1 'bloquant' $true 'La remise s''applique deux fois au panier' 'boutique/panier.py' 'Quand le code « été » est saisi puis la page rechargée, le total est réduit une seconde fois.' 'Mémoriser la remise appliquée et ignorer les saisies suivantes.'
        New-ConstatEssai 2 'important' $true 'Fichier jamais refermé après l''export' 'boutique/export.py'
        New-ConstatEssai 3 'mineur' $true 'Message d''erreur en anglais' 'boutique/messages.py' 'Le reste de l''interface est en français.' 'Traduire la phrase.'
        New-ConstatEssai 4 'mineur' $true 'Constante dupliquée' 'boutique/taxes.py'
        New-ConstatEssai 5 'important' $false 'Deux commandes simultanées pourraient prendre le même numéro' 'boutique/commandes.py'
    )
    Show-ConstatsChat (New-ResultatEssai $ex @('données/catalogue.csv') 3 1) '1 min 40 s'
    $demo = Get-DernierFil; Invoke-ClicConstat $demo.Tag.Constats.lignes[2].ignorer
    Save-CaptureConstats @($demo, $vide) 'constats.png'
    Save-CaptureConstats @($grand) 'constats-long.png'
    $Win.Width = 820; Wait-Rendu; Save-CaptureConstats @($demo) 'constats-etroit.png'
    'OK : constats de relecture'
} finally {
    Close-FilChat; $Win.Width = $oldLargeur
    Remove-Item -LiteralPath $dossier -Recurse -Force -ErrorAction SilentlyContinue
}
