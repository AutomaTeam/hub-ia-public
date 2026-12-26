# Tuto video, etape 4 : le montage. Plusieurs processus dessinent chacun leur part, puis ffmpeg assemble avec la bande-son.
#   -Vignettes 1.5,12,40 : seulement des images de controle a ces instants (secondes), dans <Travail>\controle.
param([Parameter(Mandatory)][string]$Travail, [string]$Sortie = '', [string]$Scenario = 'scenario', [int]$Part = -1, [int]$Parts = 9, [double[]]$Vignettes = @())
$ErrorActionPreference = 'Stop'
$Refs = 'PresentationCore', 'PresentationFramework', 'WindowsBase', 'System.Xaml', 'System.Web.Extensions'
Add-Type -AssemblyName $Refs
Add-Type -Path (Join-Path $PSScriptRoot 'Montage.cs') -ReferencedAssemblies ($Refs + 'System.Core')
$m = New-Object Montage($Travail, (Join-Path $PSScriptRoot "$Scenario.json"))
if ($Vignettes.Count) {
    $d = Join-Path $Travail 'controle'; [void](New-Item -ItemType Directory -Force $d); $i = 0
    foreach ($t in $Vignettes) { $i++; $m.Vignette($t, (Join-Path $d ('{0:00}.png' -f $i))) }
    "Durée : $([Math]::Round($m.Duree, 1)) s"; exit 0
}
$ff = (Get-Command ffmpeg -ErrorAction Stop).Source
if ($Part -ge 0) {   # un des processus de dessin
    $de = [int][Math]::Floor($m.NbImages * $Part / $Parts); $a = [int][Math]::Floor($m.NbImages * ($Part + 1) / $Parts)
    $psi = New-Object Diagnostics.ProcessStartInfo $ff
    $psi.Arguments = "-v error -y -f rawvideo -pix_fmt bgra -s 1920x1080 -r 60 -i - -vf scale=out_color_matrix=bt709:out_range=tv -c:v libx264 -preset ultrafast -crf 8 -pix_fmt yuv444p -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 -threads 2 `"$(Join-Path $Travail "part$Part.mkv")`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true
    $p = [Diagnostics.Process]::Start($psi)
    $m.Envoyer($de, $a, $p.StandardInput.BaseStream); $p.StandardInput.Close(); $p.WaitForExit(); exit $p.ExitCode
}
$procs = @(0..($Parts - 1) | ForEach-Object {
    $q = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" -Travail `"$Travail`" -Scenario $Scenario -Part $_ -Parts $Parts" -WindowStyle Hidden -PassThru
    [void]$q.Handle; $q.PriorityClass = 'BelowNormal'; $q })
$procs | ForEach-Object { $_.WaitForExit(); if ($_.ExitCode) { throw "Dessin en échec (code $($_.ExitCode))" } }
if (-not (Test-Path (Join-Path $Travail 'son.wav'))) { throw 'son.wav manque (son.py)' }
[IO.File]::WriteAllLines((Join-Path $Travail 'parts.txt'), [string[]]@(0..($Parts - 1) | ForEach-Object { "file 'part$_.mkv'" }))
$tuto = $Scenario -eq 'scenario'; $video = Join-Path $Sortie $(if ($tuto) { 'tuto.mp4' } else { "$Scenario.mp4" })
& $ff -v error -y -f concat -safe 0 -i (Join-Path $Travail 'parts.txt') -i (Join-Path $Travail 'son.wav') -map 0:v -map 1:a -map_metadata -1 -c:v libx264 -preset slow -tune animation -crf $(if ($tuto) { 25 } else { 22 }) -profile:v high -level 4.2 -pix_fmt yuv420p -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 -g 120 `
    -ac 2 -c:a aac -b:a 160k -movflags +faststart $video
if ($LASTEXITCODE) { throw 'ffmpeg' }
if ($tuto) {
$json = [pscustomobject]@{ duree = [Math]::Round($m.Duree, 2); chapitres = @($m.Scenes | ForEach-Object { [pscustomobject]@{ t = [Math]::Round($_.Debut, 2); titre = $_.Chapitre } }) } | ConvertTo-Json -Depth 4
[IO.File]::WriteAllText((Join-Path $Sortie 'tuto.json'), $json, (New-Object Text.UTF8Encoding($false)))
}
"Vidéo : $([Math]::Round((Get-Item $video).Length / 1MB, 1)) Mo, $([Math]::Round($m.Duree)) s"
