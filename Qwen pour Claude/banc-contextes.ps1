# Banc d'essai llama-server : plusieurs configurations de contexte, mesure VRAM + vitesses a plusieurs profondeurs.
# Serveur Qwen arrete d'abord. ~30-40 min. Resultats ajoutes a bench-resultats.txt (a cote de ce script).
# -Seulement C : une seule configuration (prefixe du nom) ; -Modele q4 : l'autre modele.
param([string]$Modele = 'uncensored', [string]$Sortie = "$PSScriptRoot\bench-resultats.txt", [string]$Seulement = '')
$ErrorActionPreference = 'Stop'
$d = "$env:LOCALAPPDATA\Programs\GodotLocalAI"
$srv = "$d\llama.cpp\llama-server.exe"
$files = @{ q4 = 'HuggingFace\qwen4-35b-a3b-ud-q4_k_m\Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf'
            uncensored = 'HuggingFace\qwen4-35b-a3b-uncensored-q4_k_m\OpenUncensored_Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf' }
$model = Join-Path $d $files[$Modele]
$port = 18092; $base = "http://127.0.0.1:$port"

# nom, contexte, kv sur GPU ?, cache experts (Mo), profondeurs testees (tokens)
$configs = @(
    # 1er tour (12/12/2026) : A 128k GPU cache 2048 ; B 256k GPU cache 0 ; C/D/E cache d'attention en RAM (ecriture 2-3 tok/s)
    @{ nom = 'A_128k_kvGPU_cache2048';      ctx = 131072; nkvo = $false; cache = 2048; ub = 1024; ctk = 'q8_0'; depths = @(50000, 120000) }
    @{ nom = 'F_256k_kvGPU_ub512_cache1024'; ctx = 262144; nkvo = $false; cache = 1024; ub = 512;  ctk = 'q8_0'; depths = @(50000, 200000) }
    @{ nom = 'G_256k_kvGPU_ub512_cache1536'; ctx = 262144; nkvo = $false; cache = 1536; ub = 512;  ctk = 'q8_0'; depths = @(50000) }
    @{ nom = 'H_512k_kvGPUq4_ub512_cache0';  ctx = 524288; nkvo = $false; cache = 0;    ub = 512;  ctk = 'q4_0'; depths = @(50000, 450000) }
)

if ($Seulement) { $configs = @($configs | Where-Object { $_.nom -like "$Seulement*" }) }

function Out($t) { $t | Tee-Object -FilePath $Sortie -Append }

# texte varie (~11 tokens par ligne)
$mots = 'mur tour degat portee vitesse ennemi vague or cristal canon laser glace feu poison arc mage armure boss niveau carte chemin'.Split(' ')
function New-Texte([int]$tokens) {
    $sb = New-Object Text.StringBuilder; $r = New-Object Random 42; $n = [int]($tokens / 22)
    for ($i = 1; $i -le $n; $i++) { [void]$sb.AppendLine("Ligne $i : $($mots[$r.Next(20)]) $($mots[$r.Next(20)]) vaut $($r.Next(1000)) et $($mots[$r.Next(20)]) $($r.Next(99)).") }
    return $sb.ToString()
}
function Ask($content, [int]$max) {
    $body = @{ messages = @(@{ role = 'user'; content = $content }); max_tokens = $max; temperature = 0; cache_prompt = $false; stream = $false } | ConvertTo-Json -Depth 5
    return Invoke-RestMethod "$base/v1/chat/completions" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 3600
}
function VramMo { [int]((nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits) | Select-Object -First 1) }

