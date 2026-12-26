# Tuto video, etape 2 : le tournage. Joue dans le hub d'essai (qwen-lanceur.ps1 -Test ... -TestScript filmer.ps1), hors ecran.
# Rien de personnel : faux PC (HUB_FAUSSE_MACHINE), faux modeles (HUB_FAUX_MODELES), faux projets, fausses discussions,
# reponses ecrites ci-dessous. Ecrit des images et film.json (images, camera, souris, touches, cadres) dans $env:HUB_TUTO.
if (-not $ModeTest -or -not $env:HUB_TUTO -or -not $env:HUB_FAUX_MODELES) { throw 'A lancer par fabriquer.ps1' }
$Travail = $env:HUB_TUTO
$Images = Join-Path $Travail 'images'; [void](New-Item -ItemType Directory -Force $Images)
$Durees = [IO.File]::ReadAllText((Join-Path $Travail 'voix.json')) | ConvertFrom-Json
$Timer.Stop()
$Largeur = 1400; $Hauteur = 790; $Echelle = 2
$Tempo = $(if ($env:HUB_TUTO_TEMPO) { [double]::Parse($env:HUB_TUTO_TEMPO, [Globalization.CultureInfo]::InvariantCulture) } else { 0.5 })
$script:Film = New-Object Collections.ArrayList; $script:NumImage = 0

function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
# aucun serveur, aucun Claude Code, aucune mesure de ce PC
function Start-PreparationChat([string]$id) { $script:Chat.Reglages = Get-SignatureReglages; $script:Chat.EchecPrep = $false; $script:Chat.Prep = @{ HasExited = $false } }
function Stop-ClaudeChat { $script:Chat.Prep = $null; $script:Chat.Proc = $null }
function Send-VersClaude($o) { return $true }
function Start-RelectureChat { }
function Start-Cache { }
function Get-ContexteProjetChat { return $null }
function Get-ReperesCarte { return $null }
function Test-FilVisible { return $true }
function Save-HubPrefs { }

