# Tableau de bord des mini-agents CPU.
$script:MiniOff = Join-Path $DonneesDir 'MiniAgents\auto.off'
$script:MiniModel = Join-Path $ModelesDir 'godot-qwen2.5-coder-3b-q4_k_m\qwen2.5-coder-3b-instruct.Q4_K_M.gguf'
$script:MiniHist = @{ Cpu=@(); Ram=@(); Gpu=@(); Vram=@() }
$script:MiniNames = @{ plan='Plan'; relecture='Relecture'; tests='Tests'; synthese='Synthèse'; data='JSON & lore'; doc='Doc'; refactor='Refactor' }
$script:MiniFrom = @{ manual='Manuel'; qwen='Qwen'; watch='Veille' }
$script:MiniPhases = @{ running='Calcul'; queued='En attente'; cancelled='Annulée'; error='Erreur'; done='Terminée' }
$script:MiniColors = @{ running='#C6CED4'; queued='#E0B15A'; cancelled='#98A3AC'; error='#F08A84'; done='#6FD6BB' }
$script:MiniSignature = '-'
$script:MiniLast = $null

function Set-CourbeAgents($key, $percent) {
    $values = $script:MiniHist[$key]
    $xs = @(); $ys = @()
    if ($null -ne $percent -and $values.Count) {
        if ($values.Count -eq 1) { $xs = 0,3; $ys = @(31-0.30*$values[0])*2 }
        else {
            $n = $values.Count; $step = 220.0 / ($n-1)
            $xs = New-Object double[] $n; $ys = New-Object double[] $n
            for ($i=0; $i -lt $n; $i++) { $xs[$i] = $step*$i; $ys[$i] = 31-0.30*$values[$i] }
        }
    }
    $line, $area = [QwenUi.Natif]::Courbe([double[]]$xs, [double[]]$ys, 32)
    $Ui["A${key}Line"].Points = $line
    $Ui["A${key}Area"].Points = $area
}

function Add-LigneAgent($job) {
    $row = New-Object Windows.Controls.Grid
    $row.Margin = '0,7,5,7'
    $time = [DateTimeOffset]::FromUnixTimeSeconds([long][Math]::Floor($job.stamp)).LocalDateTime.ToString('HH:mm:ss')
    $duration = if ($job.phase -notin 'running','queued') { '{0:N1} s' -f $job.seconds } else { '—' }
    $values = @($time, $script:MiniNames[$job.role], $script:MiniFrom[$job.source], $script:MiniPhases[$job.phase], $duration)
    $widths = @('70','1.2*','0.9*','80','53')
    for ($i=0; $i -lt 5; $i++) {
        $col = New-Object Windows.Controls.ColumnDefinition; $col.Width = $widths[$i]
        $row.ColumnDefinitions.Add($col)
        $t = New-Object Windows.Controls.TextBlock
        $t.Text = $values[$i]; $t.TextTrimming = 'CharacterEllipsis'; $t.VerticalAlignment='Center'
        $t.Foreground = Get-Brosse '#98A3AC'
        if ($i -eq 1) { $t.FontWeight='SemiBold'; $t.Foreground=Get-Brosse '#E9EDF0' }
        if ($i -eq 3) { $t.Foreground=Get-Brosse $script:MiniColors[$job.phase] }
        if ($i -in 0,4) { $t.FontFamily='Consolas'; $t.FontSize=12 }
        if ($i -eq 4) { $t.TextAlignment='Right' }
        [Windows.Controls.Grid]::SetColumn($t,$i); [void]$row.Children.Add($t)
    }
    [void]$Ui.AEvents.Children.Add($row)
}

