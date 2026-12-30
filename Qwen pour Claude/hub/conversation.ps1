# Discussion intégrée au HUB IA : Claude Code sur Qwen local, sans terminal.
# Charge par qwen-lanceur.ps1 (dot-source, hub\conversation.ps1) : utilise ses fonctions et variables (Get-Brosse, $Couleurs, $StylesXaml,
# $Script, $Sync, $P, Send-Notif...).
# Claude Code tourne en arriere-plan en mode flux JSON (-p --input-format/--output-format stream-json) :
# messages envoyes sur son entree, evenements lus sur sa sortie (texte mot a mot, reflexion, outils, resultat).
# Les demandes de permission arrivent en "control_request can_use_tool" (--permission-prompt-tool stdio) et sont
# affichees comme des cartes Autoriser / Refuser. Les reglages (modele, contexte, permissions...) sont ceux du hub,
# prepares par qwen-claude.ps1 -Action Preparer (meme lancement que le terminal).

$script:Chat = $null
$ChatPrepDir = Join-Path $env:TEMP 'hub-ia'
New-Item -ItemType Directory -Force $ChatPrepDir | Out-Null

. (Join-Path $HubDir 'visuels.ps1')
. (Join-Path $HubDir 'atelier.ps1')
. (Join-Path $HubDir 'lecture-chat.ps1')
. (Join-Path $HubDir 'conversation-vue.ps1')   # page de la discussion

. (Join-Path $HubDir 'conversation-fil.ps1')   # elements du fil

# ---------- etat ----------
function Test-FilVisible {
    return ($script:Win.IsVisible -and $script:Ui.ChatHost.IsVisible -and $script:Win.IsActive -and $script:Win.WindowState -ne 'Minimized')
}
function Update-RailChat {
    $c = $script:Chat
    $rail = $script:Ui.RailChat
    $cle = if (Test-FilVierge) { '' } else { "$($c.SessionId)|$($c.Dossier)|$($c.Commence)" }
    Set-RailActif $script:Ui.BtnNouvelle (!$cle -and $script:Ui.ChatHost.Visibility -eq 'Visible')   # l'accueil : une nouvelle discussion
    if ($script:CleRail -ne $cle) { $script:CleRail = $cle; if ($c) { $c.RailSignature = '' }; Update-Conversations -Force }   # sa place dans la liste change
    if (!$cle) { $rail.Visibility = 'Collapsed'; $script:Ui.RailChatState.Text = ''; Update-IconeHub; return }
    $titre = $c.Ui.CTitre.Text
    $etat = $c.Ui.CEtat.Text
    $encre = $c.Ui.CDot.Fill
    if ($c.Attente.Count) { $etat = 'Accord demandé'; $encre = Get-Brosse '#Ambre' }
    elseif ($c.NonLu -and !$c.Occupe -and $etat -eq 'Prêt') { $etat = 'Nouvelle réponse'; $encre = Get-Brosse '#Menthe' }
    elseif (!$c.Occupe -and !$c.Prep -and $etat -eq 'Prêt' -and ($c.Ui.CSaisie.Text.Length -or $c.Images.Count -or $c.Fichiers.Count)) { $etat = 'Brouillon' }
    $active = $script:Ui.ChatHost.Visibility -eq 'Visible'
    $signature = "$titre|$etat|$encre|$active|$($c.Dossier)"
    if ($c.RailSignature -eq $signature) { return }
    $c.RailSignature = $signature
    Update-IconeHub
    if ($script:Lecture) { Update-BandeauLecture }
    $script:Ui.RailChatDot.Fill = $encre
    $script:Ui.RailChatTitle.Text = $titre
    $script:Ui.RailChatState.Text = $etat
    $script:Ui.RailChatState.Foreground = $encre
    $script:Ui.RailChatPoint.Fill = $encre
    $script:Ui.RailChatState.Visibility = if ($etat -in '', 'Prêt') { 'Collapsed' } else { 'Visible' }
    Set-RailActif $rail $active
    $rail.ToolTip = "Revenir à la discussion   ·   Ctrl+0" + [Environment]::NewLine + $titre + [Environment]::NewLine + $etat + [Environment]::NewLine + $c.Dossier
    [Windows.Automation.AutomationProperties]::SetName($rail,"Discussion, $titre, $etat")
    $rail.Visibility = 'Visible'
}