# ---------- prises de vue ----------
function Get-PlacePopup($popup) {   # position dans la fenetre : le hub est hors ecran, celle de Windows serait fausse
    $e = $popup.Child; $b = $popup.PlacementTarget
    $o = $b.TransformToAncestor($Win.Content).Transform((New-Object Windows.Point(0, 0)))
    $m = $e.Margin
    $w = $e.ActualWidth; $h = $e.ActualHeight
    $x = [Math]::Min($o.X, $Win.Content.ActualWidth - $w - 10)
    $y = $o.Y - $h - $m.Bottom
    return New-Object Windows.Rect($x, $y, $w, $h)
}
function Get-Place($el) {   # centre et taille d'un element, dans la fenetre
    if ($script:FilmDialogue -and $script:FilmDialogue.Content.IsAncestorOf($el)) {
        $p = $el.TransformToAncestor($script:FilmDialogue.Content).Transform((New-Object Windows.Point(0, 0)))
        $r = Get-PlaceDialogue; $x = $r.X + $p.X; $y = $r.Y + $p.Y
    } elseif ($script:FilmMenu -and $script:FilmMenu.Child.IsAncestorOf($el)) {
        $p = $el.TransformToAncestor($script:FilmMenu.Child).Transform((New-Object Windows.Point(0, 0)))
        $r = Get-PlacePopup $script:FilmMenu; $x = $r.X + $p.X; $y = $r.Y + $p.Y
    } else {
        $p = $el.TransformToAncestor($Win.Content).Transform((New-Object Windows.Point(0, 0))); $x = $p.X; $y = $p.Y
    }
    return @{ x = $x; y = $y; l = $el.ActualWidth; h = $el.ActualHeight; cx = $x + $el.ActualWidth / 2; cy = $y + $el.ActualHeight / 2 }
}
function Get-PlaceDialogue {
    $e = $script:FilmDialogue.Content
    return New-Object Windows.Rect(([Math]::Round(($Win.Content.ActualWidth - $e.ActualWidth) / 2)), ([Math]::Round(($Win.Content.ActualHeight - $e.ActualHeight) / 2)), $e.ActualWidth, $e.ActualHeight)
}
function Add-Visuel($dc, $el, $rect) {
    $v = New-Object Windows.Media.VisualBrush $el
    $v.ViewboxUnits = 'Absolute'; $v.Viewbox = New-Object Windows.Rect(0, 0, $el.ActualWidth, $el.ActualHeight); $v.Stretch = 'Fill'
    $dc.DrawRectangle($v, $null, $rect)
}
function Add-Image([double]$t) {
    Wait-Rendu; $Win.Content.UpdateLayout()
    $w = $Win.Content.ActualWidth; $h = $Win.Content.ActualHeight
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $plein = New-Object Windows.Rect(0, 0, $w, $h)
    $dc.DrawRectangle((Get-Brosse '#0F1214'), $null, $plein)
    Add-Visuel $dc $Win.Content $plein
    if ($script:FilmMenu) { Add-Visuel $dc $script:FilmMenu.Child (Get-PlacePopup $script:FilmMenu) }
    if ($script:FilmDialogue) {
        $dc.DrawRectangle((New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(130, 0, 0, 0))), $null, $plein)
        $r = Get-PlaceDialogue; $dc.DrawRectangle($script:FilmDialogue.Background, $null, $r); Add-Visuel $dc $script:FilmDialogue.Content $r
    }
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]($w * $Echelle), [int]($h * $Echelle), (96 * $Echelle), (96 * $Echelle), [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $script:NumImage++; $nom = '{0:000}.png' -f $script:NumImage
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $Images $nom)); $enc.Save($fs); $fs.Close()
    [void]$script:Scene.images.Add(@{ t = [Math]::Round($t, 3); f = $nom })
}
function Get-T([int]$phrase) { return [double]$Durees.($script:Scene.id).phrases[$phrase].t }   # debut d'une phrase, dans la scene
function Start-Scene([string]$id, [double]$marge = 0.3) {
    $script:Scene = @{ id = $id; duree = 0; images = New-Object Collections.ArrayList; camera = New-Object Collections.ArrayList
                       souris = New-Object Collections.ArrayList; touches = New-Object Collections.ArrayList; frappes = New-Object Collections.ArrayList; cadres = New-Object Collections.ArrayList }
    $script:V = [double]$Durees.$id.duree; $script:Scene.duree = [Math]::Ceiling(($V + $marge) / $Tempo - 1e-6) * $Tempo   # coupes sur le tempo
    [void]$script:Film.Add($script:Scene)
}
function Add-Camera([double]$t, [double]$x, [double]$y, [double]$z) { [void]$script:Scene.camera.Add(@{ t = $t; x = $x; y = $y; z = $z }) }
function Add-Souris([double]$t, $el, [switch]$Clic, [double]$dx = 0, [double]$dy = 11) { $p = Get-Place $el; [void]$script:Scene.souris.Add(@{ t = $t; x = $p.cx + $dx; y = $p.cy + $dy; clic = [bool]$Clic }) }
function Add-Touche([double]$t, [string]$texte) { [void]$script:Scene.touches.Add(@{ t = $t; texte = $texte }) }
function Add-Cadre([double]$t, [double]$fin, $el) { $p = Get-Place $el; [void]$script:Scene.cadres.Add(@{ t = $t; fin = $fin; x = $p.x; y = $p.y; l = $p.l; h = $p.h }) }
function Get-Ligne([string]$texte) { return @($script:Chat.Ui.CChoix.Children) | Where-Object { $_.Tag -and $_.Tag.texte -match $texte } | Select-Object -First 1 }
function Open-Menu($bouton) {
    Invoke-Clic $bouton; $script:FilmMenu = $script:Chat.Ui.CMenuChoix; $script:FilmMenu.UpdateLayout(); Wait-Rendu
    foreach ($b in @($script:Chat.Ui.CChoix.Children)) {   # chemins du dossier de tournage : remplaces par un dossier d'exemple
        if ($b.Content -is [Windows.Controls.DockPanel]) { foreach ($x in @($b.Content.Children[1].Children)) { if ($x.Text.StartsWith($Test)) { $x.Text = 'C:\Projets' + $x.Text.Substring($Test.Length) } } }
    }
}
function Close-Menu { $script:FilmMenu.IsOpen = $false; $script:FilmMenu = $null; Wait-Rendu }
function Send-Evenement($o) { Read-EvenementChat ($o | ConvertTo-Json -Depth 9 | ConvertFrom-Json) }
function Send-Texte([string]$texte, [double]$debut, [double]$fin, [int]$pas) {   # reponse qui s'ecrit
    $mots = @($texte -split '(?<= )'); $n = [Math]::Ceiling($mots.Count / $pas)
    for ($i = 0; $i -lt $n; $i++) {
        $bout = ($mots[($i * $pas)..([Math]::Min($mots.Count, ($i + 1) * $pas) - 1)]) -join ''
        Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_delta'; index = 0; delta = @{ type = 'text_delta'; text = $bout } } }
        Update-BlocsChat; Add-Image ($debut + ($fin - $debut) * $i / $n)
    }
}