function Update-AgentsHub($e) {
    $Sync.ChatCharge = [bool]($script:Chat -and ($script:Chat.Occupe -or $script:Chat.Prep))
    if ($Sync.ProjetCarte.dossier -ne $P.dossiers[0]) { $Sync.ProjetCarte = @{ dossier=$P.dossiers[0]; dir=(Get-DossierRelecture) } }
    Start-RelectureRepos
    Start-Renfort
    if (!$Win.IsVisible -or $Win.WindowState -eq 'Minimized') { return }
    $pct = @{ Cpu=$e.Cpu; Gpu=$e.GpuUtil; Ram=$null; Vram=$null }
    if ($e.Ram.Total) { $pct.Ram = 100*(1-$e.Ram.Libre/$e.Ram.Total) }
    if ($e.VramTotal) { $pct.Vram = 100*$e.VramUsed/$e.VramTotal }
    $fresh = $e -and -not [object]::ReferenceEquals($script:MiniLast, $e)
    if ($fresh) {
        $script:MiniLast = $e
        foreach ($k in $pct.Keys) {
            if ($null -eq $pct[$k]) { continue }
            $v = @($script:MiniHist[$k]) + @($pct[$k])
            if ($v.Count -gt 60) { $v = $v[-60..-1] }
            $script:MiniHist[$k] = $v
        }
    }
    if ($fresh) {
        foreach ($k in $pct.Keys) {
            $Ui["A$k"].Text = if ($null -ne $pct[$k]) { '{0:N0} %' -f $pct[$k] } else { '—' }
        }
    }
    $rows = @($e.Mini | Where-Object { $_ })
    $jobs = @($rows | Where-Object kind -eq 'job' | Sort-Object stamp -Descending)
    $running = @($jobs | Where-Object phase -eq 'running')
    $wait = @($jobs | Where-Object phase -eq 'queued').Count
    $monitors = @($rows | Where-Object kind -eq 'monitor')
    $sessions = @($rows | Where-Object kind -eq 'session')
    $autoCount = @($sessions | Where-Object phase -eq 'auto').Count
    $auto = -not [IO.File]::Exists($script:MiniOff)
    $ready = [IO.File]::Exists($script:MiniModel) -and [IO.File]::Exists((Join-Path $AiDir 'llama.cpp\llama-completion.exe'))
    $label = if (-not $ready) { 'Indisponible' } elseif ($running.Count) { "$($running.Count)/2 en calcul" } elseif ($wait) { "$wait en attente" } elseif ($sessions.Count) { if ($autoCount) { 'Auto' } else { 'Manuel' } } elseif (-not $script:CapacitesChoisies.codeMode) { 'Code Mode inactif' } elseif ($auto) { 'Auto' } else { 'Manuel' }
    $Ui.BtnMiniAgents.Content = "Mini-agents  ·  $label"
    if ($script:Chat -and $script:Chat.Vue) {
        $button = $script:Chat.Vue.FindName('CMiniAgents')
        if ($button) {
            $chatMode = if ($running.Count) { "$($running.Count)/2" } elseif ($script:Chat.Desc.env.HUB_MINI_AUTO -eq '1') { 'Auto' } elseif ($script:Chat.Desc.env.HUB_MINI_AGENTS -eq '1') { 'Manuel' } else { 'CPU' }
            $button.Content = "Agents · $chatMode"
        }
    }
    if ($Ui.Page6.Visibility -ne 'Visible') { return }
    Update-RelectureRepos
    Update-Renfort
    Update-Pilotage $e
    $perfMap = if ($Ui.AMapOn.IsChecked -and $e.Carte.Dossier -eq $P.dossiers[0]) { $e.Carte }
    Update-PerformanceHub $e $perfMap $running.Count $wait
    $Ui.AAuto.IsChecked = $auto
    $Ui.ASummary.Text = if ($ready) { "Gros modèle quand Qwen attend, sinon 3B sur CPU  ·  $($running.Count) sur 2 en calcul" } else { 'Moteur CPU indisponible · Vérifie Qwen2.5 Coder 3B et llama.cpp' }
    $Ui.AMode.Text = if ($auto) { 'Qwen choisit un ou deux rôles pour les tâches complexes.' } else { 'Qwen consulte les agents uniquement sur demande.' }
    $Ui.ASessions.Text = if ($sessions.Count) { "Sessions Qwen  ·  Auto  $autoCount   ·   Manuel  $($sessions.Count-$autoCount)" } else { 'Aucune session Qwen reliée aux agents' }
    $Ui.ANext.Text = if (-not $ready) { 'Réinstalle le modèle 3B ou le moteur du Hub.' } elseif (-not $script:CapacitesChoisies.codeMode) { 'Active Outils et Code Mode pour le modèle choisi.' } elseif ($auto) { 'Prochaine discussion  ·  Délégation automatique' } else { 'Prochaine discussion  ·  Sur demande' }
    $Ui.AQueue.Text = if ($wait) { "$wait en attente" } else { '' }
    $Ui.AWatch.Text = if ($monitors.Count) { "Veille active  ·  $($monitors.Count) dossier$(if ($monitors.Count -gt 1) { 's' })" } else { 'Veille du code  ·  inactive' }
    $Ui.AWatchInfo.Text = if (-not $monitors.Count) { 'Choisis un dossier pour faire relire les changements enregistrés.' } elseif ($monitors.phase -contains 'deferred') { 'Veille suspendue. Les changements seront regroupés avant la prochaine relecture.' } elseif ($monitors.phase -contains 'indexing') { 'Inventaire des sources en cours…' } else { "$(($monitors | Measure-Object files -Sum).Sum) fichiers suivis  ·  Contrôle toutes les 30 s après chaque avis" }
    $Ui.AWatchOpen.Content = if ($monitors.Count) { 'Voir la veille' } else { 'Configurer la veille' }
    $info = @{
        Cpu = "$($Machine.coeurs) cœurs  ·  $($Machine.logiques) threads"
        Ram = ('{0:N1} Go libres sur {1:N0}' -f ($e.Ram.Libre/1GB), ($e.Ram.Total/1GB))
        Gpu = if ($null -ne $e.GpuTemp) { "$($e.GpuTemp) °C  ·  " + ($Machine.gpu.nom -replace '^NVIDIA GeForce ','') } else { $Machine.gpu.nom }
        Vram = if ($null -ne $e.VramFree) { '{0:N0} Mio libres sur {1:N0} Gio' -f $e.VramFree, ($e.VramTotal/1024) }
               else { '{0:N1} Go utilisés sur {1:N0}' -f ($e.VramUsed/1024), ($e.VramTotal/1024) }
    }
    foreach ($k in $pct.Keys) {

        $Ui["A${k}Info"].Text = if ($null -ne $pct[$k]) { $info[$k] } else { 'Mesure indisponible' }
        if ($fresh -or $Ui["A${k}Line"].Points.Count -ne $script:MiniHist[$k].Count) { Set-CourbeAgents $k $pct[$k] }
    }
    foreach ($n in 1,2) {
        $task = $running | Where-Object slot -eq $n | Select-Object -First 1
        $Ui["ASlot$n"].Text = if ($task) { $script:MiniNames[$task.role] } elseif ($ready) { 'Disponible' } else { 'Hors ligne' }
        $Ui["ASlotInfo$n"].Text = if ($task) { "$($script:MiniFrom[$task.source])  ·  $(if ($task.threads) { "$($task.threads) threads" } else { 'gros modèle' })" } else { 'Aucun calcul' }
        $Ui["ASlotTime$n"].Text = if ($task) { "$([math]::Max(0,[int]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$task.stamp))) s" } else { '' }
    }
    $sig = ($jobs | ForEach-Object { "$($_.created)-$($_.phase)" }) -join ';'
    if ($script:MiniSignature -cne $sig) {
        $Ui.AEvents.Children.Clear()
        $Ui.AEmpty.Visibility = if ($jobs.Count) { 'Collapsed' } else { 'Visible' }
        $Ui.AColumns.Visibility = if ($jobs.Count) { 'Visible' } else { 'Collapsed' }
        foreach ($job in $jobs) { Add-LigneAgent $job }
        $script:MiniSignature = $sig
    }
}
$Ui.AAuto.Add_Click({
    try {
        if ($Ui.AAuto.IsChecked) { [IO.File]::Delete($script:MiniOff) }
        else {
            [void][IO.Directory]::CreateDirectory((Split-Path $script:MiniOff))
            [IO.File]::WriteAllText($script:MiniOff,'manual')
        }
        Show-Toast 'Réglage enregistré pour les prochaines discussions. Les sessions ouvertes gardent leur mode.' 'Vert'
    } catch { Show-Toast 'Impossible de modifier la délégation.' 'Rouge' }
    Update-AgentsHub $Sync.Etat
})
$Ui.ALaunch.Add_Click({ Start-MiniAgentsHub })
$Ui.AWatchOpen.Add_Click({ Start-MiniAgentsHub })
$Ui.BtnMiniAgents.Add_Click({ Select-PageHub 'agents' })


. (Join-Path $HubDir 'repos.ps1')
. (Join-Path $HubDir 'renfort.ps1')
. (Join-Path $HubDir 'performance.ps1')
. (Join-Path $HubDir 'pilotage.ps1')
