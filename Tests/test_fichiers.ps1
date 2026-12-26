if (-not $ModeTest) { throw 'Test requis' }
# Fichiers joints : tous les formats, bouton « Installer », envoi avec et sans l'outil de lecture (aucun serveur, aucun Claude Code)
$envois = New-Object Collections.ArrayList
function Send-VersClaude($objet) { [void]$envois.Add($objet); return $true }
function Get-ContexteProjetChat { return $null }
function Get-ReperesCarte { return $null }
function Wait-Essai([scriptblock]$condition, [int]$ms = 20000) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $condition)) { if ($t.ElapsedMilliseconds -gt $ms) { throw "Rien reçu : $condition" }; Start-Sleep -Milliseconds 40; Step-Taches; $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
}
$vraiDossier = $LectureDonnees
$LectureDonnees = Join-Path $Test 'lecture vide'          # comme un PC où rien n'est installé
New-Item -ItemType Directory -Force $LectureDonnees | Out-Null
$env:HUB_LECTURE = $LectureDonnees
$faux = [Diagnostics.Process]::Start((New-Object Diagnostics.ProcessStartInfo 'cmd.exe', '/c pause' -Property @{ UseShellExecute = $false; CreateNoWindow = $true; RedirectStandardInput = $true }))
try {
    New-FilChat
    $c = $script:Chat
    $c.Dossier = $Test
    $c.Proc = $faux
    $c.Desc = [pscustomobject]@{ vision = $true; tools = $true; fichiers = $true; codeMode = $false; env = [pscustomobject]@{}; contexte = 131072; permissions = 'manual'; modele = 'Essai' }
    $d = Join-Path $Test "pièces d'essai"; New-Item -ItemType Directory -Force $d | Out-Null
    [IO.File]::WriteAllText((Join-Path $d 'notes été.txt'), "Le code est 4812`nfin", [Text.UTF8Encoding]::new($false))
    foreach ($n in 'devis.pdf', 'film.mp4', 'casse.png') { [IO.File]::WriteAllText((Join-Path $d $n), 'x') }
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create([Windows.Media.Imaging.BitmapSource]::Create(2, 2, 96, 96, [Windows.Media.PixelFormats]::Bgra32, $null, [byte[]]::new(16), 8)))
    $fs = [IO.File]::Create((Join-Path $d 'photo.png')); $enc.Save($fs); $fs.Close()

    # joindre : une image reste une image, tout le reste devient une pièce jointe, un dossier reste un chemin
    Add-FichiersChat @((Join-Path $d 'photo.png'), (Join-Path $d 'notes été.txt'), (Join-Path $d 'devis.pdf'), (Join-Path $d 'film.mp4'), (Join-Path $d 'casse.png'), (Join-Path $d 'notes été.txt'), $d)
    if (@($c.Images).Count -ne 1 -or @($c.Fichiers).Count -ne 4) { throw "Pièces jointes : $(@($c.Images).Count) image, $(@($c.Fichiers).Count) fichiers" }
    if ($c.Ui.CSaisie.Text -notmatch 'essai') { throw 'Dossier glissé' }
    if ($c.Ui.CImages.Children.Count -ne 5 -or $c.Ui.CImages.Visibility -ne 'Visible') { throw 'Bande des pièces jointes' }
    # composant manquant : proposé sur la pièce jointe, avec sa taille
    $pdf = @($c.Fichiers | Where-Object { $_.nom -eq 'devis.pdf' })[0]; $film = @($c.Fichiers | Where-Object { $_.nom -eq 'film.mp4' })[0]
    if ($pdf.inst.Visibility -ne 'Visible' -or $pdf.etat.Text -notmatch '20 Mo' -or $film.etat.Text -notmatch '575 Mo') { throw "Installation non proposée : $($pdf.etat.Text)" }
    if ($c.Fichiers[0].inst.Visibility -ne 'Collapsed') { throw 'Un texte ne demande rien' }
    $pdf.inst.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if ($script:InstallDemandee -ne 'documents') { throw 'Bouton Installer' }
    # installé : la proposition disparaît partout
    [IO.File]::WriteAllText((Join-Path $LectureDonnees 'documents.json'), '{}'); Update-VuesLecture
    if ($pdf.inst.Visibility -ne 'Collapsed' -or $film.inst.Visibility -ne 'Visible') { throw 'Après installation' }
    $ligne = @($script:CartesLecture | Where-Object { $_.cle -eq 'documents' })[0]
    if ($ligne.etat.Text -ne 'Prêt' -or $ligne.bouton.Visibility -ne 'Collapsed') { throw "Page Réglages : $($ligne.etat.Text)" }
    # retirer
    $film.el.Child.Children[2].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if (@($c.Fichiers).Count -ne 3 -or $c.Ui.CImages.Children.Count -ne 4) { throw 'Retirer un fichier' }
    Save-ImageElement $c.Vue (Join-Path $Test 'fichiers-joints.png')

    # envoi avec l'outil : les chemins, et seulement eux, sont ouverts à l'outil
    $c.Ui.CSaisie.Text = 'Résume tout ça'
    Send-MessageChat
    $m = @($envois[-1].message.content)
    $bloc = [string]@($m | Where-Object { $_.type -eq 'text' -and $_.text -like '<hub-files>*' })[0].text
    if (@($m | Where-Object { $_.type -eq 'image' }).Count -ne 1 -or $bloc -notmatch 'mcp__fichiers__lire' -or $bloc -notmatch 'notes été\.txt' -or $bloc -match '4812') { throw "Message envoyé : $bloc" }
    $permis = [IO.File]::ReadAllLines((Join-Path $LectureDonnees 'joints.txt'))
    if ($permis.Count -ne 3 -or $permis -notcontains (Join-Path $d 'devis.pdf')) { throw 'Liste des fichiers permis' }
    if (@($c.Fichiers).Count -or $c.Ui.CImages.Visibility -ne 'Collapsed') { throw 'Pièces jointes non vidées' }
    # la discussion reprise montre leurs noms, pas le bloc technique
    $h = @(Get-ElementsHistorique ([pscustomobject]@{ type = 'user'; message = [pscustomobject]@{ content = @($m | ForEach-Object { [pscustomobject]$_ }) } }))
    if ($h[0][1] -ne 'Résume tout ça' -or (@($h[0][3].fichiers) -join '|') -ne 'notes été.txt|devis.pdf|casse.png') { throw "Historique : $(@($h[0][3].fichiers) -join '|')" }

    # Qwen tombe sur un composant absent : une carte sous sa réponse, une seule
    $c.Occupe = $false
    [void](New-BlocOutil 'mcp__fichiers__lire' 'o1' ([pscustomobject]@{ path = 'film.mp4' }))
    $res = '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"o1","is_error":true,"content":[{"type":"text","text":"[[installer:voix]] Il manque"}]}]}}' | ConvertFrom-Json
    Read-EvenementChat $res
    $cartes = @($script:CartesLecture | Where-Object { $_.chat })
    if ($cartes.Count -ne 1 -or $cartes[0].cle -ne 'voix' -or $cartes[0].bouton.Visibility -ne 'Visible') { throw 'Carte dans la discussion' }
    $cartes[0].bouton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if ($script:InstallDemandee -ne 'voix') { throw 'Installation depuis la discussion' }
    Save-ImageElement $c.Vue (Join-Path $Test 'fichiers-carte.png')
    [IO.File]::WriteAllText((Join-Path $LectureDonnees 'voix.json'), '{}'); Update-VuesLecture
    if ($cartes[0].bouton.Content -ne 'Relire le fichier') { throw 'Relire après installation' }

    # sans outil (outils coupés) : le texte lui-même part avec le message, une fois lu
    $c.Desc.fichiers = $false; $c.Desc.tools = $false; $c.Desc.vision = $false; $c.Occupe = $false
    $c.Ui.CSaisie.Clear(); $n = $envois.Count
    Add-FichiersChat @((Join-Path $d 'notes été.txt'))
    Send-MessageChat
    if ($envois.Count -ne $n) { throw 'Envoi avant la fin de la lecture' }
    Wait-Essai { $null -ne $c.Fichiers[0].lu }
    if (-not $c.Fichiers[0].lu.ok) { throw "Lecture : $($c.Fichiers[0].lu.texte)" }
    Send-MessageChat
    if ((@($envois[-1].message.content) | ForEach-Object { $_.text }) -join "`n" -notmatch 'Le code est 4812') { throw 'Texte joint au message' }
} finally {
    Set-ChatOccupe $false; Clear-ImagesChat; $script:Chat.Ui.CSaisie.Clear()   # sinon le hub d'essai demande confirmation avant de se fermer
    $faux.StandardInput.Close(); if (-not $faux.WaitForExit(3000)) { $faux.Kill() }
    $script:Chat.Proc = $null; $script:Chat.Desc = $null
    $LectureDonnees = $vraiDossier; Remove-Item Env:HUB_LECTURE -ErrorAction SilentlyContinue
}
