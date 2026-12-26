# Relecture autonome. Le processus léger se ferme avec cette instance du Hub.
$script:ReposProcess = $null
$script:ReposProchain = [datetime]::MinValue
$script:ReposBase = Join-Path $DonneesDir 'MiniAgents\Relectures'

function Start-RelectureRepos {
    if ($ModeTest -or -not $AgentsPresents -or ($script:ReposProcess -and -not $script:ReposProcess.HasExited) -or (Get-Date) -lt $script:ReposProchain) { return }
    $script:ReposProchain = (Get-Date).AddMinutes(1)
    try {
        $python = Get-Pythonw
        if (-not $python) { return }
        $worker = Join-Path $Ici 'code-mode\repos_hub.py'
        $script:ReposProcess = Start-Process -FilePath $python -ArgumentList ('-I -S -B "{0}" {1}' -f $worker,$PID) -WindowStyle Hidden -WorkingDirectory $Ici -PassThru
    } catch { $script:ReposProcess = $null }
}

function Get-DossierRelecture {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $path = $P.dossiers[0].TrimEnd('\').ToLowerInvariant()
        $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($path))
        $key = [BitConverter]::ToString($hash).Replace('-','').Substring(0,20).ToLowerInvariant()
        return Join-Path $script:ReposBase $key
    } finally { $sha.Dispose() }
}

function Read-BilanRepos($file, $fallback) {
    try { if ([IO.File]::Exists($file)) { return [IO.File]::ReadAllText($file) } } catch {}
    return $fallback
}

function Update-RelectureRepos {
    $dir = Get-DossierRelecture
    $folder = $P.dossiers[0].TrimEnd('\')
    $auto = $folder.StartsWith("$HOME\Desktop\PROJETS\", [StringComparison]::OrdinalIgnoreCase)
    $on = ($auto -or [IO.File]::Exists("$dir\autorise")) -and -not [IO.File]::Exists("$dir\pause")
    $Ui.ARestOn.IsChecked = $on
    $Ui.ARestTitle.Text = 'Relecture  ·  ' + [IO.Path]::GetFileName($folder)
    $Ui.ARestTitle.ToolTip = $folder
    $Ui.ARestStatus.Text = if (-not $on) { 'Désactivée pour ce projet' }
        elseif (-not $ModeTest -and (-not $script:ReposProcess -or $script:ReposProcess.HasExited)) { 'Agent indisponible · nouvel essai automatique' }
        else { Read-BilanRepos "$dir\statut.txt" 'Attente de 2 min sans clavier ni souris' }
    $Ui.ARestInfo.Text = Read-BilanRepos "$dir\bilan.txt" 'Lecture seule  ·  Contrôles locaux toutes les 15 min au repos'
    $Ui.ARestReport.IsEnabled = [IO.File]::Exists("$dir\rapport.txt")
    $Ui.ARestReport.ToolTip = "$dir\rapport.txt"
}

$Ui.ARestOn.Add_Click({
    if ($ModeTest) { return }
    try {
        $dir = Get-DossierRelecture
        [void][IO.Directory]::CreateDirectory($dir)
        if ($Ui.ARestOn.IsChecked) {
            [IO.File]::WriteAllText("$dir\autorise",'1')
            [IO.File]::Delete("$dir\pause")
        } else {
            if ($Ui.AMapOn.IsChecked) { [IO.File]::WriteAllText("$dir\carte.on",'1') }
            [IO.File]::WriteAllText("$dir\pause",'1')
        }
        Update-RelectureRepos
    } catch { Show-Toast 'Impossible de modifier la relecture automatique.' 'Rouge' }
})
$Ui.ARestReport.Add_Click({
    $file = Join-Path (Get-DossierRelecture) 'rapport.txt'
    try { Show-Texte 'Hub IA  /  Relecture au repos' ([IO.File]::ReadAllText($file)) }
    catch { Show-Toast 'Rapport indisponible.' 'Jaune' }
})
$Ui.ARestTasks.Add_Click({ Select-PageHub 'suivi' -route 'suivi/active' })
