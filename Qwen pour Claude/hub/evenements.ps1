# Evenements (notifications, arret automatique) et raccourcis clavier
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- evenements : notifications et arret automatique ----------
$script:ArretVouluA = [datetime]::MinValue; $script:EtatPrec = ''; $script:ArreteDepuis = $null
$script:TravailDebut = $null; $script:DernierOccupe = $null; $script:InactifDepuis = $null; $script:ResteArret = $null; $script:SauvVueA = Get-Date
function Test-FilLaboVisible {
    return ($Win.IsVisible -and $Win.IsActive -and $Win.WindowState -ne 'Minimized' -and
        $Ui.LabWeb.IsVisible -and $script:VueLabo.Source.Fragment -eq '#/conv')
}
function Watch-FilLabo($fil) {
    if (!$fil) { return }
    $avant = $script:FilLabo
    if ($script:NonLuLabo -and (Test-FilLaboVisible)) { $script:NonLuLabo = $false }
    if ([object]::ReferenceEquals($avant, $fil)) { return }
    $script:FilLabo = $fil
    if ($fil.etat -ne 'pret' -or $fil.occupe -or $avant.gen -ne $fil.gen) { $script:NonLuLabo = $false }
    if (!$avant -or $fil.etat -ne 'pret' -or $fil.occupe) { return }
    $fin = if ($null -ne $fil.fin) {
        $fil.fin -and ($fil.gen -ne $avant.gen -or $fil.fin -ne $avant.fin)
    } else { $avant.occupe -and (!$avant.gen -or $avant.gen -eq $fil.gen) }
    if ($fin) {
        $script:TravailDebut = $null
        if (!(Test-FilLaboVisible)) {
            $script:NonLuLabo = $true
            Update-IconeHub
            Send-Notif 'Qwen a terminé' 'Clique pour retrouver la discussion du projet dans le Hub.'
        }
    }
}
function Watch-Evenements($e) {
    Watch-FilLabo $e.FilLabo
    $e.Cache = Read-CacheMoteur $e.EtatMoteur
    $llama = $e.Owner -and $e.OwnerName -eq 'llama-server'
    $pret = $llama -and $e.Props -and -not $e.Starting
    $etat = if ($pret) { 'pret' } elseif ($e.Starting -or $llama) { 'demarrage' } else { 'arrete' }
    $maintenant = Get-Date
    # (un serveur occupe peut rater /props un instant : "pret" seulement pour un serveur lance il y a moins de 5 min)
    if ($etat -eq 'pret' -and $script:EtatPrec -eq 'demarrage' -and $e.Debut -and ($maintenant - $e.Debut).TotalMinutes -lt 5) {
        $charge = @($Modeles.Keys | Where-Object { $Modeles[$_].fichier -eq $e.ModelFile })[0]
        Send-Notif 'Serveur Qwen prêt' ("{0}, contexte {1}." -f $(if ($charge) { $Modeles[$charge].nom } else { $e.ModelFile }), (Format-K $e.NCtx))
    }
    # arret non demande : attendre 8 s (un redemarrage pour d'autres reglages passe par un court arret)
    if ($etat -eq 'arrete') {
        if ($script:EtatPrec -eq 'pret') { $script:ArreteDepuis = $maintenant }
        if ($script:ArreteDepuis -and ($maintenant - $script:ArreteDepuis).TotalSeconds -ge 8) {
            $parLabo = (Test-Path $LaboArretHub) -and ($maintenant - (Get-Item $LaboArretHub).LastWriteTime).TotalSeconds -lt 180
            $deNuit = $e.Labo -and $e.Labo.nuit -and ($e.Labo.nuit.attente -gt 0 -or ((Get-Date).Hour -lt 8 -and $e.Labo.current))
            if ($parLabo -and $deNuit) { }   # tests de nuit : pas de notification a 1 h du matin, bilan au reveil
            elseif ($parLabo) { Send-Notif 'Serveur Qwen arrêté' 'Arrêté par le Labo LLM pour libérer la carte graphique pendant ses tests.' }
            elseif (($maintenant - $script:ArretVouluA).TotalSeconds -gt 40) { Watch-Plantage $maintenant }
            $script:ArreteDepuis = $null
        }
    } else { $script:ArreteDepuis = $null }
    if ($etat -eq 'pret') { $script:PretParHub = [bool]$e.AnotreScript }
    $script:EtatPrec = $etat
    # fin d'un long travail de Qwen (aucune requete depuis 20 s apres plus d'une minute d'activite)
    if ($script:FilLabo.occupe -or (Test-ChatActif)) { $script:TravailDebut = $null }
    elseif ($e.Busy) { if (-not $script:TravailDebut) { $script:TravailDebut = $maintenant }; $script:DernierOccupe = $maintenant }
    elseif ($script:TravailDebut -and ($maintenant - $script:DernierOccupe).TotalSeconds -ge 20) {
        $duree = ($script:DernierOccupe - $script:TravailDebut).TotalMinutes
        if ($duree -ge 1 -and $pret -and -not (Test-ChatActif)) { Send-Notif 'Qwen a fini' ("Plus rien en cours après {0:N0} min de travail : la session attend peut-être ta réponse." -f $duree) }
        $script:TravailDebut = $null
    }
    # arret automatique : seulement un serveur lance par le hub / le menu, inutilise
    if ($HP.arretAuto -gt 0 -and $pret -and $e.AnotreScript -and -not $e.Busy -and !$e.FilLabo.occupe -and -not (Get-NbSessions $e) -and -not $e.Menus -and -not $e.Desktop) {
        if (-not $script:InactifDepuis) { $script:InactifDepuis = $maintenant }
        $script:ResteArret = $HP.arretAuto - ($maintenant - $script:InactifDepuis).TotalMinutes
        if ($script:ResteArret -le 0) {
            Stop-Serveur -Silencieux
            Send-Notif 'Serveur Qwen arrêté' "Inutilisé depuis $($HP.arretAuto) min : carte graphique et RAM libérées."
            $script:InactifDepuis = $null; $script:ResteArret = $null
        }
    } else { $script:InactifDepuis = $null; $script:ResteArret = $null }
    if (-not $ModeTest) { Step-RechargeCarte $e $maintenant }
    if (-not $ModeTest -and ($maintenant - $script:SauvVueA).TotalSeconds -ge 60) { $script:SauvVueA = $maintenant; Step-SauvegardeAuto $maintenant }
}

