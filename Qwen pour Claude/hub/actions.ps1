# Actions : conversations, demarrer / arreter le serveur, boutons, glisser-deposer, chat web
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- actions ----------
function Start-Console([string]$psArgs) {
    if (Get-Command wt.exe -ErrorAction SilentlyContinue) { Start-Process wt.exe -ArgumentList "-w new -p `"Qwen local`" powershell.exe $psArgs" }
    else { Start-Process powershell.exe -ArgumentList $psArgs }
}
function Start-Commande([string]$commande) {
    Start-Console "-NoProfile -ExecutionPolicy Bypass -Command `"& '$Script' $commande; Write-Host ''; Read-Host 'Entree pour fermer'`""
}

function Start-Session([string]$mode, [string]$id = '') {
    if ($mode -eq 'pick') { [void](Show-ListeConversations); return }
    if ($mode -eq 'chercher') { [void](Show-ListeConversations -Recherche); return }
    if ($mode -eq 'continue') {
        $cv = @(Get-Conversations $P.dossiers[0])
        if ($cv.Count) { $mode = 'id'; $id = $cv[0].BaseName } else { $mode = 'new' }
    }
    Save-Prefs
    Open-ChatQwen $mode $id
}
function Get-NbSessions($e) { return [int]$e.Sessions + $(if (Test-ChatActif) { 1 } else { 0 }) }

function Start-Serveur {
    $e = $Sync.Etat
    if ($e -and (Get-NbSessions $e) -gt 0 -and $e.Props) {
        if (-not (Confirm-Action "Une conversation est ouverte : le serveur va redémarrer et elle ne pourra pas répondre pendant $DelaiServeur (son cache sera perdu).`n`nRedémarrer maintenant ?")) { return }
    }
    $lab = if ($e) { $e.Labo } else { $null }
    if ($lab -and ($lab.current -or $lab.engine.running -or ($lab.tuner -and $lab.tuner.status -eq 'en cours'))) {
        $quoi = if ($lab.tuner -and $lab.tuner.status -eq 'en cours') { "réglage en cours : $($lab.tuner.model)" } elseif ($lab.current) { "test en cours : $($lab.current.model)" } else { "modèle chargé : $($lab.engine.model)" }
        if (-not (Confirm-Action "Le Labo LLM utilise la carte graphique ($quoi). Les deux se partageraient la mémoire vidéo : tout serait plus lent et le chargement de Qwen pourrait échouer.`n`nDémarrer le serveur Qwen quand même ?")) { return }
    }
    Start-ServeurHub -Redemarrer:(Test-ServeurRalenti $e)
    Show-Toast "Démarrage du serveur : $($Modeles[$P.modele].nom), contexte $($Contextes[[string]$P.contexte].court) ($DelaiServeur)." 'Bleu'
}
function Start-ServeurHub([switch]$Redemarrer) {
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action Server -Modele $($P.modele) -ReflexionMax $($P.reflexion) -Effort normal -Contexte $($P.contexte) -CacheExperts -1 -AppliquerReglages"
    if ($Redemarrer) { $a += ' -Redemarrer' }
    $script:ArretVouluA = Get-Date
    $pr = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $DemarrageLog
    [IO.File]::WriteAllText($DemarrageEtat, [string]$pr.Id)
}

function Stop-Serveur([switch]$Silencieux, [switch]$Attendre) {
    $e = $Sync.Etat
    $script:ArretVouluA = Get-Date
    if ($e.Owner -and $e.OwnerName -ne 'llama-server') { Show-Toast "Le port 8080 est occupe par '$($e.OwnerName)', pas par le serveur Qwen : rien n'est arrêté." 'Rouge'; return }
    $msg = @()
    if ((Get-NbSessions $e) -gt 0) { $msg += 'Une conversation est ouverte : Qwen ne pourra plus y répondre.' }
    if ($e.Owner -and -not $e.AnotreScript) { $msg += "Ce serveur a été lancé par un autre programme (l'Atelier ?) : l'arreter le coupe aussi." }
    if ($e.Desktop) { $msg += 'Claude Desktop est branché sur Qwen : il ne répondra plus.' }
    if ($msg.Count -and -not $Silencieux -and -not (Confirm-Action (($msg -join "`n") + "`n`nArrêter le serveur Qwen ?"))) { return }
    # serveur du hub en marche : qwen-claude.ps1 garde d'abord la conversation sur disque (~6 s a 135k jetons),
    # en arriere-plan pour ne pas figer la fenetre, puis l'arrete (voir Save-SlotAvantArret)
    if ($e.AnotreScript -and $e.Props) {
        $pr = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action Stop" -WindowStyle Hidden -PassThru
        if ($Attendre) { [void]$pr.WaitForExit(240000) }
        if (-not $Silencieux) { Show-Toast 'Arrêt du serveur Qwen : la conversation est gardée sur disque, puis carte graphique et RAM libérées.' 'Vert' }
        return
    }
    if (Test-Path $DemarrageEtat) {
        $id = 0; [void][int]::TryParse([string](Get-Content $DemarrageEtat -TotalCount 1), [ref]$id)
        $pp = if ($id) { Get-Process -Id $id -ErrorAction SilentlyContinue } else { $null }
        if ($pp -and $pp.ProcessName -eq 'powershell') { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        Remove-Item $DemarrageEtat -Force -ErrorAction SilentlyContinue
    }
    # le serveur du port 8080, et un llama-server de ce lanceur encore en chargement (pas encore a l'ecoute)
    $ids = @()
    if ($e.Owner) { $ids += $e.Owner }
    $ids += @(Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" | Where-Object { $_.CommandLine -match '--port\s+8080(\s|$)' } | ForEach-Object { [int]$_.ProcessId })
    foreach ($id in @($ids | Select-Object -Unique)) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
    Remove-Item $SrvState -Force -ErrorAction SilentlyContinue
    if (-not $Silencieux) { Show-Toast 'Serveur Qwen arrêté : carte graphique et RAM libérées.' 'Vert' }
}

$Ui.BtnNouvelle.Add_Click({ Start-Session 'new' })
$Ui.BtnListe.Add_Click({ Start-Session 'pick' })
$Ui.BtnDemarrer.Add_Click({ Start-Serveur })
$Ui.BtnArreter.Add_Click({ Stop-Serveur })
$Ui.BtnEtat.Add_Click({ Start-Cache "-File `"$Script`" -Action Etat" { param($t, $code) Show-Texte 'Serveur Qwen : détails' $t } 'Lecture de l''état…' })
function Select-DossierProjet {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Dossier du projet pour Claude Code (Qwen)'
    $dlg.SelectedPath = $P.dossiers[0]; $dlg.ShowNewFolderButton = $true
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.SelectedPath }
}
$Ui.BtnParcourir.Add_Click({ $d = Select-DossierProjet; if ($d) { Set-DossierActif $d } })
$Ui.BtnBureau.Add_Click({ Set-DossierActif ([Environment]::GetFolderPath('Desktop')) })
$Ui.BtnExplorer.Add_Click({ Start-Process explorer.exe "`"$($P.dossiers[0])`"" })
$Ui.BtnConsignes.Add_Click({
    if (-not (Test-Path $ConsignesFile) -and (Test-Path $ConsignesModele)) { Copy-Item $ConsignesModele $ConsignesFile }
    if (-not (Test-Path $ConsignesFile)) { [IO.File]::WriteAllText($ConsignesFile, '') }
    Start-Process notepad.exe -ArgumentList "`"$ConsignesFile`""
    Show-Toast 'Consignes ouvertes dans le Bloc-notes : elles valent pour toutes les prochaines conversations.'
})
$Ui.BtnBanc.Add_Click({
    if (-not (Confirm-Action "Le banc mesure les vitesses à 128k / 256k / 512k (~1 h) et a besoin de la carte graphique libre : arrêtez d'abord le serveur Qwen.`n`nLancer le banc ?")) { return }
    Start-Cache "-File `"$Banc`"" { param($t, $code) Send-Notif 'Banc de vitesse terminé' 'Résultats dans bench-resultats.txt (dossier Qwen pour Claude).'; Show-Texte 'Banc de vitesse' $t } 'Banc de vitesse lancé en arrière-plan (~1 h) : une notification préviendra à la fin.'
})
$Ui.BtnDesktop.Add_Click({
    if ($Sync.Etat.Desktop) {
        if (-not (Confirm-Action "Claude Desktop va être rebranché sur le compte Anthropic puis redémarré (les sessions en cours dans Claude Desktop seront interrompues). Le serveur Qwen continue de tourner.`n`nContinuer ?")) { return }
        Start-Cache "-File `"$Script`" -Action Disconnect" { param($t, $code) if ($code -eq 0) { Show-Toast 'Claude Desktop rebranché sur le compte Anthropic.' 'Vert' } else { Show-Texte 'Claude Desktop' $t } } 'Rebranchement de Claude Desktop…'
    } else {
        if (-not (Confirm-Action "Claude Desktop va utiliser Qwen local au lieu du compte Anthropic, avec le mode léger (outils réduits), puis redémarrer (les sessions en cours dans Claude Desktop seront interrompues).`n`nContinuer ?")) { return }
        Start-Cache "-File `"$Script`" -Action Connect -Modele $($P.modele)" { param($t, $code) if ($code -eq 0) { Show-Toast "Claude Desktop branché sur Qwen. Sur son écran de connexion, choisir le serveur (Gateway), pas la connexion Anthropic." 'Vert' } else { Show-Texte 'Claude Desktop' $t } } 'Branchement de Claude Desktop sur Qwen (démarrage du serveur si besoin)…'
    }
})

# glisser-deposer d'un dossier
$Win.Add_DragOver({ param($s, $ev)
    $ev.Effects = if ($ev.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }; $ev.Handled = $true })
$Win.Add_Drop({ param($s, $ev)
    $f = @($ev.Data.GetData([Windows.DataFormats]::FileDrop))[0]
    if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) { $f = Split-Path $f -Parent }
    if ($f) { Set-DossierActif $f; Show-Toast "Projet : $f" 'Vert' } })


# ---------- chat web de llama.cpp ----------
function Open-Chat {
    if ($Sync.Etat -and $Sync.Etat.Props) { Start-Process $UrlChat; Show-Toast 'Chat ouvert dans le navigateur (le même serveur que Claude Code : une seule réponse à la fois).' }
    else { Show-Toast "Le serveur Qwen n'est pas démarré : Démarrer (onglet Serveur Qwen), puis réessaie." 'Jaune' }
}
$Ui.BtnChat.Add_Click({ Open-Chat })


# Le bouton lit l'état du moteur (voix.ps1) à l'ouverture et à chaque clic : « Assistant vocal », « Installer » ou « Réparer ».
function Update-BoutonVoix {
    $Ui.IndiceVocalLocal.Text = Get-LibelleVoix (Get-EtatVoix (Join-Path $Ici 'voix') (Join-Path $Ici '..\Données\AssistantVocal'))
}
$Ui.BtnVocalLocal.Add_Click({
    $voixDir = Join-Path $Ici 'voix'
    $baseVoix = Join-Path $Ici '..\Données\AssistantVocal'
    if ((Get-EtatVoix $voixDir $baseVoix) -eq 'pret') {
        try {
            [void](Start-Process -FilePath (Join-Path $baseVoix 'runtime\pythonw.exe') -WorkingDirectory $voixDir -ArgumentList 'assistant.py' -WindowStyle Hidden -ErrorAction Stop)
            Show-Toast 'Assistant vocal local en cours de chargement…'
        } catch { Show-Toast "Voix locale indisponible. Voir voix\README.md. $($_.Exception.Message)" 'Jaune' }
    } else {
        try {
            switch (Start-InstallationVoix $voixDir $baseVoix (Get-ModeVoix $Machine)) {
                'lance' { Show-Toast "Installation de la voix ouverte dans une fenêtre. Le bouton affichera l'état mis à jour à la prochaine ouverture." }
                'en-cours' { Show-Toast 'Installation de la voix déjà en cours dans sa fenêtre.' 'Jaune' }
            }
        } catch { Show-Toast "Installation de la voix impossible : $($_.Exception.Message)" 'Rouge' }
    }
    Update-BoutonVoix
})
Update-BoutonVoix
. (Join-Path $HubDir 'mise-a-jour.ps1')
