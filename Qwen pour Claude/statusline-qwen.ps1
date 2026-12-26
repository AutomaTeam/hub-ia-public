# Barre d'etat de Claude Code en mode Qwen (lancee par Claude Code apres chaque message ; recoit du JSON sur stdin).
# Affiche : modele du serveur | remplissage du contexte (barre + %) avant la compaction automatique | vitesse
# d'ecriture de la derniere reponse (+ MTP) | dossier.
# Fichier en ASCII : PowerShell 5.1 lit un .ps1 sans BOM en ANSI ; les symboles sont ecrits avec [char].
$ErrorActionPreference = 'SilentlyContinue'
[Console]::InputEncoding = [Text.Encoding]::UTF8
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$e = [char]27
function C($code, $txt) { "$e[${code}m$txt$e[0m" }
$sep = C '90' ' | '

$j = $null
try { $j = [Console]::In.ReadToEnd() | ConvertFrom-Json } catch {}
$port = 8080
$base = "http://127.0.0.1:$port"

# ---- modele et etat du serveur ----
$modele = C '31' 'serveur Qwen arrete'
$props = $null
try { $props = Invoke-RestMethod "$base/props" -TimeoutSec 1 } catch {}
# demarrage en arriere-plan lance par le menu (qwen-claude.ps1) : PID dans ce fichier
$AiDirSL = Join-Path (Split-Path $PSScriptRoot -Parent) ('Donn{0}es\GodotLocalAI' -f [char]0xE9)   # (plus la jonction : absente d'une installation neuve)
$dem = Join-Path $AiDirSL 'claude-llama-8080.demarrage.txt'
if (-not $props -and (Test-Path $dem)) {
    $id = 0; [void][int]::TryParse([string](Get-Content $dem -TotalCount 1), [ref]$id)
    if ($id -and (Get-Process -Id $id -ErrorAction SilentlyContinue)) { $modele = C '1;33' 'Qwen demarre... (la reponse attendra)' }
    else { $modele = C '31' 'echec du demarrage de Qwen (details en quittant : /exit)' }
}
if ($props) {
    $f = [IO.Path]::GetFileName([string]$props.model_path)
    $nom = if ($f -match 'Uncensored') { 'Qwen Uncensored' } elseif ($f -match 'Qwen4') { 'Qwen4 Q4' } else { $f }
    $modele = C '1;36' $nom
    # (pas d'indicateur "occupe" : la barre n'est pas redessinee quand Qwen finit, il resterait affiche)
    # reflexion : lue dans l'etat ecrit par qwen-claude.ps1 (ligne 2 = options du serveur), si c'est bien ce modele
    $etat = Join-Path $AiDirSL 'claude-llama-8080.etat.txt'
    if (Test-Path $etat) {
        $sig = [string](Get-Content $etat -TotalCount 2 | Select-Object -Last 1)
        if ($f -and $sig.Contains($f)) {
            if ($sig -match '--reasoning off') { $modele += C '33' ' sans reflexion' }
            # plafond : celui que Claude Code envoie (le --reasoning-budget du serveur ne sert plus qu'au mode Rapide du hub)
            elseif ([string]$env:MAX_THINKING_TOKENS -match '^\d+$' -and [int]$env:MAX_THINKING_TOKENS -in 1..4095) { $modele += C '33' " reflexion $env:MAX_THINKING_TOKENS" }
        }
    }
}

# ---- contexte : tokens de la derniere requete, compares a la fenetre de compaction automatique ----
$fenetre = 0
[void][int]::TryParse([string]$env:CLAUDE_CODE_AUTO_COMPACT_WINDOW, [ref]$fenetre)
if ($fenetre -le 0) { $fenetre = if ($j.context_window.context_window_size) { [int]$j.context_window.context_window_size } else { 200000 } }
$u = $j.context_window.current_usage
$utilise = 0
if ($u) { $utilise = [int]$u.input_tokens + [int]$u.cache_read_input_tokens + [int]$u.cache_creation_input_tokens + [int]$u.output_tokens }
$pct = [Math]::Min(100, [Math]::Round(100.0 * $utilise / $fenetre))
$larg = 14
$plein = [int][Math]::Round($larg * $pct / 100.0)
$coul = if ($pct -ge 80) { '31' } elseif ($pct -ge 55) { '33' } else { '32' }
$barre = (C $coul ([string][char]0x2588 * $plein)) + (C '90' ([string][char]0x2591 * ($larg - $plein)))
$k = { param($n) if ($n -ge 10000) { '{0:N0}k' -f ($n / 1000) } elseif ($n -ge 1000) { '{0:N1}k' -f ($n / 1000) } else { "$n" } }
$ctx = "ctx $barre $(C $coul "$pct %") $(C '90' "$(& $k $utilise)/$(& $k $fenetre)")"
if ($pct -ge 80) { $ctx += C '31' ' compaction proche' }

# ---- vitesse de la derniere reponse (journal du serveur, lu depuis la fin) ----
$vitesse = ''
$log = Join-Path $AiDirSL 'claude-llama-8080.log'
if ($props -and (Test-Path $log)) {
    try {
        $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
        $len = $fs.Length; $n = [Math]::Min($len, 65536)
        [void]$fs.Seek($len - $n, 'Begin')
        $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n); $fs.Close()
        $tail = [Text.Encoding]::UTF8.GetString($buf) -split "`n"
        $acc = $null
        for ($i = $tail.Count - 1; $i -ge 0; $i--) {
            if ($null -eq $acc -and $tail[$i] -match 'draft acceptance = ([\d.]+)') { $acc = [double]$Matches[1] }
            if ($tail[$i] -match '\|\s+eval time =\s+([\d.]+) ms /\s+(\d+) tokens') {
                $ms = [double]$Matches[1]; $nt = [int]$Matches[2]
                if ($nt -gt 1 -and $ms -gt 0) {
                    $vitesse = C '35' ('{0:N0} tok/s' -f ($nt / $ms * 1000))
                    if ($null -ne $acc) { $vitesse += C '90' (' MTP {0:P0}' -f $acc) }
                }
                break
            }
        }
    } catch {}
}

$cwd = [string]$j.workspace.current_dir
$dossier = C '90' ([IO.Path]::GetFileName($cwd))
# branche git : lue dans .git\HEAD (sans lancer git, pour rester rapide)
$d = $cwd
while ($d) {
    $head = Join-Path $d '.git\HEAD'
    if (Test-Path $head) {
        $h = [string](Get-Content $head -TotalCount 1)
        $br = if ($h -match '^ref: refs/heads/(.+)$') { $Matches[1] } else { $h.Substring(0, [Math]::Min(7, $h.Length)) }
        $dossier += C '34' " git:$br"
        break
    }
    $d = Split-Path $d -Parent
}
$parts = @($modele, $ctx) + @($vitesse, $dossier | Where-Object { $_ })
[Console]::Out.Write(($parts -join $sep))