# la carte doit etre libre : un serveur Qwen en marche fausserait tout (et ne laisserait pas la place)
if (Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue) { Write-Host "Un serveur ecoute sur le port 8080 (Qwen ?) : arretez-le d'abord (menu, touche S)." -ForegroundColor Red; exit 1 }
if ((VramMo) -gt 1500) { Write-Host "La carte graphique a deja $(VramMo) Mo occupes : fermez ce qui l'utilise (jeu, Godot...) puis relancez." -ForegroundColor Red; exit 1 }
Out "===== Banc $(Get-Date -Format 'dd/MM HH:mm') modele=$Modele"
foreach ($c in $configs) {
    $a = @('--model', "`"$model`"", '--host', '127.0.0.1', '--port', $port, '--jinja', '--flash-attn', 'on',
           '--cache-type-k', $c.ctk, '--cache-type-v', $c.ctk, '--ctx-size', $c.ctx, '--parallel', '1',
           '--batch-size', '4096', '--ubatch-size', $c.ub, '--cache-ram', '0', '--threads', '10', '--load-mode', 'none',
           '--reasoning', 'off', '--fit', 'off', '-ngl', '99', '--n-cpu-moe', '41', '-lv', '4')
    if ($c.nkvo) { $a += '--no-kv-offload' }
    if ($c.cache -gt 0) { $a += @('--moe-cache-mib', $c.cache, '--moe-cache-cpu-share', '0.9') }
    if ($Modele -eq 'q4') { $a += @('--spec-type', 'draft-mtp', '--spec-draft-n-max', '3', '--spec-draft-n-ubatch', '512', '-ctkd', 'q8_0', '-ctvd', 'q8_0') }
    $journaux = Join-Path (Split-Path $PSScriptRoot -Parent) 'Archives\Sauvegardes Qwen pour Claude\Journaux du banc'
    New-Item -ItemType Directory -Force $journaux | Out-Null
    $err = Join-Path $journaux "bench-$($c.nom).log"
    Out "--- $($c.nom) (ctx $($c.ctx), KV $(if ($c.nkvo) {'RAM'} else {'GPU'}) $($c.ctk), lots $($c.ub), cache experts $($c.cache) Mo)"
    $p = Start-Process $srv -ArgumentList $a -PassThru -WindowStyle Hidden -RedirectStandardError $err -RedirectStandardOutput "$err.o"
    $ok = $false
    for ($i = 0; $i -lt 150; $i++) { Start-Sleep 2; if ($p.HasExited) { break }; try { Invoke-RestMethod "$base/health" -TimeoutSec 2 | Out-Null; $ok = $true; break } catch {} }
    if (-not $ok) { Out "   ECHEC au chargement (code $($p.ExitCode)) : $((Get-Content $err -Tail 3) -join ' | ')"; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 3; continue }
    $shared = (Get-Content $err | Select-String 'CUDA0 (model|KV|compute) buffer size' | ForEach-Object { ($_.Line -replace '\x1b\[[0-9;]*m', '') -replace '^.*?(CUDA0)', '$1' }) -join ' ; '
    Out "   VRAM apres chargement : $(VramMo) Mo / 8192   [$shared]"
    try {
        $w = Ask ((New-Texte 5000) + 'Resume en une phrase.') 1
        Out ("   echauffement : {0:N0} tok/s" -f $w.timings.prompt_per_second)
        foreach ($dp in $c.depths) {
            if ($dp -gt $c.ctx - 2000) { continue }
            $r = Ask ((New-Texte $dp) + "`nEcris maintenant un long paragraphe original sur la strategie d'une partie de tower defense.") 256
            Out ("   profondeur {0,7:N0} : lecture {1,6:N0} tok/s ({2,5:N0} s)  |  ecriture {3,5:N1} tok/s ({4} tokens)  |  VRAM {5} Mo" -f `
                $r.timings.prompt_n, $r.timings.prompt_per_second, ($r.timings.prompt_ms / 1000), $r.timings.predicted_per_second, $r.timings.predicted_n, (VramMo))
        }
    } catch { Out "   ERREUR : $($_.Exception.Message)" }
    $ws = [math]::Round((Get-Process -Id $p.Id -ErrorAction SilentlyContinue).WorkingSet64 / 1GB, 1)
    Out "   RAM du serveur : $ws Go"
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; [void]$p.WaitForExit(15000); Start-Sleep 3
}
Out "===== fin $(Get-Date -Format 'HH:mm')"