# ---------- decor ----------
$QwenConfigDir = Join-Path $Test 'config'
$Recettes = Join-Path $Test 'Site de recettes'; $Jeu = Join-Path $Test 'Jeu de plateforme'; $Budget = Join-Path $Test 'Budget maison'
function New-Fausse($dossier, $id, $texte, $minutes) {
    $d = Join-Path $QwenConfigDir ('projects\' + ($dossier -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $d, $dossier | Out-Null
    $f = Join-Path $d "$id.jsonl"
    [IO.File]::WriteAllText($f, (@{ type = 'user'; cwd = $dossier; message = @{ role = 'user'; content = $texte } } | ConvertTo-Json -Compress -Depth 5) + "`n")
    [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$minutes))
}
New-Fausse $Jeu 'j1' 'Le héros traverse le sol' 30
New-Fausse $Jeu 'j2' 'Ajouter un écran de pause' 90
New-Fausse $Recettes 'r1' 'Ranger les recettes par saison' 200
New-Fausse $Recettes 'r2' 'Menu illisible sur téléphone' 400
New-Fausse $Budget 'b1' 'Additionner les dépenses par mois' 900
$script:P.dossiers = @($Jeu, $Recettes, $Budget); $script:P.permissions = 'manual'; $script:P.web = $false; $script:P.modele = 'hf-qwen3.5-9b-q4_k_m'
$script:HP.relecture = $false; $script:HP.rapide = $false; $script:HP.tutoVu = $true
$RbModele['hf-qwen3.5-9b-q4_k_m'].IsChecked = $true; $RbPerm['manual'].IsChecked = $true
$Win.WindowStyle = 'None'; $Win.ResizeMode = 'NoResize'; $Win.Width = $Largeur; $Win.Height = $Hauteur
Close-FilChat; Update-Projet; $script:PreparationEssai = $true
Select-PageHub 'claude'; Update-Conversations -Force; Wait-Rendu
$c = $script:Chat; $u = $c.Ui; $c.Timer.Stop()
$mx = $Win.Content.ActualWidth / 2; $my = $Win.Content.ActualHeight / 2

function Complete-Film {
    $sortie = @{ largeur = $Win.Content.ActualWidth; hauteur = $Win.Content.ActualHeight; scenes = $script:Film.ToArray() }
    [IO.File]::WriteAllText((Join-Path $Travail 'film.json'), ($sortie | ConvertTo-Json -Depth 8))
    $script:Quitter = $true; [IO.File]::WriteAllText((Join-Path $Test 'fini.txt'), 'tournage'); Exit-Hub
}
if ($env:HUB_TUTO_FILM) { . $env:HUB_TUTO_FILM; Complete-Film; return }   # autre film, meme decor

