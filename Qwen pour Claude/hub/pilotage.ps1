# Commandes des ressources, index RAM et repères communs avec Suivi.
$script:ModeFichier = Join-Path $DonneesDir 'MiniAgents\mode.txt'
$script:FichierSuivi = Join-Path $LaboDonnees 'suivi-projets.json'
$script:ProfilsCharge = @{
    ralenti=@('Protection Qwen','Débit en baisse  ·  Reprise différée')
    auto=@('Disponible','Priorité à Qwen  ·  Veille légère')
    eco=@('Économie','1 thread par mini-agent')
    pause=@('Pause manuelle','Travaux de fond suspendus')
    qwen=@('Priorité à Qwen','Analyses de fond suspendues')
    gpu=@('GPU sollicité','Pause des analyses  ·  GPU ≥ 65 %')
    ram=@('Réserve de RAM','Cache libéré  ·  Moins de 6 Go libres')
    charge=@('Charge élevée','Travaux de fond suspendus')
    agents=@('Mission prioritaire','Indexation en attente')
    labo=@('Labo en cours','Analyses de fond suspendues')
    repos=@('PC au repos','Contrôle toutes les 15 min')
    nuit=@('Veille de nuit','Contrôle toutes les 10 min au repos')
}
function Get-MemoireLocale([string]$dossier) {
    $tick = [IO.File]::GetLastWriteTimeUtc($script:FichierSuivi).Ticks
    if ($script:MemoStamp -ne $tick) {
        $base = if ([IO.File]::Exists($script:FichierSuivi)) { [IO.File]::ReadAllText($script:FichierSuivi) | ConvertFrom-Json -ErrorAction Stop }
        $rows = @{}
        if ($base) { foreach ($prop in $base.PSObject.Properties) { $rows[$prop.Value.dossier.TrimEnd('\')] = $prop.Value } }
        $script:MemoRows = $rows
        $script:MemoStamp = $tick
    }
    return $script:MemoRows[$dossier.TrimEnd('\')]
}
function Get-ReperesCarte([string]$texte,$chat) {
    $carte = $Sync.Etat.Carte
    if (-not $carte -or $carte.Dossier -ne $chat.Dossier -or $chat.Dossier -ne $P.dossiers[0] -or
        -not $chat.Desc.codeMode -or [IO.File]::Exists((Join-Path $Sync.ProjetCarte.dir 'carte.off'))) { return }
    $refs = $carte.Indices($texte)
    if ($refs -and -not $chat.IndicesEnvoyes.ContainsKey($refs)) {
        $memo = $Sync.Etat.Solutions
        if ($memo -and $memo.Dossier -eq $chat.Dossier -and $memo.ParNom.Count -and $texte.Contains('.')) {
            foreach ($m in [regex]::Matches($texte.Substring(0,[Math]::Min(2048,$texte.Length)), '[\w.-]+\.(?:py|gd|[cm]?js|tsx?|jsx)\b', 'IgnoreCase')) {
                $hint = $memo.ParNom[$m.Value]
                if ($hint -and ($refs.Length+$hint.Length+3) -le 220 -and $refs.IndexOf($m.Value,[StringComparison]::OrdinalIgnoreCase) -ge 0 -and
                    (Get-MemoireLocale $chat.Dossier).remember -ne $false) {
                    $refs = $refs + ' · ' + $hint
                    break
                }
            }
        }
        if (-not $chat.IndicesEnvoyes.ContainsKey($refs)) { return $refs }
    }
}
function Find-SymbolesHub {
    $m = $Sync.Etat.Carte
    if ($m -and $m.Dossier -eq $P.dossiers[0] -and $Ui.AMapOn.IsChecked) {
        $Ui.AMapHits.Text = $m.Recherche($Ui.AMapQuery.Text.Trim())
        $Ui.AMapStats.Text = "Index  ·  $($m.Date.ToString('dd/MM HH:mm'))  ·  $($m.Resume)"
    } else {
        $Ui.AMapHits.Text = if ($Ui.AMapOn.IsChecked) { 'Le premier inventaire démarrera après 2 min sans saisie, avec Qwen au repos.' } else { 'Indexation désactivée pour ce projet.' }
        $Ui.AMapStats.Text = 'Index en attente'
    }
    $Ui.AMapHelp.Text = 'Cherche un nom, un import ou plusieurs mots du même symbole. Qwen reçoit au plus trois emplacements par demande en Code Mode.'
}
. (Join-Path $HubDir 'observatoire.ps1')
function Update-Pilotage($e) {
    $profil = $e.ProfilCharge
    if ($profil -and $script:ProfilsCharge[$profil]) {
        $Ui.AProfile.Text = $script:ProfilsCharge[$profil][0]
        $Ui.AProfileInfo.Text = $script:ProfilsCharge[$profil][1]
    }
    if ($e.ChargeErreur) { $Ui.AProfileInfo.Text = 'Mesure indisponible'; $Ui.AProfileInfo.ToolTip = $e.ChargeErreur }
    $dir = $Sync.ProjetCarte.dir
    Update-Observatoire $dir
    $Ui.AFixOn.IsChecked = -not [IO.File]::Exists($script:FixOff)
    $Ui.AFixLog.IsEnabled = [IO.File]::Exists("$dir\journal.txt")
    $Ui.AFixStatus.Text = if (-not $Ui.AFixOn.IsChecked) { 'Corrections et réveil désactivés' }
        elseif (-not $Ui.ARestOn.IsChecked) { 'Relecture inactive sur ce projet' }
        elseif ($Sync.ModeCharge -eq 'pause') { 'Pause manuelle' }
        elseif ([IO.File]::Exists("$dir\action.txt")) { 'Vérification en cours' }
        else { Read-BilanRepos "$dir\resume.txt" 'Réveil automatique  ·  En attente de signalements' }
    $folder = $P.dossiers[0]
    $on = ($Ui.ARestOn.IsChecked -or [IO.File]::Exists("$dir\carte.on")) -and -not [IO.File]::Exists("$dir\carte.off")
    $Ui.AMapOn.IsChecked = $on
    $m = $e.Carte
    if (-not $on -or $m.Dossier -ne $folder) { $m = $null }
    $Ui.AMapTitle.Text = if ($m) { "$($m.Fichiers) fichiers" } elseif ($on) { 'En attente' } else { 'Désactivé' }
    $Ui.AMapSummary.Text = if ($m) { "$($m.Definitions) symboles  ·  $($m.Imports) imports" } elseif ($on) { 'Indexation au repos' } else { 'Projet hors index' }
    if ($script:VueDossier -ne $folder) { $script:VueDossier = $folder; $Ui.AMapQuery.Clear() }
    if ($Ui.AMapPanel.IsVisible -and $script:VueCarte -ne $m.Date) { Find-SymbolesHub }
    $script:VueCarte = $m.Date
    $row = Get-MemoireLocale $folder
    $Ui.AMemoryTitle.Text = [IO.Path]::GetFileName($folder.TrimEnd('\'))
    $Ui.AMemoryTitle.ToolTip = $folder
    $Ui.AMemorySummary.Text = "$(if ($row.remember -ne $false) { 'Auto · Qwen' } else { 'Locale' })  ·  $(([string]$row.memory).Length) / 4 000"
}
$mode = Read-BilanRepos $script:ModeFichier 'auto'
if ($mode -notin 'auto','eco','pause') { $mode = 'auto' }
$Sync.ModeCharge = $mode
$Ui['A'+$mode+'Mode'].IsChecked = $true
foreach ($key in 'auto','eco','pause') {
    $Ui['A'+$key+'Mode'].Add_Click({
        param($sender)
        if ($ModeTest) { return }
        try {
            [void][IO.Directory]::CreateDirectory((Split-Path $script:ModeFichier))
            [IO.File]::WriteAllText($script:ModeFichier,[string]$sender.Tag)
            $Sync.ModeCharge = [string]$sender.Tag
        } catch { Show-Toast 'Mode non enregistré.' 'Rouge' }
    })
}
$Ui.AMapOn.Add_Click({
    if ($ModeTest) { return }
    try {
        $dir = Get-DossierRelecture
        [void][IO.Directory]::CreateDirectory($dir)
        if ($Ui.AMapOn.IsChecked) {
            if (-not $Ui.ARestOn.IsChecked) { [IO.File]::WriteAllText("$dir\pause",'1') }
            [IO.File]::WriteAllText("$dir\autorise",'1')
            [IO.File]::WriteAllText("$dir\carte.on",'1')
            [IO.File]::Delete("$dir\carte.off")
        } else { [IO.File]::WriteAllText("$dir\carte.off",'1') }
        Find-SymbolesHub
    } catch { Show-Toast 'Impossible de modifier l''indexation.' 'Rouge' }
})
$Ui.AMapOpen.Add_Click({ $Ui.AMapPanel.Visibility='Visible'; Find-SymbolesHub; [void]$Ui.AMapQuery.Focus() })
$Ui.AMapQuery.Add_TextChanged({ Find-SymbolesHub })
$Ui.AMapClose.Add_Click({ $Ui.AMapPanel.Visibility='Collapsed' })
function Open-MemoireHub {
    if ($Ui.AMemoryPanel.Visibility -eq 'Visible') { [void]$Ui.AMemoryEdit.Focus(); return }
    $script:MemoFolder = $P.dossiers[0]
    $row = Get-MemoireLocale $script:MemoFolder
    $script:MemoOriginal = [string]$row.memory
    $script:MemoPartage = ($row.remember -ne $false)
    $Ui.AMemoryEdit.Text = $script:MemoOriginal
    $Ui.AMemoryShare.IsChecked = $script:MemoPartage
    $Ui.AMemoryHeading.Text = 'Repères  ·  ' + [IO.Path]::GetFileName($script:MemoFolder)
    $Ui.AMemoryStatus.Text = 'Partage automatique avec Qwen par projet. Les notes privées restent locales. Les repères inchangés ne sont pas répétés.'
    $Ui.AMemoryPanel.Visibility='Visible'
    [void]$Ui.AMemoryEdit.Focus()
}
$Ui.AMemoryOpen.Add_Click({ Open-MemoireHub })
$Ui.AMemoryClose.Add_Click({ $Ui.AMemoryPanel.Visibility='Collapsed' })
$Ui.AMemoryTemplate.Add_Click({
    if ($Ui.AMemoryEdit.Text.Trim()) { $Ui.AMemoryStatus.Text = 'Le canevas est disponible dans une fiche vide.'; return }
    $Ui.AMemoryEdit.Text = @('Architecture','','Conventions','','Décisions','','Problèmes connus','') -join [Environment]::NewLine
})
$Ui.AMemoryMap.Add_Click({
    $m = $Sync.Etat.Carte
    if (-not $m -or $m.Dossier -ne $script:MemoFolder -or -not $Ui.AMapOn.IsChecked) {
        $Ui.AMemoryStatus.Text = 'Attends la première indexation de ce projet.'; return
    }
    $resume = $m.Architecture()
    if ($Ui.AMemoryEdit.Text.Contains($resume)) { return }
    $draft = ($Ui.AMemoryEdit.Text.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine + $resume).Trim()
    if ($draft.Length -gt 4000) { $Ui.AMemoryStatus.Text = 'Espace insuffisant. Raccourcis le brouillon.'; return }
    $Ui.AMemoryEdit.Text = $draft
    $Ui.AMemoryStatus.Text = 'Résumé ajouté au brouillon. Relis et enregistre les repères utiles.'
})
$Ui.AMemorySave.Add_Click({
    if ($ModeTest) { return }
    try {
        if ($script:MemoFolder -ne $P.dossiers[0]) { throw 'Projet changé. Reviens au projet de cette fiche pour enregistrer.' }
        if (-not $Sync.Etat.Labo) { Start-LaboFond; throw 'Démarrage du Labo. Réessaie dans quelques secondes.' }
        $row = Get-MemoireLocale $script:MemoFolder
        if ([string]$row.memory -cne $script:MemoOriginal -or ($row.remember -ne $false) -ne $script:MemoPartage) { throw 'Mémoire modifiée ailleurs. Copie ton brouillon et rouvre la fiche.' }
        $Ui.AMemoryStatus.Text = 'Enregistrement…'
        $corps = @{op='memory'; id=''; rev=[int]$row.rev; memory=$Ui.AMemoryEdit.Text.Trim(); remember=[bool]$Ui.AMemoryShare.IsChecked}
        Add-AttenteSuivi ([QwenUi.Natif]::Http("$LaboUrl/api/workspace", $null, 3000)) { param($t, $err, $x)
            $projet = if (-not $err) { ($t | ConvertFrom-Json).projects | Where-Object { $_.dossier -eq $x.dossier } | Select-Object -First 1 }
            if (-not $projet -or [int]$projet.rev -ne $x.corps.rev) { $Ui.AMemoryStatus.Text = 'Le suivi a changé ou le projet est indisponible. Réessaie.'; return }
            $x.corps.id = $projet.id
            Invoke-Labo 'workspace' $x.corps { param($r, $corps) Complete-MemoirePilotage $corps } { param($err) $Ui.AMemoryStatus.Text = $err }
        } @{ dossier = $script:MemoFolder; corps = $corps }
    } catch { $Ui.AMemoryStatus.Text = $_.Exception.Message }
})
function Complete-MemoirePilotage($corps) {
    $script:MemoOriginal = $corps.memory; $script:MemoPartage = $corps.remember
    $Ui.AMemoryStatus.Text = 'Enregistré  ·  ' + (Get-Date -Format 'HH:mm:ss')
    Update-Pilotage $Sync.Etat
}

$script:FixOff = Join-Path $DonneesDir 'MiniAgents\corrections.off'
$Ui.AFixOn.Add_Click({
    if ($ModeTest) { return }
    try {
        if ($Ui.AFixOn.IsChecked) { [IO.File]::Delete($script:FixOff) }
        else { [IO.File]::WriteAllText($script:FixOff,'pause') }
        Update-Pilotage $Sync.Etat
    } catch { Show-Toast 'Impossible de modifier les corrections automatiques.' 'Rouge' }
})
$Ui.AFixLog.Add_Click({
    $f = Join-Path (Get-DossierRelecture) 'journal.txt'
    Show-Texte 'Hub IA  /  Corrections et sauvegardes' (Read-BilanRepos $f 'Aucun traitement sur ce projet.')
})
