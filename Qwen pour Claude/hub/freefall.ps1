# Une requête par processus. Aucune écoute ni minuterie active au repos.
$script:FFRoot = Join-Path $Ici 'freefall-hub'
$script:FFJob = $null
$script:FFTimer = [Windows.Threading.DispatcherTimer]::new()
$script:FFTimer.Interval = [TimeSpan]::FromMilliseconds(100)

function Set-FFMessage($step,$title,$detail,$color='#6FD6BB') {
    $Ui.FFStep.Text = $step
    $Ui.FFStep.Foreground = Get-Brosse $color
    $Ui.FFTitle.Text = $title
    $Ui.FFDetail.Text = $detail
}
function Set-FFMode([string]$mode) {
    $free = $mode -in 'idle','review'
    $list = $mode -eq 'list'
    $mic = $mode -eq 'mic'
    $Ui.FFMicState.Text = if ($mic) { 'Écoute en cours' } else { 'Micro coupé' }
    $Ui.FFMicState.Foreground = Get-Brosse $(if ($mic) { '#6FD6BB' } else { '#98A3AC' })
    $Ui.FFMicLabel.Text = if ($mic) { 'Arrêter' } else { 'Dicter' }
    $Ui.FFMic.IsEnabled = $free -or $mic -or $list
    $Ui.FFApply.Visibility = if ($mode -eq 'review') { 'Visible' } else { 'Collapsed' }
    $Ui.FFCancel.Visibility = if ($mode -in 'idle','list','run') { 'Collapsed' } else { 'Visible' }
    $Ui.FFText.IsReadOnly = -not ($free -or $list)
    $Ui.FFGpu.IsEnabled = $free -or $list
    $Ui.FFWindows.IsEnabled = $free
    $Ui.FFRefresh.IsEnabled = $free
    $Ui.FFSamples.IsEnabled = $free -or $list
    foreach ($b in $Ui.FFPrepare,$Ui.FFAsk) { $b.IsEnabled = $free -or $list }
}
function Stop-Freefall([string]$reason='Commande annulée') {
    $script:FFTimer.Stop()
    $job = $script:FFJob
    $script:FFJob = $null
    if ($job) {
        try {
            $job.Proc.StandardInput.Close()
            if (!$job.Proc.HasExited -and $job.Mode -notin 'review','run') { $job.Proc.Kill() }
        } catch {} finally { $job.Proc.Dispose() }
    }
    Set-FFMode 'idle'
    if ($reason) { Set-FFMessage 'Aperçu' $reason 'Prépare une action pour voir ici son effet et sa destination.' }
}
function Set-FFWindows($items) {
    $Ui.FFWindows.Items.Clear()
    [void]$Ui.FFWindows.Items.Add([PSCustomObject]@{label='Aucune fenêtre sélectionnée';target=$null})
    foreach ($item in $items) {
        [void]$Ui.FFWindows.Items.Add([PSCustomObject]@{label="$($item.app)   ·   $($item.title)";target=$item})
    }
    $Ui.FFWindows.SelectedIndex = 0
    $n = $Ui.FFWindows.Items.Count - 1
    $Ui.FFCount.Text = if ($n) { "Fenêtres compatibles   ·   $n" } else { 'Ouvre le Bloc-notes, un navigateur ou l''Explorateur, puis actualise.' }
}
# Le moteur direct reste le choix initial. Le GPU exige une mesure récente du pilote.
$script:FFMinVram = 192
function Get-FFVramLibre($state) {
    if ($null -eq $state.VramFree -or !$state.VramStamp) { return }
    $age = ([datetime]::UtcNow - $state.VramStamp).TotalSeconds
    if ($age -ge 0 -and $age -le 8) { return $state.VramFree }
}
function Get-FFRepli($state, [bool]$priorite) {
    if ($priorite -or $state.Busy -or $state.Starting -or $state.ProfilCharge -in 'qwen','labo','ralenti') {
        return 'Qwen prioritaire'
    }
    $libre = Get-FFVramLibre $state
    if ($null -eq $libre) { return 'VRAM libre inconnue' }
    if ($libre -lt $script:FFMinVram) { return "VRAM insuffisante ($libre Mio libres)" }
    if ($state.GpuUtil -ge 80 -or $state.GpuTemp -ge 83) { return 'GPU occupé ou chaud' }
}
function Update-FFMoteur($state) {
    $libre = Get-FFVramLibre $state
    $vram = if ($null -ne $libre) { "$libre Mio de VRAM libres" } else { 'VRAM libre inconnue' }
    if (!$Ui.FFGpu.IsChecked) {
        $Ui.FFEngine.Text = "CPU direct   ·   $vram   ·   Sans modèle"
        return
    }
    $raison = Get-FFRepli $state ($Sync.ChatCharge -or $script:Chat.Occupe)
    $Ui.FFEngine.Text = if ($raison) { "CPU   ·   $raison   ·   GPU à partir de $script:FFMinVram Mio libres" }
                         else { "GPU max   ·   $vram   ·   Correction des fautes de frappe" }
}
function Start-Freefall([string]$op) {
    if ($script:FFJob.Mode -eq 'run') { return }
    $hadReview = $script:FFJob.Mode -eq 'review'
    Stop-Freefall ''
    if ($op -eq 'list') {
        Update-FFMoteur $Sync.Etat
        if ($hadReview) { Set-FFMessage 'Aperçu' 'Liste actualisée' 'Prépare à nouveau la commande.' }
        Set-FFWindows @()
        if ($ModeTest) { return }
        $Ui.FFCount.Text = 'Recherche des fenêtres…'
    }
    if ($op -in 'plan','assist' -and !$Ui.FFText.Text.Trim()) {
        Set-FFMessage 'Commande' 'Écris ou dicte une phrase' 'Tu peux aussi choisir un exemple ci-dessous.'
        [void]$Ui.FFText.Focus()
        return
    }
    if ($ModeTest -and $op -ne 'plan') { return }
    if ($op -eq 'assist' -and ($Sync.Etat.Busy -or (Test-ChatActif) -or $Sync.Etat.ProfilCharge -in 'labo','qwen','ralenti' -or $Sync.Etat.Starting)) {
        Set-FFMessage 'QWEN OCCUPÉ' 'Qwen est réservé à la session en cours' 'Utilise Préparer pour les commandes directes.' '#E0B15A'
        return
    }
    $gpu = $op -in 'assist','plan' -and [bool]$Ui.FFGpu.IsChecked
    $fallback = $null
    if ($gpu) {
        $fallback = Get-FFRepli $Sync.Etat ($ModeTest -or $Sync.ChatCharge -or $script:Chat.Occupe)
        if ($fallback) { $gpu = $false }
    }
    $p = [Diagnostics.Process]::new()
    try {
        $info = $p.StartInfo
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $info.WorkingDirectory = $script:FFRoot
        if ($op -eq 'mic') {
            $Ui.FFSound.Visibility = 'Collapsed'
            $info.FileName = Join-Path $PSHOME 'powershell.exe'
            $info.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -STA -File "dictate.ps1"'
            Set-FFMessage 'Dictée Windows' 'Parle maintenant…' 'Une phrase en français. Tu pourras la relire avant de préparer la commande.'
        } else {
            $info.FileName = Join-Path (Split-Path (Get-Pythonw)) 'python.exe'
            $info.Arguments = '-I -S -B bridge.py'
            if ($op -ne 'list') {
                Set-FFMessage 'Analyse' 'Préparation en cours…' $(if ($gpu) { 'Comparaison des commandes sur le GPU…' } elseif ($op -eq 'assist') { 'Interprétation locale si nécessaire.' } else { 'Commande directe sur le CPU.' })
            }
        }
        if (!$p.Start()) { throw 'Freefall' }
        $script:FFJob = @{Proc=$p;Mode=$op;End=[datetime]::UtcNow.AddSeconds(15);Read=$p.StandardOutput.ReadLineAsync()}
        if ($op -ne 'mic') {
            $data = @{op=$op;text=$Ui.FFText.Text;target=$Ui.FFWindows.SelectedItem.target;gpu=$gpu;fallback=$fallback}
            if ($op -eq 'list') { $data = @{op='list'} }
            $json = ConvertTo-Json -InputObject $data -Depth 5 -Compress
            $p.StandardInput.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json)))
            $p.StandardInput.Flush()
        }
        Set-FFMode $op
        $script:FFTimer.Start()
    } catch {
        if (!$script:FFJob) { $p.Dispose() }
        Stop-Freefall ''
        Set-FFMessage 'INDISPONIBLE' 'Impossible de démarrer Freefall' 'Vérifie Python 3.11 ou plus récent et les fichiers du module.' '#E0B15A'
    }
}
function Confirm-Freefall {
    $job = $script:FFJob
    if ($job.Mode -ne 'review') { return }
    if ($ModeTest -or !$Win.IsActive -or !$Ui.Page7.IsVisible -or [datetime]::UtcNow -ge $job.End) {
        Stop-Freefall 'Aperçu annulé'
        return
    }
    try {
        $job.Mode = 'run'
        $job.End = [datetime]::UtcNow.AddSeconds(12)
        Set-FFMode 'run'
        $job.Proc.StandardInput.WriteLine('CONFIRM')
        $job.Proc.StandardInput.Close()
        $job.Read = $job.Proc.StandardOutput.ReadLineAsync()
        Set-FFMessage 'Exécution' $Ui.FFTitle.Text 'Échap interrompt la saisie dans le Bloc-notes.'
    } catch { Stop-Freefall 'Commande interrompue' }
}
function Update-Freefall {
    $job = $script:FFJob
    if (!$job) { return }
    try {
        if ([datetime]::UtcNow -ge $job.End) {
            Stop-Freefall $(if ($job.Mode -eq 'review') { 'Aperçu expiré' } else { 'Délai dépassé' })
            return
        }
        if ($job.Mode -eq 'review') {
            if ($job.Proc.HasExited) { Stop-Freefall 'Aperçu expiré' }
            return
        }
        if (!$job.Read.IsCompleted) { return }
        $line = $job.Read.GetAwaiter().GetResult()
        if (!$line) { throw 'Freefall' }
        $reply = ConvertFrom-Json -InputObject $line
        if ($reply.error) {
            Stop-Freefall ''
            if ($reply.noInput) {
                $Ui.FFSound.Visibility = 'Visible'
                Set-FFMessage 'ENTRÉE AUDIO' 'Microphone indisponible' $reply.error '#E0B15A'
            } else { Set-FFMessage 'À VÉRIFIER' 'Action interrompue' $reply.error '#E0B15A' }
        } elseif ($job.Mode -eq 'list') {
            Stop-Freefall ''
            Set-FFWindows $reply.windows
        } elseif ($job.Mode -eq 'mic' -and $reply.transcript) {
            Stop-Freefall ''
            $Ui.FFText.Text = $reply.transcript
            $Ui.FFText.CaretIndex = $Ui.FFText.Text.Length
            [void]$Ui.FFText.Focus()
            Set-FFMessage 'Dictée terminée' 'Relis la phrase' 'Corrige-la si besoin, puis clique sur Préparer.'
        } elseif ($job.Mode -in 'plan','assist' -and $reply.preview) {
            $job.Refresh = $reply.preview.refresh
            $job.Mode = 'review'
            $job.End = [datetime]::UtcNow.AddSeconds(44)
            Set-FFMode 'review'
            Set-FFMessage ($reply.preview.source + '  ·  à confirmer') $reply.preview.title $reply.preview.detail
        } elseif ($job.Mode -eq 'run' -and $reply.done) {
            Stop-Freefall ''
            Set-FFMessage 'Commande transmise' $Ui.FFTitle.Text 'Prépare une nouvelle action pour continuer.'
            if ($reply.page -and $Pages.Contains($reply.page)) { Select-PageHub $reply.page }
            elseif ($job.Refresh -and $Ui.Page7.IsVisible) { Start-Freefall 'list' }
        } else { throw 'Freefall' }
    } catch {
        Stop-Freefall ''
        Set-FFMessage 'INDISPONIBLE' 'Aucune réponse de Freefall' 'Vérifie le moteur local et les permissions Windows.' '#E0B15A'
    }
}
$script:FFTimer.Add_Tick({ Update-Freefall })
$Ui.FFSound.Add_Click({ if (!$ModeTest) { Start-Process 'ms-settings:sound' } })
$Ui.FFGpu.Add_Click({
    if ($script:FFJob.Mode -eq 'review') { Stop-Freefall 'Mode modifié' }
    Update-FFMoteur $Sync.Etat
})
$Ui.FFRefresh.Add_Click({ Start-Freefall 'list' })
$Ui.FFPrepare.Add_Click({ Start-Freefall 'plan' })
$Ui.FFAsk.Add_Click({ Start-Freefall 'assist' })
$Ui.FFMic.Add_Click({ if ($script:FFJob.Mode -eq 'mic') { Stop-Freefall 'Dictée arrêtée' } else { Start-Freefall 'mic' } })
$Ui.FFCancel.Add_Click({ Stop-Freefall })
$Ui.FFApply.Add_Click({ Confirm-Freefall })
$Ui.FFText.Add_TextChanged({
    $Ui.FFGhost.Visibility = if ($Ui.FFText.Text.Length) { 'Collapsed' } else { 'Visible' }
    if ($script:FFJob.Mode -eq 'review') { Stop-Freefall 'Commande modifiée' }
})
$Ui.FFWindows.Add_SelectionChanged({ if ($script:FFJob.Mode -eq 'review') { Stop-Freefall 'Cible modifiée' } })
$Ui.FFText.Add_KeyDown({ param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'Return') {
        if (!$eventArgs.IsRepeat -and $Ui.FFPrepare.IsEnabled) { Start-Freefall 'plan' }
        $eventArgs.Handled = $true
    }
})
$Ui.FFSamples.AddHandler([Windows.Controls.Button]::ClickEvent,[Windows.RoutedEventHandler]{
    param($s,$a)
    $Ui.FFText.Text = [string]$a.OriginalSource.Content
    [void]$Ui.FFText.Focus()
    $Ui.FFText.CaretIndex = $Ui.FFText.Text.Length
})
$Win.Add_PreviewKeyDown({ param($s,$a)
    if ($a.Key -eq 'Escape' -and $script:FFJob -and $script:FFJob.Mode -ne 'run') { Stop-Freefall; $a.Handled=$true }
})
$Win.Add_Closing({ if ($script:FFJob -and $script:FFJob.Mode -ne 'run') { Stop-Freefall } })
$Win.Add_StateChanged({ if ($Win.WindowState -eq 'Minimized' -and $script:FFJob.Mode -eq 'mic') { Stop-Freefall 'Dictée arrêtée' } })

