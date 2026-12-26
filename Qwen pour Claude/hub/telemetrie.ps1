# Lecture dans le runspace de surveillance. Le tableau est immuable après publication.
$cacheAgents = @{}
function Read-SignauxAgents([string]$dir) {
    if (-not [IO.Directory]::Exists($dir)) { return }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $new = @{}
    foreach ($path in [IO.Directory]::EnumerateFiles($dir, '*.json')) {
        try {
            $f = [IO.FileInfo]::new($path)
            if ($f.Length -gt 1024 -or $f.Name -notmatch '^(session|monitor|job)-[a-f0-9]{32}\.json$') { continue }
            $entry = $cacheAgents[$path]
            if (-not $entry -or $entry.tick -ne $f.LastWriteTimeUtc.Ticks) {
                $entry = @{ tick=$f.LastWriteTimeUtc.Ticks; data=([IO.File]::ReadAllText($path) | ConvertFrom-Json -ErrorAction Stop) }
            }
            $new[$path] = $entry
            $a = $entry.data
            if ($a.kind -notin 'job','session','monitor') { continue }
            if ($a.kind -eq 'job' -and ($a.role -notin 'plan','relecture','tests','synthese','data','doc','refactor' -or ($now-$a.stamp) -gt 86400)) { continue }
            if ($a.kind -ne 'job' -or $a.phase -in 'running','queued') {
                $owner = [Diagnostics.Process]::GetProcessById([int]$a.owner)
                try {
                    if ($owner.ProcessName -notin 'python','pythonw' -or ([DateTimeOffset]$owner.StartTime).ToUnixTimeSeconds() -gt $a.created + 1) { continue }
                } finally { $owner.Dispose() }
                if ($a.phase -eq 'running' -and ($now-$a.stamp) -gt 130) { continue }
            }
            $a
        } catch { continue }
    }
    $script:cacheAgents = $new
}
