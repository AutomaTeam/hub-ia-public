# Vue de l'onglet Agents. Aucun appel réseau, aucune inférence.
$script:PerfRead = [datetime]::MinValue
function Show-ImpactHub {
    if ($script:PerfMode -ne 'Impact') { return }
    $m = $Sync.Etat.Carte
    $Ui.APerfText.Text = if ($m -and $m.Dossier -eq $P.dossiers[0] -and $Ui.AMapOn.IsChecked) {
        $m.Impact($Ui.APerfQuery.Text)
    } else { 'Active la cartographie et attends la première indexation au repos.' }
    $Ui.APerfText.ScrollToHome()
}
function Open-PerformanceHub([string]$mode) {
    Open-Plis $Ui.APerfPanel
    $dir = Get-DossierRelecture
    $script:PerfMode = $mode
    $Ui.APerfPanel.Visibility = 'Visible'
    $Ui.APerfQuery.Visibility = 'Collapsed'
    switch ($mode) {
        'Impact' {
            $Ui.APerfTitle.Text = 'Impact de la modification'
            $Ui.APerfNote.Text = 'Saisis un nom de fichier ou un chemin. Les liens locaux sont suivis sur trois niveaux. Les références dynamiques peuvent manquer.'
            $Ui.APerfQuery.Visibility = 'Visible'
            Show-ImpactHub
            [void]$Ui.APerfQuery.Focus()
        }
        'Sandbox' {
            $Ui.APerfTitle.Text = 'Bac à sable  ·  Validation des corrections'
            $Ui.APerfNote.Text = 'Chaque correctif est vérifié sur une copie temporaire. Contrôles de syntaxe et des déclarations, sans exécuter le programme. Le journal des corrections indique le résultat final.'
            $Ui.APerfText.Text = Read-BilanRepos "$dir\validation.txt" 'Aucune nouvelle correction à tester sur ce projet.'
        }
        'Game' {
            $Ui.APerfTitle.Text = 'Optimisation Godot  ·  Scripts et ressources'
            $Ui.APerfNote.Text = 'Appels répétés par image et ressources sans référence explicite. Ces pistes restent en lecture seule.'
            $Ui.APerfText.Text = Read-BilanRepos "$dir\optimisation.txt" 'En attente de la première analyse au repos.'
        }
    }
    $Ui.APerfText.ScrollToHome()
    $Ui.APerfPanel.BringIntoView()
}
function Update-PerformanceHub($e,$m,[int]$actifs,[int]$attente) {
    $dir = $Sync.ProjetCarte.dir
    $now = Get-Date
    if ($script:PerfDir -ne $dir) {
        $script:PerfDir = $dir
        $script:PerfMode = ''
        $Ui.APerfPanel.Visibility = 'Collapsed'
        $Ui.APerfQuery.Clear()
        $Ui.APerfText.Clear()
        $script:PerfRead = [datetime]::MinValue
    }
    $stat = $e.DebitHub
    $Ui.APerfPriority.Text = if ($e.Busy -or $Sync.ChatCharge) { 'Priorité à la réponse de Qwen' }
        elseif ($Sync.ModeCharge -eq 'pause') { 'En pause' }
        elseif ($e.DelaiDebit -gt 0) { "Travail de fond suspendu $($e.DelaiDebit) s : Qwen ralentissait" }
        elseif (-not $e.Props) { 'Serveur arrêté' }
        elseif ($e.ProfilCharge -in 'charge','gpu','ram','labo') { 'Travail de fond suspendu' }
        else { 'Surveillance active' }
    $Ui.APerfSpeed.Text = if ($stat) { '{0:N1} t/s' -f $stat.Dernier } else { '—' }
    $Ui.APerfMedian.Text = if ($stat.Reference) { 'Médiane   {0:N1} t/s' -f $stat.Reference } else { 'Étalonnage' }
    if ($script:PerfLast -ne $stat.Id) {
        $script:PerfLast = $stat.Id
        $points = New-Object Windows.Media.PointCollection
        $zone = New-Object Windows.Media.PointCollection
        if ($stat.Serie.Count -gt 1) {
            $max = [double]($stat.Serie | Measure-Object -Maximum).Maximum
            $zone.Add([Windows.Point]::new(0,42))
            for ($n=0;$n -lt $stat.Serie.Count;$n++) {
                $pnt = [Windows.Point]::new(184*$n/($stat.Serie.Count-1),40-37*$stat.Serie[$n]/$max)
                $points.Add($pnt)
                $zone.Add($pnt)
            }
            $zone.Add([Windows.Point]::new(184,42))
        }
        $Ui.APerfTrend.Points = $points
        $Ui.APerfArea.Points = $zone
    }
    $Ui.APerfRam.Text = if (-not $m) { '—' } elseif ($m.OctetsIndex -lt 1MB) { '{0:N1} Ko' -f ($m.OctetsIndex/1KB) } else { '{0:N1} Mo' -f ($m.OctetsIndex/1MB) }
    $Ui.APerfTerms.Text = if ($m) { "$($m.Mots) termes  ·  $($m.Fichiers) fichiers" } elseif ($e.ProfilCharge -eq 'ram') { 'Cache libéré' } else { 'Index indisponible' }
    $Ui.APerfJobs.Text = "$actifs / 2"
    $Ui.APerfQueue.Text = if ($attente) { "$attente en attente" } elseif ($e.ProfilCharge -in 'repos','nuit') { 'Veille disponible' } elseif ($e.ProfilCharge -in 'auto','eco') { 'Aucune file active' } else { 'Fond en pause' }
    $Ui.APerfImpactStat.Text = if ($m) { "$($m.Liens) liens" } else { '—' }
    $Ui.APerfSandboxStat.Text = if ($Ui.AFixOn.IsChecked -and $Ui.ARestOn.IsChecked -and -not [IO.File]::Exists("$dir\corrections.off")) { 'Actif' } else { 'Inactif' }
    if ($now -ge $script:PerfRead) {
        $script:PerfRead = $now.AddSeconds(10)
        $n = Read-BilanRepos "$dir\optimisation.count" ''
        $Ui.APerfGameStat.Text = if (-not $Ui.ARestOn.IsChecked) { 'Pause' } elseif ($script:PerfNoGodot) { 'Aucun fichier' } elseif ($n -eq '1') { '1 piste' } elseif ($n -match '^\d+$') { "$n pistes" } else { 'Veille' }
    }
    if ($script:PerfMapDate -ne $m.Date) { $script:PerfMapDate = $m.Date; Show-ImpactHub }
}
foreach ($kPerf in 'Impact','Sandbox','Game') {
    $Ui["APerf$kPerf"].Add_Click({ param($sender) Open-PerformanceHub $sender.Tag })
}
$Ui.APerfQuery.Add_TextChanged({ Show-ImpactHub })
$Ui.APerfClose.Add_Click({ $script:PerfMode=''; $Ui.APerfPanel.Visibility='Collapsed' })

