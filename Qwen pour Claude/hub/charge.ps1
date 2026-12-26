# Appelé depuis le runspace existant. Les mesures CPU, GPU et RAM sont mutualisées.
# Réutiliser les mesures déjà lues dans le journal. Aucune requête d'inférence.
# Valeurs en Mio. memory.total inclut la mémoire réservée par le pilote.
function Set-MesureNvidia($e, [string]$ligne) {
    $v = $ligne.Trim() -split '\s*,\s*'
    $e.VramFree = $null
    $e.VramStamp = $null
    if ($v.Count -lt 4 -or $v[0] -notmatch '^\d+$' -or $v[1] -notmatch '^\d+$') { return }
    $e.VramUsed = [double]$v[0]
    $e.VramTotal = [double]$v[1]
    if ($v[2] -match '^\d+$') { $e.GpuUtil = [int]$v[2] }
    if ($v[3] -match '^\d+$') { $e.GpuTemp = [int]$v[3] }
    if ($v.Count -ge 5 -and $v[4] -match '^\d+$' -and $e.VramTotal -gt 0 -and
        [double]$v[4] + $e.VramUsed -le $e.VramTotal + 1) {
        $e.VramFree = [double]$v[4]
        $e.VramStamp = [datetime]::UtcNow
    }
}

function Update-DebitHub($e, $now) {
    $idServeur = "$($e.Owner)|$($e.ModelFile)"
    if ($script:DebitServeur -ne $idServeur) {
        $script:DebitServeur = $idServeur
        $script:DebitId = $null
        $script:DebitStats = $null
        $script:DebitRepos = [datetime]::MinValue
    }
    $e.DelaiDebit = 0
    if (-not $e.Props) { return }
    $last = $null
    for ($i=$e.Reqs.Count-1; $i -ge 0; $i--) {
        $r = $e.Reqs[$i]
        if ($r.gn -ge 32 -and $r.gms -gt 0 -and $r.ntok -gt 0) { $last=$r; break }
    }
    if ($last -and $last.id -ne $script:DebitId) {
        $debit = 1000.0*$last.gn/$last.gms
        $series = @()
        foreach ($r in $e.Reqs) {
            if ($r.gn -lt 32 -or $r.gms -le 0 -or $r.ntok -le 0) { continue }
            if ([Math]::Abs([double]$r.ntok-$last.ntok) -gt [Math]::Max(4096.0,0.30*$last.ntok)) { continue }
            if ($r.id -ne $last.id) { $series += 1000.0*$r.gn/$r.gms }
        }
        if ($series.Count -gt 9) { $series = @($series[-9..-1]) }
        $mediane = 0.0
        if ($series.Count -ge 3) {
            $sorted = @($series | Sort-Object)
            $mid = [int][Math]::Floor($sorted.Count/2)
            $mediane = ($sorted[$mid]+$sorted[($sorted.Count-1-$mid)])/2.0
            if ($script:DebitId -and $debit -lt 0.75*$mediane) { $script:DebitRepos=$now.AddSeconds(120) }
        }
        $script:DebitStats = @{ Dernier=$debit; Reference=$mediane; Serie=@($series)+@($debit); Id=$last.id }
        $script:DebitId = $last.id
    }
    $e.DebitHub = $script:DebitStats
    if ($script:DebitRepos -gt $now) { $e.DelaiDebit = [int][Math]::Ceiling(($script:DebitRepos-$now).TotalSeconds) }
}

