# Onglet Applis & reglages : Atelier, telephone, dossiers, raccourcis, comportement du hub
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# onglet Applis & reglages
$StyleAccent = $Win.FindResource('BtnAccent'); $StyleDanger = $Win.FindResource('BtnDanger')
function Update-Outils($e) {
    if ($e.Atelier) {
        $d = (Get-Date) - $e.AtelierDebut
        $Ui.AtTitre.Text = 'Ouvert'; $Ui.AtTitre.Foreground = Get-Brosse $Couleurs.Vert
        $Ui.AtSous.Text = 'Depuis ' + $(if ($d.TotalHours -ge 1) { '{0} h {1:00} min' -f [Math]::Floor($d.TotalHours), $d.Minutes } else { '{0} min' -f [Math]::Floor($d.TotalMinutes) }) +
            $(if ($e.Owner -and $e.Cmd -match 'atelier-llama') { '  ·  son serveur Qwen occupe le port 8080' } else { '' })
        if ($Ui.BtnAtelier.Content -ne "Fermer l'Atelier") { $Ui.BtnAtelier.Content = "Fermer l'Atelier"; $Ui.BtnAtelier.Style = $StyleDanger }
    } else {
        $Ui.AtTitre.Text = 'Fermé'; $Ui.AtTitre.Foreground = Get-Brosse $Couleurs.Texte
        $Ui.AtSous.Text = $(if (Test-Path $AtelierExe) { 'Prêt à être ouvert (il démarre aussi ses services).' } else { "Programme introuvable : $AtelierExe" })
        if ($Ui.BtnAtelier.Content -ne "Ouvrir l'Atelier") { $Ui.BtnAtelier.Content = "Ouvrir l'Atelier"; $Ui.BtnAtelier.Style = $StyleAccent }
    }
    $t = $e.Tel
    if ($t) {
        if (-not $t.Installe) { $Ui.TelTitre.Text = 'Tailscale non installé'; $Ui.TelTitre.Foreground = Get-Brosse $Couleurs.Gris; $Ui.TelTxt.Text = 'Pour parler à Qwen depuis un téléphone : ajoute Tailscale (« Ajouter… », ci-dessous), puis connecte-le ici et sur le téléphone avec le même compte.' }
        else {
            $ok = $t.Etat -eq 'Running'
            $Ui.TelTitre.Text = $(if ($ok) { 'Tailscale connecté' } else { "Tailscale : $(if ($t.Etat) { $t.Etat } else { 'état inconnu' })" })
            $Ui.TelTitre.Foreground = Get-Brosse $(if ($ok) { $Couleurs.Vert } else { $Couleurs.Jaune })
            $lignes = @()
            if ($t.Nom) { $lignes += "Ce PC : $($t.Nom)$(if ($t.Ip) { "  ($($t.Ip))" })" }
            if (@($t.Appareils).Count) { $lignes += "Appareils : $(@($t.Appareils) -join ', ')" }
            $lignes += "Bureau à distance : $(if ($t.Rdp) { 'activé (depuis Tailscale ou le réseau local)' } else { 'désactivé' })"
            $lignes += "Depuis l'iPhone : appli Windows App vers ce PC, puis le raccourci Hub IA."
            $Ui.TelTxt.Text = $lignes -join "`n"
        }
    }
}

function Start-BlenderHub {
    try {
        $exe = Find-BlenderHub
        if (-not $exe) { throw 'Blender introuvable.' }
        Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ErrorAction Stop
    } catch { Show-Toast $_.Exception.Message 'Rouge' }
}
$script:BlenderHub = Find-BlenderHub
if ($script:BlenderHub) {
    $Ui.CarteBlender.Visibility = 'Visible'
    $Ui.BlenderTitre.Text = Split-Path (Split-Path $script:BlenderHub) -Leaf
    $Ui.BtnBlender.Add_Click({ Start-BlenderHub })
}

# Atelier Agent : carte affichee seulement s'il est present (l'installateur du hub ne l'installe pas)
if (-not (Test-Path $AtelierExe)) { $Ui.CarteAtelier.Visibility = 'Collapsed' }
# Claude Desktop : carte affichee seulement s'il est installe (paquet Windows Claude_..., ou ancienne installation)
if (-not @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages') -Filter 'Claude_*' -Directory -ErrorAction SilentlyContinue).Count -and
    -not (Test-Path (Join-Path $env:LOCALAPPDATA 'AnthropicClaude'))) { $Ui.CarteDesktop.Visibility = 'Collapsed' }
