# Une panne de Qwen dans la discussion : la cause en clair, ce qu'il faut faire, et le texte technique replié.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
# La première ligne qui correspond gagne. Un message inconnu garde son texte, avec « Réessayer ».
$Pannes = @(
    @{ motif = 'out of memory|failed to allocate|unable to allocate|cudaMalloc|OutOfDeviceMemory|insufficient memory|mémoire insuffisante|0xC0000017'
       titre = 'La carte graphique n''a plus assez de place pour Qwen.'; aide = 'Ferme un jeu ou un logiciel 3D, puis démarre Qwen.'; actions = 'liberer', 'demarrer' }
    @{ motif = 'exceed_context_size|exceeds? the (available )?context|prompt is too long|context (length|window).*(exceed|too)|input length'
       titre = 'Cette discussion est devenue trop longue pour la mémoire de Qwen.'; aide = 'Continue dans une nouvelle discussion. Celle-ci reste dans la liste.'; actions = 'nouvelle', 'reglages' }
    @{ motif = 'loading model|\b503\b'; titre = 'Qwen est encore en train de démarrer.'; aide = 'Attends quelques secondes, puis réessaie.'; actions = , 'reessayer' }
    @{ motif = 'Modele introuvable|Aucun modele installe|failed to load model|no such file.*gguf'; titre = 'Le fichier du modèle est introuvable.'; aide = 'Choisis un autre modèle, ou installe-le de nouveau.'; actions = 'modeles', 'reglages' }
    @{ motif = 'Claude Code introuvable'; titre = 'Claude Code n''est pas installé sur ce PC.'; aide = 'C''est lui qui fait travailler Qwen sur tes fichiers. « Ajouter » l''installe.'; actions = , 'ajouter' }
    @{ motif = 'port \d+ (est|a) (occupe|pris|deja)|Un autre serveur .* a pris le port|Le port du Hub est deja utilise'; titre = 'Un autre programme occupe la place du serveur de Qwen.'; aide = 'Ferme-le, puis démarre Qwen.'; actions = 'serveur', 'demarrer' }
    @{ motif = 'ENOSPC|no space left|espace disque insuffisant|not enough space'; titre = 'Le disque est plein.'; aide = 'Libère de la place, puis réessaie.'; actions = 'disque', 'reessayer' }
    @{ motif = 'image input is not supported|does not support images|mmproj'; titre = 'Ce modèle ne sait pas lire les images.'; aide = 'Choisis un modèle avec vision, ou renvoie le message sans image.'; actions = , 'reglages' }
    @{ motif = 'max_turns'; titre = 'Qwen s''est arrêté après un très grand nombre d''étapes.'; aide = 'Dis-lui « continue » s''il n''a pas fini.'; actions = , 'continuer' }
    @{ motif = 'ECONNREFUSED|ECONNRESET|connection (refused|error|reset)|unable to connect|fetch failed|socket hang up'; titre = 'Qwen ne répond plus : son serveur est arrêté.'; aide = 'Démarre-le, puis renvoie ton message.'; actions = 'demarrer', 'reessayer' }
    @{ motif = 'timed? ?out|ETIMEDOUT|\b504\b|n''a pas repondu apres'; titre = 'Qwen a mis trop de temps à répondre.'; aide = 'Réessaie. Si cela recommence, redémarre-le.'; actions = 'reessayer', 'demarrer' }
    @{ motif = 'Le serveur Qwen (n''a pas demarre|s''est arrete)'; titre = 'Qwen n''a pas pu démarrer.'; aide = 'Réessaie. Le journal ci-dessous dit pourquoi.'; actions = 'demarrer', 'reglages' }
    @{ motif = 'API Error: 5\d\d|internal server error|overloaded'; titre = 'Le serveur de Qwen a renvoyé une erreur.'; aide = 'Réessaie. Si cela recommence, redémarre-le.'; actions = 'reessayer', 'demarrer' }
)
$ActionsPanne = @{
    reessayer = @('Réessayer', { Restart-EnvoiChat }); demarrer = @('Démarrer Qwen', { Start-Serveur }); liberer = @('Libérer la carte', { Show-FenetreCarte })
    nouvelle = @('Nouvelle discussion', { Start-Session 'new' }); reglages = @('Réglages de Qwen', { Select-PageHub 'serveur' }); serveur = @('Voir le serveur', { Select-PageHub 'serveur' })
    modeles = @('Mes modèles', { Select-PageHub 'fichiers' }); disque = @('Voir le disque', { Select-PageHub 'fichiers' }); ajouter = @('Ajouter', { Select-PageHub 'outils'; $Ui.CarteAjout.BringIntoView() })
    continuer = @('Continuer', { if (-not $script:Chat.Ui.CSaisie.Text.Trim()) { $script:Chat.Ui.CSaisie.Text = 'Continue.' }; Send-MessageChat })
}
function Get-Panne([string]$t) {
    foreach ($panne in $Pannes) { if ($t -match $panne.motif) { return @{ titre = $panne.titre; aide = $panne.aide; actions = @($panne.actions); details = $t; connue = $true } } }
    $l = @($t -split "`n" | Where-Object { $_.Trim() }); $tete = $(if ($l.Count) { $l[0].Trim() } else { 'Erreur inconnue.' })
    if ($tete.Length -gt 200) { $tete = $tete.Substring(0, 197) + '…' }
    return @{ titre = $tete; aide = ''; actions = @('reessayer'); details = $(if ($l.Count -gt 1 -or $t.Trim().Length -gt 200) { $t } else { '' }); connue = $false }
}
# le dernier message, renvoyé tel quel ; un brouillon commencé passe avant et n'est jamais remplacé
function Restart-EnvoiChat {
    $c = $script:Chat; $d = $c.DernierEnvoi
    if ($c.Occupe) { return }
    if (-not $c.Ui.CSaisie.Text.Trim() -and -not @($c.Images).Count -and -not @($c.Fichiers).Count) {
        if (-not $d) { Show-Toast 'Plus rien à renvoyer : écris ton message.'; [void]$c.Ui.CSaisie.Focus(); return }
        $c.Ui.CSaisie.Text = $d.texte
        foreach ($i in $d.images) { Add-ImageChat $i.source $i.fichier }
        foreach ($f in $d.fichiers) { Add-FichierChat $f }
    }
    Send-MessageChat
}
function Add-Panne([string]$t) {
    $c = $script:Chat; $panne = Get-Panne $t
    if (-not $panne.connue) { Add-Content $JournalErreurs "$(Get-Date -Format s) panne : $($panne.titre)" }
    $c.Ui.CStarter.Visibility = 'Collapsed'
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#CorailFond'; $b.BorderBrush = Get-Brosse '#CorailBord'; $b.BorderThickness = 1
    $b.CornerRadius = 12; $b.Padding = '15,12'; $b.Margin = '0,6,30,8'
    $sp = New-Object Windows.Controls.StackPanel; $b.Child = $sp
    $x = New-TexteSelectionnable $panne.titre '#Corail' 14; $x.FontWeight = 'SemiBold'; [void]$sp.Children.Add($x)
    if ($panne.aide) { $x = New-TexteSelectionnable $panne.aide '#Texte' 13; $x.Margin = '0,3,0,0'; [void]$sp.Children.Add($x) }
    $wp = New-Object Windows.Controls.WrapPanel; $wp.Margin = '0,10,0,0'; $premier = $true
    foreach ($k in $panne.actions) {
        $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource($(if ($premier) { 'BtnAccent' } else { 'Btn' })); $premier = $false
        $bt.Content = $ActionsPanne[$k][0]; $bt.Padding = '13,6'; $bt.Margin = '0,0,8,0'; $bt.Tag = $ActionsPanne[$k][1]
        $bt.Add_Click({ param($s) & $s.Tag }); [void]$wp.Children.Add($bt)
    }
    [void]$sp.Children.Add($wp)
    if ($panne.details) {
        $d = New-TexteSelectionnable $panne.details '#Gris' 12 'Cascadia Mono, Consolas'; $d.Visibility = 'Collapsed'; $d.Margin = '0,10,0,0'; $d.MaxHeight = 260; $d.VerticalScrollBarVisibility = 'Auto'
        $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource('BtnNu'); $bt.Content = 'Détails'; $bt.Padding = '10,6'; $bt.Tag = $d
        $bt.Add_Click({ param($s) $voir = $s.Tag.Visibility -ne 'Visible'; $s.Tag.Visibility = $(if ($voir) { 'Visible' } else { 'Collapsed' }); $s.Content = $(if ($voir) { 'Cacher les détails' } else { 'Détails' }) })
        [void]$wp.Children.Add($bt); [void]$sp.Children.Add($d)
    }
    $b.Tag = @{ Recherche = "$($panne.titre)`n$($panne.aide)"; Panne = $true }
    Add-AuFil $b
    [QwenUi.Natif]::Annoncer($b, "$($panne.titre) $($panne.aide)", $true)
}
