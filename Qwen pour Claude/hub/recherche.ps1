# Ctrl+K : tout au même endroit. Pages et réglages, commandes immédiates, discussions (titre et texte), modèles, ou une question à Qwen.
# Rien ne passe par un modèle : la liste est classée ici, et le texte des discussions est lu par hub\recherche.cs.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
function ConvertTo-CleRecherche([string]$texte) {
    return ($texte.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', '').ToLowerInvariant().Trim()
}
# dessins au trait, dans un carré de 16
$IconesPalette = @{ page = 'M2 3 H14 V13 H2 Z M2 6.5 H14'; action = 'M9 1.5 L3.5 9 H8 L7 14.5 L12.5 7 H8 Z'
    discussion = 'M2 3 H14 V11 H7.5 L4 14 V11 H2 Z'; modele = 'M8 1.5 L14 4.8 V11.2 L8 14.5 L2 11.2 V4.8 Z M2 4.8 L8 8 L14 4.8 M8 8 V14.5'; question = 'M2 4 L6.5 8 L2 12 M8.5 12.5 H14' }
function New-AccesHub([string]$titre, [string]$indice, [string]$onglet, [string]$cible, [string]$mots) {
    [PSCustomObject]@{
        Titre = $titre; Indice = $indice; Onglet = $onglet; Cible = $cible
        Debut = ConvertTo-CleRecherche $titre
        Index = ConvertTo-CleRecherche "$titre $indice $mots"
        Groupe = 'Pages et réglages'; Icone = $IconesPalette.page; Detail = ''; Action = $null; Tete = 'Collapsed'
    }
}
# une commande : elle agit tout de suite, sans changer de page
function New-ActionHub([string]$titre, [string]$indice, [string]$mots, [string]$detail, [scriptblock]$action, $valeur = $null) {
    $a = New-AccesHub $titre $indice '' '' $mots
    $a.Groupe = 'Commandes'; $a.Icone = $IconesPalette.action; $a.Detail = $detail; $a.Action = $action
    Add-Member -InputObject $a -NotePropertyName Valeur -NotePropertyValue $valeur
    return $a
}
function Get-AccesHub {
    $i = 1
    foreach ($k in $Pages.Keys) {
        if ($k -eq 'freefall' -and -not $HP.essai) { $i++; continue }
        $acces = New-AccesHub $Pages[$k][0] "Ctrl+$i" $k '' $(if ($k -eq 'claude') { 'projet dossier messages' } elseif ($k -eq 'freefall') { 'voix texte piloter micro dictée commande vocale contrôle pc windows' } elseif ($k -eq 'agents') { 'dashboard mini-agents CPU délégation automatique veille missions RAM GPU VRAM' })
        $acces.Detail = [string]$DescOutils[$k]; $acces
        $i++
    }
    New-AccesHub 'Ajouter un modèle ou un logiciel' 'Réglages' 'outils' 'CarteAjout' 'installer télécharger blender godot unity python node tailscale docker'
    New-AccesHub 'Vitesse de Qwen' 'Agents' 'agents' 'AnchorPerformance' 'centre performance mémoire index cpu débit ram qwen'
    New-AccesHub 'Agent de fond' 'Agents' 'agents' 'AnchorRenfort' 'gros modèle ram cpu erreurs reprendre tâche mission renfort'
    New-AccesHub 'Dépendances et impact' 'Agents' 'agents' 'APerfImpact' 'fichiers impact analyse'
    New-AccesHub 'Optimisation Godot' 'Agents' 'agents' 'APerfGame' 'gdscript scènes'
    New-AccesHub 'Validation sur copie' 'Agents' 'agents' 'APerfSandbox' 'bac à sable corrections'
    New-AccesHub 'Historique des corrections' 'Agents' 'agents' 'AObsHistory' 'restaurer comparer sauvegardes'
    New-AccesHub 'Rapport du matin' 'Agents' 'agents' 'AObsMorning' 'nuit veille'
    New-AccesHub 'Régressions' 'Agents' 'agents' 'AObsRisks' 'écarts'
    New-AccesHub 'Toutes les discussions' 'Discussions' 'claude' 'chercher' 'historique messages projets rechercher conversation'
    New-AccesHub 'Options du projet' 'Discussions' 'claude' 'PanPerm' 'permissions autorisation web sons consignes avancement dossier'
    New-AccesHub 'Modèle, contexte et réflexion' 'Serveur Qwen' 'serveur' 'PanModele' 'réglages mémoire'
    New-AccesHub 'Activité et performances' 'Serveur Qwen' 'serveur' 'GraphGpu' 'gpu vram ram vitesse'
    if ($Machine.backend -ne 'cpu') { New-AccesHub 'Libérer la carte graphique' 'Serveur Qwen' 'serveur' 'liberer-carte' 'gpu vram fermer couper arrêter logiciel programme jeu blender godot ralenti lent' }
    New-AccesHub 'Espace disque' 'Stockage' 'fichiers' 'DisqueTxt' 'dossiers nettoyage'
    New-AccesHub 'Accès depuis le téléphone' 'Applis et réglages' 'outils' 'CbLaboTel' 'iphone mobile qr code distant'
    if ($script:BlenderHub) { New-AccesHub 'Ouvrir Blender' 'Création 3D' 'outils' 'ouvrir-blender' '3d animation rendu' }
    New-AccesHub 'Sauvegarder le Hub' 'Applis et réglages' 'outils' 'BtnSauvegarder' 'sauvegarde copie archive restaurer disque externe'
    if (Test-Path -LiteralPath $TutoVideo) { New-AccesHub 'Tuto vidéo' 'Applis et réglages' 'outils' 'tuto' 'aide débuter prise en main comment ça marche apprendre' }
    New-AccesHub 'Fichiers lisibles' 'Applis et réglages' 'outils' 'CarteLecture' 'pdf word excel powerpoint doc docx xlsx pptx zip rar 7z image vidéo audio mp3 mp4 joindre lire installer'
    New-AccesHub 'Copier un diagnostic' 'Applis et réglages' 'outils' 'BtnDiagnostic' 'aide problème panne erreur support bug état version'
    New-AccesHub 'Raccourcis clavier' 'Applis et réglages' 'outils' 'RaccourcisGrid' 'touches aide'
    New-AccesHub 'Catalogue Hugging Face' 'Labo LLM' 'labo' 'catalog' 'télécharger installer gguf'
    New-AccesHub 'Vision et outils' 'Labo LLM' 'labo' 'local' 'images capacités projecteur mmproj tools'
    New-AccesHub 'Mes modèles' 'Labo LLM' 'labo' 'local' 'locaux réglages gguf'
    New-AccesHub 'Téléchargements' 'Labo LLM' 'labo' 'downloads'
    New-AccesHub 'Préparer des tests' 'Labo LLM' 'labo' 'tests' 'campagne benchmark'
    New-AccesHub 'File des tests' 'Labo LLM' 'labo' 'queue' 'suivi en cours'
    New-AccesHub 'Résultats' 'Labo LLM' 'labo' 'results' 'classement historique scores'
    New-AccesHub 'Comparer les modèles' 'Labo LLM' 'labo' 'compare' 'duel'
    New-AccesHub 'Bac à sable' 'Labo LLM' 'labo' 'playground' 'chat essai essayer'
    Get-ActionsHub
    # Même clé que le bouton « Tester » de Modèles & disque, y compris pour les GGUF découpés.
    $noms = @{}
    foreach ($m in $Modeles.Values) { $noms["$($m.dossier)\$($m.fichier)"] = $m.nom }
    foreach ($dir in @(Get-ChildItem -LiteralPath $ModelesDir -Directory -ErrorAction SilentlyContinue)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir.FullName -Filter '*.gguf' -File -ErrorAction SilentlyContinue)) {
            if (-not (Test-PoidsModele $f.Name)) { continue }
            $nom = $noms["$($dir.Name)\$($f.Name)"]
            if (-not $nom) { $nom = $f.BaseName }
            $a = New-AccesHub $nom 'Préparer un test' 'labo' ('tests/' + [Uri]::EscapeDataString($f.FullName)) "modèle local $($dir.Name) $($f.Name)"
            $a.Groupe = 'Modèles'; $a.Icone = $IconesPalette.modele; $a.Detail = "Mesurer ce modèle dans le Labo.`n`n$($f.Name)  ·  $(Format-TailleFichier $f.Length)"
            $a
        }
    }
}
# ---------- commandes ----------
function Get-ActionsHub {
    $c = $script:Chat; $e = $Sync.Etat
    New-ActionHub 'Nouvelle discussion' 'Ctrl+N' 'commencer créer message' "Dans « $(Get-NomProjet $script:P.dossiers[0]) »." { Start-Session 'new' }
    foreach ($d in @($script:P.dossiers | Select-Object -Skip 1 -First 5)) { New-ActionHub "Nouvelle discussion dans $(Get-NomProjet $d)" 'Projet' "projet dossier changer $d" $d { param($v) Open-Discussion $v '' } $d }
    if ($script:P.reflexion -ne 0) {
        if ($HP.rapide) { New-ActionHub 'Normal' 'Réflexion' 'réflexion lent sûr rapide' "Qwen réfléchit autant qu'il en a besoin. Le plus sûr." { Set-RapideChat $false } }
        else { New-ActionHub 'Rapide' 'Réflexion' 'vite réflexion courte accélérer' "Réflexion courte : environ 2 fois plus vite sur une question difficile, mais vérifie les calculs." { Set-RapideChat $true } }
        if (-not $HP.rapide -and -not $c.RapideUneFois) { New-ActionHub 'Rapide pour ce message' 'Réflexion' 'vite une fois réflexion courte' "Réflexion courte pour ta prochaine demande seulement, puis retour à Normal." { Set-RapideUneFois $true } }
    }
    foreach ($k in $Contextes.Keys) {
        if ([int]$k -eq $script:P.contexte) { continue }
        New-ActionHub $Contextes[$k].court 'Contexte' "contexte mémoire discussion $k" "$($Contextes[$k].desc)`n`nAppliqué à ton prochain message : Qwen redémarre." { param($v) $RbCtx[$v].IsChecked = $true; Show-Toast "Contexte : $($Contextes[$v].court), à ton prochain message." 'Vert' } $k
    }
    foreach ($k in $Permissions.Keys) {
        if ($k -eq $script:P.permissions) { continue }
        New-ActionHub "Autorisations : $($Permissions[$k].court)" 'Autorisations' 'permission accord demander droits' $Permissions[$k].desc { param($v) $RbPerm[$v].IsChecked = $true; Show-Toast "Autorisations : $($Permissions[$v].court)." 'Vert' } $k
    }
    foreach ($k in $Modeles.Keys) {
        if ($k -eq $script:P.modele -or -not $RbModele.ContainsKey($k)) { continue }
        New-ActionHub "Utiliser $($Modeles[$k].nom)" 'Modèle' 'changer choisir modèle' 'Appliqué à ton prochain message : Qwen redémarre avec ce modèle.' { param($v) $RbModele[$v].IsChecked = $true; Show-Toast "Modèle : $($Modeles[$v].nom), à ton prochain message." 'Vert' } $k
    }
    if ($Ui.CbWeb.IsEnabled) {
        $quoi = $(if ($script:P.web) { 'Couper' } else { 'Activer' })
        New-ActionHub "$quoi l'accès web" 'Web' 'internet page site recherche' 'Qwen peut lire des pages web quand il est actif.' { $script:P.web = -not $script:P.web; $Ui.CbWeb.IsChecked = $script:P.web; Save-Prefs; Update-ChoixChat; Show-Toast "Accès web $(if ($script:P.web) { 'actif' } else { 'coupé' })." 'Vert' }
    }
    if ($e.Owner -and $e.OwnerName -eq 'llama-server') { New-ActionHub 'Arrêter Qwen' 'Serveur' 'stop couper éteindre serveur libérer' 'Libère la carte graphique et la mémoire. La discussion est gardée.' { Stop-Serveur } }
    elseif (-not $e.Owner -and $Modeles.Count) { New-ActionHub 'Démarrer Qwen' 'Ctrl+D' 'lancer allumer serveur' "Prêt en $DelaiQwen environ." { Start-Serveur } }
    New-ActionHub 'Versions du projet' 'Projet' 'git historique revenir arrière annuler comparer restaurer frise' "Comparer, revenir en arrière ou repartir d'une version de « $(Get-NomProjet $script:P.dossiers[0]) »." { Show-VersionsProjet }
    if ($c.Commence) {
        New-ActionHub 'Relire les changements' 'Discussion' 'relecture vérifier bugs code' 'Une autre session, à contexte neuf, cherche les erreurs dans ce que Qwen a changé.' { Show-FilChat; Start-RelectureChat }
        if ($c.SessionId) {
            New-ActionHub 'Renommer la discussion' 'F2' 'titre nom changer' $c.Ui.CTitre.Text { Show-RenommerDiscussion $script:Chat.SessionId $script:Chat.Ui.CTitre.Text }
            New-ActionHub $(if (Test-Epingle $c.SessionId) { 'Ne plus épingler la discussion' } else { 'Épingler la discussion' }) 'Discussion' 'haut liste garder favori' $c.Ui.CTitre.Text { Switch-Epingle $script:Chat.SessionId }
            New-ActionHub 'Exporter la discussion' 'Discussion' 'enregistrer markdown fichier texte' 'Toute la discussion dans un fichier Markdown (.md).' { Show-FilChat; Export-ConversationChat }
        }
    }
}
# une question tapée dans la palette part dans une nouvelle discussion du projet actif
function Send-QuestionPalette([string]$texte) {
    Open-Discussion $script:P.dossiers[0] ''
    $c = $script:Chat
    if (-not $c -or $c.Commence -or $c.EnAttente) { return }          # l'utilisateur a préféré ne pas interrompre Qwen
    $avant = $c.Ui.CSaisie.Text.Trim()
    $c.Ui.CSaisie.Text = $(if ($avant) { "$texte`r`n`r`n$avant" } else { $texte }); $c.Ui.CSaisie.CaretIndex = $texte.Length
    if ($avant -or $c.Images.Count -or $c.Fichiers.Count) { Show-Toast 'Un brouillon attendait ici : vérifie le message, puis envoie-le.' 'Jaune'; return }
    Send-MessageChat
}

