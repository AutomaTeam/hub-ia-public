# Machine : detection du materiel et choix qui en decoulent (version de llama.cpp, reglages du serveur, modele conseille).
# Charge par qwen-claude.ps1, le hub, maj-llama.ps1 et l'installateur (dot-source). Rien d'ecrit hors de -Ecrire.
#   . .\machine.ps1                 -> fonctions Get-Machine, Read-Machine, Get-VarianteLlama, Get-ModelesConseilles...
#   machine.ps1 -MachineEcrire      -> detecte et ecrit Donnees\machine.json (le hub le fait a chaque demarrage)
#   machine.ps1 -MachineAfficher    -> detecte et affiche le JSON (sans rien ecrire)
param([switch]$MachineEcrire, [switch]$MachineAfficher, [string]$MachineFichierChoisi = '')
# (noms de parametres uniques : ce fichier est aussi charge par dot-source dans d'autres scripts)

$MachineFichier = if ($MachineFichierChoisi) { $MachineFichierChoisi } else { Join-Path (Split-Path $PSScriptRoot -Parent) ('Donn{0}es\machine.json' -f [char]0xE9) }

# Memoire dediee des cartes graphiques, lue dans le registre (Win32_VideoController plafonne a 4 Go) : marche pour
# NVIDIA, AMD et Intel, sans droits administrateur.
function Get-CartesGraphiques {
    $cles = Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^\d{4}$' }
    $r = @()
    foreach ($k in $cles) {
        $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p -or -not $p.DriverDesc) { continue }
        $o = 0
        foreach ($n in 'HardwareInformation.qwMemorySize', 'HardwareInformation.MemorySize') {
            $v = $p.$n
            if ($null -eq $v) { continue }
            if ($v -is [byte[]]) { $v = if ($v.Length -ge 8) { [BitConverter]::ToUInt64($v, 0) } else { [BitConverter]::ToUInt32($v, 0) } }
            if ([double]$v -gt $o) { $o = [double]$v }
        }
        $nom = [string]$p.DriverDesc
        if ($nom -match 'Basic Display|Remote|Virtual|Hyper-V|Parsec|Mirage') { continue }
        $fab = if ($nom -match 'NVIDIA|GeForce|Quadro|Tesla|RTX') { 'nvidia' } elseif ($nom -match 'AMD|Radeon|ATI ') { 'amd' } elseif ($nom -match 'Intel|Arc') { 'intel' } else { 'autre' }
        $r += [pscustomobject]@{ nom = $nom; fabricant = $fab; vram = [Math]::Round($o / 1GB, 1); pilote = [string]$p.DriverVersion }
    }
    return @($r | Sort-Object vram -Descending)
}

function Get-Machine {
    $m = [ordered]@{ detecte = (Get-Date).ToString('s'); arch = $(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }) }
    # carte graphique : nvidia-smi d'abord (memoire exacte, pilote), sinon le registre
    $g = $null
    try {
        $l = @(& nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader,nounits 2>$null)
        if ($LASTEXITCODE -eq 0 -and $l.Count -and $l[0]) {
            $f = $l[0] -split ',\s*'
            $g = [pscustomobject]@{ nom = $f[0].Trim(); fabricant = 'nvidia'; vram = [Math]::Round([double]$f[1] / 1024, 1); pilote = $f[2].Trim(); smi = $true }
        }
    } catch {}
    if (-not $g) { $g = @(Get-CartesGraphiques)[0] }
    $m.gpu = $g
    # RAM, coeurs physiques et logiques
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $m.ram = if ($cs) { [Math]::Round([double]$cs.TotalPhysicalMemory / 1GB, 0) } else { 8 }
    $cpu = @(Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue)
    $m.processeur = if ($cpu.Count) { ([string]$cpu[0].Name).Trim() -replace '\s+', ' ' } else { '' }
    $m.coeurs = [Math]::Max(1, [int](($cpu | Measure-Object NumberOfCores -Sum).Sum))
    $m.logiques = [Math]::Max(1, [int](($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum))
    $m.backend = Get-Backend $m
    return [pscustomobject]$m
}

