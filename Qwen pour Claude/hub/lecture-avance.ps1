# Lecture d'avance : dès que Qwen est prêt, une session cachée lui fait lire les consignes et les outils, communs à toutes les
# discussions. Il s'arrête au premier mot. Mesuré le 30/12/2026 : premier mot de ta première demande en 2,3 s au lieu de 7,0.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
# Une fois par démarrage du moteur (ensuite il les a en mémoire). Rien n'est enregistré : ni discussion, ni dépôt Git (crochets coupés).
$AvanceMaxSec = 60
$script:Avance = $null          # session en cours : Proc, Ligne, Fin
$script:AvanceVoulue = $null    # discussion prête, en attente du moteur
$script:AvanceFaite = ''

function Get-CleAvance($d, $moteur) { return "$moteur|" + ((@($d.args) -join '|') -replace 'Qwen \d\d/\d\d \d\d:\d\d', '') }
# appelé quand Claude Code est prêt (Start-ClaudeChat) : seulement une nouvelle discussion, sans message qui attend
function Request-LectureAvance($d) {
    $c = $script:Chat
    $script:AvanceVoulue = $(if (-not $c.Commence -and -not $c.EnAttente -and @($d.args) -notcontains '--resume' -and @($d.args) -notcontains '--continue') { $d } else { $null })
}
# un message part, ou la discussion change : le moteur est à toi tout de suite, et garde ce qu'il a déjà lu
function Stop-LectureAvance {
    $script:AvanceVoulue = $null
    $a = $script:Avance; $script:Avance = $null
    if ($a) { try { $a.Proc.StandardInput.Close() } catch { }; [void][QwenUi.Natif]::Fermer($a.Proc, 200) }
}
function New-ReglagesAvance($d) {
    $i = [array]::IndexOf([string[]]@($d.args), '--settings')
    if ($i -lt 0) { return $null }
    $r = [IO.File]::ReadAllText([string]$d.args[$i + 1]) | ConvertFrom-Json
    foreach ($k in 'hooks', 'statusLine') { $r.PSObject.Properties.Remove($k) }
    Add-Member -InputObject $r -NotePropertyName disableAllHooks -NotePropertyValue $true -Force
    $f = Join-Path $QwenConfigDir 'reglages-avance.json'
    [IO.File]::WriteAllText($f, ($r | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    $arg = @($d.args); $arg[$i + 1] = $f
    return , $arg
}
function Step-LectureAvance($e) {
    $a = $script:Avance; $c = $script:Chat
    if ($a) {
        if ($a.Proc.HasExited -or [datetime]::UtcNow -gt $a.Fin) { Stop-LectureAvance; return }
        while ($a.Ligne.IsCompleted) {
            $l = $(if ($a.Ligne.IsFaulted) { $null } else { $a.Ligne.Result })
            if ($null -eq $l -or $l.Contains('"message_start"') -or $l.StartsWith('{"type":"result"')) { Stop-LectureAvance; return }
            $a.Ligne = $a.Proc.StandardOutput.ReadLineAsync()
        }
        return
    }
    $d = $script:AvanceVoulue
    if (-not $d) { return }
    if (-not $c -or $c.Commence -or $c.Occupe -or $c.EnAttente) { $script:AvanceVoulue = $null; return }
    if (-not $e.Props -or $e.Starting -or $e.Busy) { return }
    $script:AvanceVoulue = $null
    $cle = Get-CleAvance $d $e.Owner
    if ($cle -eq $script:AvanceFaite) { return }
    $script:AvanceFaite = $cle
    $arg = New-ReglagesAvance $d
    if (-not $arg) { return }
    $psi = New-Object Diagnostics.ProcessStartInfo $d.exe
    $psi.Arguments = (@($arg) + @('-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--include-partial-messages', '--no-session-persistence') | ForEach-Object { Format-ArgWin ([string]$_) }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.WorkingDirectory = $d.dossier
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -match '^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)') { $psi.EnvironmentVariables.Remove($k) } }
    foreach ($v in $d.env.PSObject.Properties) { $psi.EnvironmentVariables[$v.Name] = [string]$v.Value }
    $x = [Diagnostics.Process]::Start($psi)
    $x.StandardInput.WriteLine('{"type":"user","message":{"role":"user","content":"ok"}}'); $x.StandardInput.Flush()
    $script:Avance = @{ Proc = $x; Ligne = $x.StandardOutput.ReadLineAsync(); Fin = [datetime]::UtcNow.AddSeconds($AvanceMaxSec) }
}