# ---------- 1. l'accroche (plein ecran, dessinee au montage), puis l'ecran ----------
$bas = $my * 2 - 215
Start-Scene 'accroche' 1.2
Add-Image 0; Add-Camera 0 $mx $my 1

Start-Scene 'accueil'
Add-Image 0; Add-Camera 0 $mx $my 1; Add-Camera 0.4 $mx $my 1; Add-Camera 1.0 280 230 1.6; Add-Camera ((Get-T 1) - 0.1) 280 230 1.6; Add-Camera ((Get-T 1) + 0.6) $mx $my 1.12
Add-Cadre 0.8 ((Get-T 1) - 0.05) $Ui.ConvListe

# ---------- 2. choisir un projet ----------
Start-Scene 'projet'
Add-Image 0; Add-Camera 0 $mx $my 1.12; Add-Camera 0.7 655 $bas 1.8
Add-Souris 0 $u.CStarter; Add-Souris 0.85 $u.CProjet -Clic
Open-Menu $u.CProjet; Add-Image 0.95
$l = Get-Ligne 'recettes'; Add-Souris 1.6 $l -dx -60; Add-Cadre 1.5 ($V - 0.2) $l; Add-Souris ($V - 0.3) $l -dx -60 -Clic
Close-Menu; Set-ProjetChat $Recettes; Update-Conversations -Force; $c.Timer.Stop(); Add-Image ($V - 0.2)

# ---------- 3. ecrire, puis envoyer ----------
Start-Scene 'ecrire'
$demande = 'Ajoute un bouton qui affiche une recette au hasard'; $entree = Get-T 1; $envoi = $entree + 0.35
Add-Image 0; Add-Camera 0 655 $bas 1.8; Add-Camera 0.6 690 $bas 1.6; Add-Souris 0 $u.CProjet; Add-Souris 0.45 $u.CSaisie -Clic -dx 80
$n = 24; for ($i = 1; $i -le $n; $i++) { $u.CSaisie.Text = $demande.Substring(0, [Math]::Ceiling($demande.Length * $i / $n)); $c.Prep = $null; $c.Proc = @{ HasExited = $false }; $c.FinSortie = $true; $c.FinErr = $true; Set-ChatPret; $u.CSaisie.CaretIndex = 999; $tf = 0.6 + ($entree - 0.75) * $i / $n; Add-Image $tf; [void]$script:Scene.frappes.Add($tf) }
Add-Touche ($entree - 0.05) 'Entrée'
$c.Reglages = Get-SignatureReglages; $c.EnAttente = $false; Send-MessageChat; $c.Commence = $true; $Ui.PillText.Text = 'Qwen · prêt'; $Ui.PillDot.Fill = Get-Brosse $Couleurs.Vert; $c.Timer.Stop(); Update-RailChat; Add-Image ($envoi)
Add-Camera $envoi 690 $bas 1.6; Add-Camera ($envoi + 0.7) 838 240 1.5

# ---------- 4. elle travaille ----------
Start-Scene 'travail'
Add-Camera 0 838 240 1.5; $k = $V / 4.4
Send-Evenement @{ type = 'system'; subtype = 'status'; status = 'requesting' }; Add-Image 0
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'text' } } }
Send-Texte 'Je regarde d''abord comment la page affiche les recettes.' (0.4 * $k) (1.4 * $k) 1
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_stop'; index = 0 } }; Update-BlocsChat
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't1'; name = 'Read'; input = @{ file_path = "$Recettes\index.html" } }) } }; Add-Image (1.7 * $k)
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't1'; content = '<h1>Mes recettes</h1>' }) } }
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't2'; name = 'Read'; input = @{ file_path = "$Recettes\recettes.js" } }) } }; Add-Image (2.5 * $k)
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't2'; content = 'const recettes = [...]' }) } }; Add-Image (3.4 * $k)