# arret sans passer par le hub : plantage (code de sortie anormal) -> relance si le hub l'avait lance (3 fois / 30 min)
$script:PretParHub = $false; $script:Relances = @()
function Get-TexteCode($c) {
    if ($null -eq $c) { return 'code inconnu' }
    $h = '0x{0:X8}' -f ([int64]$c -band [int64]4294967295)
    switch ($h) { '0xC0000005' { return "$h, accès mémoire invalide" } '0xC0000409' { return "$h, arrêt d'urgence (erreur interne)" } '0xC0000017' { return "$h, mémoire insuffisante" } default { return $(if ([int64]$c -ge 0 -and [int64]$c -lt 256) { "code $c" } else { $h }) } }
}
function Watch-Plantage([datetime]$maintenant) {
    $da = $Sync.DernierArret
    $recent = $da -and ($maintenant - $da.Quand).TotalSeconds -lt 90
    # 0 = arret normal ; -1 = arrete de force (Stop-Process) ; 0xC000013A = fenetre llama-server fermee / Ctrl+C
    $plante = $recent -and $null -ne $da.Code -and @(0, -1, -1073741510) -notcontains [int]$da.Code
    if (-not $plante) { Send-Notif 'Serveur Qwen arrêté' "Le serveur s'est arrêté sans passer par le hub (fermé par un autre programme ou par sa fenêtre)." 'Warning'; return }
    $fin = ''
    try { $fin = @(Get-Content -LiteralPath $LogFile -Tail 40 -ErrorAction Stop | Where-Object { $_ -match '(?i)error|failed|out of memory|abort' } | Select-Object -Last 1)[0] } catch {}
    if ($fin) { $fin = ($fin -replace '^[\d.]+\s+\w\s+', '').Trim(); if ($fin.Length -gt 110) { $fin = $fin.Substring(0, 107) + '…' } }
    $quoi = "Le serveur Qwen a planté ($(Get-TexteCode $da.Code))$(if ($fin) { " : $fin" })."
    $script:Relances = @($script:Relances | Where-Object { ($maintenant - $_).TotalMinutes -lt 30 })
    $lab = if ($Sync.Etat) { $Sync.Etat.Labo } else { $null }
    $laboOccupe = $lab -and ($lab.current -or $lab.engine.running -or ($lab.tuner -and $lab.tuner.status -eq 'en cours'))
    if (-not $HP.relance -or -not $script:PretParHub -or $ModeTest) { Send-Notif 'Serveur Qwen planté' "$quoi Démarrer : onglet Serveur Qwen." 'Warning'; return }
    if ($laboOccupe) { Send-Notif 'Serveur Qwen planté' "$quoi Pas de relance : le Labo LLM utilise la carte graphique." 'Warning'; return }
    if ($script:Relances.Count -ge 3) { Send-Notif 'Serveur Qwen planté encore' "$quoi Il a planté 3 fois en 30 min : plus de relance automatique (journal : Serveur Qwen > Journal du serveur)." 'Warning'; return }
    $script:Relances += $maintenant
    Send-Notif 'Serveur Qwen planté : relance' "$quoi Redémarrage automatique ($DelaiServeur)." 'Warning'
    Start-Serveur
}

