# HUB IA : lanceur graphique de toute la partie serveur / IA (dossier Bureau\HUB IA).
# Onglets : Conversations (projet, conversations Claude Code sur Qwen, reglages de session), Serveur Qwen (etat,
# modele / contexte / reflexion, arret auto, memoire, vitesses, outils), Labo LLM (catalogue Hugging Face, tests
# automatiques, classement : programme ..\Labo LLM, API http://127.0.0.1:8765/api/hub/status), Modeles & disque
# (modeles, llama.cpp, disque, dossiers, nettoyage), Applis & reglages (Atelier Agent, Claude Desktop, telephone, hub).
# Conversations intégrées au Hub (hub\conversation.ps1), aucun terminal. Remplace les .cmd du Bureau : etat du serveur en direct (modele, contexte, activite, carte graphique, RAM, sessions
# ouvertes, dernieres reponses), reglages du menu terminal (memes preferences : %USERPROFILE%\.claude-qwen\lanceur.json)
# et boutons pour ouvrir une session, demarrer / arreter le serveur, brancher Claude Desktop.
# Les actions passent par qwen-claude.ps1 (meme dossier) : -Action Lancer / Server / Connect / Disconnect / Etat / Menu.
# Lance par "Hub IA.lnk" (Bureau) -> qwen-lanceur.vbs (sans fenetre noire). Glisser un dossier sur le raccourci
# ou sur la fenetre le choisit comme projet. Une seule fenetre a la fois : un 2e lancement ramene la 1re au premier plan.
# Icone dans la zone de notification (etat du serveur, menu, notifications) ; -Reduit : demarre sans afficher la fenetre.
# Code range par theme dans hub\ (un fichier par onglet ou partie, charges plus bas) ; fenetre en XAML : hub\fenetre.xaml.
# -Test <dossier> : 2e hub d'essai, a cote du vrai (autre verrou, fenetre hors ecran, aucune action automatique) ;
# il enregistre une image de chaque onglet dans <dossier> puis se ferme. -TestScript <fichier.ps1> : lance dans le hub
# d'essai avant les images (pour essayer une fonction). Sert a verifier une modification sans fermer le hub ouvert.
param([string]$Dossier = '', [switch]$Reduit, [string]$Test = '', [string]$TestScript = '')
$ModeTest = [bool]$Test
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
# fenetre sans console : toute erreur au demarrage est montree et notee
trap {
    $j = if ($ModeTest) { Join-Path $Test 'journal.log' } else { Join-Path $env:USERPROFILE '.claude-qwen\lanceur-graphique.erreurs.log' }
    try { Add-Content $j "$(Get-Date -Format s) $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } catch {}
    if ($ModeTest) { exit 1 }   # essai : personne pour fermer une fenetre
    [void][Windows.MessageBox]::Show("Le HUB IA n'a pas pu s'ouvrir :`n$($_.Exception.Message)`n`nDétails : $j", 'HUB IA', 'OK', 'Error')
    exit 1
}

$Ici           = $PSScriptRoot
$Script        = Join-Path $Ici 'qwen-claude.ps1'
$Banc          = Join-Path $Ici 'banc-contextes.ps1'
$IconeFichier  = Join-Path $Ici 'qwen-lanceur.ico'
$AiDir         = Join-Path (Split-Path $Ici -Parent) ('Donn{0}es\GodotLocalAI' -f [char]0xE9)
$LogFile       = Join-Path $AiDir 'claude-llama-8080.log'
$SrvState      = Join-Path $AiDir 'claude-llama-8080.etat.txt'
$DemarrageEtat = Join-Path $AiDir 'claude-llama-8080.demarrage.txt'
$DemarrageLog  = Join-Path $AiDir 'claude-llama-8080.demarrage.log'
$QwenConfigDir = Join-Path $env:USERPROFILE '.claude-qwen'
$PrefsFile     = Join-Path $QwenConfigDir 'lanceur.json'
if ($ModeTest) {
    # le hub d'essai travaille sur une copie des réglages, transmise aussi à la préparation : jamais sur les vrais
    New-Item -ItemType Directory -Force $Test | Out-Null
    $env:HUB_PREFS = Join-Path $Test 'lanceur.json'
    if (Test-Path $PrefsFile) { Copy-Item $PrefsFile $env:HUB_PREFS -Force }
    $PrefsFile = $env:HUB_PREFS
}
$ConsignesFile = Join-Path $QwenConfigDir 'CLAUDE.md'
$ConsignesModele = Join-Path $Ici 'consignes-qwen.modele.md'
$FichierDossier  = Join-Path $QwenConfigDir 'lanceur-graphique.dossier.txt'   # dossier envoye par un 2e lancement
$JournalErreurs  = if ($ModeTest) { Join-Path $Test 'journal.log' } else { Join-Path $QwenConfigDir 'lanceur-graphique.erreurs.log' }
$FichierAfficher = Join-Path $QwenConfigDir 'lanceur-graphique.afficher.txt'  # un 2e lancement demande d'afficher le hub
$HubPrefsFile    = Join-Path $QwenConfigDir 'hub.json'                         # options propres au hub
$CacheConvDir    = Join-Path $QwenConfigDir 'cache-conversations'
$DossierDemarrage = [Environment]::GetFolderPath('Startup')
if (-not $DossierDemarrage) { $DossierDemarrage = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup' }
$RaccourciDemarrage = Join-Path $DossierDemarrage 'Hub IA.lnk'
$UrlChat         = 'http://127.0.0.1:8080/'
$Titre         = 'HUB IA'
$HubRoot       = Split-Path $Ici -Parent
$DonneesDir    = Join-Path $HubRoot 'Données'
$IaDir         = Join-Path $DonneesDir 'GodotLocalAI'          # = %LOCALAPPDATA%\Programs\GodotLocalAI (jonction)
$ModelesDir    = Join-Path $IaDir 'HuggingFace'
if ($ModeTest -and $env:HUB_FAUX_MODELES) { $ModelesDir = $env:HUB_FAUX_MODELES }
$AtelierExe    = Join-Path $HubRoot 'Atelier Agent\Atelier Agent - Mobile.exe'
$AtelierDonnees = Join-Path $DonneesDir 'AtelierAgent'          # = %LOCALAPPDATA%\AtelierAgent (jonction)
$ArchivesDir   = Join-Path $HubRoot 'Archives'
$LaboDir       = Join-Path $HubRoot 'Labo LLM'
$LaboScript    = Join-Path $LaboDir 'labo.py'
$LaboDonnees   = Join-Path $DonneesDir 'LaboLLM'
$LaboArretHub  = Join-Path $LaboDonnees 'arret-hub.txt'          # ecrit par le Labo quand il arrete le serveur Qwen
$LaboUrl       = 'http://127.0.0.1:8765'

. (Join-Path $Ici 'hub\natif.ps1')
Import-Natif (Join-Path $DonneesDir 'Cache')
[QwenUi.Natif]::ChargerCouleurs([IO.File]::ReadAllText((Join-Path $Ici 'hub\couleurs.json')))   # noms des couleurs (#Menthe...), communs au Labo et a la voix
[QwenUi.Natif]::ActiverTactile()   # defilement au doigt, dans toutes les fenetres
[QwenUi.Natif]::ActiverSurvols()   # survols en fondu (coupes sur batterie ou si Windows reduit les animations)

# ---------- une seule fenetre ----------
New-Item -ItemType Directory -Force $QwenConfigDir | Out-Null
$nouveau = $false
$Mutex = New-Object Threading.Mutex($true, $(if ($ModeTest) { 'Local\QwenLanceurGraphiqueTest' + $Test.ToLowerInvariant().GetHashCode() } else { 'Local\QwenLanceurGraphique' }), [ref]$nouveau)
if (-not $nouveau) {
    if ($ModeTest) { exit 2 }
    if ($Dossier) { [IO.File]::WriteAllText($FichierDossier, $Dossier) }
    if (-not $Reduit) {
        # le hub (peut-etre cache dans la zone de notification) s'affiche lui-meme, puis on lui passe le premier plan
        [IO.File]::WriteAllText($FichierAfficher, '1')
        Start-Sleep -Milliseconds 1400
        $h = [QwenUi.Natif]::FindWindow([NullString]::Value, $Titre)
        if ($h -ne [IntPtr]::Zero -and [QwenUi.Natif]::IsWindowVisible($h)) { [void][QwenUi.Natif]::SetForegroundWindow($h) }
    }
    exit
}

# ---------- la fenetre s'affiche tout de suite, vide ; elle recoit son contenu une fois tout charge ----------
$HubDir = Join-Path $Ici 'hub'
. (Join-Path $HubDir 'coque.ps1')

. (Join-Path $Ici 'machine.ps1')                             # materiel (Donnees\machine.json, mis a jour a chaque demarrage)
$Machine       = Read-Machine
if ($ModeTest -and $env:HUB_FAUSSE_MACHINE) { $Machine = [IO.File]::ReadAllText($env:HUB_FAUSSE_MACHINE) | ConvertFrom-Json }   # essai : autre PC simulé
. (Join-Path $Ici 'composants.ps1')                          # logiciels presents (Git, Python, Blender...)
. (Join-Path $Ici 'lecture\lecture.ps1')                     # lecture des fichiers (PDF, Office, archives, video...)
Update-Chemins (Join-Path (Split-Path $Ici -Parent) ('Donn{0}es' -f [char]0xE9))

# ---------- le hub, rangé par thème dans hub\ (chargé dans cet ordre, dans cette étendue) ----------
. (Join-Path $HubDir 'capacites.ps1')
. (Join-Path $HubDir 'donnees.ps1')
. (Join-Path $HubDir 'surveillance.ps1')
. (Join-Path $HubDir 'fenetre.ps1')
. (Join-Path $HubDir 'reglages.ps1')
. (Join-Path $HubDir 'discussions.ps1')    # titres, épingles et brouillons des discussions
. (Join-Path $HubDir 'conversations.ps1')
. (Join-Path $HubDir 'profils.ps1')
. (Join-Path $HubDir 'etat.ps1')
. (Join-Path $HubDir 'voix.ps1')            # voix : prête, à installer ou à réparer
. (Join-Path $HubDir 'actions.ps1')
. (Join-Path $HubDir 'onglets.ps1')
. (Join-Path $HubDir 'modeles-disque.ps1')
. (Join-Path $HubDir 'applis.ps1')
. (Join-Path $HubDir 'sauvegarde.ps1')
. (Join-Path $HubDir 'graphiques.ps1')
. (Join-Path $HubDir 'labo.ps1')
. (Join-Path $HubDir 'labo-integre.ps1')
. (Join-Path $HubDir 'zone-notification.ps1')
. (Join-Path $HubDir 'recherche.ps1')
. (Join-Path $HubDir 'evenements.ps1')
. (Join-Path $HubDir 'taches.ps1')
. (Join-Path $HubDir 'conversation.ps1')   # discussion intégrée
. (Join-Path $HubDir 'diagnostic.ps1')     # etat du Hub a copier, journal limite
. (Join-Path $HubDir 'pannes.ps1')         # erreurs : la cause en clair, et quoi faire
. (Join-Path $HubDir 'trace.ps1')          # la Trace : vitesse et état de chaque réponse, dessinés
. (Join-Path $HubDir 'lecture-seule.ps1')  # lire une ancienne discussion pendant que Qwen travaille
. (Join-Path $HubDir 'historique.ps1')     # relire une discussion : la fin d'abord
. (Join-Path $HubDir 'etapes.ps1')         # fil d'exécution : étapes de Qwen sur un rail, avec leur durée
. (Join-Path $HubDir 'accord.ps1')         # demande d'accord : changements proposés, en vert et rouge
. (Join-Path $HubDir 'tests-projet.ps1')   # tests du projet : accord demandé une fois
. (Join-Path $HubDir 'accueil.ps1')        # accueil : modèle, mémoire, vitesse, dernière discussion
. (Join-Path $HubDir 'fichiers.ps1')       # fichiers joints, et installation de ce qui manque pour les lire
. (Join-Path $HubDir 'modifications.ps1')  # fichiers changés par Qwen : carte et panneau, comme les artefacts
. (Join-Path $HubDir 'constats.ps1')       # résultat d'une relecture : une carte par problème
. (Join-Path $HubDir 'git-discussion.ps1') # Git automatique : ce que le Hub en dit dans la discussion
. (Join-Path $HubDir 'versions.ps1')       # frise des versions du projet
. (Join-Path $HubDir 'liberer.ps1')        # fermer les logiciels qui occupent la carte graphique
. (Join-Path $HubDir 'place-carte.ps1')    # Qwen retrouve sa mémoire rapide quand la carte se libère
. (Join-Path $HubDir 'missions.ps1')       # demandes à faire ensuite, une à la fois
. (Join-Path $HubDir 'lecture-avance.ps1') # consignes et outils lus avant ton premier message
. (Join-Path $HubDir 'tuto.ps1')           # tuto vidéo
. (Join-Path $HubDir 'agents.ps1')
. (Join-Path $HubDir 'essai.ps1')          # hub d'essai (-Test)

# ---------- minuterie ----------
$script:Tic = 0
$Timer = New-Object Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromSeconds(1)
$Timer.Add_Tick({
    try {
        $affiche = $Win.IsVisible -and $Win.WindowState -ne 'Minimized'
        $Sync.Rythme = Get-RythmeSuivi $affiche $Win.IsActive (Test-ChatActif) (Test-ChatOccupe); $Sync.TelVisible = $affiche -and $Ui.Page2.Visibility -eq 'Visible'
        # mesures, page et reglages identiques : rien a redessiner
        $vue = "$($script:PageCourante)|$affiche|$($P.modele)|$($P.contexte)|$($P.reflexion)|$(Test-ChatActif)|$(Test-ChatOccupe)|$([Math]::Ceiling([double]$script:ResteArret))"
        if ($vue -ne $script:VuePrec -or -not [object]::ReferenceEquals($script:EtatVu, $Sync.Etat)) {
            $script:VuePrec = $vue; $script:EtatVu = $Sync.Etat
            Update-Etat
        }
        try { Update-AgentsHub $Sync.Etat } catch { $Ui.ASummary.Text = 'Mesures indisponibles'; $Ui.ASummary.ToolTip = $_.Exception.Message }
        if ($affiche) { Update-ActiviteLabo $Sync.Etat }
        if ($ModeTest) { Step-Test; return }
        if ($Sync.Etat) { Watch-Evenements $Sync.Etat; Watch-Labo $Sync.Etat; Start-LaboDistant }
        Watch-DemandeModele
        Step-ActionLabo
        if ($affiche -and $Ui.Page3.Visibility -eq 'Visible') { Update-ReglageBox $Sync.Etat; Update-MajBox }
        Watch-MajLlama; if ($script:Tic % 60 -eq 30) { Step-VerifMaj; Clear-Journaux }
        if ($affiche -and $Ui.Page2.Visibility -eq 'Visible') { Update-LaboTel $Sync.Etat }
        if ($affiche -and $Ui.Page5.Visibility -eq 'Visible') { Update-Usage }
        $Sync.LaboVisible = $Win.IsVisible -and $Win.WindowState -ne 'Minimized' -and $Ui.Page4.Visibility -eq 'Visible'
        if ($Sync.LaboVisible) { Update-Labo $Sync.Etat; Step-VueLabo }
        Step-Taches
        if (-not $ModeTest) { Step-Missions }
        if ($Sync.Etat) { Step-LectureAvance $Sync.Etat }
        if (Test-Path $FichierAfficher) { Remove-Item $FichierAfficher -Force; Show-Hub -Reprendre }
        if ($script:ToastFin -and (Get-Date) -gt $script:ToastFin) { $Ui.ToastBox.Visibility = 'Collapsed'; $script:ToastFin = $null }
        # dossier envoye par un 2e lancement (glisser sur le raccourci alors que la fenetre est ouverte)
        if (Test-Path $FichierDossier) { $d = [IO.File]::ReadAllText($FichierDossier); Remove-Item $FichierDossier -Force; Set-DossierActif $d; Show-Hub }
        $script:Tic++
        if ($affiche -and $script:Tic % 10 -eq 0) { Update-Conversations }
        if ($script:TitreEnCours -or $script:Tic % 15 -eq 14) { Step-TitreAuto }
    } catch {
        Add-Content $JournalErreurs "$(Get-Date -Format s) $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
    }
})

if ($Dossier) { Set-DossierActif $Dossier }
Update-Projet
Update-Reglages
Update-Requetes @()
Select-PageHub 'claude'   # le hub s'ouvre sur une discussion prête à écrire ; rien ne démarre avant la première lettre
$Win.Add_Closed({ Stop-VueLabo; $Sync.Stop = $true; $Timer.Stop(); $Win.Dispatcher.InvokeShutdown() })
if (-not $ModeTest) { Remove-Item $FichierAfficher -Force -ErrorAction SilentlyContinue }
$Timer.Start()
try {
    # materiel releve a chaque demarrage (carte graphique changee, RAM ajoutee...) : machine.json pour tous les scripts
    if (-not $ModeTest) { Start-Cache "-File `"$(Join-Path $Ici 'machine.ps1')`" -MachineEcrire" { $script:Machine = Read-Machine } }
    Complete-CoqueHub
    if ($ModeTest) { Show-HubEssai } elseif (-not $Reduit) { $Win.Show() }
    [Windows.Threading.Dispatcher]::Run()
} catch {
    Add-Content $JournalErreurs "$(Get-Date -Format s) $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
    if (-not $ModeTest) { [Windows.MessageBox]::Show("Erreur du hub : $($_.Exception.Message)`n`nDétails : $JournalErreurs", 'HUB IA', 'OK', 'Error') | Out-Null }
} finally {
    $Sync.Stop = $true
    try { $Tray.Visible = $false; $Tray.Dispose() } catch {}
    try { $Ps.Stop(); $Rs.Close() } catch {}
    $Mutex.ReleaseMutex()
}