# ---------- 5. autoriser ----------
Start-Scene 'autoriser'
$edit = @{ file_path = 'C:\Projets\Site de recettes\index.html'; old_string = '</main>'; new_string = '<button id="hasard">Une recette au hasard</button></main>' }
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't3'; name = 'Edit'; input = @{ file_path = "$Recettes\index.html" } }) } }
Send-Evenement @{ type = 'control_request'; request_id = 'q1'; request = @{ subtype = 'can_use_tool'; tool_name = 'Edit'; input = $edit; permission_suggestions = @(@{ type = 'setMode' }) } }
Add-Image 0; $carte = $c.Attente[0]; $pc = Get-Place $carte.el
Add-Camera 0 838 240 1.5; Add-Camera 0.7 ($pc.x + 372) $pc.cy 1.7
Add-Cadre (Get-T 1) (Get-T 2) $carte.el
$boutons = @($carte.panneau.Children)
Add-Souris 0 $u.CSaisie -dx -100; Add-Souris ((Get-T 2) + 0.25) $boutons[0]; Add-Souris ($V + 0.05) $boutons[0] -Clic
Send-ReponsePermission $carte 'oui'; Add-Image ($V + 0.12)

# ---------- 6. le resultat ----------
Start-Scene 'resultat'
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't3'; content = 'ok' }) } }
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'message_start'; message = @{} } }
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'text' } } }; Add-Image 0
$yf = (Get-Place $carte.el).cy + 60
Add-Camera 0 ($pc.x + 372) $pc.cy 1.7; Add-Camera 0.7 838 $yf 1.5
Send-Texte ("C'est fait. Le bouton **Une recette au hasard** est sous la liste.`n`n- ``index.html`` : le bouton`n- Un clic choisit une recette et l'affiche en haut de la page`n`nOuvre ``index.html`` pour l'essayer. Veux-tu aussi un filtre par saison ?") 0.05 ($V * 0.6) 2
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_stop'; index = 0 } }
Send-Evenement @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 21000; num_turns = 4 }; Add-Image ($V * 0.66)

# ---------- 7. sa liberte ----------
Start-Scene 'liberte' 0.4
Add-Image 0; Add-Camera 0 $mx $my 1; Add-Camera 0.8 $mx $my 1.04; Add-Camera 1.5 640 $bas 1.8
Add-Souris 0.9 $u.CSaisie; Add-Souris 1.7 $u.CPerm -Clic
Open-Menu $u.CPerm; Add-Image 1.78
$n = 0; foreach ($m in '^Auto$', '^Demander$', '^Plan$') {
    $n++; $l = Get-Ligne $m; $fin = $V + 0.4; if ($n -lt 3) { $fin = (Get-T ($n + 1)) - 0.02 }
    Add-Souris ((Get-T $n) + 0.1) $l -dx -60; Add-Cadre (Get-T $n) $fin $l
}
Close-Menu

# ---------- 8. le modele ----------
Start-Scene 'modele' 0.5
Add-Image 0; Add-Camera 0 $mx $my 1; Add-Camera 0.8 $mx $my 1.04; Add-Camera 1.5 1010 $bas 1.8; Add-Souris 0.9 $u.CPerm; Add-Souris 1.7 $u.CModele -Clic
Open-Menu $u.CModele; Add-Image 1.78
$l = Get-Ligne '^Ajouter un mod'; Add-Souris ((Get-T 1) + 0.5) $l -dx -60; Add-Cadre ((Get-T 1) + 0.4) ($V + 0.1) $l
Add-Souris ($V + 0.1) $l -dx -60; Close-Menu; Add-Image ($V + 0.12); Add-Souris ($V + 0.45) $u.CModele