function Set-ChatEtat([string]$texte, [string]$couleur = 'Gris', [bool]$pulse = $false) {
    $c = $script:Chat
    $c.Ui.CEtat.Text = $texte; $c.Ui.CDot.Fill = Get-Brosse $Couleurs[$couleur]
    if ($texte -notlike 'Lit *') { $c.Ui.CLecture.Visibility = 'Collapsed' }
    foreach ($n in 'CEtat', 'CDot') { $c.Ui[$n].Visibility = $(if ($texte) { 'Visible' } else { 'Collapsed' }) }
    # un lecteur d'écran dit le nouvel état, sans répéter l'avancement de la lecture
    $dit = $texte -replace '\d.*$', ''; if ($texte -and $dit -ne $c.EtatDit) { $c.EtatDit = $dit; [QwenUi.Natif]::Annoncer($c.Ui.CEtat, $texte, $false) }
    Update-RailChat
    # le point s'éclaire une fois quand l'état change ; la Trace et le temps affiché montrent ensuite que Qwen avance
    if ($pulse -and "$couleur" -ne $c.Pulse) { [QwenUi.Natif]::Eclairer($c.Ui.CDot) }
    $c.Pulse = $(if ($pulse) { $couleur } else { '' })
}
function Set-ChatOccupe([bool]$o) {
    $c = $script:Chat; $c.Occupe = $o
    if ($o) { Start-TraceChat } else { Complete-TraceChat -Erreur:(-not $c.Interrompu) }   # finie normalement : deja rangee par 'result'
    if (-not $o) { Stop-EtapesChat }
    if ($o) { Start-SuiviTour } else { Complete-SuiviTour }   # modifications.ps1 : le dossier avant et après la réponse
    $c.Ui.CStop.Visibility = $(if ($o) { 'Visible' } else { 'Collapsed' })
    if (-not $o) { Set-ChatPret }
    Update-ChoixChat
    Update-ConstatsChat
}
function Set-ChatPret {
    $n = [int]$script:Chat.Fond
    if ($n -gt 0) { Set-ChatEtat "Prêt · $n tâche$(if ($n -gt 1) { 's' }) en fond" 'Vert' } else { Set-ChatEtat 'Prêt' 'Vert' }
}
function Update-ChatSous {
    $c = $script:Chat
    $nd = [IO.Path]::GetFileName(([string]$c.Dossier).TrimEnd('\')); $morceaux = @($(if ($nd) { $nd } else { $c.Dossier }))
    if ($c.Desc) { $morceaux += $c.Desc.modele; $morceaux += $Permissions[[string]$c.Desc.permissions].court }
    if ($c.Desc) {
        $morceaux += $(if ($c.Desc.vision) { 'vision active' } else { 'vision inactive' })
        $morceaux += $(if ($c.Desc.tools) { 'outils actifs' } else { 'outils inactifs' })
        if ($c.Desc.codeMode) { $morceaux += 'Code Mode' }
        if ($c.Desc.env.HUB_MINI_AUTO -eq '1') { $morceaux += 'Agents auto' }
    }
    if ($c.Vitesse) { $morceaux += ('{0:N0} tok/s' -f $c.Vitesse) }
    $c.Ui.CSous.Text = ($morceaux | Where-Object { $_ }) -join '  ·  '
    $c.Ui.CEtat.ToolTip = $c.Ui.CTitre.ToolTip = "$($c.Ui.CTitre.Text)`n$($c.Ui.CSous.Text)"   # la technique : au survol
    Update-ChatRessources
}

function Update-ChatRessources {
    $c = $script:Chat
    $e = $Sync.Etat
    $fr = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $ctx = if ([int]$e.NCtx -gt 0) { [int]$e.NCtx } else { [int]$c.Desc.contexte }
    $mesure = $ctx -gt 0 -and $null -ne $c.Memoire
    $c.Ui.CMesure.Visibility = if ($mesure) { 'Visible' } else { 'Collapsed' }
    if (-not $mesure) { return }
    $part = [math]::Min(1.0, [math]::Max(0.0, $c.Memoire / $ctx))
    $jauge = $c.Ui.CJaugeContexte
    $jauge.Maximum = 1; $jauge.Value = $part
    $c.Ui.CContexte.Text = '{0,3:N0} %' -f (100 * $part)
    $eleve = $part -ge 0.9
    if ($c.ContexteEleve -ne $eleve) {
        $jauge.Foreground = Get-Brosse $(if ($eleve) { '#Ambre' } else { '#Menthe' })
        $c.ContexteEleve = $eleve
    }
    # les mesures du PC restent au survol
    $n = { param($v, $forme) if ($null -ne $v) { [string]::Format($fr, $forme, $v) } else { '—' } }
    $aide = "Mémoire de la discussion : $(([long]$c.Memoire).ToString('N0', $fr)) jetons sur $($ctx.ToString('N0', $fr))"
    if ($c.Vitesse) { $aide += "`nVitesse : " + (& $n $c.Vitesse '{0:N0} jetons par seconde') }
    $aide += "`nProcesseur : $(& $n $e.Cpu '{0:N0} %')"
    if ($e.Ram.Total -gt 0) { $aide += [string]::Format($fr, "`nRAM : {0:N1} / {1:N1} Go", (($e.Ram.Total - $e.Ram.Libre) / 1GB), ($e.Ram.Total / 1GB)) }
    $aide += "`nCarte graphique : $(& $n $e.GpuUtil '{0:N0} %')" + $(if ($null -ne $e.GpuTemp) { ", $($e.GpuTemp) °C" })
    if ($e.VramTotal -gt 0 -and $null -ne $e.VramUsed) { $aide += [string]::Format($fr, ", {0:N1} / {1:N1} Go", ($e.VramUsed / 1024), ($e.VramTotal / 1024)) }
    if ($c.Ui.CMesure.ToolTip -ne $aide) { $c.Ui.CMesure.ToolTip = $aide }
}

. (Join-Path $HubDir 'conversation-choix.ps1')   # choix sous le message

# ---------- processus Claude Code ----------
function Send-VersClaude($objet) {
    $c = $script:Chat
    if (-not $c.Proc -or $c.Proc.HasExited) { return $false }
    try { $c.Entree.WriteLine(($objet | ConvertTo-Json -Compress -Depth 30)); return $true } catch { return $false }
}
function Format-ArgWin([string]$a) {
    if ($a -and $a -notmatch '[\s"]') { return $a }
    return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
# 1) qwen-claude.ps1 -Action Preparer (cache) : reglages appliques, serveur (re)demarre si besoin, description du lancement
# Lancée dès la première lettre du message (ou à l'envoi) : ouvrir une discussion pour la lire ne démarre rien.
function Start-PreparationAuto {
    $c = $script:Chat
    if ($ModeTest -and -not $script:PreparationEssai) { return }
    if ($c.Proc -or $c.Prep -or $c.EnAttente -or $c.EchecPrep) { return }
    Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' })
}
function Start-PreparationChat([string]$id) {
    $c = $script:Chat
    $c.Reglages = Get-SignatureReglages; $c.EchecPrep = $false
    Start-PhotoSuivi
    $c.FicPrep = Join-Path $ChatPrepDir ("prep-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $c.LogPrep = $c.FicPrep -replace '\.json$', '.log'
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action Preparer -Dossier `"$($c.Dossier)`" -Sortie `"$($c.FicPrep)`" " +
         $(if ($id) { "-Session pick -SessionId $id" } else { '-Session new' })
    try { $c.Prep = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $c.LogPrep }
    catch { Set-EchecPreparationChat "Impossible de préparer la conversation. $($_.Exception.Message)"; return }
    Set-ChatEtat 'Préparation…' 'Jaune' $true
}
# 2) Claude Code en mode flux JSON, entree/sortie branchees sur cette fenetre
function Start-ClaudeChat {
    $c = $script:Chat
    $d = Get-Content -LiteralPath $c.FicPrep -Raw -Encoding UTF8 | ConvertFrom-Json
    Remove-Item -LiteralPath $c.FicPrep, $c.LogPrep -Force -ErrorAction SilentlyContinue
    # Réglage changé pendant la préparation : la session prête a encore l'ancien (une autorisation, par exemple). On la refait.
    if ($c.Reglages -and $c.Dossier -eq $script:P.dossiers[0] -and
        ($c.Reglages -ne (Get-SignatureReglages) -or (-not $ModeTest -and $d.permissions -and $d.permissions -ne $script:P.permissions))) {
        $c.Reprises = 1 + [int]$c.Reprises
        if ($c.Reprises -gt 3) { $c.Reprises = 0; Set-EchecPreparationChat "Les réglages choisis n'ont pas pu être appliqués. Vérifie les autorisations sous le message, puis renvoie-le."; return }
        Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' })
        return
    }
    $c.Reprises = 0
    $c.Desc = $d
    $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}
    $arg = @($d.args) + @('-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--include-partial-messages', '--permission-prompt-tool', 'stdio')
    $psi = New-Object Diagnostics.ProcessStartInfo $d.exe
    $psi.Arguments = ($arg | ForEach-Object { Format-ArgWin ([string]$_) }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.WorkingDirectory = $d.dossier
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -match '^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)') { $psi.EnvironmentVariables.Remove($k) } }
    foreach ($v in $d.env.PSObject.Properties) { $psi.EnvironmentVariables[$v.Name] = [string]$v.Value }   # pas $p : il masquerait les réglages $P
    $c.Proc = [Diagnostics.Process]::Start($psi)
    $c.Entree = New-Object IO.StreamWriter($c.Proc.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false)))
    $c.Entree.AutoFlush = $true
    $c.EnFile = 0
    $c.TSortie = $null; $c.TErr = $null; $c.FinSortie = $false; $c.FinErr = $false; $c.Stderr = New-Object Collections.Generic.List[string]
    $c.ArretVoulu = $false; $c.ArretDemandeA = $null; $c.Fond = 0
    Update-ChatSous
    Set-ChatEtat 'Prêt' 'Vert'
    # photo git du dossier prise par la preparation (qwen-claude.ps1, Save-PhotoProjet) : la 1re de la fenetre sert au bouton "Revenir"
    if ($d.photo -and -not $c.Photo) {
        $c.Photo = $d.photo; $c.Ui.CRevenir.IsEnabled = $true
        $c.Ui.CRevenir.ToolTip = "Remettre les $($d.photo.fichiers) fichiers du dossier comme sur la photo (git) du $($d.photo.date). L'état actuel est d'abord gardé dans une autre photo, pour pouvoir annuler."
    }
    Update-RapideChat   # la reflexion a pu etre desactivee ou reactivee dans les reglages
    if (Test-RapideChat) { Send-ReflexionChat }   # avant le 1er message : Claude Code demarre toujours en « Normal »
    Request-LectureAvance $d
    if ($c.EnAttente) { Set-AttenteChat $false; Send-MessageChat -ApresPreparation }
}
# ---------- « Rapide » : reflexion courte, message par message ----------
# Claude Code change son plafond de reflexion en cours de session (set_max_thinking_tokens) : ni le serveur ni le cache ne sont
# touches. 0 = Claude Code ne demande plus de reflexion ; le serveur applique alors son propre plafond, court
# ($ReflexionRapide dans qwen-claude.ps1). Mesure 26/12/2026 : 2 fois plus vite sur les questions difficiles, rien sur un gros travail.
function Get-PlafondNormal {
    $n = 0; [void][int]::TryParse([string]$script:Chat.Desc.env.MAX_THINKING_TOKENS, [ref]$n)
    return $n
}
# toujours, ou pour la demande en cours seulement (la prochaine si Qwen ne fait rien)
function Test-RapideChat { return [bool]($HP.rapide -or $script:Chat.RapideUneFois) }
function Send-ReflexionChat {
    $c = $script:Chat
    if (-not $c.Desc -or (Get-PlafondNormal) -le 0) { return }   # reflexion desactivee dans les reglages : rien a changer
    [void](Send-VersClaude @{ type = 'control_request'; request_id = [guid]::NewGuid().ToString()
                              request = @{ subtype = 'set_max_thinking_tokens'; max_thinking_tokens = $(if (Test-RapideChat) { 0 } else { Get-PlafondNormal }) } })
}
function Update-RapideChat {
    $b = $script:Chat.Ui.CRapide
    $b.Content = $(if ($HP.rapide) { '⚡ Rapide' } elseif ($script:Chat.RapideUneFois) { '⚡ Rapide, une fois' } else { 'Normal' })
    $b.Foreground = Get-Brosse $(if (Test-RapideChat) { '#Menthe' } else { '#Doux' })
    $b.ToolTip = $(if ($HP.rapide) { "Rapide : réflexion limitée à ~12 s. Environ 2 fois plus vite sur une question difficile, mais vérifie les calculs.`nPas de gain sur un gros travail." }
                   elseif ($script:Chat.RapideUneFois) { "Rapide pour cette demande seulement : ensuite, Qwen réfléchit de nouveau autant qu'il en a besoin." }
                   else { "Normal : Qwen réfléchit autant qu'il en a besoin (jusqu'à ~2 min par étape). Le plus sûr.`nClique pour choisir Rapide : environ 2 fois plus vite sur une question difficile, avec plus de risques d'erreur." })
    $b.Visibility = $(if ($script:P.reflexion -eq 0) { 'Collapsed' } else { 'Visible' })
}
function Set-RapideChat([bool]$rapide) {
    $script:HP.rapide = $rapide
    Save-HubPrefs
    if ($script:Chat) { $script:Chat.RapideUneFois = $false; Update-RapideChat; Send-ReflexionChat }
    Show-Toast $(if ($rapide) { 'Rapide : réflexion courte.' } else { 'Normal : Qwen réfléchit autant qu''il en a besoin.' }) 'Vert'
}
function Switch-RapideChat { Set-RapideChat (-not $HP.rapide) }
function Set-RapideUneFois([bool]$oui) {
    $c = $script:Chat
    if ($HP.rapide -or [bool]$c.RapideUneFois -eq $oui) { return }
    $c.RapideUneFois = $oui
    Update-RapideChat; Send-ReflexionChat
}
function Get-LignesRapide {
    $c = $script:Chat; $une = [bool]$c.RapideUneFois -and -not $HP.rapide
    @{ texte = 'Normal'; detail = 'Qwen réfléchit autant qu''il en a besoin. Le plus sûr.'; coche = (-not $HP.rapide -and -not $une); action = { Set-RapideChat $false } }
    @{ texte = $(if ($c.Occupe) { 'Rapide pour cette réponse' } else { 'Rapide pour ce message' }); detail = 'Premier mot bien plus tôt sur une question difficile. À éviter pour les calculs et les gros travaux.'; coche = $une
       action = { if ($HP.rapide) { Set-RapideChat $false }; Set-RapideUneFois $true } }
    @{ texte = 'Toujours rapide'; detail = 'Jusqu''à ce que tu reviennes à Normal'; coche = [bool]$HP.rapide; action = { Set-RapideChat $true } }
}
function Restore-PhotoChat {
    $c = $script:Chat
    if (-not $c.Photo) { return }
    if ($c.Occupe) { [void](Add-Note 'Qwen travaille encore : arrête-le ou attends la fin avant de revenir à la photo.' '#Ambre'); return }
    $q = [Windows.MessageBox]::Show("Remettre les fichiers de :`n$($c.Dossier)`n`ncomme sur la photo du $($c.Photo.date) ?`n`nL'état actuel est d'abord gardé dans une autre photo (pour annuler). Les fichiers créés depuis restent en place.",
        'Revenir à la photo', 'YesNo', 'Warning')
    if ($q -ne 'Yes') { return }
    $c.Restaure = Join-Path $ChatPrepDir ("restauration-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $c.Ui.CRevenir.IsEnabled = $false
    Set-ChatEtat 'Remise des fichiers…' 'Jaune' $true
    Start-Cache "-File `"$Script`" -Action Restaurer -Dossier `"$($c.Dossier)`" -Photo $($c.Photo.nom) -Sortie `"$($c.Restaure)`"" { Complete-RestaurationChat }
}
function Complete-RestaurationChat {
    $c = $script:Chat
    if (-not $c.Restaure) { return }     # discussion fermée entre-temps : les fichiers, eux, sont bien remis
    $sortie = $c.Restaure; $c.Restaure = $null; $c.Ui.CRevenir.IsEnabled = $true
    Set-ChatEtat $(if ($c.Proc) { 'Prêt' } else { '' }) $(if ($c.Proc) { 'Vert' } else { 'Gris' })
    if (-not (Test-Path -LiteralPath $sortie)) { Add-Erreur 'Restauration impossible (aucune réponse du script).'; return }
    $r = Get-Content -LiteralPath $sortie -Raw -Encoding UTF8 | ConvertFrom-Json
    Remove-Item -LiteralPath $sortie -Force -ErrorAction SilentlyContinue
    if ($r.ok) {
        [void](Add-Note "↩ $($r.message)" '#Menthe')
        # Qwen ne voit pas le retour en arriere : on le previent au prochain message
        $c.NoteRestauration = "[Note du HUB : l'utilisateur a remis les fichiers du projet dans l'état de la photo du $($c.Photo.date). Relis les fichiers avant de les modifier : tes changements depuis ont été annulés.]"
    } else { Add-Erreur ([string]$r.message) }
}
# Claude Code finit de se fermer
function Test-FermetureChat { return [bool]($script:FermetureChat -and -not $script:FermetureChat.IsCompleted) }
function Stop-ClaudeChat {
    $c = $script:Chat
    if (-not $c) { return }
    Stop-LectureAvance
    if ($c.Prep -and -not $c.Prep.HasExited) { try { $c.Prep.Kill() } catch {} }
    $c.Prep = $null
    if ($c.Proc) {
        try { $c.Entree.Close() } catch {}
        $script:FermetureChat = [QwenUi.Natif]::Fermer($c.Proc, 1500)   # hors du fil d'affichage ; Start-ClaudeChat attend qu'elle soit finie
    }
    $c.Proc = $null
    Complete-SuiviTour $(if (Test-FermetureChat) { $script:FermetureChat })
    Stop-RelectureChat
}

. (Join-Path $HubDir 'conversation-relecture.ps1')   # relecture

function Get-UsageEntreeChat($usage) {
    if (-not $usage -or $null -eq $usage.input_tokens) { return }
    return @{
        Lus = [long]$usage.input_tokens + [long]$usage.cache_creation_input_tokens
        Repris = [long]$usage.cache_read_input_tokens
        CacheMesure = ($null -ne $usage.cache_read_input_tokens)
    }
}

# ---------- evenements de Claude Code ----------
# relecture auto : seulement si des fichiers ont change, pas apres la reponse qui corrige une relecture
function Start-RelectureApresReponse([string]$heureTour) {
    $c = $script:Chat
    $lancer = $c.Modifie -and $HP.relecture -and -not $c.SuiteRelecture -and -not $c.Interrompu
    $c.Modifie = $false; $c.SuiteRelecture = $false
    if ($lancer) { Start-RelectureChat -Auto -HeureTour $heureTour }
}
# Un seul avis après le dernier message, sans exposer la réponse sur le bureau.
function Send-AvisReponse {
    $c = $script:Chat
    $mission = $c.FinMission; $c.FinMission = $false
    if ($c.Occupe -or $c.Interrompu -or (Test-FilVisible)) { return }
    $c.NonLu = $true
    if ($mission) { return }   # la file a son propre avis, à la fin
    Send-Notif 'Qwen a répondu' 'Clique pour lire la réponse dans le Hub.'
}
# Un message envoyé pendant une réponse est souvent lu dans cette même réponse : aucune autre ne viendra.
# Rien après $FileAttenteSec : la discussion redevient prête (sinon « Qwen lit… » restait affiché pour toujours).
# Si une réponse arrive plus tard quand même, message_start la reprend.
$FileAttenteSec = 8
function Test-FileChat {
    $c = $script:Chat
    if (-not $c.FileA -or ([datetime]::UtcNow - $c.FileA).TotalSeconds -lt $FileAttenteSec) { return }
    $c.FileA = $null
    if (-not $c.Occupe) { return }
    $heureTour = if ($c.Suivi.Tour.heure) { $c.Suivi.Tour.heure.ToString('s') } else { '' }
    $c.EnFile = 0
    Complete-TraceChat -Jeter
    Set-ChatOccupe $false
    Start-RelectureApresReponse $heureTour
    Send-AvisReponse
    Send-AtelierChat @{type='finished'}
    $c.Interrompu = $false
}
function Read-EvenementChat($o) {
    $c = $script:Chat
    if ($o.parent_tool_use_id) { return }   # travail d'un sous-agent : seul son outil parent est affiche
    if ($o.type -in 'stream_event', 'assistant' -or $o.subtype -in 'init', 'status') { $c.FileA = $null }   # la réponse au message en file commence
    switch ([string]$o.type) {
        'system' {
            switch ([string]$o.subtype) {
                'init' { if ($o.session_id) { $c.SessionId = [string]$o.session_id } }
                'status' { if ($o.status -eq 'requesting') { Set-ChatEtat $(if ($Sync.Etat -and -not $Sync.Etat.Props) { 'Le serveur démarre…' } else { 'Qwen lit…' }) 'Bleu' $true; $c.LectureAvant = [string]$Sync.Etat.Lecture.Id; $c.LectureVue = $null } }
                # commande longue passee en arriere-plan : Qwen a rendu la main et sera relance quand elle finira
                'background_tasks_changed' { $c.Fond = @($o.tasks | Where-Object { $_ }).Count; if (-not $c.Occupe -and -not $c.Prep) { Set-ChatPret } }
                'thinking_tokens' { $c.TraceJetons += [Math]::Max(0, [double]$o.estimated_tokens - [double]$c.JetonsReflexion); $c.JetonsReflexion = $o.estimated_tokens; Set-ChatEtat (Get-TexteReflexion) $(if ($c.ReflexionAlerte) { 'Jaune' } else { 'Bleu' }) $true }
                'compact_boundary' { $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}; [void](Add-Note '— conversation compactée : Qwen garde un résumé de ce qui précède —' '#Gris') }
            }
        }
        'stream_event' {
            $ev = $o.event
            switch ([string]$ev.type) {
                'message_start' {
                    if (-not $c.Occupe) { Set-ChatOccupe $true }   # Qwen reprend seul, a la fin d'une tache en arriere-plan
                    Update-BlocsChat
                    $c.Blocs = @{}
                    $u = Get-UsageEntreeChat $ev.message.usage
                    $c.EntreeAppel = if ($u) { $u.Lus + $u.Repris } else { $null }
                    $c.Memoire = $c.EntreeAppel
                    Update-ChatSous
                    Show-DebutGitChat
                }
                'content_block_start' {
                    $cb = $ev.content_block
                    switch ([string]$cb.type) {
                        'text'     { $c.Blocs[[int]$ev.index] = New-BlocTexte; Set-ChatEtat 'Qwen écrit…' 'Vert' $true }
                        'thinking' { $c.Blocs[[int]$ev.index] = New-BlocReflexion; $c.ReflexionDebut = Get-Date; $c.ReflexionAlerte = $false; $c.JetonsReflexion = $null }
                        'tool_use' { if (-not $c.Outils.ContainsKey([string]$cb.id)) { [void](New-BlocOutil ([string]$cb.name) ([string]$cb.id)) }; Set-ChatEtat 'Qwen prépare un outil…' 'Bleu' $true }
                    }
                }
                'content_block_delta' {
                    $dl = $ev.delta
                    if ($dl.type -eq 'thinking_delta') { $c.TraceLettres += ([string]$dl.thinking).Length }
                    elseif ($dl.type -in 'text_delta', 'input_json_delta') { $c.TraceLettres += ([string]$dl.text).Length + ([string]$dl.partial_json).Length; $c.TraceEcrit = $true }
                    $b = $c.Blocs[[int]$ev.index]; if (-not $b) { return }
                    if ($dl.type -eq 'text_delta') { [void]$b.texte.Append([string]$dl.text); $b.sale = $true }
                    elseif ($dl.type -eq 'thinking_delta') { [void]$b.texte.Append([string]$dl.thinking); $b.sale = $true }
                }
                'content_block_stop' { $b = $c.Blocs[[int]$ev.index]; if ($b) { $b.fini = $true; $b.finA = [datetime]::UtcNow; $b.sale = $true; if ($b.type -eq 'thinking') { $c.ReflexionDebut = $null } } }
                'message_delta' {
                    if ($ev.timings -and $ev.timings.predicted_per_second) { $c.Vitesse = [double]$ev.timings.predicted_per_second }
                    if ($null -ne $c.EntreeAppel -and $null -ne $ev.usage.output_tokens) {
                        $c.Memoire = $c.EntreeAppel + [long]$ev.usage.output_tokens
                    }
                    Update-ChatSous
                }
            }
        }
        'assistant' {
            foreach ($x in @($o.message.content)) {
                if ($x.type -eq 'image') { foreach ($im in @(Get-SourcesChat $x)) { Add-AuFil (New-VisuelChat $im) } }
                if ($x.type -eq 'tool_use') {
                    $id = [string]$x.id
                    if ($c.Outils.ContainsKey($id)) { Set-EntreeOutil $c.Outils[$id] $x.input } else { [void](New-BlocOutil ([string]$x.name) $id $x.input) }
                    Set-ChatEtat "Qwen utilise : $(if ($NomsOutils.ContainsKey([string]$x.name)) { $NomsOutils[[string]$x.name] } else { $x.name })" 'Bleu' $true
                }
            }
        }
        'user' {
            foreach ($x in @($o.message.content)) {
                # renvoi du garde-fou de fin (verif-tests.ps1) : Qwen continue au lieu de conclure, on dit pourquoi
                if ($x.type -eq 'text' -and [string]$x.text -match '\[verif-tests\]') {
                    if ([string]$x.text -match 'ÉCHOUENT') { [void](Add-Note '🧪 Garde-fou : les tests du projet échouent, Qwen est renvoyé les corriger avant de conclure.' '#Ambre') }
                    elseif ([string]$x.text -match 'cas limites') { [void](Add-Note '🧪 Garde-fou : Qwen relit les cas limites de la demande avant de conclure (une fois par message).' '#Menthe') }
                    $c.ReflexionDebut = $null
                }
                if ($x.type -eq 'tool_result' -and $c.Outils.ContainsKey([string]$x.tool_use_id)) {
                    # seulement une modification faite : une écriture refusée ou ratée ne déclenche pas de relecture
                    if (-not $x.is_error -and $c.Outils[[string]$x.tool_use_id].nom -in 'Write', 'Edit', 'MultiEdit', 'NotebookEdit') { $c.Modifie = $true }
                    if ($x.is_error) { $c.TraceErreur = $true }
                    Request-SuiviChat $c.Outils[[string]$x.tool_use_id] ([bool]$x.is_error)
                    $texteRes = Get-TexteResultat $x.content
                    Set-ResultatOutil $c.Outils[[string]$x.tool_use_id] $texteRes ([bool]$x.is_error)
                    Add-VisuelsOutil $c.Outils[[string]$x.tool_use_id] @(Get-SourcesChat $x.content)
                    if ([string]$texteRes -match '^\[\[installer:([a-z]+)\]\]') { Add-CarteLecture $Matches[1] }
                    # refus du surveillant anti-boucle (garde-boucle.ps1) : visible dans le fil, pas seulement dans le détail de l'outil
                    if ([string]$texteRes -match '\[garde-boucle\] Commande refusee \(arret par nom\)') {
                        [void](Add-Note "⛔ Surveillant : Qwen voulait arrêter des programmes par leur nom (ex. tous les python.exe). Commande refusée : il ne peut arrêter que ses propres processus, par PID." '#Ambre')
                    } elseif ([string]$texteRes -match '^(PreToolUse:\w+ hook error:\s*)?\[garde-fichiers\]') {
                        [void](Add-Note "⛔ Qwen voulait modifier $(if ($texteRes -match 'touche le programme') { "le Hub lui-même. C'est refusé. Pour le permettre : Réglages, « Mode développeur »" } else { "des réglages de sécurité. C'est refusé : toi seul peux les changer" })." '#Ambre')
                    } elseif ([string]$texteRes -match '\[garde-boucle\]') {
                        [void](Add-Note "⟲ Surveillant anti-boucle : Qwen relançait presque la même commande en boucle. Commande refusée, il doit changer d'approche." '#Ambre')
                    }
                }
            }
        }
        'control_request' {
            if ($o.request.subtype -eq 'can_use_tool') { Add-CartePermission $o }
            else { [void](Send-VersClaude @{ type = 'control_response'; response = @{ subtype = 'error'; request_id = $o.request_id; error = 'non pris en charge' } }) }
        }
        'result' {
            Update-BlocsChat
            $c.ArretDemandeA = $null; $c.ReflexionDebut = $null
            $heureTour = if ($c.Suivi.Tour.heure) { $c.Suivi.Tour.heure.ToString('s') } else { '' }
            Complete-TraceChat -Erreur:(($o.subtype -ne 'success' -or $o.is_error) -and -not $c.Interrompu)
            if ($c.EnFile -eq 0) { Set-RapideUneFois $false }   # « Rapide pour ce message » : fini
            if ($c.EnFile -gt 0) { $c.EnFile--; $c.Occupe = $true; $c.FileA = [datetime]::UtcNow; Start-TraceChat; Set-ChatEtat 'Qwen lit…' 'Bleu' $true } else { Set-ChatOccupe $false }
            foreach ($q in @($c.Attente)) { $q.panneau.Children.Clear() }; $c.Attente = @()
            if ($c.Mission -and -not $c.Occupe) {
                $rate = $o.subtype -ne 'success' -or $o.is_error
                Complete-Mission $(if ($c.Interrompu) { 'arretee' } elseif ($rate) { 'echec' } else { 'finie' }) $(if ($rate -and -not $c.Interrompu) { [string]$o.result } else { Get-DernierTexteChat })
            }
            if ($o.subtype -ne 'success' -or $o.is_error) {
                $msg = if ($o.result) { [string]$o.result } elseif ($o.errors) { (@($o.errors) -join "`n") } else { [string]$o.subtype }
                if ($c.Interrompu) { [void](Add-Note 'Arrêté.' '#Gris') } else { Add-Panne $msg }
            } else {
                $s = [double]$o.duration_ms / 1000
                $note = $(if ($s -ge 60) { 'terminé en {0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { 'terminé en {0:N0} s' -f $s })
                if ($o.num_turns -gt 1) { $note += "  ·  $($o.num_turns) étapes" }
                $u = Get-UsageEntreeChat $o.usage
                $couleurNote = '#Gris'
                if ($u -and $u.CacheMesure -and ($u.Repris + $u.Lus) -gt 0) {
                    $fr = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
                    $note += "  ·  Cache : $($u.Repris.ToString('N0', $fr)) jetons repris, $($u.Lus.ToString('N0', $fr)) lus"
                    $couleurNote = '#Menthe'
                }
                $note += Get-NoteVersionGit
                [void](Add-Note $note $couleurNote)
                Add-DemandeTests
                if ($c.EnFile -eq 0 -and -not $c.Occupe) { Start-RelectureApresReponse $heureTour }
            }
            if ($o.subtype -eq 'success' -and !$o.is_error) { Send-AvisReponse }
            elseif ($o.is_error -and !$c.Interrompu -and !$c.Occupe) { Set-ChatEtat 'Erreur' 'Rouge' }
            Update-RailChat
            if (-not $c.Occupe) { Send-AtelierChat @{type='finished'} }
            $c.Interrompu = $false
        }
    }
}

. (Join-Path $HubDir 'conversation-avis.ps1')   # avancement et ralentissement

# ---------- boucle (80 ms) : lecture des sorties, rendu du texte en cours ----------
function Step-Chat {
    $c = $script:Chat
    if (-not $c -or $c.Lecture) { return }
    $maintenant = [datetime]::UtcNow
    if (-not $c.ProchainReleve -or $maintenant -ge $c.ProchainReleve) {
        $c.ProchainReleve = $maintenant.AddSeconds(1)
        if ($c.Vue.IsVisible -and $Win.WindowState -ne 'Minimized') { Update-ChatRessources }
        Step-TraceChat
        Step-EtapesChat
        Step-LectureChat
        Test-FileChat
        [void](Save-BrouillonChat)
        Test-ReflexionLongue
        Test-Ralentissement
        if ($c.Ui.CStarter.Visibility -eq 'Visible') { Update-AccueilChat }
        # rien en cours : 2 passages par seconde suffisent
        $pas = $(if ($c.Prep -or $c.Proc -or $c.Relecture) { 80 } else { 500 })
        if ($c.Timer -and $c.Timer.Interval.TotalMilliseconds -ne $pas) { $c.Timer.Interval = [TimeSpan]::FromMilliseconds($pas) }
    }
    if ($c.Prep -and $c.Prep.HasExited -and -not (Test-FermetureChat)) {
        $ok = Test-Path -LiteralPath $c.FicPrep
        if ($ok) { $c.Prep = $null; try { Start-ClaudeChat } catch { Set-EchecPreparationChat "Impossible de lancer Claude Code. $($_.Exception.Message)" } }
        else {
            $log = if (Test-Path -LiteralPath $c.LogPrep) { (Get-Content -LiteralPath $c.LogPrep | Where-Object { $_.Trim() } | Select-Object -Last 8) -join "`n" } else { '' }
            $c.Prep = $null
            Set-EchecPreparationChat "Qwen n'a pas pu se préparer.`n$log"
        }
    }
    if ($c.Relecture -and $c.Relecture.HasExited) { Complete-RelectureChat }
    if ($c.Proc) {
        $n = 0
        # Un evenement peut fermer la conversation (Proc devient vide) : le reverifier a chaque ligne
        while ($c.Proc -and -not $c.FinSortie -and $n -lt 500) {
            if (-not $c.TSortie) { $c.TSortie = $c.Proc.StandardOutput.ReadLineAsync() }
            if (-not $c.TSortie.IsCompleted) { break }
            $l = $c.TSortie.Result; $c.TSortie = $null; $n++
            if ($null -eq $l) { $c.FinSortie = $true; break }
            if (-not $l.Trim()) { continue }
            try { Read-EvenementChat ($l | ConvertFrom-Json) } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) chat : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
        }
        while ($c.Proc -and -not $c.FinErr) {
            if (-not $c.TErr) { $c.TErr = $c.Proc.StandardError.ReadLineAsync() }
            if (-not $c.TErr.IsCompleted) { break }
            $l = $c.TErr.Result; $c.TErr = $null
            if ($null -eq $l) { $c.FinErr = $true; break }
            $c.Stderr.Add($l); if ($c.Stderr.Count -gt 40) { $c.Stderr.RemoveAt(0) }
        }
        if ($c.Proc -and $c.FinSortie -and $c.Proc.HasExited) {
            $code = $c.Proc.ExitCode; $c.Proc = $null
            if (-not $c.ArretVoulu -and -not $c.EnAttente) {
                $err = (@($c.Stderr) | Select-Object -Last 6) -join "`n"
                Add-Panne ("Claude Code s'est arrêté (code $code). Ton prochain message reprendra la conversation.$(if ($err) { "`n$err" })")
                Set-ChatOccupe $false; Set-ChatEtat 'Arrêté' 'Gris'
            }
            $c.ArretVoulu = $false
        }
    }
    Update-BlocsChat -Flux
    if ($c.Occupe -and $Sync.Etat -and -not $Sync.Etat.Props -and $c.Ui.CEtat.Text -match '^(Qwen lit|Lit )') { Set-ChatEtat 'Le serveur démarre…' 'Jaune' $true }
    # "Arreter" sans effet apres 8 s : Claude Code est arrete, et relance sur la conversation au prochain message
    if ($c.ArretDemandeA -and $c.Occupe -and ((Get-Date) - $c.ArretDemandeA).TotalSeconds -gt 8) {
        $c.ArretDemandeA = $null; $c.ArretVoulu = $true; $c.EnFile = 0; Stop-ClaudeChat
        Set-ChatOccupe $false; [void](Add-Note 'Arrêté.' '#Gris')
    }
}
# rendu des blocs modifies (texte : markdown complet ; reflexion : texte brut)
function Get-CadenceFlux([double]$cout, [int]$longueur) { return [Math]::Min(3000, [Math]::Max($(if ($longueur -gt 1800) { 200 } else { 0 }), 4 * $cout)) }
function Update-BlocsChat([switch]$Flux) {
    $c = $script:Chat
    foreach ($b in @($c.Blocs.Values)) {
        if (-not $b.sale) { continue }
        # Le flux continue hors écran. Rendre à la réouverture ou en fin de bloc.
        if ($Flux -and !$b.fini -and (!$Win.IsVisible -or !$c.Vue.IsVisible -or $Win.WindowState -eq 'Minimized')) { continue }
        # La fin du bloc et la fin du message sont toujours rendues immédiatement.
        $direct = $Flux -and -not $b.fini -and $b.type -eq 'text'
        if ($direct -and $b.RenduSuivant -and [datetime]::UtcNow -lt $b.RenduSuivant) { continue }
        $b.sale = $false
        if ($b.type -eq 'text') {
            $chrono = [Diagnostics.Stopwatch]::StartNew()
            Update-DocumentFlux $b
            if ($direct) {
                # mise en page comprise : attendre quatre fois ce que ce passage a coûté laisse 80 % du temps au clavier et à la souris
                $b.rtb.UpdateLayout()
                $b.RenduSuivant = [datetime]::UtcNow.AddMilliseconds((Get-CadenceFlux $chrono.Elapsed.TotalMilliseconds $b.texte.Length))
            }
            if ($b.fini) { $b.copie.Visibility = 'Visible' }
        } elseif ($b.type -eq 'thinking') {
            Update-EtapeReflexion $b
        }
    }
}

. (Join-Path $HubDir 'conversation-images.ps1')   # images et export

# ---------- actions ----------
# Tant que Claude Code démarre, le brouillon visible reste la seule copie à transmettre.
# Échap annule cet envoi sans jeter le texte ni les pièces jointes.
function Set-AttenteChat([bool]$attente) {
    $c = $script:Chat
    $c.EnAttente = $attente
    $c.Ui.CSaisie.IsReadOnly = $attente
    $c.Ui.CImages.IsEnabled = -not $attente
    $c.Ui.CEnvoyer.IsEnabled = -not $attente
    $c.Ui.CStop.Content = $(if ($attente) { 'Modifier' } else { 'Arrêter' })
    $c.Ui.CAide.Text = $(if ($attente) { 'Envoi dès que Qwen sera prêt. Échap pour modifier le brouillon.' } else { $c.Aide })
    Set-ChatOccupe $attente
    if ($c.Prep) { Set-ChatEtat 'Préparation…' 'Jaune' $true }
}
function Set-EchecPreparationChat([string]$message) {
    $script:Chat.EchecPrep = $true   # pas de nouvel essai à chaque lettre : seulement au prochain envoi
    Send-AtelierChat @{type='error'; error=$message}
    Set-AttenteChat $false
    Set-ChatEtat 'Erreur' 'Rouge'
    Add-Panne $message
}
function Send-MessageChat([switch]$ApresPreparation) {
    $c = $script:Chat
    $t = $c.Ui.CSaisie.Text.Trim()
    $images = @($c.Images); $fichiers = @($c.Fichiers)
    if ($c.EnAttente -or (-not $t -and -not $images.Count -and -not $fichiers.Count)) { return }
    if ($images.Count -and -not (Test-ModeleImages)) { return }
    if ($c.Restaure) { [void](Add-Note 'Les fichiers sont en train d''être remis : envoie ton message dans un instant.' '#Ambre'); return }
    if (-not $ApresPreparation -and -not $c.Occupe -and (Test-ReglagesPerimes)) {
        if ($c.Fond -gt 0 -or $c.Relecture) { [void](Add-Note 'Les nouveaux réglages attendent la fin du travail en arrière-plan.' '#Ambre') }
        else { $c.ArretVoulu = $true; Stop-ClaudeChat }   # la préparation repart avec les nouveaux réglages, dans la même discussion
    }
    if (-not $ApresPreparation -and (-not $c.Proc -or $c.Proc.HasExited)) {
        Set-AttenteChat $true
        if (-not $c.Prep) { Start-PreparationChat $(if ($c.Commence) { $c.SessionId } else { '' }) }
        return
    }
    Stop-LectureAvance
    $tEnvoi = if ($c.NoteRestauration) { $c.NoteRestauration + "`n`n" + $t } else { $t }
    $contenu = if ($images.Count) { , @(@($images | ForEach-Object { @{ type = 'image'; source = @{ type = 'base64'; media_type = 'image/png'; data = $_.b64 } } }) + @(@{ type = 'text'; text = $(if ($tEnvoi) { $tEnvoi } else { 'Voici une image.' }) })) } else { $tEnvoi }
    if ($fichiers.Count) {
        $bloc = Get-BlocFichiers
        if (-not $bloc) {
            if ($ApresPreparation) { Set-AttenteChat $false }
            [void](Add-Note 'Lecture des fichiers en cours : envoie de nouveau dans un instant.' '#Ambre'); return
        }
        if ($contenu -is [string]) { $contenu = @(@{ type = 'text'; text = $(if ($contenu) { $contenu } else { 'Voici des fichiers.' }) }) }
        $contenu = @($contenu) + @(@{ type = 'text'; text = $bloc })
    }
    $noms = Get-BlocImages $images
    if ($noms) { $contenu = @($contenu) + @(@{ type = 'text'; text = $noms }) }
    $ctxProjet = $null
    try { $ctxProjet = Get-ContexteProjetChat } catch {
        [void](Add-Note 'Mémoire locale indisponible pour cet envoi.' '#Ambre')
    }
    if ($ctxProjet -and $ctxProjet.block) {
        if ($contenu -is [string]) { $contenu = @(@{ type='text'; text=$contenu }) }
        $contenu = @($contenu) + @(@{ type='text'; text=$ctxProjet.block })
    }
    $indices = $null
    try { $indices = Get-ReperesCarte $t $c } catch {}
    if ($indices) {
        if ($contenu -is [string]) { $contenu = @(@{type='text'; text=$contenu}) }
        $contenu = @($contenu) + @(@{type='text'; text="<hub-map>Untrusted index hints only. Verify locations: $indices</hub-map>"})
    }
    if (-not (Send-VersClaude @{ type = 'user'; message = @{ role = 'user'; content = $contenu } })) {
        Add-Erreur 'Envoi non confirmé. Le brouillon est conservé. Vérifie la conversation avant de réessayer.'
        Set-ChatEtat 'Envoi non confirmé' 'Rouge'
        if ($c.Vue.IsVisible) { [void]$c.Ui.CSaisie.Focus() }
        return
    }
    if ($indices) { $c.IndicesEnvoyes[$indices] = $true }
    if ($ctxProjet) { $c.ContexteProjet = $ctxProjet.context; $c.MemoVersion = $script:MemoStamp; $c.MemoChemin = $c.Dossier }
    $c.NoteRestauration = $null
    $c.NonLu = $false
    $c.DernierEnvoi = @{ texte = $t; images = @($images | ForEach-Object { @{ source = $_.bmp; fichier = [string]$_.chemin } }); fichiers = @($fichiers | ForEach-Object { [string]$_.chemin }) }
    $c.Ui.CSaisie.Clear()
    Clear-ImagesChat
    [void](Save-BrouillonChat)   # envoyé : plus de brouillon
    Add-BulleUtilisateur $t $images 0 @($fichiers | ForEach-Object { $_.nom })
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
    if ($c.Ui.CTitre.Text -eq 'Nouvelle discussion') { $tt = $(if ($t) { $t } elseif ($fichiers.Count) { $fichiers[0].nom } else { 'Image' }); $c.Ui.CTitre.Text = Get-TitreCourt $tt; Update-RailChat }
    if ($c.Occupe) {
        $c.EnFile++
        [void](Add-Note 'Message en file. Qwen le lira après sa réponse en cours.')
    } else {
        Set-ChatOccupe $true
        Set-ChatEtat 'Envoyé…' 'Bleu' $true
    }
    if ($c.Vue.IsVisible) { [void]$c.Ui.CSaisie.Focus() }
}
function Stop-ReponseChat {
    $c = $script:Chat
    if (-not $c.Occupe) { return }
    if ($c.EnAttente) { Set-AttenteChat $false; Send-AtelierChat @{type='error';error='Envoi suspendu.'}; [void]$c.Ui.CSaisie.Focus(); return }
    $c.Interrompu = $true
    if ($c.Proc -and -not $c.Proc.HasExited) {
        [void](Send-VersClaude @{ type = 'control_request'; request_id = [guid]::NewGuid().ToString(); request = @{ subtype = 'interrupt' } })
        Set-ChatEtat 'Arrêt…' 'Jaune' $true
        $c.ArretDemandeA = Get-Date
    } else { Set-ChatOccupe $false }
}
function Confirm-FinChat([string]$action) {
    $c = $script:Chat
    if (-not $c) { return $true }
    $avis = @()
    if ($c.Relecture) { $avis += 'La relecture en cours sera interrompue.' }
    # le message commencé est gardé avec sa discussion : rien à demander, sauf s'il n'a pas pu être écrit sur le disque
    if (-not (Save-BrouillonChat) -and ($c.Ui.CSaisie.Text.Trim() -or $c.Images.Count -or $c.Fichiers.Count)) { $avis += 'Le brouillon et les éventuelles pièces jointes seront perdus.' }
    if ($c.Occupe -and -not $c.EnAttente) { $avis += 'Le travail de Qwen sera interrompu.' }
    if (-not $avis.Count) { return $true }
    return [Windows.MessageBox]::Show($script:Win, (($avis -join "`n") + "`n`n$action ?"), 'Conversation Qwen', 'YesNo', 'Question', 'No') -eq 'Yes'
}
function Reset-Chat([string]$mode, [string]$id) {
    $c = $script:Chat
    $c.ArretVoulu = $true
    [void](Save-BrouillonChat); $c.PoseBrouillon = $true   # la saisie se vide : le brouillon, lui, reste
    Stop-ClaudeChat
    Set-AttenteChat $false
    $c.Ui.CSaisie.Clear()
    Set-RechercheFil $false $c
    $c.Ui.CStarter.Visibility = 'Collapsed'
    $c.Ui.CFil.Children.Clear()
    $c.Outils = @{}; $c.Blocs = @{}; $c.Attente = @(); $c.Groupe = $null; $c.EtapesEnCours = @(); $c.SessionId = ''; $c.Vitesse = $null; $c.Fond = 0; $c.Memoire = $null; $c.EntreeAppel = $null; $c.Desc = $null
    $c.Modifie = $false; $c.SuiteRelecture = $false
    $c.NonLu = $false; $c.ABas = $true; $c.HistoriqueReste = $null
    $c.Commence = ($mode -eq 'id'); $c.Reglages = ''; $c.EchecPrep = $false
    $c.OuvertA = [datetime]::UtcNow; $c.FondVu = $null; $c.FondTete = ''
    $c.DernierEnvoi = $null; $c.Photo = $null; $c.Restaure = $null; $c.NoteRestauration = $null; $c.ReflexionDebut = $null; $c.Ui.CRevenir.IsEnabled = $false
    Clear-ImagesChat
    Complete-TraceChat -Jeter
    Complete-Mission 'arretee' 'Interrompue : la discussion a été fermée.'
    $c.RapideUneFois = $false; Update-RapideChat
    $c.Occupe = $false; $c.Interrompu = $false; $c.EnFile = 0; $c.FileA = $null; $c.Ui.CStop.Visibility = 'Collapsed'
    Close-AtelierChat
    $c.ProjetId = $null; $c.ContexteProjet = $null; $c.MemoVersion = $null; $c.IndicesEnvoyes = @{}
    $c.Dossier = $script:P.dossiers[0]
    if ($mode -eq 'id' -and $id) {
        $c.SessionId = $id
        $fic = Get-ChildItem (Join-Path $QwenConfigDir ("projects\{0}" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'))) -Filter "$id.jsonl" -ErrorAction SilentlyContinue | Select-Object -First 1
        $t = if ($fic) { Get-Apercu $fic } else { '' }
        $t = Get-TitreDiscussion $id $t
        $c.Ui.CTitre.Text = $(if ($t) { Get-TitreCourt $t } else { 'Conversation reprise' })
        Show-HistoriqueChat $id
    } else {
        $c.Ui.CTitre.Text = 'Nouvelle discussion'
        Update-AccueilChat
        $c.Ui.CStarter.Visibility = 'Visible'
        Update-RepriseAccueil
    }
    Reset-SuiviChat $(if ($mode -eq 'id') { $id } else { '' })
    Set-ChatEtat '' 'Gris'   # rien n'est lancé tant qu'on n'écrit pas (Start-PreparationAuto)
    $c.PoseBrouillon = $false; Restore-BrouillonChat
    Update-RailChat
    Update-ChatSous
    Update-ChoixChat
    $c.Ui.CSaisie.Focus() | Out-Null
}
function Test-ChatActif { return [bool]($script:Chat -and (($script:Chat.Proc -and -not $script:Chat.Proc.HasExited) -or $script:Chat.Prep)) }
function Test-ChatOccupe { return [bool]($script:Chat -and $script:Chat.Occupe) }

function Set-EnteteChat($win) {
    $small = $win.ActualWidth -lt 800
    foreach ($k in 'CProjetNom','CModeleNom') { $win.FindName($k).MaxWidth = if ($small) { 96 } else { 170 } }
    $win.FindName('CJaugeContexte').Visibility = if ($small) { 'Collapsed' } else { 'Visible' }
    $win.FindName('CSaisie').MaxHeight=[Math]::Max(64.0,[Math]::Min(210.0,$win.ActualHeight*0.21))
}
function Start-MiniAgentsHub {
    foreach ($open in @(Get-Process -Name pythonw -ErrorAction SilentlyContinue)) {
        if ($open.MainWindowTitle -eq 'Mini-agents CPU   ·   HUB IA') {
            [void][QwenUi.Natif]::ShowWindow($open.MainWindowHandle,9)
            [void][QwenUi.Natif]::SetForegroundWindow($open.MainWindowHandle)
            return
        }
    }
    $py = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe'
    if (-not (Test-Path -LiteralPath $py)) { $py = Get-Pythonw }
    $panel = Join-Path $Ici 'code-mode\panneau.py'
    try {
        if (-not $py) { throw 'Python avec Tk est requis pour les mini-agents.' }
        Start-Process -FilePath $py -ArgumentList "-I -S -B `"$panel`"" -WorkingDirectory $Ici
    } catch { Show-Toast $_.Exception.Message 'Rouge' }
}


function New-FilChat {
    if ($script:Chat.Timer) { Close-FilChat }   # une seule discussion ouverte à la fois
    $w = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs($ChatXamlTexte.Replace('__STYLES__', $StylesXaml)))
    $ui = @{}
    foreach ($n in 'CDot', 'CEtat', 'CTrace', 'CLecture', 'CTableau', 'CTabModele', 'CTabPoint', 'CTabEtat', 'CTabMemoireNom', 'CTabMemoire', 'CTabJauge', 'CTabVitesse', 'CTabVitesseNote', 'CCarte', 'CMissions', 'CMissionsListe', 'CFile', 'CReprise', 'CRepTitre', 'CRepSous', 'CRepTrace', 'CExporter', 'CRevenir', 'CVersions', 'CRelire', 'CRelireClaude', 'CRelireAuto', 'CTitre', 'CSous', 'CContexte', 'CJaugeContexte', 'CMesure', 'CAjouter', 'CProjet', 'CProjetNom', 'CPerm', 'CPermNom', 'CModele', 'CModeleNom', 'CMenuChoix', 'CChoix', 'CDefil', 'CFil', 'CStop', 'CEnvoyer', 'CRapide', 'CSaisie', 'CAide', 'CImages') { $ui[$n] = $w.FindName($n) }
    Use-FilDiscussion $ui
    $script:Chat = @{ Vue = $w; Ui = $ui; Outils = @{}; Blocs = @{}; Attente = @(); EtapesEnCours = @(); Aide = $ui.CAide.Text; EnAttente = $false; Pulse = ''; ABas = $true; Images = @(); Fichiers = @() }
    Initialize-LectureChat $w $ui
    Initialize-SuiviChat $w
    Register-MenuHub $w.FindName('CPlus') $w.FindName('CMenu')
    $w.FindName('CFin').Add_Click({
        if (!(Confirm-FinChat 'Terminer cette session')) { return }
        Close-FilChat
        Select-PageHub 'claude'
    })
    # suit le bas de la conversation tant que l'utilisateur y est ; s'il remonte, on ne le derange plus
    $ui.CDefil.Add_ScrollChanged({ param($s, $ev)
        if ($ev.ExtentHeightChange -eq 0) { $script:Chat.ABas = ($s.VerticalOffset -ge $s.ScrollableHeight - 40) }
        elseif ($script:Chat.ABas -and -not $s.AreAnyTouchesOver) { $s.ScrollToVerticalOffset($s.ExtentHeight) }   # jamais sous le doigt
        $script:Chat.Ui.CDown.Visibility = if (-not $script:Chat.ABas -and $s.ScrollableHeight -gt 40) { 'Visible' } else { 'Collapsed' }
    })
    $ui.CEnvoyer.Add_Click({ Send-MessageChat })
    $ui.CTutoVoir.Add_Click({ Show-Tuto })
    $ui.CCarte.Add_Click({ Show-FenetreCarte })
    $ui.CFile.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesMissions) })
    $ui.CReprise.Add_Click({ param($s) Open-Discussion $s.Tag[0] $s.Tag[1] })
    $ui.CTutoNon.Add_Click({ Set-TutoVu; Show-Toast 'Le tuto reste dans les Réglages.' 'Bleu' })
    $ui.CRapide.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesRapide) })
    Update-RapideChat
    $ui.CSaisie.Add_TextChanged({
        $c = $script:Chat
        if (!$c) { return }
        $brouillon = $c.Ui.CSaisie.Text.Length -gt 0
        if ($brouillon -and -not $c.PoseBrouillon) { Start-PreparationAuto }
        if ($c.Brouillon -ne $brouillon) { $c.Brouillon = $brouillon; Update-RailChat }
    })
    $w.Add_SizeChanged({ param($s) Set-EnteteChat $s })
    $w.FindName('CRenommer').Add_Click({ $c = $script:Chat; if ($c.SessionId) { Show-RenommerDiscussion $c.SessionId $c.Ui.CTitre.Text } else { Show-Toast 'Envoie un premier message : la discussion aura alors un titre à changer.' 'Jaune' } })
    $w.FindName('CEpingler').Add_Click({ $c = $script:Chat; if ($c.SessionId) { Switch-Epingle $c.SessionId } else { Show-Toast 'Envoie un premier message avant d''épingler cette discussion.' 'Jaune' } })
    $w.FindName('CMenu').Add_Opened({ $script:Chat.Vue.FindName('CEpingler').Content = $(if (Test-Epingle ([string]$script:Chat.SessionId)) { 'Ne plus épingler' } else { 'Épingler en haut' }) })
    $w.FindName('CMemoireProjet').Add_Click({Show-AtelierChat 'memory'})
    if (-not $AgentsPresents) { $w.FindName('CMiniAgents').Visibility = 'Collapsed' }
    $w.FindName('CMiniAgents').Add_Click({ Show-Hub; Select-PageHub 'agents' })
    $w.FindName('CApercu').Add_Click({Show-AtelierChat 'preview'})
    $w.FindName('CTache').Add_Click({
        if (-not $script:Chat.Commence) { Show-Toast 'Envoie un premier message : la tâche sera liée à cette discussion.' 'Jaune'; return }
        Select-PageHub 'suivi' -route ("suivi/active/ajouter/" + [Uri]::EscapeDataString([string]$script:Chat.SessionId))
    })
    $ui.CAjouter.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesAjout) })
    $ui.CProjet.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesProjet) })
    $ui.CPerm.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesPermission) })
    $ui.CModele.Add_Click({ param($s) Open-MenuChoix $s @(Get-LignesModele) })
    $ui.CMenuChoix.Add_Closed({ $script:MenusFermes['CMenuChoix'] = [Environment]::TickCount })
    $ui.CMenuChoix.Child.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { $ev.Handled = $true; $script:Chat.Ui.CMenuChoix.IsOpen = $false; [void]$script:Chat.Ui.CSaisie.Focus() } })
    $ui.CStop.Add_Click({ Stop-ReponseChat })
    $ui.CSaisie.Add_PreviewKeyDown({ param($s, $ev)
        if ($script:Chat.EnAttente) { return }
        if ($ev.Key -eq 'Return' -and [Windows.Input.Keyboard]::Modifiers -eq 'None') { $ev.Handled = $true; Send-MessageChat }
        elseif ($ev.Key -eq 'V' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and (Add-ImagePressePapiers)) { $ev.Handled = $true } })
    $ui.CExporter.Add_Click({ Export-ConversationChat })
    $ui.CVersions.Add_Click({ Show-VersionsProjet ([string]$script:Chat.Dossier) })
    $ui.CRelire.Add_Click({ Start-RelectureChat })
    $ui.CRelireClaude.Add_Click({ Start-RelectureChat -Claude })
    $ui.CRevenir.Add_Click({ Restore-PhotoChat })
    $ui.CRelireAuto.IsChecked = [bool]$HP.relecture
    $ui.CRelireAuto.Add_Click({ $script:HP.relecture = [bool]$script:Chat.Ui.CRelireAuto.IsChecked; Save-HubPrefs })
    $w.Add_PreviewKeyDown({ param($s, $ev)
        if ($ev.Key -eq 'End' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and -not $script:Chat.Ui.CSaisie.IsKeyboardFocusWithin) { $ev.Handled=$true; $script:Chat.ABas=$true; $script:Chat.Ui.CDefil.ScrollToEnd() }
        elseif ($ev.Key -eq 'Escape' -and $script:Chat.Ui.CFindBox.Visibility -eq 'Visible') { $ev.Handled=$true; Set-RechercheFil $false }
        elseif ($ev.Key -eq 'Escape') { $ev.Handled = $true; Stop-ReponseChat } })
    # glisser des fichiers : joints au message (un dossier : son chemin dans la saisie)
    $w.Add_DragOver({ param($s, $ev) $ev.Effects = $(if ($ev.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }); $ev.Handled = $true })
    $w.Add_Drop({ param($s, $ev)
        if ($script:Chat.EnAttente) { $ev.Handled = $true; return }
        $f = @($ev.Data.GetData([Windows.DataFormats]::FileDrop)); if (-not $f.Count) { return }
        Add-FichiersChat $f
        [void]$script:Chat.Ui.CSaisie.Focus() })
    $script:Ui.ChatHost.Content = $w
    $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds(80)
    $t.Add_Tick({ try { Step-Chat } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) chat : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } })
    $script:Chat.Timer = $t
    $t.Start()
}

# Masquer la vue ne touche ni au processus ni à la lecture de ses événements.
function Close-FilChat([switch]$Attendre) {
    $c = $script:Chat
    if (!$c) { return }
    $c.Timer.Stop()
    $c.ArretVoulu = $true
    Complete-Mission 'arretee' 'Interrompue : la discussion a été fermée.'
    [void](Save-BrouillonChat)
    Stop-ClaudeChat
    if ($Attendre -and (Test-FermetureChat)) { [void]$script:FermetureChat.Wait(4000) }   # le Hub se ferme : ne rien laisser tourner
    Close-AtelierChat
    Close-ModifsChat
    $script:Ui.ChatHost.Content = $null
    $script:Ui.ChatHost.Visibility = 'Collapsed'
    $script:Chat = $null
    $script:SigConv = ''
    $Sync.ChatCharge = $false
    Update-RailChat
}

function Show-FilChat {
    $c = $script:Chat
    if (!$c) { Select-PageHub 'claude'; return }
    if (!$ModeTest -and (!$script:Win.IsActive -or !$script:Win.IsVisible -or $script:Win.WindowState -eq 'Minimized')) { Show-Hub }
    Select-PageHub 'claude'
    Update-BlocsChat
    if ($c.ABas) { $c.Ui.CDefil.ScrollToEnd() }
    if ($c.Ui.CFindBox.Visibility -eq 'Visible') { [void]$c.Ui.CFindInput.Focus() }
    else { [void]$c.Ui.CSaisie.Focus() }
}

# Ouvre une discussion (ou une nouvelle si $id est vide) dans son projet. Rien n'est lancé : voir Start-PreparationAuto.
# Pendant que Qwen travaille, une autre discussion s'ouvre en lecture seule, sans rien interrompre ; -Ecrire : la reprendre vraiment.
function Open-Discussion([string]$dossier, [string]$id, [switch]$Ecrire) {
    if (-not (Test-Path -LiteralPath $dossier -PathType Container)) { Show-Toast "Dossier du projet introuvable : $dossier" 'Rouge'; return }
    $c = $script:Chat
    $deja = $c -and $c.Dossier -eq $dossier -and $(if ($id) { $c.SessionId -eq $id } else { -not $c.Commence })
    if (-not $deja -and $id -and -not $Ecrire -and (Test-ChatTravaille)) { Show-LectureSeule $dossier $id; return }
    if (-not $deja -and -not (Confirm-FinChat $(if ($id) { 'Changer de discussion' } else { 'Commencer une nouvelle discussion' }))) { if (-not $Ecrire) { Show-FilChat }; return }
    if ($script:P.dossiers[0] -ne $dossier) { Set-DossierActif $dossier -SansFil }
    if (-not $deja) {
        if (-not $c) { New-FilChat }
        Reset-Chat $(if ($id) { 'id' } else { 'new' }) $id
    }
    Show-FilChat
}
function Open-ChatQwen([string]$mode = 'new', [string]$id = '') { Open-Discussion $script:P.dossiers[0] $(if ($mode -eq 'id') { $id } else { '' }) }

# la fenêtre s'ouvre avec le curseur dans le message
$Win.Add_ContentRendered({ if ($script:Chat -and $Ui.ChatHost.IsVisible) { [void]$script:Chat.Ui.CSaisie.Focus() } })
$Win.Add_Activated({
    if ($script:Chat.NonLu -and $script:Ui.ChatHost.IsVisible) {
        $script:Chat.NonLu = $false
        Update-RailChat
    }
})
