# Onglet Labo LLM : etat, actions, reglage pour le serveur, acces telephone
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- onglet Labo LLM ----------
$script:LaboLanceA = [datetime]::MinValue; $script:SigLabo = ''; $script:LaboRunPrec = $null
function Get-Pythonw {
    # Python embarque par l'installateur du hub (Donnees\Python), sinon un Python installe
    foreach ($c in @((Join-Path $DonneesDir 'Python\pythonw.exe'), (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe'), (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\pythonw.exe'))) {
        if (Test-Path $c) { return $c }
    }
    $g = Get-Command pythonw.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*WindowsApps*' } | Select-Object -First 1
    if ($g) { return $g.Source }
    return $null
}
# Tous les raccourcis utilisent le même onglet et la même instance du Labo.
function Start-Labo([string]$page = '', [switch]$Fond, [switch]$Externe) {
    if (-not $Fond -and -not $Externe) {
        if (-not $Win.IsVisible -or $Win.WindowState -eq 'Minimized') { Show-Hub }
        Select-PageHub 'labo' -route $page
        return
    }
    if (-not (Test-Path $LaboScript)) { Show-Toast "Labo LLM introuvable : $LaboScript" 'Rouge'; return }
    $py = Get-Pythonw
    if (-not $py) { Show-Toast 'Python 3 (pythonw.exe) introuvable : le Labo LLM en a besoin.' 'Rouge'; return }
    $a = "`"$LaboScript`"" + $(if ($Fond) { ' --serveur' } elseif ($page) { " --page $page" } else { '' })
    Start-Process -FilePath $py -ArgumentList $a -WorkingDirectory $LaboDir
    $script:LaboLanceA = Get-Date
    if (-not $Fond -and -not ($Sync.Etat -and $Sync.Etat.Labo)) { Show-Toast 'Ouverture du Labo LLM…' 'Cyan' }
    $script:SigLabo = ''
}
# onglet affiche et Labo arrete : le demarrer sans fenetre pour montrer classement et campagnes
$LaboReglages = Join-Path $LaboDonnees 'reglages.json'
$script:LaboReglagesCache = @(0, $null)
function Get-LaboReglages {
    if (-not (Test-Path -LiteralPath $LaboReglages)) { return $null }
    $m = (Get-Item -LiteralPath $LaboReglages).LastWriteTimeUtc.Ticks
    if ($script:LaboReglagesCache[0] -ne $m) {
        # lu pendant que le Labo le remplace : on garde l'ancienne valeur et on relira au prochain tour
        try { $script:LaboReglagesCache = @($m, ([IO.File]::ReadAllText($LaboReglages) | ConvertFrom-Json)) } catch {}
    }
    return $script:LaboReglagesCache[1]
}
function Test-LaboDistant { $r = Get-LaboReglages; return [bool]($r -and $r.remote_enabled) }

# une action pour le Labo qui attend qu'il ait demarre (le hub le lance sans fenetre)
$script:LaboEnAttente = $null
function Get-ErreurLabo($err) {
    try { $m = ($err.ErrorDetails.Message | ConvertFrom-Json).error; if ($m) { return [string]$m } } catch {}
    return $err.Exception.Message
}
function Send-ActionLabo([string]$chemin, $corps, [scriptblock]$ok, [string]$attente) {
    if ($Sync.Etat -and $Sync.Etat.Labo) {
        try { & $ok (Invoke-Labo $chemin $corps) } catch { Show-Toast "Labo LLM : $(Get-ErreurLabo $_)" 'Rouge' }
        return
    }
    if (-not (Test-Path $LaboScript)) { Show-Toast "Labo LLM introuvable : $LaboScript" 'Rouge'; return }
    $script:LaboEnAttente = @{ chemin = $chemin; corps = $corps; ok = $ok; quand = Get-Date }
    Start-LaboFond
    Show-Toast $attente 'Cyan'
}
function Step-ActionLabo {
    $a = $script:LaboEnAttente
    if (-not $a) { return }
    if ($Sync.Etat -and $Sync.Etat.Labo) {
        $script:LaboEnAttente = $null
        try { & $a.ok (Invoke-Labo $a.chemin $a.corps) } catch { Show-Toast "Labo LLM : $(Get-ErreurLabo $_)" 'Rouge' }
    } elseif (((Get-Date) - $a.quand).TotalSeconds -gt 60) {
        $script:LaboEnAttente = $null
        Show-Toast 'Le Labo LLM n''a pas démarré (60 s) : action abandonnée.' 'Rouge'
    }
}

# ---------- reglage d'un modele pour le serveur Qwen (fait par le Labo, sur son port de test) ----------
function Start-ReglageServeur([string]$cle, [string]$fichier) {
    $e = $Sync.Etat
    $tu = if ($e -and $e.Labo) { $e.Labo.tuner } else { $null }
    if ($tu -and $tu.status -eq 'en cours') { Show-Toast "Un réglage est déjà en cours : $($tu.model)." 'Jaune'; return }
    $ctx = [int]$P.contexte; $court = $Contextes[[string]$ctx].court
    $srv = $e -and $e.Owner -and $e.OwnerName -eq 'llama-server'
    $msg = "Régler $($Modeles[$cle].nom) pour le serveur Qwen, au contexte $court (celui de l'onglet Serveur Qwen) ?`n`n" +
           "Le Labo LLM charge le modèle plusieurs fois avec différentes répartitions entre la carte graphique et le processeur, mesure les vitesses et garde la plus rapide. " +
           "Compter 1 à 2 minutes par essai pour un gros modèle (5 à 8 essais), quelques secondes pour un petit."
    if ($srv) {
        $msg += "`n`nLe serveur Qwen sera arrêté pendant le réglage (il occupe la carte graphique)."
        if ((Get-NbSessions $e) -gt 0) { $msg += " Une conversation est ouverte : elle ne pourra plus répondre jusqu'au redémarrage du serveur." }
    }
    if (-not (Confirm-Action $msg 'Régler pour le serveur')) { return }
    if ($srv) { $script:ArretVouluA = Get-Date }
    Send-ActionLabo 'server/tune' @{ key = $fichier; ctx = $ctx; stop_hub = [bool]$srv } {
        param($r) Show-Toast "Réglage lancé : $($r.model) à $(Format-K $r.ctx). Suivi ci-dessous et dans l'onglet Labo LLM." 'Vert'
    } 'Démarrage du Labo LLM, puis lancement du réglage…'
}
function Update-ReglageBox($e) {
    $tu = if ($e -and $e.Labo) { $e.Labo.tuner } else { $null }
    $fini = if ($tu -and $tu.finished) { ((Get-Date) - (Get-DateUnix $tu.finished)).TotalMinutes } else { 0 }
    if (-not $tu -or ($tu.status -ne 'en cours' -and $fini -gt 10)) { $Ui.ReglageBox.Visibility = 'Collapsed'; return }
    $Ui.ReglageBox.Visibility = 'Visible'
    $court = $Contextes[[string]$tu.ctx].court
    if ($tu.status -eq 'en cours') {
        $Ui.ReglageTitre.Text = "Réglage pour le serveur : $($tu.model) · $court"; $Ui.ReglageTitre.Foreground = Get-Brosse $Couleurs.Cyan
        $ess = @($tu.trials | Where-Object { $_.ok } | ForEach-Object { '{0} : {1:N0} tok/s' -f $_.label, [double]$_.tg })
        $Ui.ReglageSous.Text = "$($tu.phase)  ·  $($tu.done) / $($tu.total) essais" + $(if ($ess.Count) { "`nMeilleur jusqu'ici : " + (@($tu.trials | Where-Object { $_.ok -and -not $_.overflow } | Sort-Object { [double]$_.tg } -Descending)[0] | ForEach-Object { '{0} ({1:N0} tok/s)' -f $_.label, [double]$_.tg }) } else { '' })
        $Ui.ReglageBar.Visibility = 'Visible'; Set-Barre $Ui.ReglageBar $(if ([int]$tu.total -gt 0) { [double]$tu.done / [double]$tu.total } else { 0 })
        $Ui.BtnReglageAnnuler.Visibility = 'Visible'
    } else {
        $ok = $tu.status -eq 'terminé'
        $Ui.ReglageTitre.Text = "Réglage $($tu.status) : $($tu.model) · $court"; $Ui.ReglageTitre.Foreground = Get-Brosse $(if ($ok) { $Couleurs.Vert } else { $Couleurs.Rouge })
        $Ui.ReglageSous.Text = $(if ($ok) { "Retenu : $($tu.best.libelle), ~$([Math]::Round([double]$tu.best.tg)) tok/s en écriture. Le serveur Qwen l'utilisera à son prochain démarrage avec ce modèle et ce contexte." } else { [string]$tu.error })
        $Ui.ReglageBar.Visibility = 'Collapsed'; $Ui.BtnReglageAnnuler.Visibility = 'Collapsed'
    }
}