# Part du processeur prise par l'agent de fond (renfort.py). Elle ne compte pas comme une activité du PC.
function Get-ChargeRenfort([string]$signal) {
    try {
        $f = Join-Path (Split-Path $signal) 'Renfort\charge.txt'
        if (([datetime]::UtcNow - [IO.File]::GetLastWriteTimeUtc($f)).TotalSeconds -lt 30) { return [double][IO.File]::ReadAllText($f) }
    } catch {}
    return 0.0
}
function Get-ProfilCharge($e,$mode,$repos,$heure,$chat) {
    $cpu = if ($null -ne $e.Cpu) { $e.Cpu - [double]$e.CpuRenfort }
    if ($mode -eq 'pause') { return 'pause' }
    if ($chat -or $e.FilLabo.occupe -or $e.Busy -or $e.Starting -or ($e.Owner -and -not $e.Props)) { return 'qwen' }
    if ($e.Labo.current -or $e.Labo.tuner.status -eq 'en cours') { return 'labo' }
    if ($e.Ram.Libre -lt 6GB) { return 'ram' }
    if ($cpu -ge 75 -or $null -eq $cpu) { return 'charge' }
    if ($e.GpuUtil -ge 65) { return 'gpu' }
    if ($e.DelaiDebit -gt 0) { return 'ralenti' }
    foreach ($j in $e.Mini) {
        if ($j.kind -eq 'job' -and $j.source -ne 'watch' -and $j.phase -in 'running','queued') { return 'agents' }
    }
    if ($mode -eq 'eco') { return 'eco' }
    if ($repos -ge 120 -and $cpu -lt 30) {
        if ($heure -lt 7 -or $heure -ge 23) { return 'nuit' }
        return 'repos'
    }
    return 'auto'
}
function Update-ChargeHub($e,$sync) {
    $now = Get-Date
    Update-DebitHub $e $now
    $e.CpuRenfort = Get-ChargeRenfort $sync.SignalCharge
    $profil = Get-ProfilCharge $e $sync.ModeCharge ([QwenUi.Natif]::Repos()) $now.Hour $sync.ChatCharge
    $e.ProfilCharge = $profil
    if (-not $sync.Essai -and ($profil -ne $script:DernierProfil -or ($now-$script:DateProfil).TotalSeconds -ge 20)) {
        $path = $sync.SignalCharge
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText("$path.tmp",$profil)
        if ([IO.File]::Exists($path)) { [IO.File]::Replace("$path.tmp",$path,[NullString]::Value) }
        else { [IO.File]::Move("$path.tmp",$path) }
        $script:DernierProfil = $profil
        $script:DateProfil = $now
    }
    $target = $sync.ProjetCarte
    if (-not $target) { return }
    $f = Join-Path $target.dir 'carte.tsv'
    if ($script:CarteActive -and $script:CarteActive.Dossier -ne $target.dossier) { $script:CarteActive = $null }
    if ([IO.File]::Exists((Join-Path $target.dir 'carte.off')) -or -not [IO.File]::Exists($f) -or $profil -eq 'ram') {
        $script:CarteActive = $null
    } elseif ($profil -notin 'charge','gpu','qwen','labo','pause','ralenti' -and
              (-not $script:CarteActive -or $script:CarteActive.Date -ne [IO.File]::GetLastWriteTime($f))) {
        $script:CarteActive = [QwenUi.Natif+Carte]::new($target.dossier,$f)
    }
    $e.Carte = $script:CarteActive
    if (-not $script:CarteActive) { $script:SolutionsCache = $null }
    elseif ($profil -in 'repos','nuit','auto','eco' -and ($script:SolutionsDossier -ne $target.dossier -or $now -ge $script:SolutionsProchain)) {
        $script:SolutionsProchain = $now.AddSeconds(15)
        $file = Join-Path $target.dir 'solutions.json'
        $date = [IO.File]::GetLastWriteTimeUtc($file)
        if ($script:SolutionsDossier -ne $target.dossier -or $date -ne $script:SolutionsDate -or -not $script:SolutionsCache) {
            $script:SolutionsDossier = $target.dossier
            $script:SolutionsDate = $date
            $script:SolutionsCache = @{ Dossier=$target.dossier; ParNom=@{} }
            if ([IO.File]::Exists($file)) {
                try {
                    $saved = [IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop
                    foreach ($prop in $saved.PSObject.Properties) { $script:SolutionsCache.ParNom[$prop.Name] = $prop.Value }
                } catch {}
            }
        }
    }
    $e.Solutions = $script:SolutionsCache
}
$script:DateProfil = [datetime]::MinValue