# cuda (NVIDIA avec pilote), vulkan (AMD, Intel Arc, NVIDIA sans nvidia-smi), cpu (pas de carte utilisable)
function Get-Backend($m) {
    $g = $m.gpu
    if (-not $g -or [double]$g.vram -lt 3) { return 'cpu' }      # graphique integre : la memoire partagee ne sert pas
    # CUDA 12.4 : pilote NVIDIA 525 ou plus recent ; plus ancien, Vulkan
    if ($g.fabricant -eq 'nvidia' -and $g.smi -and $m.arch -eq 'x64' -and [double](([string]$g.pilote -split '\.')[0]) -ge 525) { return 'cuda' }
    if ($g.fabricant -in 'nvidia', 'amd', 'intel') { return 'vulkan' }
    return 'cpu'
}

# machine.json (ecrit par le hub au demarrage et par l'installateur) ; detecte s'il manque
function Read-Machine {
    if (Test-Path -LiteralPath $MachineFichier) {
        try { return [IO.File]::ReadAllText($MachineFichier) | ConvertFrom-Json } catch {}
    }
    return Get-Machine
}
function Save-Machine($m) {
    $d = Split-Path $MachineFichier -Parent
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    [IO.File]::WriteAllText($MachineFichier, ($m | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
}

# nom de la version de llama.cpp publiee sur GitHub (ggml-org/llama.cpp) pour cette machine
function Get-VarianteLlama($m) {
    $b = if ($m.backend) { $m.backend } else { Get-Backend $m }
    $a = if ($m.arch) { $m.arch } else { 'x64' }
    switch ($b) {
        'cuda'   { return "bin-win-cuda-12.4-$a" }
        'vulkan' { return "bin-win-vulkan-$a" }
        default  { return "bin-win-cpu-$a" }
    }
}

# La machine pour laquelle les deux Qwen4 35B ont ete regles a la main (mesures de decembre 2026) : carte NVIDIA
# de 8 a 12 Go et beaucoup de RAM. Ailleurs, ces modeles passent en reglages automatiques (--fit), comme les autres.
function Test-MachineRegleeQwen35($m) {
    return ($m.backend -eq 'cuda' -and [double]$m.gpu.vram -ge 7.5 -and [double]$m.gpu.vram -lt 12.5 -and [double]$m.ram -ge 64)
}

# Reglages du serveur qui dependent de la machine
function Get-ThreadsServeur($m) { return [Math]::Max(1, [Math]::Min(16, [int]$m.coeurs)) }
# RAM pour les caches des conversations : ce qui reste une fois Windows et le modele servis (48 Go au plus, 256 Mo au moins)
function Get-CacheRamMo($m, [double]$tailleModeleGo = 0) {
    $ram = [double]$m.ram
    $enRam = [Math]::Max(0.0, $tailleModeleGo - [Math]::Max(0.0, (Get-VramUtile $m) - 1.5))
    $libre = [Math]::Max(0.0, $ram - 6 - $enRam)
    $part = if ($ram -ge 32) { 0.3 } else { 0.2 }
    return [int][Math]::Min(49152, [Math]::Max(256, [Math]::Min($ram * $part, $libre * 0.5) * 1024))
}
function Test-ChargerEnRam($m, [double]$tailleModeleGo) { return ([double]$m.ram -ge (2 * $tailleModeleGo + 16)) }  # sinon mmap

# Puissance de la machine, pour les reglages de depart du hub : legere (processeur seul, petite carte ou peu de RAM),
# moyenne, grosse (comme le PC ou tout a ete mesure).
function Get-NiveauMachine($m) {
    $vram = Get-VramUtile $m
    if ($vram -lt 5.5 -or [double]$m.ram -lt 15) { return 'legere' }
    if ($vram -ge 7.5 -and [double]$m.ram -ge 47) { return 'grosse' }
    return 'moyenne'
}
# place laissee libre sur la carte (Mo) quand llama.cpp repartit seul le modele. Mesure 26/12/2026 (3060 Ti 8 Go, Qwen3.5 9B, 64k) :
# 1536 -> ecriture 27 tok/s, 768 -> 53 (les dernieres couches ne debordent plus sur le processeur).
function Get-MargeCarte($m) { $v = Get-VramUtile $m; if ($v -lt 10) { return 768 } elseif ($v -lt 15) { return 1024 } else { return 1536 } }
function Get-VramUtile($m) { if (-not $m.gpu -or $m.backend -eq 'cpu') { return 0.0 } else { return [double]$m.gpu.vram } }

# Essai du 26/12/2026 (3060 Ti 8 Go, vraies taches dans Claude Code) : Qwen3.5 9B 8/8 reussies en 9 a 42 s, Gemma 4 26B 6/6 avec
# un terminal en 16 a 97 s, Ornith 9B 2/5 (tourne en rond : non propose).
# Modeles conseilles pour Claude Code (appels d'outils fiables, contexte >= 64k), du plus capable au plus leger.
# Tailles en Go : taille = telechargement, poids = ce qui est charge en memoire (sans la vision), actif = part des poids lue
# pour chaque mot (mixture d'experts : une petite partie, donc rapide meme quand le modele deborde dans la RAM).
$ModelesConseilles = @(
    [pscustomobject]@{ cle = 'qwen4-35b-a3b-ud-q4_k_m'; nom = 'Qwen4 35B A3B (Q4)'; repo = 'unsloth/Qwen4-35B-A3B-GGUF'; quant = 'UD-Q4_K_M'
        fichiers = @('UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf', 'UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf', 'mmproj-F16.gguf')
        taille = 33.6; poids = 32.8; actif = 0.065; vision = $true
        pourquoi = 'Le plus capable : code, longues tâches, images. Demande beaucoup de mémoire.' }
    [pscustomobject]@{ cle = 'qwen3.8-27b-ud-q4_k_m'; nom = 'Qwen3.8 27B (Q4)'; repo = 'unsloth/Qwen3.8-27B-GGUF'; quant = 'UD-Q4_K_M'
        fichiers = @('Qwen3.8-27B-UD-Q4_K_M.gguf', 'mmproj-F16.gguf'); taille = 16.3; poids = 15.4; actif = 1.0; vision = $true
        pourquoi = 'Très capable, pour une carte graphique de 24 Go.' }
    [pscustomobject]@{ cle = 'gemma-4-26b-a4b-it-ud-q4_k_m'; nom = 'Gemma 4 26B A4B (Q4)'; repo = 'unsloth/gemma-4-26B-A4B-it-GGUF'; quant = 'UD-Q4_K_M'
        fichiers = @('gemma-4-26B-A4B-it-UD-Q4_K_M.gguf', 'mmproj-F16.gguf'); taille = 16.9; poids = 15.8; actif = 0.18; vision = $true
        pourquoi = 'Plus capable sur les tâches difficiles. À l''aise avec une carte graphique de 12 Go ; avec 8 Go il tourne aussi, plus lentement.' }
    [pscustomobject]@{ cle = 'qwen3.5-9b-q4_k_m'; nom = 'Qwen3.5 9B (Q4)'; repo = 'unsloth/Qwen3.5-9B-GGUF'; quant = 'Q4_K_M'
        fichiers = @('Qwen3.5-9B-Q4_K_M.gguf', 'mmproj-F16.gguf'); taille = 6.2; poids = 5.3; actif = 1.0; vision = $true
        pourquoi = 'Pour une carte graphique de 8 Go : tient entièrement dessus, rapide et fiable pour les tâches courantes.' }
    [pscustomobject]@{ cle = 'qwen3.5-4b-q4_k_m'; nom = 'Qwen3.5 4B (Q4)'; repo = 'unsloth/Qwen3.5-4B-GGUF'; quant = 'Q4_K_M'
        fichiers = @('Qwen3.5-4B-Q4_K_M.gguf', 'mmproj-F16.gguf'); taille = 3.2; poids = 2.6; actif = 1.0; vision = $true
        pourquoi = 'Le plus léger : portable, petite carte graphique ou processeur seul. Pour des demandes simples et courtes.' }
)
function Get-ReserveWindows($m) { if ([double]$m.ram -lt 10) { 3.5 } else { 5.0 } }   # RAM laissee a Windows et aux autres logiciels (Go)
$MemoireDiscussion = 1.6   # cache de la discussion (64k) et tampons de calcul (Go)

# Vitesse d'ecriture attendue (tokens/s), bornee par la memoire : ordre de grandeur, pour classer et prevenir.
function Get-VitesseEstimee($m, $x) {
    $vram = Get-VramUtile $m
    $surCarte = [Math]::Max(0.0, [Math]::Min(1.0, ($vram - 1.1 - $MemoireDiscussion) / $x.poids))
    $debitCarte = if ($vram -ge 20) { 800 } elseif ($vram -ge 15) { 480 } elseif ($vram -ge 7.5) { 330 } else { 190 }
    $debitRam = if ([double]$m.ram -ge 120) { 70 } elseif ([double]$m.coeurs -ge 6) { 45 } else { 32 }     # station de travail (4 canaux), PC, petit portable
    $lu = $x.poids * $x.actif
    $s = $lu * $surCarte / ($debitCarte * 0.7) + $lu * (1 - $surCarte) / ($debitRam * 0.7)
    # au-dela, ce n'est plus la memoire qui limite mais les calculs
    return [Math]::Round([Math]::Min($(if ($vram) { 90.0 } else { 14.0 }), 1 / [Math]::Max(0.0001, $s)), 0)
}
function Get-LibelleVitesse([double]$v) { if ($v -ge 40) { 'Rapide' } elseif ($v -ge 18) { 'Bonne vitesse' } elseif ($v -ge 8) { 'Lent' } else { 'Très lent' } }

# Chaque modele avec son verdict pour cette machine : ok, lent (tourne, mais lent ou memoire juste), impossible.
# conseille : le plus capable qui tourne bien ; a defaut, le plus leger qui tourne.
function Get-ModelesConseilles($m, [double]$disqueLibreGo = 1e9) {
    $vram = Get-VramUtile $m; $dispo = [double]$m.ram - (Get-ReserveWindows $m)
    $res = @()
    foreach ($x in $ModelesConseilles) {
        $verdict = 'ok'; $note = ''
        $vitesse = Get-VitesseEstimee $m $x
        # ce que la carte ne prend pas va dans la RAM
        $enRam = [Math]::Max(1.0, $x.poids + $MemoireDiscussion - [Math]::Max(0.0, $vram - 1.3))
        if ($enRam -gt $dispo) { $verdict = 'impossible'; $note = "demande environ $([Math]::Ceiling($enRam + (Get-ReserveWindows $m))) Go de RAM" }
        elseif ($vitesse -lt 5) { $verdict = 'impossible'; $note = 'beaucoup trop lent' }
        elseif ($enRam -gt $dispo * 0.8) { $verdict = 'lent'; $note = 'mémoire juste : fermer les autres logiciels' }
        elseif ($vitesse -lt 12) { $verdict = 'lent'; $note = $(if ($vram) { 'trop gros pour la carte graphique' } else { 'sans carte graphique, plusieurs minutes avant la première réponse' }) }
        elseif (-not $vram) { $note = 'sans carte graphique, quelques minutes avant la première réponse' }
        if ($verdict -ne 'impossible' -and $disqueLibreGo -lt $x.taille + 5) { $verdict = 'impossible'; $note = "place sur le disque insuffisante ($([Math]::Round($disqueLibreGo)) Go libres)" }
        $res += [pscustomobject]@{ modele = $x; verdict = $verdict; note = $note; vitesse = $vitesse }
    }
    $c = @($res | Where-Object { $_.verdict -eq 'ok' -and $_.vitesse -ge 18 })[0]
    if (-not $c) { $c = @($res | Where-Object { $_.verdict -eq 'ok' })[0] }
    if (-not $c) { $c = @($res | Where-Object { $_.verdict -eq 'lent' } | Select-Object -Last 1)[0] }
    foreach ($r in $res) { $r | Add-Member -NotePropertyName conseille -NotePropertyValue ($r -eq $c) }
    return $res
}

# Contexte de depart pour un modele conseille sur cette machine (128k seulement avec de la marge)
function Get-ContexteConseille($m, $x) {
    if ($x.cle -like 'qwen4-35b*' -and [double]$m.gpu.vram -ge 7.5 -and $m.backend -ne 'cpu') { return 131072 }
    if ($m.backend -ne 'cpu' -and [double]$m.gpu.vram -ge 16 -and [double]$m.ram -ge 32) { return 131072 }
    return 65536
}

function Format-Machine($m) {
    $g = if ($m.gpu -and $m.backend -ne 'cpu') { "$($m.gpu.nom) ($($m.gpu.vram) Go)" } elseif ($m.gpu) { "$($m.gpu.nom) (non utilisée : $($m.gpu.vram) Go)" } else { 'aucune carte graphique' }
    $b = @{ cuda = 'NVIDIA CUDA'; vulkan = 'Vulkan'; cpu = 'processeur seul' }[[string]$m.backend]
    return "$g · $($m.ram) Go de RAM · $($m.coeurs) cœurs · moteur : $b"
}

if ($MachineEcrire -or $MachineAfficher) {
    $m = Get-Machine
    if ($MachineEcrire) { Save-Machine $m }
    $m | ConvertTo-Json -Depth 4
}
