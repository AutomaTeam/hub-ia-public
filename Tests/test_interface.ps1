if (-not $ModeTest) {throw 'Test requis'}
function Capture-PageHub($cle,$suffix) {
  Select-PageHub $cle
  $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
  Save-ImageElement $Win.Content (Join-Path $Test ($suffix+'.png'))
}
Set-FonctionsEssai $true   # avec Freefall ; sans : test_reglages.ps1
Capture-PageHub 'claude' 'accueil'
Step-PageHub $true
if ($script:PageCourante -ne 'freefall') {throw 'Navigation inverse'}
Step-PageHub $false
if ($script:PageCourante -ne 'claude') {throw 'Navigation suivante'}
foreach ($nav in 'projects','suivi','labo') {
    Select-PageHub $nav
    if (!$NavRb[$nav].IsChecked -or $Ui.Page4.Visibility -ne 'Visible') { throw "Navigation $nav" }
}
if ($NavRb.Count -ne 9) { throw 'Navigation' }
foreach ($keyTest in 'claude','agents','serveur','fichiers','outils','freefall') {
  Select-PageHub $keyTest
  if (!$NavRb[$keyTest].IsChecked -or $Pages[$keyTest][1].Visibility -ne 'Visible') { throw "Navigation $keyTest" }
}
Capture-PageHub 'agents' 'agents'
$Win.Width=930
$Win.Height=650
Capture-PageHub 'agents' 'petit'
Capture-PageHub 'claude' 'petit-accueil'
Capture-PageHub 'fichiers' 'petit-modeles'
if ([Windows.Controls.Grid]::GetRow($Ui.Split0.Children[1]) -ne 1) {throw 'Disposition compacte'}
$Win.Width=1100
$Win.Height=720
Capture-PageHub 'agents' 'intermediaire'
Capture-PageHub 'claude' 'inter-accueil'
$Win.Width=1390
$Win.Height=915
Capture-PageHub 'serveur' 'serveur'
Set-ChoixServeur $true
$Ui.ServerFilter.Text='zz_nonexistant'
if ($Ui.ServerFilterHint.Text -notmatch 'Aucun') { throw 'Filtre serveur' }
Set-ChoixServeur $false
Capture-PageHub 'fichiers' 'modeles'
$Ui.DiskFilter.Text = 'absent-du-catalogue'
if ($Ui.DiskEmpty.Visibility -ne 'Visible') { throw 'Filtre modèles' }
$Ui.DiskFilter.Clear()
Select-PageHub 'agents'
$entryTest = Get-AccesHub | Where-Object Cible -eq 'APerfImpact' | Select-Object -First 1
Open-AccesHub $entryTest
if ($Ui.APerfPanel.Visibility -ne 'Visible') { throw 'Recherche globale' }
$Ui.APerfPanel.Visibility='Collapsed'
$script:PerfMode=''
Show-SectionAgents 'AnchorObserve'
Capture-PageHub 'agents' 'observatoire'
$Ui.Page6.ScrollToTop()
$Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
New-FilChat
$ct=$script:Chat
Show-FilChat
$Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
if ([Windows.Window]::GetWindow($ct.Vue) -ne $Win -or !$Ui.ChatHost.IsVisible -or !$ct.Timer.IsEnabled) {throw 'Hébergement du fil'}
$ct.Ui.CTitre.Text='Nouvelle conversation'
$ct.Ui.CSous.Text='Exemple   ·   Code Mode'
$ct.Ui.CWelcome.Text='Exemple'
$ct.Ui.CWelcomeNote.Text='Demander   ·   Confirmer les changements avant leur application.'
$ct.Ui.CStarter.Visibility='Visible'
Set-ChatEtat 'Prêt' 'Vert'
Update-ChatRessources
function Capture-ChatUX($suffix) {
  $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
  Save-ImageElement $Win.Content (Join-Path $Test ($suffix+'.png'))
}
Capture-ChatUX 'demarrer'
$ct.Vue.FindName('CPlan').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
if (!$ct.Ui.CSaisie.Text) {throw 'Insertion brouillon'}
$ct.Ui.CSaisie.Clear()
$ct.Ui.CTitre.Text='Préparer une revue de code'
Add-BulleUtilisateur 'Comment préparer une revue du projet Godot avant de modifier les scènes ?'
$answer = @('Commence par **repérer les dépendances** de la scène principale.','', '1. Ouvre **Agents** puis **Dépendances**.','2. Recherche le fichier principal et repère les scènes liées.','3. Consulte les signaux et les ressources indiqués dans **Observatoire**.','','Garde une copie du projet avant de modifier une scène utilisée ailleurs.') -join [Environment]::NewLine
$reply = New-BlocTexte $answer
$reply.rtb.Document=ConvertTo-Document $answer
$reply.copie.Visibility='Visible'
Capture-ChatUX 'conversation'
Set-RechercheFil $true
$ct.Ui.CFindInput.Text='projet'
Find-DansFil 1
if ($ct.Ui.CFindCount.Text -ne '1 / 2') {throw "Recherche fil $($ct.Ui.CFindCount.Text)"}
Find-DansFil 1
$Win.Width=930
$Win.Height=650
Capture-ChatUX 'chat-compact'
Set-RechercheFil $false
$Win.Width=1390
$Win.Height=915
$ct.Ui.CSaisie.Text='Brouillon de test'
$ct.SessionId='session-integree'
$ct.Dossier=$P.dossiers[0]
$ct.Images=@(@{b64='test';bmp=$null})
$ct.IndicesEnvoyes=@{cle='contexte'}
$ct.EnFile=0
$ct.ABas=$true
Set-ChatOccupe $true
Read-EvenementChat @{type='stream_event';event=@{type='content_block_start';index=1;content_block=@{type='text'}}}
foreach ($page in 'agents','projects','suivi','labo','outils','serveur','fichiers','freefall','claude') {
    Select-PageHub $page -Options:($page -eq 'claude')   # « claude » seul montre la discussion elle-même
    if ($Ui.ChatHost.IsVisible -or $Ui.RailChat.Visibility -ne 'Visible' -or !$ct.Timer.IsEnabled -or !$ct.Occupe) {throw "Discussion interrompue sur $page"}
}
Select-PageHub 'agents'
if ($Ui.RailChatState.Text -notmatch 'écrit') {throw 'Etat de la discussion'}
Read-EvenementChat @{type='stream_event';event=@{type='content_block_delta';index=1;delta=@{type='text_delta';text='Suite reçue en arrière-plan.'}}}
Capture-PageHub 'agents' 'agents-discussion'
Read-EvenementChat @{type='stream_event';event=@{type='content_block_stop';index=1}}
Read-EvenementChat @{type='result';subtype='success';result='Suite reçue en arrière-plan.';duration_ms=4500}
if ($Ui.RailChatState.Text -ne 'Nouvelle réponse' -or $script:PageCourante -ne 'agents') {throw "Résultat non signalé $($Ui.RailChatState.Text)"}
Capture-PageHub 'agents' 'agents-reponse'
$Ui.RailChat.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent,$Ui.RailChat))
$Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
if (![object]::ReferenceEquals($ct,$script:Chat) -or $ct.NonLu -or !$Ui.ChatHost.IsVisible -or $ct.SessionId -ne 'session-integree') {throw 'Session remplacée'}
if ($ct.Ui.CSaisie.Text -ne 'Brouillon de test' -or $ct.Images.Count -ne 1 -or $ct.IndicesEnvoyes.cle -ne 'contexte' -or $ct.Blocs[1].texte.ToString() -notmatch 'arrière-plan') {throw 'Données perdues'}
$ct.Images=@()
Capture-ChatUX 'retour-discussion'
$ct.Ui.CSaisie.Clear()
Close-FilChat
if ($ct.Timer.IsEnabled -or $script:Chat -or $Ui.ChatHost.Content -or $Ui.RailChat.Visibility -ne 'Collapsed') { throw 'Fin de session' }
Select-PageHub 'agents'
Capture-PageHub 'agents' 'dashboard'