# ---------- acces au Labo depuis le telephone ----------
$script:LaboTelSig = ''
function Update-LaboTel($e) {
    $r = Get-LaboReglages
    $on = [bool]($r -and $r.remote_enabled)
    $rl = if ($e -and $e.Labo) { $e.Labo.remote } else { $null }
    if (-not $script:LaboEnAttente -and $Ui.CbLaboTel.IsChecked -ne $on) { $Ui.CbLaboTel.IsChecked = $on }
    $etat = if (-not $on) { 'Suivre et lancer les tests du Labo depuis l''iPhone, sans Bureau à distance. Seuls vos appareils Tailscale y ont accès, avec un code.' }
            elseif ($rl -and $rl.running) { 'Ouvert. Connexion valable 30 jours ; dans Safari, Partager › Sur l''écran d''accueil, puis ouvrir HUB IA depuis son icône pour le plein écran.' }
            elseif ($rl) { "En attente : $(if ($rl.error) { $rl.error } else { 'Tailscale ne répond pas' }). Nouvel essai toutes les 30 s." }
            else { 'Démarrage du Labo LLM (sans fenêtre)…' }
    $url = if ($rl -and $rl.running) { [string]$rl.url } else { '' }
    $sig = "$on|$etat|$url|$($r.remote_code)|$($r.remote_chat)"
    if ($sig -eq $script:LaboTelSig) { return }
    $script:LaboTelSig = $sig
    $Ui.LaboTelEtat.Text = $etat
    $Ui.LaboTelInfo.Visibility = $(if ($on -and $url) { 'Visible' } else { 'Collapsed' })
    $Ui.LaboTelUrl.Text = $url
    $Ui.LaboTelCode.Text = "Code : $($r.remote_code)"
    if ($on -and $url) { Set-QrLabo ("$url/#code=$($r.remote_code)" + $(if ($r.remote_chat) { '&p=conv' } else { '' })) }
    if (-not $script:LaboEnAttente) { $Ui.CbLaboConv.IsChecked = [bool]$r.remote_chat }
}
# QR code de l'adresse avec le code d'acces apres # : l'iPhone ouvre Safari et la page de connexion du Labo se connecte
# seule. Calcule ici par labo\qr.py (le Python du Labo), sans passer par le Labo en marche ; dessine pixel par pixel.
function Get-LignesQr([string]$texte) {
    $pyw = Get-Pythonw
    if (-not $pyw) { return @() }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path (Split-Path $pyw) 'python.exe'
    $psi.Arguments = '-I -c "import sys; sys.path.insert(0, sys.argv[1]); import qr; print(chr(10).join(''''.join(''1'' if c else ''0'' for c in l) for l in qr.matrice(sys.stdin.read().strip())))" "' + (Join-Path $LaboDir 'labo') + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Write($texte); $p.StandardInput.Close()
    $sortie = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit(5000) -or $p.ExitCode -ne 0) { return @() }
    return @($sortie -split "`r?`n" | Where-Object { $_ -match '^[01]+$' })
}
function Set-QrLabo([string]$lien) {
    $l = @(); try { $l = Get-LignesQr $lien } catch {}
    $n = $l.Count
    if ($n -lt 21) { $Ui.LaboTelQrBox.Visibility = 'Collapsed'; return }
    $m = 3; $t = $n + 2 * $m
    $px = New-Object byte[] ($t * $t)
    for ($i = 0; $i -lt $px.Length; $i++) { $px[$i] = 255 }
    for ($y = 0; $y -lt $n; $y++) { $ligne = [string]$l[$y]; for ($x = 0; $x -lt $n; $x++) { if ($ligne[$x] -eq '1') { $px[($y + $m) * $t + $x + $m] = 0 } } }
    $Ui.LaboTelQr.Source = [Windows.Media.Imaging.BitmapSource]::Create($t, $t, 96, 96, [Windows.Media.PixelFormats]::Gray8, $null, $px, $t)
    $Ui.LaboTelQrBox.Visibility = 'Visible'
}
$Ui.CbLaboTel.Add_Click({
    $v = [bool]$Ui.CbLaboTel.IsChecked
    if ($v -and -not (Confirm-Action ("Ouvrir le Labo LLM au téléphone ?`n`nIl écoutera aussi sur l'adresse Tailscale de ce PC : seuls vos appareils Tailscale peuvent l'atteindre, et ils devront saisir un code d'accès. Rien n'est ouvert sur Internet ni sur le Wi-Fi.`n`n" +
            "Windows peut demander d'autoriser Python (pythonw) sur le réseau : acceptez pour les réseaux privés.`nTant que l'accès est ouvert, le Labo reste en marche en arrière-plan (le hub le démarre à son lancement).") 'Labo LLM sur le téléphone')) {
        $Ui.CbLaboTel.IsChecked = $false; return
    }
    $script:LaboTelSig = ''
    Send-ActionLabo 'settings' @{ remote_enabled = $v } {
        param($r)
        $script:LaboTelSig = ''
        if (-not $r.remote.enabled) { Show-Toast 'Accès au Labo depuis le téléphone fermé.' 'Vert' }
        elseif ($r.remote.running) { Show-Toast "Labo LLM ouvert au téléphone : $($r.remote.url)" 'Vert' }
        else { Show-Toast "Accès au Labo en attente : $($r.remote.error)" 'Jaune' }
    } 'Démarrage du Labo LLM pour changer l''accès téléphone…'
})
$Ui.CbLaboConv.Add_Click({
    $v = [bool]$Ui.CbLaboConv.IsChecked
    if ($v -and -not (Confirm-Action ("Autoriser les conversations avec Qwen depuis le téléphone ?`n`nDepuis l'iPhone, tu pourras démarrer ou reprendre une conversation (onglet « Conversations Qwen » du Labo). Qwen y travaille sur ce PC comme dans la fenêtre du hub : il lit, modifie et lance des commandes dans le projet choisi, avec les permissions réglées dans l'onglet Conversations.") 'Conversations depuis le téléphone')) {
        $Ui.CbLaboConv.IsChecked = $false; return
    }
    $script:LaboTelSig = ''
    Send-ActionLabo 'settings' @{ remote_chat = $v } { param($r) $script:LaboTelSig = ''; Show-Toast $(if ($v) { 'Conversations avec Qwen autorisées depuis le téléphone.' } else { 'Conversations depuis le téléphone coupées.' }) 'Vert' } 'Démarrage du Labo LLM…'
})
$Ui.BtnLaboTelCopier.Add_Click({ if ($Ui.LaboTelUrl.Text) { [Windows.Clipboard]::SetText($Ui.LaboTelUrl.Text); Show-Toast 'Adresse copiée.' 'Vert' } })
$Ui.BtnLaboTelCode.Add_Click({
    if (-not (Confirm-Action 'Changer le code d''accès ? Les téléphones déjà connectés devront saisir le nouveau.')) { return }
    Send-ActionLabo 'remote/code' @{} { param($r) $script:LaboTelSig = ''; Show-Toast "Nouveau code : $($r.code)" 'Vert' } 'Démarrage du Labo LLM…'
})
$Ui.BtnReglageAnnuler.Add_Click({
    if (-not (Confirm-Action 'Annuler le réglage en cours ? Le serveur Qwen, s''il a été arrêté, reste arrêté (Démarrer dans l''onglet Serveur Qwen).')) { return }
    try { [void](Invoke-Labo 'server/tune/cancel'); Show-Toast 'Réglage annulé.' 'Vert' } catch { Show-Toast "Le Labo ne répond pas : $(Get-ErreurLabo $_)" 'Rouge' }
})
$script:LaboDistantLance = $false
function Start-LaboDistant {
    # une seule fois par session du hub : si l'utilisateur quitte le Labo ensuite, il n'est pas relance dans son dos
    if ($script:LaboDistantLance -or -not $Sync.Etat) { return }
    $script:LaboDistantLance = $true
    if (-not $Sync.Etat.Labo -and (Test-LaboDistant)) { Start-LaboFond }
}
function Start-LaboFond {
    if ($ModeTest -or ($Sync.Etat -and $Sync.Etat.Labo)) { return }
    if (((Get-Date) - $script:LaboLanceA).TotalSeconds -lt 20) { return }
    if (Test-Path $LaboScript) { Start-Labo -Fond }
}
function Invoke-Labo([string]$chemin, $corps = @{}) {
    $json = [Text.Encoding]::UTF8.GetBytes(($corps | ConvertTo-Json -Compress))
    return Invoke-RestMethod "$LaboUrl/api/$chemin" -Method Post -Body $json -ContentType 'application/json; charset=utf-8' -TimeoutSec 8
}
function Format-Duree([double]$sec) {
    if ($sec -ge 3600) { return '{0} h {1:00}' -f [Math]::Floor($sec / 3600), [Math]::Floor(($sec % 3600) / 60) }
    if ($sec -ge 60) { return '{0} min' -f [Math]::Ceiling($sec / 60) }
    return '{0} s' -f [Math]::Max(1, [Math]::Round($sec))
}
function Get-DateUnix($t) { if (-not $t) { return $null }; return [DateTimeOffset]::FromUnixTimeMilliseconds([long]([double]$t * 1000)).LocalDateTime }
function Get-CouleurScore($sc) {
    if ($null -eq $sc) { return $Couleurs.Gris }
    if ([double]$sc -ge 80) { return $Couleurs.Vert }
    if ([double]$sc -ge 55) { return $Couleurs.Jaune }
    return $Couleurs.Rouge
}
function New-Texte([string]$texte, [string]$couleur = '#E9EDF0', [double]$taille = 13, [string]$poids = 'Normal') {
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.Foreground = Get-Brosse $couleur; $t.FontSize = $taille; $t.FontWeight = $poids
    $t.TextTrimming = 'CharacterEllipsis'; $t.VerticalAlignment = 'Center'
    return $t
}
function New-LigneLabo([string]$titre, [string]$sous, [string]$droite, [string]$couleurDroite, [string]$droite2, [string]$page, [string]$bulle) {
    $b = New-Object Windows.Controls.Button; $b.Style = $StyleLigne; $b.Tag = $page; $b.ToolTip = $bulle
    $dp = New-Object Windows.Controls.DockPanel
    $sd = New-Object Windows.Controls.StackPanel; $sd.Margin = '12,0,0,0'; $sd.VerticalAlignment = 'Center'
    $d1 = New-Texte $droite $couleurDroite 16 'SemiBold'; $d1.HorizontalAlignment = 'Right'; [void]$sd.Children.Add($d1)
    if ($droite2) { $d2 = New-Texte $droite2 $Couleurs.Gris 11; $d2.HorizontalAlignment = 'Right'; [void]$sd.Children.Add($d2) }
    [Windows.Controls.DockPanel]::SetDock($sd, 'Right'); [void]$dp.Children.Add($sd)
    $sg = New-Object Windows.Controls.StackPanel
    [void]$sg.Children.Add((New-Texte $titre '#E9EDF0' 13 'SemiBold'))
    $t2 = New-Texte $sous $Couleurs.Gris 12; $t2.Margin = '0,2,0,0'; [void]$sg.Children.Add($t2)
    [void]$dp.Children.Add($sg)
    $b.Content = $dp
    $b.Add_Click({ param($s) Start-Labo ([string]$s.Tag) })
    return $b
}
function Add-VideLabo($panneau, [string]$texte) {
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.Foreground = Get-Brosse $Couleurs.Gris; $t.TextWrapping = 'Wrap'
    [void]$panneau.Children.Add($t)
}
function Update-Labo($e) {
    if (-not $e) { return }
    $l = $e.Labo
    $demarre = ((Get-Date) - $script:LaboLanceA).TotalSeconds -lt 15
    # carte principale
    if ($l) {
        $occupe = [bool]($l.current -or $l.queue)
        if ($l.window) {
            $Ui.LabTitre.Text = 'Ouvert'; $Ui.LabTitre.Foreground = Get-Brosse $Couleurs.Vert
            $Ui.BtnLabo.Content = 'Afficher le Labo'
        } else {
            $Ui.LabTitre.Text = $(if ($occupe) { 'Tests en cours, sans fenêtre' } else { 'En arrière-plan' }); $Ui.LabTitre.Foreground = Get-Brosse $Couleurs.Cyan
            $Ui.BtnLabo.Content = 'Ouvrir le Labo'
        }
        $mins = [double]$l.auto_quit_minutes
        $Ui.LabSous.Text = "Version $($l.version)  ·  $($l.local_models) modèle$(if ($l.local_models -gt 1) { 's' }) sur le disque  ·  $($l.runs) campagne$(if ($l.runs -gt 1) { 's' }) de tests" +
            $(if ($l.window -or $occupe) { '' }
              elseif (Test-LaboDistant) { "`nReste en marche tant que l'accès depuis le téléphone est ouvert (onglet Applis & réglages)." }
              elseif ($mins -gt 0) { "`nSans fenêtre, il se ferme seul $mins min après avoir quitté cet onglet." } else { '' })
        $Ui.BtnLaboFermer.Visibility = 'Visible'
    } else {
        $Ui.BtnLabo.Content = 'Ouvrir le Labo'; $Ui.BtnLaboFermer.Visibility = 'Collapsed'
        if (-not (Test-Path $LaboScript)) { $Ui.LabTitre.Text = 'Introuvable'; $Ui.LabTitre.Foreground = Get-Brosse $Couleurs.Rouge; $Ui.LabSous.Text = $LaboScript }
        elseif ($demarre) { $Ui.LabTitre.Text = 'Démarrage…'; $Ui.LabTitre.Foreground = Get-Brosse $Couleurs.Jaune; $Ui.LabSous.Text = 'Lancement du serveur du Labo (port 8765).' }
        else { $Ui.LabTitre.Text = 'Fermé'; $Ui.LabTitre.Foreground = Get-Brosse $Couleurs.Texte; $Ui.LabSous.Text = 'Prêt à être ouvert.' }
    }
    # en cours
    $cur = if ($l) { $l.current } else { $null }
    if ($cur) {
        $Ui.LabCours.Text = "▶  $($cur.model)"
        $det = @("Campagne n°$($cur.run_id)", [string]$cur.phase)
        if ($cur.suite) { $det += "$($cur.suite)$(if ($cur.test) { ' — ' + $cur.test })" }
        $txt = $det -join '  ·  '
        if ([int]$cur.total -gt 0) {
            $txt += "`n$($cur.done) / $($cur.total) tests" + $(if ($cur.eta) { "  ·  reste ~$(Format-Duree ([double]$cur.eta))" } else { '' })
            $Ui.LabBar.Visibility = 'Visible'; Set-Barre $Ui.LabBar ([double]$cur.done / [double]$cur.total)
        } else { $Ui.LabBar.Visibility = 'Collapsed' }
        if ($cur.started) { $txt += "  ·  depuis $(Format-Duree ((Get-Date) - (Get-DateUnix $cur.started)).TotalSeconds)" }
        if ([int]$l.queue -gt 0) { $txt += "  ·  $($l.queue) autre$(if ($l.queue -gt 1) { 's' }) en attente" }
        $Ui.LabCoursSous.Text = $txt
        $Ui.LabCoursBoutons.Visibility = 'Visible'; $Ui.BtnLaboSuivre.Tag = 'queue'; $Ui.BtnLaboAnnuler.Content = 'Annuler les tests'; $Ui.BtnLaboAnnuler.Tag = 'tests'
    } elseif ($l -and $l.tuner -and $l.tuner.status -eq 'en cours') {
        $tu = $l.tuner
        $Ui.LabCours.Text = "🎛  Réglage pour le serveur : $($tu.model)"
        $Ui.LabCoursSous.Text = "$($tu.phase)  ·  $($tu.done) / $($tu.total) essais  ·  contexte $($Contextes[[string]$tu.ctx].court)"
        $Ui.LabBar.Visibility = 'Visible'; Set-Barre $Ui.LabBar $(if ([int]$tu.total -gt 0) { [double]$tu.done / [double]$tu.total } else { 0 })
        $Ui.LabCoursBoutons.Visibility = 'Visible'; $Ui.BtnLaboSuivre.Tag = 'local'; $Ui.BtnLaboAnnuler.Content = 'Annuler le réglage'; $Ui.BtnLaboAnnuler.Tag = 'reglage'
    } elseif ($l -and $l.engine.running) {
        $Ui.LabCours.Text = "Modèle chargé : $($l.engine.model)"; $Ui.LabBar.Visibility = 'Collapsed'
        $Ui.LabCoursSous.Text = "Bac à sable du Labo (port $($l.engine.port)) : il occupe la carte graphique tant qu'il est chargé."
        $Ui.LabCoursBoutons.Visibility = 'Visible'; $Ui.BtnLaboSuivre.Tag = 'playground'; $Ui.BtnLaboAnnuler.Content = 'Décharger le modèle'; $Ui.BtnLaboAnnuler.Tag = 'moteur'
    } else {
        $Ui.LabCours.Text = 'Aucun test en cours'; $Ui.LabBar.Visibility = 'Collapsed'; $Ui.LabCoursBoutons.Visibility = 'Collapsed'
        $Ui.LabCoursSous.Text = $(if ($l) { 'Pour en lancer : Lancer des tests (ci-dessous), ou Tester sur un modèle (onglet Modèles & disque).' } else { 'Le Labo est fermé.' })
    }
    $Ui.LabDl.Children.Clear()
    foreach ($d in @(if ($l) { $l.downloads })) {
        if (-not $d) { continue }
        $pc = if ([double]$d.total -gt 0) { [double]$d.done / [double]$d.total } else { 0 }
        $etat = if ($d.status -eq 'en cours') { '{0:P0}' -f $pc + $(if ([double]$d.speed -gt 0) { '  ·  {0:N1} Mo/s' -f ([double]$d.speed / 1MB) } else { '' }) } else { [string]$d.status }
        $t = New-Texte "⬇  $($d.name)  ·  $etat" '#C6CED4' 12; $t.Margin = '0,2,0,2'
        [void]$Ui.LabDl.Children.Add($t)
    }
    # classement et dernieres campagnes : reconstruits seulement s'ils changent
    $sig = if ($l) { (@($l.top) + @($l.recent) | ConvertTo-Json -Compress -Depth 3) + (Get-Date).ToString('HHmm') } else { 'ferme' }
    if ($sig -eq $script:SigLabo) { return }
    $script:SigLabo = $sig
    $Ui.LabTop.Children.Clear(); $Ui.LabRecents.Children.Clear()
    if (-not $l) {
        $Ui.LabTopNote.Text = ''
        Add-VideLabo $Ui.LabTop 'Le Labo est fermé : son classement s''affiche dès qu''il tourne (il démarre seul, sans fenêtre, quand cet onglet est ouvert).'
        return
    }
    $top = @($l.top | Where-Object { $_ })
    $Ui.LabTopNote.Text = $(if ($top.Count) { 'score moyen /100  ·  clic = détail' } else { '' })
    if (-not $top.Count) { Add-VideLabo $Ui.LabTop 'Aucune campagne terminée : lance des tests pour remplir le classement.' }
    $rang = 0
    foreach ($x in $top) {
        $rang++
        $sous = @(); if ($x.quant) { $sous += $x.quant }; $sous += "$($x.suites) suite$(if ($x.suites -gt 1) { 's' }) notée$(if ($x.suites -gt 1) { 's' })$(if ($x.suites -lt 3) { ' (score partiel)' })"
        if ($x.tg) { $sous += '{0:N0} jetons/s' -f [double]$x.tg }
        $sc = if ($null -ne $x.score) { '{0:N1}' -f [double]$x.score } else { '—' }
        [void]$Ui.LabTop.Children.Add((New-LigneLabo "$rang.  $($x.model_name)" ($sous -join '  ·  ') $sc (Get-CouleurScore $x.score) '' "run/$($x.run_id)" 'Ouvrir le détail dans le Labo'))
    }
    $rec = @($l.recent | Where-Object { $_ })
    if (-not $rec.Count) { Add-VideLabo $Ui.LabRecents 'Aucune campagne pour l''instant.' }
    foreach ($r in $rec) {
        $quand = Get-DateUnix $(if ($r.finished) { $r.finished } else { $r.created })
        $sous = @("n°$($r.id)", "$($r.suites) suite$(if ($r.suites -gt 1) { 's' })"); if ($r.tg) { $sous += '{0:N0} jetons/s' -f [double]$r.tg }
        $coul = switch ([string]$r.status) { 'terminé' { Get-CouleurScore $r.score } 'en cours' { $Couleurs.Violet } 'en attente' { $Couleurs.Cyan } 'erreur' { $Couleurs.Rouge } default { $Couleurs.Gris } }
        $droite = if ($r.status -eq 'terminé' -and $null -ne $r.score) { '{0:N1}' -f [double]$r.score } else { [string]$r.status }
        [void]$Ui.LabRecents.Children.Add((New-LigneLabo $r.model_name ($sous -join '  ·  ') $droite $coul $(if ($quand) { Format-Depuis $quand } else { '' }) "run/$($r.id)" 'Ouvrir cette campagne dans le Labo'))
    }
}
# notification a la fin d'une campagne (hub en zone de notification ou fenetre inactive)
function Watch-Labo($e) {
    $l = $e.Labo
    if (-not $l) { return }
    $id = if ($l.current) { [int]$l.current.run_id } else { $null }
    if ($script:LaboRunPrec -and $id -ne $script:LaboRunPrec) {
        $r = @($l.recent | Where-Object { $_ -and [int]$_.id -eq $script:LaboRunPrec })[0]
        if ($r -and -not $l.window -and -not $r.nuit) {   # tests de nuit : un seul bilan au reveil (plus bas)
            if ($r.status -eq 'terminé') { Send-Notif 'Labo LLM : tests terminés' ("{0} : score {1}/100." -f $r.model_name, $(if ($null -ne $r.score) { '{0:N1}' -f [double]$r.score } else { '—' })) }
            elseif ($r.status -eq 'erreur') { Send-Notif 'Labo LLM : campagne en erreur' "$($r.model_name) (n°$($r.id)) : détail dans le Labo." 'Warning' }
        }
    }
    $script:LaboRunPrec = $id
    # tests de nuit : bilan au reveil (une fois), et serveur Qwen relance s'il avait ete arrete pour eux
    $b = if ($l.nuit) { $l.nuit.bilan } else { $null }
    if ($b -and $script:NuitVue -ne [string]$b.fini) {
        $script:NuitVue = [string]$b.fini
        $runs = @($b.runs | Where-Object { $_ })
        $ok = @($runs | Where-Object { $_.status -eq 'terminé' })
        $meilleur = @($ok | Where-Object { $null -ne $_.score } | Sort-Object { [double]$_.score } -Descending)[0]
        $txt = "$($ok.Count)/$($runs.Count) exécution$(if ($runs.Count -gt 1) { 's' }) terminée$(if ($ok.Count -gt 1) { 's' })" +
               $(if ($meilleur) { (", meilleure : {0} ({1:N1}/100)" -f $meilleur.model, [double]$meilleur.score) } else { '' }) +
               $(if ($b.reste) { ", $($b.reste) pour la nuit prochaine" } else { '' }) + '.'
        $relance = $b.hub_arrete -and $script:EtatPrec -eq 'arrete' -and -not $l.current -and $HP.relance
        if ($relance) { $txt += ' Serveur Qwen relancé.' }
        Send-Notif 'Labo LLM : tests de la nuit' $txt $(if ($ok.Count -lt $runs.Count) { 'Warning' } else { 'Info' })
        try { [void](Invoke-Labo 'nuit/vu') } catch {}
        if ($relance) { Start-Serveur }
    }
    # telechargements finis (le Labo garde ceux de la derniere demi-heure) : notifies une fois, pas ceux d'avant le hub
    $premier = $null -eq $script:LaboDlVus
    if ($premier) { $script:LaboDlVus = @{} }
    foreach ($d in @($l.dl_done)) {
        if (-not $d -or $script:LaboDlVus.ContainsKey([string]$d.id)) { continue }
        $script:LaboDlVus[[string]$d.id] = $true
        if ($premier -or $l.window) { continue }
        if ($d.status -eq 'terminé') { Send-Notif 'Labo LLM : téléchargement terminé' "$($d.name) est installé : Tester ou Utiliser (onglet Modèles & disque)." }
        else { Send-Notif 'Labo LLM : téléchargement en erreur' "$($d.name) : détail dans le Labo (Téléchargements)." 'Warning' }
    }
    $tu = $l.tuner
    $st = if ($tu) { [string]$tu.status } else { '' }
    if ($script:LaboTunerPrec -eq 'en cours' -and $st -and $st -ne 'en cours' -and -not $l.window) {
        if ($st -eq 'terminé') { Send-Notif 'Labo LLM : réglage du serveur terminé' "$($tu.model) : $($tu.best.libelle) (~$([Math]::Round([double]$tu.best.tg)) tok/s)." }
        else { Send-Notif "Labo LLM : réglage du serveur $st" "$($tu.model) : $($tu.error)" 'Warning' }
    }
    if ($script:LaboTunerPrec -eq 'en cours' -and $st -ne 'en cours') { Update-Modeles; Update-Reglages }
    $script:LaboTunerPrec = $st
}
$script:LaboDlVus = $null; $script:LaboTunerPrec = ''; $script:NuitVue = ''
$Raccourcis = @(
    @($Ui.LabRacTrouver, 'catalog', 'Catalogue Hugging Face', $true), @($Ui.LabRacTrouver, 'downloads', 'Téléchargements', $false), @($Ui.LabRacTrouver, 'local', 'Mes modèles', $false),
    @($Ui.LabRacTester, 'tests', 'Lancer des tests', $true), @($Ui.LabRacTester, 'tests/hub', 'Tester le serveur Qwen', $false), @($Ui.LabRacTester, 'suites', 'Suites de tests', $false),
    @($Ui.LabRacComparer, 'results', 'Résultats', $true), @($Ui.LabRacComparer, 'compare', 'Comparer deux modèles', $false),
    @($Ui.LabRacEssayer, 'playground', 'Bac à sable (discuter)', $false), @($Ui.LabRacEssayer, 'settings', 'Réglages du Labo', $false))
foreach ($r in $Raccourcis) {
    $b = New-Object Windows.Controls.Button; $b.Style = $Win.FindResource($(if ($r[3]) { 'BtnAccent' } else { 'Btn' })); $b.Content = $r[2]; $b.Tag = $r[1]; $b.Padding = '12,8'
    $b.Add_Click({ param($s) Start-Labo ([string]$s.Tag) })
    [void]$r[0].Children.Add($b)
}
$Ui.BtnModelesLabo.ToolTip = 'Catalogue Hugging Face du Labo LLM : filtres, compatibilité avec la carte graphique, installation'
$Ui.BtnModelesLabo.Add_Click({ Start-Labo 'catalog' })
$Ui.BtnLabo.Add_Click({ Start-Labo })
$Ui.BtnLaboDossier.Add_Click({ Open-Dossier $LaboDir })
$Ui.BtnLaboDonnees.Add_Click({ New-Item -ItemType Directory -Force $LaboDonnees | Out-Null; Open-Dossier $LaboDonnees })
$Ui.BtnLaboSuivre.Add_Click({ Start-Labo ([string]$Ui.BtnLaboSuivre.Tag) })
$Ui.BtnLaboFermer.Add_Click({
    $l = $Sync.Etat.Labo
    if ($l -and ($l.current -or $l.queue -or @($l.downloads | Where-Object { $_ -and $_.status -eq 'en cours' }).Count)) {
        if (-not (Confirm-Action "Le Labo LLM travaille (tests ou téléchargement) : le fermer l'interrompt (un téléchargement reprendra au prochain lancement).`n`nFermer le Labo ?")) { return }
    }
    try { [void](Invoke-Labo 'quit'); Stop-VueLabo; $script:LaboLanceA = [datetime]::MinValue; Show-Toast 'Labo LLM fermé.' 'Vert' } catch { Show-Toast "Le Labo ne répond pas : $($_.Exception.Message)" 'Rouge' }
})
$Ui.BtnLaboAnnuler.Add_Click({
    try {
        if ([string]$Ui.BtnLaboAnnuler.Tag -eq 'reglage') { if (Confirm-Action 'Annuler le réglage pour le serveur ?') { [void](Invoke-Labo 'server/tune/cancel'); Show-Toast 'Réglage annulé.' 'Vert' }; return }
        if ([string]$Ui.BtnLaboAnnuler.Tag -eq 'moteur') { [void](Invoke-Labo 'engine/stop'); Show-Toast 'Modèle du Labo déchargé : carte graphique libérée.' 'Vert'; return }
        if (-not (Confirm-Action "Annuler la campagne en cours et celles en attente ? Les résultats déjà obtenus sont gardés.")) { return }
        [void](Invoke-Labo 'jobs/cancel_all'); Show-Toast 'Tests du Labo annulés.' 'Vert'
    } catch { Show-Toast "Le Labo ne répond pas : $($_.Exception.Message)" 'Rouge' }
})
