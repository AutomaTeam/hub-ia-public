# Vue locale. Les comparaisons sont calculées hors du thread WPF, uniquement sur clic.
$script:ObsPages = @{
    Godot=@('Inspecteur Godot','godot.txt','Scènes, scripts et ressources du projet.')
    Risks=@('Régressions possibles','regressions.txt','Comparaison statique entre les relectures.')
    Learn=@('Mémoire des solutions','solutions.txt','Les règles validées sont rappelées si le problème revient.')
    Morning=@('Rapport du matin','matin.txt','De 19 h à 7 h, heure locale. Préparé au premier créneau disponible.')
}
$script:ObsNextRead = [datetime]::MinValue
function Update-Observatoire($dir) {
    if ($script:ObsDir -ne $dir) {
        $script:ObsDir = $dir
        $script:ObsNextRead = [datetime]::MinValue
        $Ui.AObsPanel.Visibility = 'Collapsed'
        $script:ObsRows = @()
        $Ui.AObsText.Clear()
    }
    if ($script:ObsProcess -and $script:ObsResult.IsCompleted -and $script:ObsProcess.HasExited) {
        try {
            $data = $script:ObsResult.Result | ConvertFrom-Json -ErrorAction Stop
            if ($script:ObsRequest -eq $dir -and $script:ObsKey -eq 'History') {
                $Ui.AObsText.Text = [string]$data.text
                $Ui.AObsText.ScrollToHome()
                $Ui.AObsNote.Text = if ($data.note) { $data.note } else { 'Comparaison indisponible.' }
                $Ui.AObsRestore.IsEnabled = [bool]$data.ready -and -not $ModeTest
                if ($script:ObsOp -eq 'restore') {
                    $script:ObsNextRead = [datetime]::MinValue
                    $Ui.AObsText.Text = $Ui.AObsNote.Text
                }
            }
        } catch { $Ui.AObsNote.Text = 'Comparaison indisponible. Rouvre la fiche.' }
        finally {
            $script:ObsProcess.Dispose()
            $script:ObsProcess = $null
            $Ui.AObsHistory.IsEnabled = $true
            $Ui.AObsPrev.IsEnabled = $script:ObsIndex -gt 0
            $Ui.AObsNext.IsEnabled = $script:ObsIndex -lt ($script:ObsRows.Count-1)
        }
    }
    if ((Get-Date) -lt $script:ObsNextRead) { return }
    $script:ObsNextRead = (Get-Date).AddSeconds(10)
    $stat = $null
    try { $stat = Read-BilanRepos "$dir\observatoire.json" '{}' | ConvertFrom-Json } catch {}
    $Ui.AObsTime.Text = if (-not $Ui.ARestOn.IsChecked) { 'Relecture en pause' } elseif ($stat.date) { 'Dernier contrôle  ·  '+$stat.date } else { 'En attente du repos' }
    $script:PerfNoGodot = $stat.date -and -not $stat.godot
    $Ui.AStatGodot.Text = if (-not $stat.date) { 'En attente' } elseif (-not $stat.godot) { 'Aucun fichier' } elseif ($stat.broken) { "$($stat.broken) à vérifier" } else { "$($stat.godot) vérifiés" }
    $Ui.AStatRisks.Text = if (-not $stat.date) { 'En attente' } elseif ($stat.reference) { 'Référence' } elseif ($stat.risks) { "$($stat.risks) à revoir" } else { 'Aucun écart' }
    $Ui.AStatLearn.Text = switch ([int]$stat.lessons) { 0 {'Aucune fiche'} 1 {'1 fiche'} default {"$($stat.lessons) fiches"} }
    $Ui.AStatHistory.Text = switch ([int]$stat.versions) { 0 {'Aucune version'} 1 {'1 version'} default {"$($stat.versions) versions"} }
    $day = Read-BilanRepos "$dir\matin.date" ''
    $Ui.AStatMorning.Text = if ($day -match '^(\d{4})-(\d\d)-(\d\d)$') { "$($Matches[3])/$($Matches[2]) · 07 h" } else { 'Dès 07 h' }
}
function Start-ComparaisonHub([string]$op) {
    if ($script:ObsProcess -or $script:ObsDir -ne (Get-DossierRelecture) -or $script:ObsRows.Count -eq 0) { return }
    $row = $script:ObsRows[$script:ObsIndex]
    $Ui.AObsTitle.Text = "$($row.date)  ·  $($row.name)"
    $Ui.AObsTitle.ToolTip = $Ui.AObsTitle.Text + [Environment]::NewLine + $row.info
    $Ui.AObsCount.Text = "$($script:ObsIndex + 1) / $($script:ObsRows.Count)"
    $Ui.AObsRestore.IsEnabled = $false
    $Ui.AObsText.Clear()
    if ($ModeTest -and $op -ne 'diff') { return }
    try {
        $key = Split-Path $script:ObsDir -Leaf
        if ($key -cnotmatch '^[a-f0-9]{20}$' -or $row.id -cnotmatch '^[a-f0-9]{32}$' -or $row.after -cnotmatch '^[a-f0-9]{64}$' -or $op -notin 'diff','restore') { throw 'Sélection invalide' }
        $pi = New-Object Diagnostics.ProcessStartInfo
        $pi.FileName = Get-Pythonw
        $pi.Arguments = '-I -S -B "{0}\code-mode\historique.py" {1} {2} {3} {4}' -f $Ici,$op,$key,$row.id,$row.after
        $pi.UseShellExecute = $false
        $pi.CreateNoWindow = $true
        $pi.WindowStyle = 'Hidden'
        $pi.RedirectStandardOutput = $true
        $script:ObsRequest = $script:ObsDir
        $script:ObsOp = $op
        $script:ObsProcess = [Diagnostics.Process]::Start($pi)
        $script:ObsResult = $script:ObsProcess.StandardOutput.ReadToEndAsync()
        $Ui.AObsPrev.IsEnabled = $false
        $Ui.AObsNext.IsEnabled = $false
        $Ui.AObsHistory.IsEnabled = $false
        $Ui.AObsNote.Text = 'Vérification des versions…'
    } catch { $Ui.AObsNote.Text = 'Comparaison indisponible.' }
}
function Open-Observatoire([string]$key) {
    Open-Plis $Ui.AObsPanel
    $dir = $script:ObsDir
    $script:ObsKey = $key
    $Ui.AObsPanel.Visibility = 'Visible'
    $Ui.AObsNav.Visibility = 'Collapsed'
    $Ui.AObsTitle.ToolTip = $null
    $Ui.AObsText.Clear()
    if ($key -eq 'History') {
        $script:ObsIndex = 0
        $script:ObsRows = @()
        try { $versions = Read-BilanRepos "$dir\versions.json" '[]' | ConvertFrom-Json -ErrorAction Stop; $script:ObsRows = @($versions | Where-Object { $_.id }) } catch {}
        if ($script:ObsRows.Count) {
            $Ui.AObsNav.Visibility = 'Visible'
            Start-ComparaisonHub 'diff'
        } else {
            $Ui.AObsTitle.Text = 'Historique des corrections'
            $Ui.AObsNote.Text = 'Aucune version disponible.'
            $Ui.AObsText.Text = 'Les comparaisons apparaîtront ici après une correction testée.'
        }
    } else {
        $page = $script:ObsPages[$key]
        $Ui.AObsTitle.Text = $page[0]
        $Ui.AObsNote.Text = $page[2]
        $Ui.AObsText.Text = Read-BilanRepos (Join-Path $dir $page[1]) 'En attente de la première relecture au repos.'
    }
    $Ui.AObsText.ScrollToHome()
    $Ui.AObsPanel.BringIntoView()
}
foreach ($pageKey in 'Godot','Risks','Learn','History','Morning') {
    $Ui['AObs'+$pageKey].Add_Click({ param($sender) Open-Observatoire $sender.Tag })
}
$Ui.AObsClose.Add_Click({ $Ui.AObsPanel.Visibility = 'Collapsed' })
$Ui.AObsPrev.Add_Click({ if ($script:ObsIndex -gt 0) { $script:ObsIndex--; Start-ComparaisonHub 'diff' } })
$Ui.AObsNext.Add_Click({ if ($script:ObsIndex -lt ($script:ObsRows.Count-1)) { $script:ObsIndex++; Start-ComparaisonHub 'diff' } })
$Ui.AObsRestore.Add_Click({ if ($Ui.AObsRestore.IsEnabled) { Start-ComparaisonHub 'restore' } })

