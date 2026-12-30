# Discussion : choix sous le message et accueil
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
# ---------- choix sous le message : projet, autorisations, modèle, ajouts ----------
# Un seul menu, rempli à l'ouverture. Une ligne : @{ texte; detail; coche; rouge; inactif; action; valeur }, @{ titre } ou @{ trait }.
$script:BoutonChoix = $null
function Open-MenuChoix($bouton, [object[]]$lignes) {
    $c = $script:Chat; $menu = $c.Ui.CMenuChoix
    $quand = $script:MenusFermes['CMenuChoix']
    if ($script:BoutonChoix -eq $bouton -and $null -ne $quand -and [Math]::Abs([Environment]::TickCount - $quand) -le 250) { return }   # 2e clic : referme
    $script:BoutonChoix = $bouton
    $c.Ui.CChoix.Children.Clear(); $cible = $null
    foreach ($l in $lignes) {
        if ($l.trait) { $x = New-Object Windows.Controls.Border; $x.Height = 1; $x.Background = Get-Brosse '#Bord'; $x.Margin = '8,5'; [void]$c.Ui.CChoix.Children.Add($x); continue }
        if ($l.titre) { $x = New-Object Windows.Controls.TextBlock; $x.Text = $l.titre; $x.FontSize = 12; $x.Foreground = Get-Brosse '#Gris'; $x.Margin = '12,6,12,4'; [void]$c.Ui.CChoix.Children.Add($x); continue }
        $b = New-Object Windows.Controls.Button; $b.Style = $c.Vue.FindResource('BtnMenu'); $b.Padding = '10,8'; $b.Tag = $l; $b.IsEnabled = -not $l.inactif
        $d = New-Object Windows.Controls.DockPanel
        $m = New-Object Windows.Controls.TextBlock; $m.Text = $(if ($l.coche) { '✓' } else { '' }); $m.Width = 20; $m.Foreground = Get-Brosse '#Menthe'
        $s = New-Object Windows.Controls.StackPanel
        $t = New-Object Windows.Controls.TextBlock; $t.Text = $l.texte; $t.FontSize = 13; $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = Get-Brosse $(if ($l.rouge) { '#Corail' } else { '#Texte' }); [void]$s.Children.Add($t)
        if ($l.detail) { $t = New-Object Windows.Controls.TextBlock; $t.Text = $l.detail; $t.FontSize = 12; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#Gris'; $t.Margin = '0,2,0,0'; [void]$s.Children.Add($t) }
        [void]$d.Children.Add($m); [void]$d.Children.Add($s); $b.Content = $d
        [Windows.Automation.AutomationProperties]::SetName($b, [string]$l.texte)
        $b.Add_Click({ param($src) $l = $src.Tag; $script:Chat.Ui.CMenuChoix.IsOpen = $false; [void]$script:Chat.Ui.CSaisie.Focus(); & $l.action $l.valeur })
        [void]$c.Ui.CChoix.Children.Add($b)
        if ($l.coche -or -not $cible) { $cible = $b }
    }
    $menu.PlacementTarget = $bouton
    $menu.IsOpen = $true
    [QwenUi.Natif]::Glisser($menu.Child, 0, 6, 120)
    if ($cible) { [void]$cible.Focus() }
}
function Get-LignesProjet {
    $c = $script:Chat
    if ($c.Commence) { @{ titre = 'Nouvelle discussion dans…' } }
    foreach ($d in $script:P.dossiers) { @{ texte = (Get-NomProjet $d); detail = $d; coche = ($d -eq $c.Dossier -and -not $c.Commence); valeur = $d; action = { param($v) Set-ProjetChat $v } } }
    @{ texte = 'Choisir un autre dossier…'; action = { $d = Select-DossierProjet; if ($d) { Set-ProjetChat $d } } }
    @{ trait = $true }
    @{ texte = 'Options du projet…'; detail = 'Consignes, avancement, réglages retenus'; action = { Select-PageHub 'claude' -Options } }
}
function Get-LignesPermission {
    foreach ($k in $Permissions.Keys) { $x = $Permissions[$k]; @{ texte = $x.court; detail = $x.desc; rouge = $x.rouge; coche = ($k -eq $script:P.permissions); valeur = $k; action = { param($v) $RbPerm[$v].IsChecked = $true } } }
}
function Get-LignesModele {
    foreach ($k in $Modeles.Keys) { if ($RbModele.ContainsKey($k)) { @{ texte = $Modeles[$k].nom; coche = ($k -eq $script:P.modele); valeur = $k; action = { param($v) $RbModele[$v].IsChecked = $true } } } }
    @{ trait = $true }
    @{ texte = 'Ajouter un modèle…'; detail = 'Conseillés pour ce PC, téléchargement automatique'; action = { Start-AjoutHub } }
    @{ texte = 'Mémoire et réglages de Qwen…'; detail = "Contexte $($Contextes[[string]$script:P.contexte].court), réflexion, arrêt automatique"; action = { Select-PageHub 'serveur' } }
}
function Get-LignesAjout {
    @{ texte = 'Joindre des fichiers…'; detail = 'Image, PDF, Word, Excel, PowerPoint, ZIP, RAR, vidéo, audio… Tu peux aussi les glisser ici ou les coller'; action = { Select-FichiersChat } }
    @{ texte = 'Capturer une zone de l''écran'; action = { Start-CaptureChat } }
    @{ trait = $true }
    @{ texte = 'Faire ensuite, dans un projet…'; detail = 'Ton message attend dans la file : Qwen le fera quand il aura fini'; action = { Show-MenuPlusTard { Get-LignesMission } } }
    if ((Get-Missions).Count) { @{ texte = 'Voir les missions…'; action = { Show-MenuPlusTard { Get-LignesMissions } } } }
    @{ trait = $true }
    @{ texte = 'Accès web'; detail = $(if ($Ui.CbWeb.IsEnabled) { 'Qwen peut lire des pages web' } else { 'Les outils de ce modèle sont coupés (Labo)' }); coche = [bool]$Ui.CbWeb.IsChecked; inactif = -not $Ui.CbWeb.IsEnabled
       action = { $script:P.web = -not $script:P.web; $Ui.CbWeb.IsChecked = $script:P.web; Save-Prefs; Update-ChoixChat } }
}
# Réglages avec lesquels la session en cours a été préparée : s'ils ont changé, elle est relancée au message suivant (même discussion).
function Get-SignatureReglages { return "$($script:P.modele)|$($script:P.contexte)|$($script:P.reflexion)|$($script:P.permissions)|$($script:P.web)" }
function Test-ReglagesPerimes {
    $c = $script:Chat
    return [bool]($c -and ($c.Proc -or $c.Prep) -and $c.Reglages -and $c.Dossier -eq $script:P.dossiers[0] -and $c.Reglages -ne (Get-SignatureReglages))
}
function Update-ChoixChat {
    $c = $script:Chat
    if (-not $c -or -not $c.Vue -or -not $c.Dossier) { return }
    $c.Ui.CProjetNom.Text = Get-NomProjet $c.Dossier
    $c.Ui.CProjet.ToolTip = "Projet : $($c.Dossier)"
    $pe = $Permissions[[string]$script:P.permissions]
    $c.Ui.CPermNom.Text = $pe.court
    $c.Ui.CPerm.Foreground = Get-Brosse $(if ($pe.rouge) { '#Corail' } else { '#Gris' })
    $c.Ui.CPerm.ToolTip = "Autorisations : $($pe.desc)"
    $nom = if ($Modeles[[string]$script:P.modele]) { $Modeles[[string]$script:P.modele].nom } else { 'Aucun modèle' }
    $c.Ui.CModeleNom.Text = $nom
    $c.Ui.CModele.ToolTip = "Modèle : $nom"
    if ($c.EnAttente) { return }   # « Envoi dès que Qwen sera prêt » est affiché
    $c.Ui.CAide.Text = if (-not (Test-ReglagesPerimes)) { '' }
        else {
            $a = $c.Reglages -split '\|'
            $(if ($c.Occupe) { 'Nouveaux réglages : appliqués quand Qwen aura fini, à ton message suivant' } else { 'Nouveaux réglages : appliqués à ton prochain message' }) +
                $(if ($a[0] -ne $script:P.modele -or $a[1] -ne $script:P.contexte) { " (Qwen redémarre, environ $DelaiQwen)." } else { '.' })
        }
}
# Accueil d'une discussion vide
function Update-AccueilChat {
    $c = $script:Chat; $e = $Sync.Etat
    $c.Ui.CWelcome.Text = "Que fait-on dans $(Get-NomProjet $c.Dossier) ?"
    $c.Ui.CWelcomeNote.Text = if ($c.Prep -or $c.Proc -or $e.Props -or $e.Starting) { '' }
        elseif (-not $Modeles.Count) { 'Aucun modèle installé. Clique sur « Aucun modèle » sous la zone de message, puis « Ajouter un modèle… ».' }
        else { "Qwen est arrêté. Il démarre tout seul dès que tu commences à écrire (environ $DelaiQwen avant sa première réponse)." }
    $carte = Get-NoteCarte $e
    if ($carte) { $c.Ui.CWelcomeNote.Text = ("$($c.Ui.CWelcomeNote.Text)`n$carte").Trim() }
    $c.Ui.CCarte.Visibility = $(if ($carte) { 'Visible' } else { 'Collapsed' })
    Update-MissionsAccueil
    $c.Ui.CWelcomeNote.Visibility = $(if ($c.Ui.CWelcomeNote.Text) { 'Visible' } else { 'Collapsed' })
    Update-TableauAccueil $e
    $c.Ui.CTuto.Visibility = $(if (-not $HP.tutoVu -and (Test-Path -LiteralPath $TutoVideo)) { 'Visible' } else { 'Collapsed' })
}
function Set-ProjetChat([string]$d) {
    if ($script:Chat.Commence) { Open-Discussion $d ''; return }
    Set-DossierActif $d
    [void]$script:Chat.Ui.CSaisie.Focus()
}
# Le projet actif a changé : une discussion pas encore commencée le suit, avec son brouillon.
function Sync-ProjetChat {
    $c = $script:Chat
    if (-not $c -or -not $c.Vue -or $c.Commence -or $c.EnAttente -or $c.Dossier -eq $script:P.dossiers[0]) { return }
    $texte = $c.Ui.CSaisie.Text; $images = @($c.Images); $fichiers = @($c.Fichiers | ForEach-Object { $_.chemin })
    if (-not $texte.Trim() -and -not $images.Count -and -not $fichiers.Count) { Reset-Chat 'new' ''; return }
    # il part avec elle ; celui qui attendait déjà dans ce projet est gardé en dessous
    $ancien = (Get-Brouillons)[(Get-CleNouveau $script:P.dossiers[0])]
    Remove-Brouillon (Get-CleBrouillon $c); $c.SigBrouillon = ''
    Clear-ImagesChat; $c.Ui.CSaisie.Clear()
    Reset-Chat 'new' ''
    if ($ancien.texte) { $texte = $texte.TrimEnd() + "`r`n`r`n" + $ancien.texte }
    foreach ($i in $images) { if ($i.bmp) { Add-ImageChat $i.bmp $i.chemin } }
    foreach ($f in $fichiers) { Add-FichierChat $f }
    $c.Ui.CSaisie.Text = $texte; $c.Ui.CSaisie.CaretIndex = $texte.Length
    [void](Save-BrouillonChat)
}
function Start-CaptureChat {
    if (-not (Test-ModeleImages)) { return }
    [void]$script:Chat.Ui.CSaisie.Focus()
    Show-Toast 'Sélectionne la zone à partager, puis colle la capture ici avec Ctrl+V.'
    try { Start-Process -FilePath 'ms-screenclip:' } catch { Add-Erreur 'Utilise Windows + Maj + S, puis Ctrl+V.' }
}
