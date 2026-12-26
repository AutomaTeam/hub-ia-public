if (-not $ModeTest) { throw 'Test requis' }
# Modifications des fichiers : carte dans le fil, panneau à droite, versions, annuler, reprise d'une discussion. Projet inventé, sans Qwen.
$script:SuiviEssai = $true
$oldConfig = $QwenConfigDir; $QwenConfigDir = Join-Path $Test 'config'; $oldDossiers = $P.dossiers
$u8 = [Text.UTF8Encoding]::new($false)
$d = Join-Path $Test 'Site du café'; New-Item -ItemType Directory -Force (Join-Path $d 'notes') | Out-Null
function Set-Essai([string]$n, [string]$t) { [IO.File]::WriteAllText((Join-Path $d $n), $t, $u8) }
function Wait-Modifs([scriptblock]$condition, [int]$ms = 20000) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $condition)) { if ($t.ElapsedMilliseconds -gt $ms) { throw "Rien reçu : $condition" }; Start-Sleep -Milliseconds 30; Step-Suivi; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
}
function Wait-Calme { Wait-Modifs { -not $script:SuiviAttentes.Count }; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-ClicModifs($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Calme }
function Get-CartesModifs { @($script:Chat.Ui.CFil.Children | Where-Object { $_ -is [Windows.Controls.Border] -and [string]$_.BorderBrush -eq '#FF2F8F7A' }) }
function Test-Modifs([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Modifications : $quoi" } }
function Confirm-Action([string]$m) { $script:DemandeModifs = $m; return $true }
function Send-OutilEssai([string]$id, [string]$nom, $entree) {
    Read-EvenementChat ([pscustomobject]@{ type = 'assistant'; message = [pscustomobject]@{ content = @([pscustomobject]@{ type = 'tool_use'; id = $id; name = $nom; input = [pscustomobject]$entree }) } })
    Read-EvenementChat ([pscustomobject]@{ type = 'user'; message = [pscustomobject]@{ content = @([pscustomobject]@{ type = 'tool_result'; tool_use_id = $id; content = 'ok'; is_error = $false }) } })
}
$oldLargeur = $Win.Width; $oldJournal = $JournalErreurs; $JournalErreurs = Join-Path $Test 'journal.txt'
try {
    Set-Essai 'index.html' "<!doctype html>`n<title>Café des Tilleuls</title>`n<h1>Café des Tilleuls</h1>`n<p>Ouvert de 8 h à 18 h</p>`n<p>Expresso : 1,80 €</p>`n<p>Thé : 2,50 €</p>`n<footer>À bientôt</footer>`n"
    Set-Essai 'notes\idées.md' "# Idées`n`n- une terrasse`n"
    Set-Essai 'vieux.txt' "brouillon`n"
    $P.dossiers = @($d); $Win.Width = 1500
    $script:Chat = $null; New-FilChat; Reset-Chat 'new' ''; $c = $script:Chat
    Select-PageHub 'claude'; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    Test-Modifs ($c.Vue.FindName('CModifs').Visibility -eq 'Collapsed') 'bouton caché tant que rien ne change'
    $c.SessionId = 'essai-modifs-1'

    # réponse sans changement : ni carte, ni panneau
    Add-BulleUtilisateur 'Quels sont les prix ?'; Set-ChatOccupe $true; Set-ChatOccupe $false; Wait-Calme
    Test-Modifs (-not @(Get-CartesModifs).Count -and -not (Test-ModifsOuvert)) 'rien à montrer après une simple question'

    # 1re réponse : une page modifiée (outil), une créée, une supprimée par une commande ; le panneau suit pendant le travail
    Add-BulleUtilisateur 'Mets les nouveaux horaires et ajoute une carte des desserts'; Set-ChatOccupe $true
    [void]$c.Suivi.Tour.avantT.Wait(20000)
    Set-Essai 'index.html' "<!doctype html>`n<title>Café des Tilleuls</title>`n<h1>Café des Tilleuls</h1>`n<p>Ouvert de 7 h 30 à 19 h</p>`n<p>Expresso : 1,90 €</p>`n<p>Thé : 2,50 €</p>`n<p><a href=`"desserts.html`">Nos desserts</a></p>`n<footer>À bientôt</footer>`n"
    Send-OutilEssai 'o1' 'Edit' @{ file_path = (Join-Path $d 'index.html'); old_string = 'a'; new_string = 'b' }
    Wait-Modifs { Test-ModifsOuvert }; Wait-Calme
    Test-Modifs ($c.Occupe -and $c.Modifs.Fichier.Nom -eq 'index.html' -and -not @(Get-CartesModifs).Count) 'panneau ouvert pendant le travail'
    Set-Essai 'desserts.html' "<!doctype html>`n<title>Desserts</title>`n<h1>Desserts</h1>`n<ul><li>Tarte aux pommes : 4,20 €</li></ul>`n"
    Remove-Item -LiteralPath (Join-Path $d 'vieux.txt')
    Send-OutilEssai 'o2' 'Write' @{ file_path = 'C:\Ailleurs\réglage.ini'; content = 'x' }
    $b = New-BlocTexte 'x'; $b.rtb.Document = ConvertTo-Document "C'est fait : horaires, prix de l'expresso et page des desserts."
    Set-ChatOccupe $false; [void](Add-Note 'terminé en 21 s  ·  6 étapes'); Wait-Calme
    $cartes = @(Get-CartesModifs); $fil = $c.Ui.CFil.Children
    Test-Modifs ($cartes.Count -eq 1 -and $fil.IndexOf($cartes[0]) -eq $fil.Count - 2) 'une carte, sous la réponse et avant la durée'
    $t = $c.Suivi.Tours[0]
    Test-Modifs ($t.titre -eq '3 fichiers changés' -and $t.hors.Count -eq 1 -and $t.plus -ge 7) "titre et compte : $($t.titre) +$($t.plus)"
    $v = $c.Modifs; $u = $v.Ui
    Test-Modifs ($u.MListe.Items.Count -eq 3 -and $u.MVersions.Visibility -eq 'Collapsed') 'liste des trois fichiers'
    Invoke-ClicModifs $cartes[0].Child.Children[2]
    Test-Modifs ($v.Fichier.Nom -eq 'index.html' -and $u.MDiff.IsChecked -and @($u.MLignes.Items | Where-Object { $_.Genre -eq '+' }).Count -eq 3) 'changements de index.html'
    Test-Modifs (@($u.MLignes.Items | Where-Object { $_.Genre -eq '+' -and $_.Milieu -eq '9' }).Count -eq 1) 'seul le chiffre changé est souligné'
    Save-ImageElement $Win.Content (Join-Path $Test 'modifs-changements.png')
    Invoke-ClicModifs $u.MApres; Test-Modifs ($u.MLignes.Items.Count -eq 8 -and $u.MLignes.Items[3].Debut -like '*7 h 30*') 'contenu du fichier'
    Invoke-ClicModifs $u.MAvant; Test-Modifs ($u.MLignes.Items.Count -eq 7 -and $u.MLignes.Items[3].Debut -like '*8 h à 18 h*') 'contenu d''avant'
    $u.MListe.SelectedIndex = 0; Test-Modifs ($u.MNote.Text -eq 'Lecture…' -and $u.MModes.Visibility -eq 'Hidden') 'lecture annoncée'; Wait-Calme
    Test-Modifs ($u.MNote.Text -ne 'Lecture…' -and $u.MModes.Visibility -eq 'Visible') 'lecture finie'
    Test-Modifs ($v.Fichier.Nom -eq 'desserts.html' -and $u.MApercu.IsChecked -and $v.ApercuDemande -like '*desserts.html' -and $u.MDiff.Visibility -eq 'Collapsed') 'nouvelle page : aperçu'

    # 2e réponse : une 2e version, le panneau passe dessus ; navigation et total
    Add-BulleUtilisateur 'Note les idées'; Set-ChatOccupe $true; [void]$c.Suivi.Tour.avantT.Wait(20000)
    Set-Essai 'notes\idées.md' "# Idées`n`n- une terrasse`n- un **concert** le vendredi`n"
    Set-Essai 'desserts.html' "<!doctype html>`n<title>Desserts</title>`n<h1>Desserts</h1>`n<ul><li>Tarte aux pommes : 4,50 €</li></ul>`n"
    Set-ChatOccupe $false; Wait-Calme
    Test-Modifs ($c.Suivi.Tours.Count -eq 2 -and $u.MNumero.Text -eq '2 sur 2' -and $u.MListe.Items.Count -eq 2) 'deuxième version'
    Test-Modifs (-not $u.MSuiv.IsEnabled -and $u.MPrec.IsEnabled) 'flèches'
    $u.MListe.SelectedItem = @($u.MListe.Items | Where-Object { $_.Nom -eq 'idées.md' })[0]; Wait-Calme
    Invoke-ClicModifs $u.MApercu; Test-Modifs ($u.MRiche.Visibility -eq 'Visible' -and $u.MLignes.Visibility -eq 'Collapsed') 'aperçu d''une note'
    Invoke-ClicModifs $u.MPrec; Test-Modifs ($u.MNumero.Text -eq '1 sur 2' -and $u.MListe.Items.Count -eq 3) 'version précédente'
    Invoke-ClicModifs $u.MTout; Test-Modifs ($u.MNumero.Text -eq '2 réponses' -and $u.MListe.Items.Count -eq 4) 'tout depuis le début'
    Save-ImageElement $Win.Content (Join-Path $Test 'modifs-tout.png')

    # annuler puis rétablir, Qwen prévenu
    $u.MListe.SelectedItem = @($u.MListe.Items | Where-Object { $_.Nom -eq 'vieux.txt' })[0]; Wait-Calme
    Test-Modifs ($u.MLignes.Items.Count -eq 1 -and $u.MLignes.Items[0].Debut -eq 'brouillon') 'fichier d''une seule ligne'
    Invoke-ClicModifs $u.MAnnuler
    Test-Modifs ((Test-Path -LiteralPath (Join-Path $d 'vieux.txt')) -and $u.MAnnuler.Content -eq 'Rétablir' -and $c.NoteRestauration -match 'vieux\.txt') 'fichier supprimé revenu, Qwen prévenu'
    Invoke-ClicModifs $u.MAnnuler
    Test-Modifs (-not (Test-Path -LiteralPath (Join-Path $d 'vieux.txt')) -and $u.MAnnuler.Content -eq 'Annuler' -and -not $c.NoteRestauration) 'rétablir'
    Set-ChatOccupe $true; $script:DemandeModifs = ''; Invoke-ClicModifs $u.MAnnuler; Test-Modifs (-not $script:DemandeModifs) 'pas d''annulation pendant le travail'; Set-ChatOccupe $false; Wait-Calme

    # fenêtre étroite : par-dessus la discussion ; fermé par l'utilisateur : ne se rouvre pas seul
    $Win.Width = 820; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    Test-Modifs ([Windows.Controls.Grid]::GetColumnSpan($c.Vue.FindName('CAtelier')) -eq 2) "fenêtre étroite : $($Win.ActualWidth), zone $(Get-LargeurModifs)"
    Save-ImageElement $Win.Content (Join-Path $Test 'modifs-etroit.png')
    $Win.Width = 1500; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    Invoke-ClicModifs $u.MFermer
    $zone = $c.Vue.FindName('CAtelier'); Test-Modifs ($zone.Visibility -eq 'Collapsed' -and [Windows.Controls.Grid]::GetColumnSpan($zone) -eq 1 -and $c.Vue.FindName('CAtelierCol').Width.IsAuto) 'colonne rendue'
    Add-BulleUtilisateur 'Encore une idée'; Set-ChatOccupe $true; [void]$c.Suivi.Tour.avantT.Wait(20000); Set-Essai 'notes\idées.md' "# Idées`n"; Set-ChatOccupe $false; Wait-Calme
    Test-Modifs (-not (Test-ModifsOuvert) -and @(Get-CartesModifs).Count -eq 3) 'fermé : la carte seulement'

    # discussion rouverte : cartes à leur place, versions relues
    $h = Join-Path $QwenConfigDir ('projects\' + ($d -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $h | Out-Null
    $l = foreach ($m in 'Quels sont les prix ?', 'Mets les nouveaux horaires et ajoute une carte des desserts', 'Note les idées', 'Encore une idée') {
        @{ type = 'user'; message = @{ role = 'user'; content = $m } } | ConvertTo-Json -Compress -Depth 5; @{ type = 'assistant'; message = @{ role = 'assistant'; content = @(@{ type = 'text'; text = "Réponse à : $m" }) } } | ConvertTo-Json -Compress -Depth 5
    }
    [IO.File]::WriteAllText((Join-Path $h 'essai-modifs-1.jsonl'), (($l -join "`n") + "`n"), $u8)
    Reset-Chat 'id' 'essai-modifs-1'; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    $cartes = @(Get-CartesModifs); $fil = $c.Ui.CFil.Children; $places = @($cartes | ForEach-Object { $fil.IndexOf($_) }) -join ','
    Test-Modifs ($c.Suivi.Tours.Count -eq 3 -and $places -eq '4,7,10') "cartes à leur place : $places"
    Test-Modifs ($c.Vue.FindName('CModifs').Visibility -eq 'Visible') 'bouton présent'
    Show-ModifsChat 0 'index.html'; Wait-Calme
    Test-Modifs ($c.Modifs.Ui.MListe.Items.Count -eq 3 -and $c.Modifs.Fichier.Nom -eq 'index.html' -and $c.Modifs.Vue.Lignes.Count -gt 5) 'version relue'
    Save-ImageElement $Win.Content (Join-Path $Test 'modifs-reprise.png')
    Reset-Chat 'new' ''; Test-Modifs (-not (Test-ModifsOuvert) -and -not $c.Suivi.Tours.Count) 'nouvelle discussion vide'
    if (Test-Path -LiteralPath $JournalErreurs) { throw "Erreurs au journal : $([IO.File]::ReadAllText($JournalErreurs))" }
} finally {
    Close-FilChat; $JournalErreurs = $oldJournal
    $QwenConfigDir = $oldConfig; $P.dossiers = $oldDossiers; $Win.Width = $oldLargeur; $script:SuiviEssai = $false
    Get-ChildItem -LiteralPath $SuiviDir -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }   # git met ses objets en lecture seule : le dossier d'essai ne s'effacerait pas
}