# ---------- 9. rapide ----------
Start-Scene 'rapide'
Add-Image 0; Add-Camera 0 1010 $bas 1.8; Add-Camera 0.6 1010 ($bas + 60) 2; Add-Souris 0 $u.CModele; Add-Cadre 0.5 ($V - 0.4) $u.CRapide; Add-Souris ($V - 0.45) $u.CRapide -Clic
Invoke-Clic $u.CRapide; Add-Image ($V - 0.38)

# ---------- 10. tout retrouver ----------
Start-Scene 'chercher' 0.6
$t1 = Get-T 1; Add-Image 0; Add-Camera 0 $mx $my 1; Add-Camera $t1 $mx $my 1.03; Add-Touche ($t1 - 0.05) 'Ctrl + K'
$script:FilmDialogue = New-RechercheHub; $script:FilmDialogue.ShowActivated = $false; $script:FilmDialogue.Show(); Wait-Rendu; Add-Image ($t1 + 0.35)
Add-Camera ($t1 + 0.3) $mx $my 1.03; Add-Camera ($t1 + 0.95) $mx $my 1.6
$champ = $script:FilmDialogue.FindName('Recherche'); $i = 0
foreach ($t in 'c', 'ca', 'car', 'cart', 'carte') { $champ.Text = $t; $champ.CaretIndex = 9; $tf = $t1 + 1.0 + 0.1 * $i; Add-Image $tf; [void]$script:Scene.frappes.Add($tf); $i++ }
$liste = $script:FilmDialogue.FindName('Choix'); $ligne = $liste.ItemContainerGenerator.ContainerFromIndex($liste.SelectedIndex)
Add-Cadre ($t1 + 1.6) ($V + 1.2) $ligne
$script:FilmDialogue.Close(); $script:FilmDialogue = $null

# ---------- 11. la carte graphique (liste inventee) ----------
Start-Scene 'carte' 0.5
$Sync.Etat = [pscustomobject]@{ VramTotal = 8188 }
Show-FenetreCarte
Show-ListeCarte ([pscustomobject]@{ utilise_mo = 6900; programmes = @(
    [pscustomobject]@{ nom = 'jeu'; titre = 'Jeu de course'; fenetre = 'Course du soir'; mo = 3900; fermable = $true }
    [pscustomobject]@{ nom = 'blender'; titre = 'Blender'; fenetre = 'maison.blend'; mo = 1250; fermable = $true }
    [pscustomobject]@{ nom = 'navigateur'; titre = 'Navigateur'; fenetre = ''; mo = 210; fermable = $true }
    [pscustomobject]@{ nom = 'dwm'; titre = 'dwm'; fenetre = ''; mo = 320; fermable = $false }) })
$script:FilmDialogue = $script:Carte.Win; $script:FilmDialogue.ShowActivated = $false; $script:FilmDialogue.Show(); Wait-Rendu
$coches = $script:Carte.Coches; $coches[1].IsChecked = $false; $coches[0].IsChecked = $false; Update-BoutonCarte; Add-Image 0
$t1 = Get-T 1; Add-Camera 0 $mx $my 1.5; Add-Camera 0.8 $mx $my 1.5; Add-Camera 1.4 $mx $my 1.65; Add-Souris 0.9 $script:Carte.Info -dy 260; Add-Souris ($t1 - 0.1) $coches[0] -Clic -dx -190
$coches[0].IsChecked = $true; Update-BoutonCarte; Add-Image ($t1 - 0.02)
Add-Souris ($t1 + 0.7) $script:Carte.Fermer; Add-Cadre ($t1 + 0.6) ($V + 0.5) $script:Carte.Fermer; Add-Souris ($V - 0.1) $script:Carte.Fermer -Clic
$script:FilmDialogue.Close(); $script:FilmDialogue = $null

# ---------- 12. fin (plein ecran, dessinee au montage) ----------
Start-Scene 'fin' 2.4
Add-Image 0; Add-Camera 0 $mx $my 1

Complete-Film
