# Agent de fond : un gros modèle CPU qui relit et cherche pendant les discussions. Voir code-mode\renfort.py.
$script:RenfortProcess = $null
$script:RenfortProchain = [datetime]::MinValue
$script:RenfortDir = Join-Path $DonneesDir 'MiniAgents\Renfort'
$script:RenfortOff = Join-Path $script:RenfortDir 'off'

function Start-Renfort {
    if ($ModeTest -or -not $AgentsPresents -or [IO.File]::Exists($script:RenfortOff) -or ($script:RenfortProcess -and -not $script:RenfortProcess.HasExited) -or (Get-Date) -lt $script:RenfortProchain) { return }
    $script:RenfortProchain = (Get-Date).AddMinutes(1)
    try {
        $python = Get-Pythonw
        if (-not $python) { return }
        $worker = Join-Path $Ici 'code-mode\renfort.py'
        $script:RenfortProcess = Start-Process -FilePath $python -ArgumentList ('-I -S -B "{0}" {1}' -f $worker,$PID) -WindowStyle Hidden -WorkingDirectory $Ici -PassThru
    } catch { $script:RenfortProcess = $null }
}

function Get-DossierRenfort { Join-Path $script:RenfortDir ([IO.Path]::GetFileName((Get-DossierRelecture))) }

function Update-Renfort {
    $dir = Get-DossierRenfort
    $on = -not [IO.File]::Exists($script:RenfortOff)
    $p = $script:RenfortProcess
    $vivant = $p -and -not $p.HasExited
    $Ui.ARenfortOn.IsChecked = $on
    $Ui.ARenfortStatus.Text = if (-not $on) { 'Désactivé  ·  RAM libérée' }
        elseif ($p -and $p.HasExited -and $p.ExitCode -eq 3) { 'Installe Qwen4 35B, Qwen3 Coder 30B ou Qwen2.5 Coder 7B pour l''utiliser' }
        elseif (-not $vivant) { 'Démarrage…' }
        else { Read-BilanRepos (Join-Path $script:RenfortDir 'statut.txt') 'Démarrage…' }
    $Ui.ARenfortInfo.Text = if (-not $Ui.ARestOn.IsChecked) { 'Projet non surveillé  ·  Active la relecture de ce projet pour qu''il soit examiné' }
        else { 'Travaille pendant les discussions  ·  Erreurs, travail à reprendre, tâches du suivi  ·  Lecture seule' }
    $rapport = Join-Path $dir 'rapport.txt'
    $Ui.ARenfortReport.IsEnabled = [IO.File]::Exists($rapport)
    $Ui.ARenfortReport.ToolTip = $rapport
    $Ui.ARenfortSend.IsEnabled = $on -and $vivant -and $Ui.ARestOn.IsChecked
}

# Points trouvés par l'agent de fond dans la dernière version : une carte dans la discussion, une seule fois par version,
# quand Qwen a fini. Ce que la relecture de Qwen a déjà signalé au même endroit n'est pas répété.
function Show-ConstatsFond([string]$fichier = (Join-Path (Get-DossierRenfort) 'etat.json')) {
    $c = $script:Chat
    if (-not $c -or -not $c.Commence -or $c.Occupe -or $c.Relecture -or $c.EnAttente -or [string]$c.Dossier -ne $script:P.dossiers[0]) { return }
    try {
        if (-not [IO.File]::Exists($fichier)) { return }
        $quand = [IO.File]::GetLastWriteTimeUtc($fichier); if ($c.FondVu -eq $quand) { return }
        $v = ([IO.File]::ReadAllText($fichier) | ConvertFrom-Json).version; $premier = -not $c.FondVu; $c.FondVu = $quand
    } catch { return }
    if (-not $v -or $c.FondTete -eq $v.tete) { return }
    $c.FondTete = [string]$v.tete
    if ($premier -and $quand -lt $c.OuvertA) { return }      # déjà là avant cette discussion : visible dans « Agents »
    $deja = @(foreach ($el in $c.Ui.CFil.Children) { if ($el.Tag -is [hashtable] -and $el.Tag.Constats) { $el.Tag.Constats.lignes | ForEach-Object { $_.constat } } })
    $l = @($v.constats | Where-Object { $k = $_; $k -and @($v.nouveaux) -contains $k.id -and -not @($deja | Where-Object { $_.fichier -eq $k.fichier -and [Math]::Abs([int]$_.ligne - [int]$k.ligne) -le 3 }).Count })
    . (Join-Path (Split-Path $HubDir) 'relecture\relecture.ps1')
    $tus = @((Get-MemoireRelecture $c.Dossier).ignores | ForEach-Object { [string]$_.id }); $l = @($l | Where-Object { $tus -notcontains [string]$_.id })
    if ($l.Count) { Show-ConstatsChat ([pscustomobject]@{ source = 'fond'; constats = $l; ecartes = $null; ignores = 0 }) '' }
}

function Send-MissionRenfort {
    $texte = $Ui.ARenfortText.Text.Trim()
    if ($ModeTest -or -not $texte -or -not $Ui.ARenfortSend.IsEnabled) { return }
    try {
        $file = Join-Path $script:RenfortDir 'file'
        [void][IO.Directory]::CreateDirectory($file)
        $id = '{0}-{1}' -f ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000), [guid]::NewGuid().ToString('N').Substring(0,6)
        $json = @{ id=$id; folder=$P.dossiers[0].TrimEnd('\'); mission=$texte; source='manual' } | ConvertTo-Json
        [IO.File]::WriteAllText("$file\$id.tmp", $json)
        [IO.File]::Move("$file\$id.tmp", "$file\$id.json")
        $Ui.ARenfortText.Clear()
        Show-Toast 'Mission confiée. La réponse arrivera dans Résultats.' 'Vert'
    } catch { Show-Toast 'Mission non enregistrée.' 'Rouge' }
}

$Ui.ARenfortOn.Add_Click({
    if ($ModeTest) { return }
    try {
        if ($Ui.ARenfortOn.IsChecked) { [IO.File]::Delete($script:RenfortOff); $script:RenfortProchain = [datetime]::MinValue; Start-Renfort }
        else {
            [void][IO.Directory]::CreateDirectory($script:RenfortDir)
            [IO.File]::WriteAllText($script:RenfortOff,'1')
        }
        Update-Renfort
    } catch { Show-Toast 'Impossible de modifier l''agent de fond.' 'Rouge' }
})
$Ui.ARenfortReport.Add_Click({
    try { Show-Texte 'Hub IA  /  Agent de fond  /  Avis à vérifier' ([IO.File]::ReadAllText((Join-Path (Get-DossierRenfort) 'rapport.txt'))) }
    catch { Show-Toast 'Résultats indisponibles.' 'Jaune' }
})
$Ui.ARenfortSend.Add_Click({ Send-MissionRenfort })
$Ui.ARenfortText.Add_KeyDown({ param($sender,$eventArgs) if ($eventArgs.Key -eq 'Return') { $eventArgs.Handled = $true; Send-MissionRenfort } })