# ---------- classement ----------
$OrdrePalette = 'Discussions récentes', 'Commandes', 'Pages et réglages', 'Discussions', 'Modèles'
# 0 : le titre commence ainsi ; 1 : un mot du titre commence ainsi ; 2 : dans le titre ; 3 : ailleurs (mots proches) ; -1 : non
function Get-RangAcces($acces, [string]$q, [string[]]$mots) {
    foreach ($m in $mots) { if (-not $acces.Index.Contains($m)) { return -1 } }
    if ($acces.Debut.StartsWith($q)) { return 0 }
    foreach ($m in $mots) { if (-not $acces.Debut.Contains($m)) { return 3 } }
    if ((" " + $acces.Debut).Contains(" " + $q)) { return 1 }
    return 2
}
function New-AccesDiscussion($d, [string]$groupe) {
    $t = Get-TitreDiscussion $d.Id $d.Titre
    $a = New-AccesHub (Get-TitreCourt $t 90) "$(Get-NomProjet $d.Dossier)  ·  $(Format-Depuis $d.Date)" 'claude' '' ''
    $a.Index = ConvertTo-CleRecherche "$t $(Get-NomProjet $d.Dossier)"      # pas l'heure
    $a.Groupe = $groupe; $a.Icone = $IconesPalette.discussion; $a.Detail = [string]$d.Extrait
    $a.Action = { param($v) Open-Discussion $v.Dossier $v.Id }
    Add-Member -InputObject $a -NotePropertyName Valeur -NotePropertyValue $d
    return $a
}
function Get-DiscussionsRecentes {
    $l = @(foreach ($g in $script:GroupesReprise) { foreach ($f in @($g.Fichiers | Select-Object -First 6)) { [pscustomobject]@{ Fichier = $f.FullName; Id = $f.BaseName; Dossier = $g.Dossier; Titre = $(Get-ApercuBrut $f); Extrait = ''; Date = $f.LastWriteTime; Passages = 0 } } })
    return @($l | Sort-Object Date -Descending | Select-Object -First 6)
}
function Update-RechercheHub($dialogue, [switch]$GarderChoix) {
    $etat = $dialogue.Tag; $liste = $dialogue.FindName('Choix')
    $brut = $dialogue.FindName('Recherche').Text.Trim()
    $q = ConvertTo-CleRecherche $brut; $mots = @($q -split '\s+' | Where-Object { $_ })
    $choisi = $(if ($GarderChoix) { $liste.SelectedItem })
    $vus = New-Object 'Collections.Generic.Dictionary[string,object]'
    if (-not $mots.Count) {
        $vus['Discussions récentes'] = @($etat.recentes)
        $vus['Commandes'] = @($etat.acces | Where-Object Groupe -eq 'Commandes' | Select-Object -First 5)
        $vus['Pages et réglages'] = @($etat.acces | Where-Object Groupe -eq 'Pages et réglages')
        $ordre = $OrdrePalette
    } else {
        $rangs = @{}; $notes = @{}
        foreach ($a in @($etat.acces) + $etat.discussions.ToArray()) {
            $r = Get-RangAcces $a $q $mots
            if ($r -lt 0) { continue }
            $g = $a.Groupe
            if (-not $notes.ContainsKey($g)) { $notes[$g] = New-Object Collections.Generic.List[object]; $rangs[$g] = $r }
            if ($r -lt $rangs[$g]) { $rangs[$g] = $r }
            $notes[$g].Add([pscustomobject]@{ R = $r; N = $notes[$g].Count; A = $a })
        }
        foreach ($g in $notes.Keys) { $vus[$g] = @($notes[$g] | Sort-Object R, N | Select-Object -First 7 | ForEach-Object A) }
        # le groupe qui répond le mieux d'abord ; à égalité, l'ordre habituel
        $ordre = @($notes.Keys | Sort-Object { $rangs[$_] }, { [array]::IndexOf($OrdrePalette, $_) })
    }
    $tout = New-Object Collections.Generic.List[object]
    $poser = { param($g, $l) $n = 0; foreach ($a in $l) { $a.Tete = $(if ($n++) { 'Collapsed' } else { 'Visible' }); $a.Groupe = $g; $tout.Add($a) } }
    $question = $null
    if ($brut.Length -ge 3) {
        $question = New-ActionHub "Demander à Qwen : $brut" 'Envoyer' '' "Envoyé dans une nouvelle discussion de « $(Get-NomProjet $script:P.dossiers[0]) »." { param($v) Send-QuestionPalette $v } $brut
        $question.Icone = $IconesPalette.question
    }
    # une phrase entière est une question : elle passe devant
    $phrase = $question -and ($brut.EndsWith('?') -or $mots.Count -ge 6)
    if ($phrase) { & $poser 'Qwen' @($question) }
    foreach ($g in $ordre) { if ($vus[$g]) { & $poser $g $vus[$g] } }
    # passages trouvés dans le texte, toujours à la fin : la ligne choisie ne bouge pas pendant la recherche
    $deja = @($tout | Where-Object { $_.Valeur.Id } | ForEach-Object { $_.Valeur.Id })
    if ($etat.texteDe -ceq $brut) { & $poser 'Dans le texte des discussions' @($etat.passages | Where-Object { $deja -notcontains $_.Valeur.Id } | Select-Object -First 12) }
    if ($question -and -not $phrase) { & $poser 'Qwen' @($question) }
    $liste.ItemsSource = $tout.ToArray()
    $dialogue.FindName('Vide').Visibility = $(if ($liste.Items.Count) { 'Collapsed' } else { 'Visible' })
    if (-not $liste.Items.Count) { return }
    $i = -1
    if ($choisi) { for ($n = 0; $n -lt $tout.Count; $n++) { if ($tout[$n] -eq $choisi -or ($choisi.Valeur -is [string] -and $choisi.Icone -eq $IconesPalette.question -and $tout[$n].Icone -eq $IconesPalette.question)) { $i = $n; break } } }
    $liste.SelectedIndex = [Math]::Max(0, $i)
    if ($i -le 0) { $dialogue.FindName('Defil').ScrollToTop() }
}
# aperçu de la ligne choisie : ce que fait la commande, ou les derniers mots de la discussion
function Update-ApercuPalette($dialogue) {
    $a = $dialogue.FindName('Choix').SelectedItem
    foreach ($n in 'VTitre', 'VSous', 'VTexte') { $dialogue.FindName($n).Text = '' }
    if (-not $a) { return }
    $dialogue.FindName('VTitre').Text = $a.Titre; $dialogue.FindName('VSous').Text = $a.Indice
    $dialogue.FindName('VIcone').Data = [Windows.Media.Geometry]::Parse($a.Icone)
    $texte = $a.Detail
    if ($a.Valeur.Fichier) {
        $v = $a.Valeur
        if ($texte) { $texte = "$($v.Passages) passage$(if ($v.Passages -gt 1) { 's' }) avec ces mots`n$texte" }
        if (-not $dialogue.Tag.echanges.ContainsKey($v.Fichier)) { $dialogue.Tag.echanges[$v.Fichier] = [QwenUi.Natif+RechercheDiscussions]::DernierEchange($v.Fichier, 420) }
        $x = $dialogue.Tag.echanges[$v.Fichier]
        $texte = (@($texte, $(if ($x[0]) { "Toi`n$($x[0])" }), $(if ($x[1]) { "Qwen`n$($x[1])" })) | Where-Object { $_ }) -join "`n`n"
    } elseif (-not $texte -and $a.Onglet) { $texte = "Ouvrir cette page du Hub." }
    $dialogue.FindName('VTexte').Text = $texte
}
# lecture des discussions, hors du fil d'affichage : d'abord tous les titres, puis le texte quand la frappe s'arrête
function Start-TextePalette($dialogue) {
    $etat = $dialogue.Tag; $q = $dialogue.FindName('Recherche').Text.Trim()
    if ($etat.cherche) { $etat.cherche.Arreter(); $etat.cherche = $null }
    $etat.passages.Clear(); $etat.texteDe = $q
    if ($q.Length -ge 3) { $etat.cherche = New-RechercheDiscussions $q 30 }
}
function Step-Palette($dialogue) {
    $etat = $dialogue.Tag; $change = $false
    if ($etat.titres) {
        foreach ($d in $etat.titres.Prendre(60)) { $etat.discussions.Add((New-AccesDiscussion $d 'Discussions')) }
        if ($etat.titres.Finie) { $etat.titres = $null; $change = $dialogue.FindName('Recherche').Text.Trim().Length -gt 0 }
    }
    if ($etat.chercherA -and [datetime]::UtcNow -ge $etat.chercherA) { $etat.chercherA = $null; Start-TextePalette $dialogue }
    if ($etat.cherche) {
        foreach ($d in $etat.cherche.Prendre(10)) { $etat.passages.Add((New-AccesDiscussion $d 'Dans le texte des discussions')); $change = $true }
        if ($etat.cherche.Finie) { $etat.cherche = $null }
    }
    if ($change) { Update-RechercheHub $dialogue -GarderChoix }
}
function Open-AccesHub($acces) {
    if (-not $acces) { return }
    if ($acces.Action) { & $acces.Action $acces.Valeur; return }
    if ($acces.Cible -eq 'ouvrir-blender') { Start-BlenderHub; return }
    if ($acces.Cible -eq 'liberer-carte') { Show-FenetreCarte; return }
    if ($acces.Cible -eq 'tuto') { Show-Tuto; return }
    if ($acces.Onglet -eq 'labo' -and $acces.Cible) { Start-Labo $acces.Cible; return }
    $rb = $NavRb[$acces.Onglet]
    Select-PageHub $acces.Onglet -Options:($acces.Cible -eq 'PanPerm')
    if ($acces.Onglet -eq 'claude' -and -not $acces.Cible) { return }   # la discussion garde le curseur dans le message
    if ($NavEntree[$acces.Onglet]) { $rb = $NavEntree[$acces.Onglet] }
    [void]$rb.Focus()
    if ($acces.Cible -eq 'chercher') { Start-Session 'chercher'; return }
    if ($acces.Cible -eq 'PanModele') { Set-ChoixServeur $true; $Ui.ServerFilter.BringIntoView(); return }
    if ($acces.Cible -like 'APerf*') { Open-PerformanceHub $Ui[$acces.Cible].Tag; return }
    if ($acces.Cible -like 'AObs*') { Open-Observatoire $Ui[$acces.Cible].Tag; return }
    if ($acces.Cible) { Open-Plis $Ui[$acces.Cible]; $Ui[$acces.Cible].BringIntoView() }
}
function New-RechercheHub {
    # Une fenêtre propriétaire reste au-dessus de la vue native du Labo.
    $d = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Recherche rapide · HUB IA"
        Width="840" Height="560" WindowStartupLocation="CenterOwner" WindowStyle="None" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#Carte" Foreground="#Texte" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14">
  <Window.Resources>$StylesXaml</Window.Resources>
  <Border x:Name="Bord" BorderBrush="#Bord" BorderThickness="1">
    <DockPanel>
      <DockPanel DockPanel.Dock="Top" Margin="20,16,16,14">
        <Button IsCancel="True" DockPanel.Dock="Right" Style="{StaticResource BtnNu}" Content="Échap" FontSize="12" Margin="10,0,0,0" ToolTip="Fermer"/>
        <Path DockPanel.Dock="Left" Data="M12 6 A6 6 0 1 1 0 6 A6 6 0 1 1 12 6 M10.5 10.5 L16 16" Stroke="#Menthe" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" Margin="0,0,14,0"/>
        <Grid VerticalAlignment="Center">
          <TextBlock x:Name="Aide" Text="Discussion, page, commande, ou question à Qwen…" IsHitTestVisible="False" Foreground="#Gris" FontSize="17" Margin="2,0"/>
          <TextBox x:Name="Recherche" Background="Transparent" BorderThickness="0" Foreground="#Texte" CaretBrush="White" FontSize="17" Padding="0"
                   AutomationProperties.Name="Discussion, page, commande ou question" MaxLength="400"/>
        </Grid>
      </DockPanel>
      <Border DockPanel.Dock="Top" Height="1" Background="#Trait"/>
      <Border DockPanel.Dock="Bottom" Background="#Creux" Padding="20,9">
        <TextBlock Foreground="#Gris" FontSize="12" Text="↑ ↓   Choisir        Entrée   Ouvrir        Échap   Fermer"/>
      </Border>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="290"/></Grid.ColumnDefinitions>
        <ScrollViewer x:Name="Defil" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Focusable="False">
        <ListBox x:Name="Choix" Background="Transparent" BorderThickness="0" Padding="8,6,8,10" ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.VerticalScrollBarVisibility="Disabled"
                 AutomationProperties.Name="Résultats">
          <ListBox.ItemsPanel><ItemsPanelTemplate><StackPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="AutomationProperties.Name" Value="{Binding Titre}"/>
              <Setter Property="Template">
                <Setter.Value>
                  <ControlTemplate TargetType="ListBoxItem">
                    <StackPanel>
                    <TextBlock Text="{Binding Groupe}" Visibility="{Binding Tete}" Foreground="#Gris" FontSize="12" FontWeight="SemiBold" Margin="12,10,12,5" IsHitTestVisible="False"/>
                    <Border x:Name="Ligne" Background="Transparent" Padding="12,8" CornerRadius="8">
                      <DockPanel>
                        <Path x:Name="Icone" DockPanel.Dock="Left" Data="{Binding Icone}" Width="16" Height="16" Stroke="#Gris" StrokeThickness="1.3" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" Margin="0,0,12,0"/>
                        <TextBlock DockPanel.Dock="Right" Text="{Binding Indice}" Foreground="#Gris" FontSize="12" Margin="14,0,0,0" MaxWidth="190" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                        <TextBlock Text="{Binding Titre}" TextTrimming="CharacterEllipsis" Foreground="#Texte" VerticalAlignment="Center"/>
                      </DockPanel>
                    </Border>
                    </StackPanel>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ligne" Property="Background" Value="#Entete"/></Trigger>
                      <Trigger Property="IsSelected" Value="True"><Setter TargetName="Ligne" Property="Background" Value="#MentheFond"/><Setter TargetName="Icone" Property="Stroke" Value="#Menthe"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Setter.Value>
              </Setter>
            </Style>
          </ListBox.ItemContainerStyle>
        </ListBox>
        </ScrollViewer>
        <TextBlock x:Name="Vide" Text="Aucun résultat. Essaie un mot plus court." Foreground="#Gris" Margin="24,16" IsHitTestVisible="False"/>
        <Border Grid.Column="1" BorderBrush="#Trait" BorderThickness="1,0,0,0" Padding="20,18">
          <DockPanel>
            <Path x:Name="VIcone" DockPanel.Dock="Top" Width="22" Height="22" Stretch="Uniform" HorizontalAlignment="Left" Stroke="#Menthe" StrokeThickness="1.5" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
            <TextBlock x:Name="VTitre" DockPanel.Dock="Top" FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="64" Margin="0,12,0,4"/>
            <TextBlock x:Name="VSous" DockPanel.Dock="Top" Foreground="#Gris" FontSize="12" TextWrapping="Wrap"/>
            <TextBlock x:Name="VTexte" Foreground="#Doux" FontSize="13" LineHeight="19" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" Margin="0,14,0,0"/>
          </DockPanel>
        </Border>
      </Grid>
    </DockPanel>
  </Border>
</Window>
"@))
    if ($Win.IsVisible) { $d.Owner = $Win }
    Set-CoinsFenetre $d
    $d.Tag = @{ acces = @(Get-AccesHub); recentes = @(Get-DiscussionsRecentes | ForEach-Object { New-AccesDiscussion $_ 'Discussions récentes' })
                discussions = New-Object Collections.Generic.List[object]; passages = New-Object Collections.Generic.List[object]; texteDe = ''; chercherA = $null; cherche = $null
                titres = New-RechercheDiscussions '' 400; echanges = @{} }
    $d.Tag.pas = New-Object Windows.Threading.DispatcherTimer; $d.Tag.pas.Interval = [TimeSpan]::FromMilliseconds(40); $d.Tag.pas.Tag = $d
    $d.Tag.pas.Add_Tick({ param($s) Step-Palette $s.Tag })
    $d.Tag.pas.Start()
    $d.Add_Closed({ param($s) $s.Tag.pas.Stop(); foreach ($r in $s.Tag.titres, $s.Tag.cherche) { if ($r) { $r.Arreter() } } })
    $d.Add_ContentRendered({ param($s) [void]$s.FindName('Recherche').Focus() })
    $d.FindName('Recherche').Add_TextChanged({ param($s)
        $dlg = [Windows.Window]::GetWindow($s)
        $dlg.FindName('Aide').Visibility = $(if ($s.Text) { 'Collapsed' } else { 'Visible' })
        $dlg.Tag.chercherA = [datetime]::UtcNow.AddMilliseconds(220)   # le texte des discussions attend la fin de la frappe
        Update-RechercheHub $dlg
    })
    $d.FindName('Choix').Add_SelectionChanged({ param($s) Update-ApercuPalette ([Windows.Window]::GetWindow($s)) })
    $d.Add_PreviewKeyDown({ param($s, $ev)
        $liste = $s.FindName('Choix')
        $n = $liste.Items.Count
        if ($ev.Key -eq 'K' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') {
            $ev.Handled = $true
            if (-not $ev.IsRepeat) { $s.Close() }
        } elseif ($ev.Key -eq 'Return' -and ($s.FindName('Recherche').IsKeyboardFocused -or $liste.IsKeyboardFocusWithin)) {
            $ev.Handled = $true
            if ($liste.SelectedItem) { $s.DialogResult = $true }
        } elseif ($n -and $ev.Key -in 'Up','Down') {
            $ev.Handled = $true
            $pas = if ($ev.Key -eq 'Up') { -1 } else { 1 }
            $liste.SelectedIndex = ($liste.SelectedIndex + $pas + $n) % $n
            if ($liste.SelectedIndex -eq 0) { $s.FindName('Defil').ScrollToTop() } else { $liste.ItemContainerGenerator.ContainerFromIndex($liste.SelectedIndex).BringIntoView() }
        }
    })
    $d.FindName('Choix').Add_PreviewMouseWheel({ param($s, $ev) $ev.Handled = $true; $v = ([Windows.Window]::GetWindow($s)).FindName('Defil'); $v.ScrollToVerticalOffset($v.VerticalOffset - $ev.Delta) })
    $d.FindName('Choix').Add_PreviewMouseLeftButtonUp({ param($s, $ev)
        $ligne = [Windows.Controls.ItemsControl]::ContainerFromElement($s, $ev.OriginalSource)
        if ($ligne -and $ligne.IsSelected) { ([Windows.Window]::GetWindow($s)).DialogResult = $true }
    })
    Update-RechercheHub $d
    return $d
}
function Show-RechercheHub {
    $d = New-RechercheHub
    if ($d.ShowDialog()) { Open-AccesHub $d.FindName('Choix').SelectedItem }
}
$Ui.BtnRecherche.Add_Click({ Show-RechercheHub })