# ---------- raccourcis clavier ----------
function Search-Hub([switch]$Partout) {
    if ($Partout) { Start-Session 'chercher'; return }
    if (-not $Ui.ChatHost.IsVisible -and -not $Ui.LectureHost.IsVisible) { Show-FilChat; $Ui.ChatHost.UpdateLayout() }   # discussion tout juste créée : en place avant d'y mettre le curseur
    Set-RechercheFil $true
}
$Win.Add_PreviewKeyDown({ param($s, $ev)
    if ($ev.Key -eq 'F5') { Update-Conversations -Force; $script:SigModeles = ''; Update-Modeles; if ($Ui.Page3.Visibility -eq 'Visible') { Update-Nettoyage }; $script:SigLabo = ''; Show-Toast 'Actualisé.'; $ev.Handled = $true; return }
    if ($ev.Key -eq 'Tab' -and [Windows.Input.Keyboard]::Modifiers -in 'Control','Control, Shift','Shift, Control') {
        Step-PageHub ([Windows.Input.Keyboard]::Modifiers -ne 'Control')
        $ev.Handled = $true
        return
    }
    # Ctrl+F cherche dans la discussion, Ctrl+Maj+F dans toutes
    if ($ev.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -in 'Control, Shift','Shift, Control') { if (-not $ev.IsRepeat) { Search-Hub -Partout }; $ev.Handled = $true; return }
    if ([Windows.Input.Keyboard]::Modifiers -ne 'Control') { return }
    $fait = $true
    switch ([string]$ev.Key) {
        'K'       {
            if ($Ui.LabWeb.IsKeyboardFocusWithin -or $script:VueLabo.IsKeyboardFocusWithin) { return }
            if (-not $ev.IsRepeat) { Show-RechercheHub }
        }
        { $_ -in 'D0','NumPad0' } { Show-FilChat }
        'N'       { if (!$ev.IsRepeat) { Start-Session 'new' } }
        'R'       { if ($script:NbConv -gt 0) { Start-Session 'continue' } }
        'F'       { Search-Hub }
        'B'       { if (-not $ev.IsRepeat) { Switch-RailHub } }
        'D'       { if ($Ui.BtnDemarrer.IsEnabled) { Start-Serveur } }
        'W'       {
            if (!$ev.IsRepeat) {
                if ($Ui.ChatHost.IsVisible) { $Win.Close() } else { Show-FilChat }
            }
        }
        { $_ -match '^(D|NumPad)[1-9]$' } { $i = [int]([string]$_).Substring(([string]$_).Length - 1); Select-PageHub (@($Pages.Keys)[$i - 1]) }
        default   { $fait = $false }
    }
    if ($fait) { $ev.Handled = $true }
})
