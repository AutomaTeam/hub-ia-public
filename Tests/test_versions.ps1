if (-not $ModeTest) { throw 'Test requis' }
# Fenêtre « Versions du projet » : frise, comparaison, retour confirmé, copie ; et la carte de l'agent de fond.
function Test-Versions([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Versions : $quoi" } }
function Attendre([scriptblock]$fini, [string]$quoi) {
    $limite = (Get-Date).AddSeconds(25)
    while (-not (& $fini)) {
        if ((Get-Date) -gt $limite) { throw "Versions : trop long : $quoi" }
        $cadre = New-Object Windows.Threading.DispatcherFrame; $m = New-Object Windows.Threading.DispatcherTimer; $m.Interval = [TimeSpan]::FromMilliseconds(60); $m.Add_Tick({ param($s) $s.Stop(); $cadre.Continue = $false }.GetNewClosure()); $m.Start()
        [Windows.Threading.Dispatcher]::PushFrame($cadre); Step-Taches
    }
}
function Appuyer($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
function Photo($w, [string]$nom) {
    $el = $w.Content; $w.Content = $null; $h = New-Object Windows.Controls.Border; $h.Background = $w.Background; $h.Child = $el; $h.Resources = $w.Resources
    [Windows.Documents.TextElement]::SetForeground($h, $w.Foreground); [Windows.Documents.TextElement]::SetFontFamily($h, $w.FontFamily); [Windows.Documents.TextElement]::SetFontSize($h, 13)
    $t = [Windows.Size]::new(1040, 660); $h.Measure($t); $h.Arrange([Windows.Rect]::new($t)); $h.UpdateLayout(); $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $r = New-Object Windows.Media.Imaging.RenderTargetBitmap 1040, 660, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32); $r.Render($h)
    $e = New-Object Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($r)); $s = [IO.File]::Create((Join-Path $Test $nom)); $e.Save($s); $s.Dispose()
    $h.Child = $null; $w.Content = $el
}
$d = Join-Path $Test 'Site été'; [void][IO.Directory]::CreateDirectory($d); $utf = New-Object Text.UTF8Encoding($false)
$ecrire = { param($n, $t) [IO.File]::WriteAllText((Join-Path $d $n), $t, $utf) }
$garder = Join-Path $Test 'versions.ps1'
[IO.File]::WriteAllText($garder, ". '$($Ici.Replace("'", "''"))\git-projet.ps1'`nif (`$args[1] -eq '1') { [void](Initialize-GitProjet `$args[0]) }`n`$r = Save-VersionProjet `$args[0] `$args[2]; `$r.etat; `$r.raison", (New-Object Text.UTF8Encoding($true)))
$version = { param($premier, $m) $r = & powershell -NoProfile -ExecutionPolicy Bypass -File $garder $d $premier $m; if ("$r" -notmatch 'enregistre|rien') { throw "version : $r" } }
& $ecrire 'page.html' "<h1>Bonjour</h1>`n<p>Un</p>`n"; & $ecrire 'style.css' "h1 { color: red; }`n"; & $version '1' 'État de départ'
& $ecrire 'page.html' "<h1>Bonjour à tous</h1>`n<p>Un</p>`n<p>Deux</p>`n"; & $version '0' 'Ajoute un deuxième paragraphe'
& $ecrire 'page.html' "<h1>Bonsoir</h1>`n<p>Deux</p>`n"; & $ecrire 'menu.js' "ouvrir();`n"
$dossierAvant = $script:P.dossiers; $script:Demandes = @(); $vraie = ${function:Confirm-Action}; function Confirm-Action([string]$t, [string]$x) { $script:Demandes += $t; return $script:Oui }
try {
    New-FilChat; Reset-Chat 'new' ''; Show-FilChat; $c = $script:Chat; $c.Dossier = $d; $c.Commence = $true
    Show-VersionsProjet $d; $f = $script:Frise
    Attendre { $f.FLignes.Items.Count -gt 0 } 'comparaison'
    Test-Versions ($f.FListe.Items.Count -ge 2 -and $f.FListe.Items[0].Titre -eq 'Ajoute un deuxième paragraphe' -and $f.FListe.Items[0].Jour -eq 'Aujourd''hui' -and $f.FListe.Items[1].JourVu -eq 'Collapsed') "frise : $(@($f.FListe.Items | ForEach-Object { $_.Titre }) -join ' / ')"
    Test-Versions (@($f.FFichiers.Items | ForEach-Object { "$($_.Libelle) $($_.Nom)" }) -join ',' -eq 'Nouveau menu.js,Modifié page.html') "fichiers : $(@($f.FFichiers.Items | ForEach-Object { "$($_.Libelle) $($_.Nom)" }) -join ',')"
    $f.FFichiers.SelectedIndex = 1
    Test-Versions (@($f.FLignes.Items | Where-Object { $_.Genre -eq '-' }).Count -eq 2 -and @($f.FLignes.Items | Where-Object { $_.Genre -eq '+' }).Count -eq 1) 'lignes du deuxième fichier'
    Test-Versions ($f.FRevenir.IsEnabled -and $f.FNote.Text -match '2 fichiers ont changé depuis') "note : $($f.FNote.Text)"
    Photo $f.Win 'versions.png'
    # Qwen travaille, ou réponse « non » : rien ne bouge
    $c.Occupe = $true; Appuyer $f.FRevenir; $c.Occupe = $false
    Test-Versions (-not $script:Demandes.Count -and $f.FNote.Text -match 'Qwen travaille') 'retour pendant que Qwen travaille'
    $script:Oui = $false; Appuyer $f.FRevenir
    Test-Versions ($script:Demandes.Count -eq 1 -and $script:Demandes[0] -match 'gardé' -and [IO.File]::Exists("$d\menu.js") -and -not $f.Occupe) 'refus'
    $script:Oui = $true; $avant = $f.FListe.Items.Count; Appuyer $f.FRevenir
    Attendre { $f.FListe.Items.Count -gt $avant -and -not $f.Occupe } 'retour'
    Test-Versions ([IO.File]::ReadAllText("$d\page.html") -match 'Bonjour à tous' -and -not [IO.File]::Exists("$d\menu.js")) 'fichiers pas remis'
    Test-Versions ($c.NoteRestauration -match 'Relis les fichiers' -and $f.FListe.Items[0].Titre -like 'Retour à la version*') "suite du retour : $($f.FListe.Items[0].Titre)"
    # copie dans un nouveau dossier
    $script:Ouvert = ''; $ouvrir = ${function:Open-Discussion}; function Open-Discussion([string]$dossier, [string]$id) { $script:Ouvert = $dossier }
    $f.FListe.SelectedIndex = $f.FListe.Items.Count - 1; Attendre { -not $f.Occupe } 'dernière'; Appuyer $f.FCopier; Attendre { $script:Ouvert } 'copie'
    ${function:Open-Discussion} = $ouvrir
    Test-Versions ([IO.File]::ReadAllText("$($script:Ouvert)\page.html") -match '<h1>Bonjour</h1>' -and -not $script:Frise) 'copie'
    # dossier sans versions
    $vide = Join-Path $Test 'vide'; [void][IO.Directory]::CreateDirectory($vide); Show-VersionsProjet $vide; Attendre { $script:Frise.FInfo.Text -match 'Pas encore' } 'dossier vide'
    Test-Versions (-not $script:Frise.FRevenir.IsEnabled) 'rien à remettre'; $script:Frise.Win.Close()

    # ---------- agent de fond : une carte par version, sans doublon ----------
    $script:P.dossiers = @($d); $j = Join-Path $Test 'etat.json'; $n = { @($c.Ui.CFil.Children | Where-Object { $_.Tag -is [hashtable] -and $_.Tag.Constats }).Count }
    $etat = { param($tete, $lignes) [IO.File]::WriteAllText($j, (@{ version = @{ tete = $tete; nouveaux = @($lignes | ForEach-Object { "k$_" }); constats = @(@($lignes | ForEach-Object { @{ id = "k$_"; titre = "Point $_"; gravite = 'important'; fichier = 'page.html'; ligne = $_; probleme = 'p'; correction = 'c'; sur = $false } }) + @(@{ id = 'vieux'; titre = 'Ancien'; gravite = 'mineur'; fichier = 'x'; ligne = 1 })) } } | ConvertTo-Json -Depth 6), $utf); [IO.File]::SetLastWriteTimeUtc($j, [datetime]::UtcNow.AddSeconds($lignes[0])) }
    & $etat 'aaa' @(10); $c.Occupe = $true; Show-ConstatsFond $j; Test-Versions ((& $n) -eq 0) 'carte pendant une réponse'
    $c.Occupe = $false; Show-ConstatsFond $j; Show-ConstatsFond $j; Test-Versions ((& $n) -eq 1) "carte de l'agent de fond : $(& $n)"
    $k = @($c.Ui.CFil.Children | Where-Object { $_.Tag -is [hashtable] -and $_.Tag.Constats })[0]
    Test-Versions ($k.Tag.Constats.lignes.Count -eq 1 -and $k.Tag.Recherche -match 'Point 10' -and $k.Child.Children[0].Text -match 'agent de fond') 'contenu de la carte'
    & $etat 'bbb' @(12); Show-ConstatsFond $j; Test-Versions ((& $n) -eq 1) 'même endroit répété'
    & $etat 'ccc' @(40); Show-ConstatsFond $j; Test-Versions ((& $n) -eq 2) 'nouveau point absent'
} finally { ${function:Confirm-Action} = $vraie; $script:P.dossiers = $dossierAvant; if ($script:Frise) { $script:Frise.Win.Close() }; $script:Chat.Occupe = $false; Close-FilChat }