# banc de vitesse 128k/256k/512k : regle pour les Qwen4 35B sur la machine des mesures, inutile ailleurs (le Labo mesure)
if (-not $MachineReglee) { $Ui.BtnBanc.Visibility = 'Collapsed' }
$Ui.BtnAtelier.Add_Click({
    $procs = @(Get-Process -Name 'Atelier Agent - Mobile' -ErrorAction SilentlyContinue)
    if ($procs.Count) {
        if (-not (Confirm-Action "Fermer l'Atelier Agent ? (comme avec la croix de sa fenêtre)")) { return }
        foreach ($pr in $procs) { [void]$pr.CloseMainWindow() }
        Show-Toast "Fermeture de l'Atelier demandée." 'Bleu'
    } else {
        if (-not (Test-Path $AtelierExe)) { Show-Toast "Atelier introuvable : $AtelierExe" 'Rouge'; return }
        Start-Process -FilePath $AtelierExe -ArgumentList '--start-all' -WorkingDirectory (Split-Path $AtelierExe)
        Show-Toast "Ouverture de l'Atelier Agent." 'Vert'
    }
})
function Open-Dossier([string]$d) { if (Test-Path -LiteralPath $d) { Start-Process explorer.exe "`"$d`"" } else { Show-Toast "Dossier introuvable : $d" 'Rouge' } }
$Ui.BtnAtelierDossier.Add_Click({ Open-Dossier (Split-Path $AtelierExe) })
$Ui.BtnAtelierDonnees.Add_Click({ Open-Dossier $AtelierDonnees })
$Ui.BtnDosArchives.Add_Click({ Open-Dossier $ArchivesDir })
$Ui.BtnDosHub.Add_Click({ Open-Dossier $HubRoot })
$Ui.BtnDosDonnees.Add_Click({ Open-Dossier $DonneesDir })
$Ui.BtnDosModeles.Add_Click({ Open-Dossier $ModelesDir })
$Ui.BtnDosIa.Add_Click({ Open-Dossier $IaDir })
$Ui.BtnDosConfig.Add_Click({ Open-Dossier $QwenConfigDir })
$Ui.BtnJournal.Add_Click({
    if (Test-Path $LogFile) { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" } else { Show-Toast "Pas encore de journal : le serveur n'a pas été lancé par le hub." }
})


# raccourcis clavier (onglet Applis & reglages)
Add-Apres {
    $Touches = @(@('Ctrl+K', 'Tout chercher et agir : discussions, pages, commandes, question'), @('Ctrl+N', 'Nouvelle discussion'), @('Ctrl+R', 'Reprendre la dernière conversation'), @('Ctrl+F', 'Chercher dans la discussion'), @('Ctrl+Maj+F', 'Chercher dans toutes les discussions'), @('Ctrl+B', 'Replier ou montrer la barre de gauche'), @('Ctrl+D', 'Démarrer le serveur Qwen'),
        @('Ctrl+0', 'Revenir à la discussion ouverte'), @('Ctrl+1 à 9', 'Ouvrir une page (son numéro s''affiche au survol)'), @('Ctrl+Tab', 'Page suivante, avec Maj pour revenir'), @('Ctrl+W', 'Masquer la discussion ou réduire le Hub'), @('F5', 'Actualiser'))
    $g = $Ui.RaccourcisGrid
    foreach ($w in @('Auto', '*')) { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $(if ($w -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto }); $g.ColumnDefinitions.Add($cd) }
    for ($n = 0; $n -lt $Touches.Count; $n++) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $kb = New-Object Windows.Controls.Border; $kb.Background = Get-Brosse '#Relief'; $kb.BorderBrush = Get-Brosse '#Trait'; $kb.BorderThickness = 1; $kb.CornerRadius = 6
        $kb.Padding = '8,2'; $kb.Margin = '0,0,12,7'; $kb.HorizontalAlignment = 'Left'; $kb.VerticalAlignment = 'Center'
        $kt = New-Object Windows.Controls.TextBlock; $kt.Text = $Touches[$n][0]; $kt.FontSize = 12; $kt.FontFamily = 'Cascadia Mono, Consolas'; $kt.Foreground = Get-Brosse '#Texte'; $kb.Child = $kt
        [Windows.Controls.Grid]::SetRow($kb, $n); [void]$g.Children.Add($kb)
        $dt = New-Object Windows.Controls.TextBlock; $dt.Text = $Touches[$n][1]; $dt.Foreground = Get-Brosse '#Doux'; $dt.TextWrapping = 'Wrap'; $dt.VerticalAlignment = 'Center'; $dt.Margin = '0,0,0,7'
        [Windows.Controls.Grid]::SetRow($dt, $n); [Windows.Controls.Grid]::SetColumn($dt, 1); [void]$g.Children.Add($dt)
    }
}

# ---------- comportement du hub ----------
$Ui.CbDemarrage.IsChecked = Test-Path $RaccourciDemarrage
$Ui.CbZone.IsChecked = $HP.zone; $Ui.CbNotifs.IsChecked = $HP.notifs
$Ui.CbZone.Add_Click({ $script:HP.zone = [bool]$Ui.CbZone.IsChecked; Save-HubPrefs })
$Ui.CbNotifs.Add_Click({ $script:HP.notifs = [bool]$Ui.CbNotifs.IsChecked; Save-HubPrefs })
$Ui.CbEssai.IsChecked = $HP.essai; Set-FonctionsEssai $HP.essai
$Ui.CbEssai.Add_Click({ Set-FonctionsEssai ([bool]$Ui.CbEssai.IsChecked); Save-HubPrefs })
$Ui.CbDeveloppeur.IsChecked = $HP.developpeur
$Ui.CbDeveloppeur.Add_Click({
    $script:HP.developpeur = [bool]$Ui.CbDeveloppeur.IsChecked; Save-HubPrefs
    Show-Toast $(if ($HP.developpeur) { 'Mode développeur : Qwen peut modifier le programme du Hub, dès la prochaine discussion.' } else { 'Le programme du Hub est de nouveau protégé, dès la prochaine discussion.' }) $(if ($HP.developpeur) { 'Jaune' } else { 'Vert' })
})
$Ui.CbRecharge.IsChecked = $HP.recharge
$Ui.CbRecharge.Add_Click({ $script:HP.recharge = [bool]$Ui.CbRecharge.IsChecked; Save-HubPrefs })
$Ui.CbRelance.IsChecked = $HP.relance
$Ui.CbRelance.Add_Click({ $script:HP.relance = [bool]$Ui.CbRelance.IsChecked; Save-HubPrefs })

# journaux des serveurs de test du Labo (un par chargement de modele) : a la corbeille apres 14 jours, sauf les 20 derniers
$script:MenageA = [datetime]::MinValue
function Clear-Journaux {
    if ($ModeTest -or ((Get-Date) - $script:MenageA).TotalHours -lt 24) { return }
    $script:MenageA = Get-Date
    [void](Limit-Journal $JournalErreurs)
    $fic = @(Get-ChildItem -LiteralPath (Join-Path $LaboDonnees 'journaux') -Filter 'llama-server-*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    foreach ($f in @($fic | Select-Object -Skip 20 | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) })) {
        try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($f.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') } catch {}
    }
}
$Ui.CbDemarrage.Add_Click({
    try {
        if ($Ui.CbDemarrage.IsChecked) {
            $l = (New-Object -ComObject WScript.Shell).CreateShortcut($RaccourciDemarrage)
            $l.TargetPath = "$env:WINDIR\System32\wscript.exe"; $l.Arguments = "`"$(Join-Path $Ici 'qwen-lanceur.vbs')`" -Reduit"
            $l.WorkingDirectory = $env:USERPROFILE; $l.IconLocation = "$IconeFichier,0"; $l.Description = 'HUB IA (dans la zone de notification)'; $l.Save()
            Show-Toast "Le hub se lancera avec Windows, discrètement dans la zone de notification (le serveur, lui, ne démarre pas tout seul)." 'Vert'
        } else {
            Remove-Item -LiteralPath $RaccourciDemarrage -Force -ErrorAction SilentlyContinue
            Show-Toast 'Le hub ne se lancera plus avec Windows.'
        }
    } catch { Show-Toast "Réglage impossible : $($_.Exception.Message)" 'Rouge'; $Ui.CbDemarrage.IsChecked = Test-Path $RaccourciDemarrage }
})

# « Ajouter… » : l'assistant d'installation, reduit aux modeles et aux logiciels (il tourne a part, le hub reste utilisable)
$Assistant = Join-Path (Split-Path $Ici -Parent) 'Installateur\install.ps1'
function Start-AjoutHub {
    if ($script:AjoutProcess -and -not $script:AjoutProcess.HasExited) { Show-Toast 'La fenêtre d''ajout est déjà ouverte.'; return }
    if (-not (Test-Path -LiteralPath $Assistant)) { Show-Toast 'Assistant introuvable : relance l''installateur du HUB IA.' 'Rouge'; return }
    if ($ModeTest) { $script:AjoutDemande = $true; return }
    $script:AjoutProcess = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$Assistant`" -Ajout" -WindowStyle Hidden -PassThru
    Show-Toast 'Ouverture de la fenêtre d''ajout…'
}
$Ui.BtnAjoutHub.Add_Click({ Start-AjoutHub })

if (-not @($Ui.CarteBlender, $Ui.CarteAtelier, $Ui.CarteDesktop | Where-Object { $_.Visibility -eq 'Visible' }).Count) { $Ui.PliApplis.Visibility = 'Collapsed' }
