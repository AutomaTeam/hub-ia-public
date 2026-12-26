# Surveillance en arriere-plan (runspace) : serveur, carte graphique, RAM, telephone, Labo, disque
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- surveillance en arriere-plan (ne bloque pas la fenetre) ----------
$Sync = [hashtable]::Synchronized(@{ Stop = $false; Etat = $null; Chemins = @{
    MiniDir = Join-Path $DonneesDir 'MiniAgents\etat'
    MiniScript = Join-Path $HubDir 'telemetrie.ps1'
    Log = $LogFile; SrvState = $SrvState; DemEtat = $DemarrageEtat; DemLog = $DemarrageLog; Labo = $LaboUrl
    VramMachine = $(if ($Machine.gpu -and $Machine.backend -ne 'cpu') { [double]$Machine.gpu.vram * 1024 } else { 0 })
    # tailles affichees dans l'onglet Modeles & disque (chemins reels : une jonction serait comptee deux fois)
    Tailles = [ordered]@{ 'Modèles' = $ModelesDir; 'llama.cpp (versions)' = $IaDir; "Données de l'Atelier" = $AtelierDonnees
                          'Node + MCP Godot' = (Join-Path $DonneesDir 'GodotMCP'); 'Labo LLM (résultats)' = $LaboDonnees; 'Archives' = $ArchivesDir } }
    LaboVisible = $false; DernierArret = $null; DemandeVram = $false; VramProgs = $null })
$Sync.Essai = $ModeTest
$Sync.SignalCharge = Join-Path $DonneesDir 'MiniAgents\ressources.txt'
$Sync.ScriptCharge = Join-Path $HubDir 'charge.ps1'
$Sync.ModeCharge = 'auto'
$Surveillance = {
    param($sync)
    $ErrorActionPreference = 'SilentlyContinue'
    $c = $sync.Chemins; $base = 'http://127.0.0.1:8080'
    . $c.MiniScript
    . $sync.ScriptCharge
    $cmdCache = @{ id = 0; cmd = '' }; $logLen = -1; $gpuAutre = $null; $reqs = @(); $tour = 0; $ram = $null; $cpu = $null; $sessions = 0; $menus = 0
    $tel = $null; $disque = $null; $tailles = $null; $labo = $null; $sigProg = $null; $progs = ''
    [void][QwenUi.Natif]::Cpu()   # point de depart de la mesure
    $srv = $null   # llama-server du port 8080, poignee gardee ouverte pour lire son code de sortie (plantage ?)
    while (-not $sync.Stop) {
        $e = @{ Owner = 0; Props = $false; Busy = $false; NPrompt = 0; NDecoded = 0; Starting = $false; StartMsg = ''; StartFail = '' }
        try {
            $ecoute = [QwenUi.Natif]::EcouteurPort(8080)
            if ($ecoute) {
                $e.Owner = $ecoute
                if (-not $srv -or $srv.Id -ne $e.Owner) { try { $srv = [Diagnostics.Process]::GetProcessById($e.Owner); if ($srv.ProcessName -eq 'llama-server') { [void]$srv.Handle } else { $srv = $null } } catch { $srv = $null } }
                $pr = Get-Process -Id $e.Owner -ErrorAction SilentlyContinue
                $e.OwnerName = [string]$pr.ProcessName; $e.Debut = $pr.StartTime; $e.RamSrv = [double]$pr.WorkingSet64
                if ($cmdCache.id -ne $e.Owner) { $cmdCache = @{ id = $e.Owner; cmd = [string](Get-CimInstance Win32_Process -Filter "ProcessId=$($e.Owner)").CommandLine } }
                $e.Cmd = $cmdCache.cmd
                $etat = @(Get-Content $c.SrvState -TotalCount 1 -ErrorAction SilentlyContinue)
                $e.AnotreScript = ($etat.Count -ge 1 -and [string]$etat[0] -eq [string]$e.Owner)
                try {
                    $props = Invoke-RestMethod "$base/props" -TimeoutSec 2
                    $e.Props = $true; $e.ModelFile = [IO.Path]::GetFileName([string]$props.model_path); $e.NCtx = [int]$props.default_generation_settings.n_ctx
                } catch {}
                if ($e.Props) {
                    try {
                        $sl = @(@(Invoke-RestMethod "$base/slots" -TimeoutSec 2) | ForEach-Object { $_ })[0]
                        $e.Busy = [bool]$sl.is_processing
                        $e.NPrompt = [int]$sl.n_prompt_tokens
                        $nt = @($sl.next_token)[0]; if ($nt) { $e.NDecoded = [int]$nt.n_decoded }
                    } catch {}
                }
            }
            # demarrage en arriere-plan (menu ou bouton Demarrer) : PID du PowerShell dans claude-llama-8080.demarrage.txt
            if (Test-Path $c.DemEtat) {
                $id = 0; [void][int]::TryParse([string](Get-Content $c.DemEtat -TotalCount 1), [ref]$id)
                $pp = if ($id) { Get-Process -Id $id -ErrorAction SilentlyContinue } else { $null }
                $lignes = @(Get-Content $c.DemLog -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
                if ($pp -and $pp.ProcessName -eq 'powershell') {
                    $e.Starting = $true
                    if ($lignes.Count) { $e.StartMsg = [string]$lignes[-1] }
                } elseif ($lignes -match 'ERREUR|s''est arrete') {
                    $e.StartFail = (@($lignes | Select-Object -Last 3) -join ' / ')
                }
            }
            # carte graphique : pilote NVIDIA en direct (nvidia-smi seulement s'il ne repond pas)
            $g = [QwenUi.Natif]::Nvidia()
            if (-not $g) { $g = (& nvidia-smi --query-gpu=memory.used,memory.total,utilization.gpu,temperature.gpu,memory.free --format=csv,noheader,nounits 2>$null | Select-Object -First 1) }
            if ($g) { Set-MesureNvidia $e $g }
            elseif ($c.VramMachine -and $tour % 3 -eq 0) {
                # AMD, Intel... : compteurs de performance de Windows (noms de classes non traduits), ~0,3 s, toutes les 3 boucles
                $gpuAutre = @{
                    Used = [double](Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -Property DedicatedUsage | Measure-Object DedicatedUsage -Sum).Sum / 1MB
                    Util = [int][Math]::Min(100, [double](Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -Filter "Name LIKE '%engtype_3D%'" -Property UtilizationPercentage | Measure-Object UtilizationPercentage -Sum).Sum) }
            }
            if (-not $g -and $gpuAutre) { $e.VramUsed = $gpuAutre.Used; $e.VramTotal = $c.VramMachine; $e.GpuUtil = $gpuAutre.Util; $e.GpuTemp = $null }
            # qui occupe la carte ? seulement a la demande (Qwen ralenti, voir Test-Ralentissement) : ~0,5 s
            if ($sync.DemandeVram) {
                $sync.DemandeVram = $false
                $parProg = @{}
                foreach ($x in @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory -Property Name, DedicatedUsage)) {
                    if ([string]$x.Name -notmatch '^pid_(\d+)_' -or [int]$Matches[1] -eq $e.Owner) { continue }
                    $nom = [string](Get-Process -Id ([int]$Matches[1]) -ErrorAction SilentlyContinue).ProcessName
                    if (-not $nom -or $nom -eq 'llama-server') { continue }
                    if ($nom -eq 'dwm') { $nom = "l'affichage de Windows" }
                    $parProg[$nom] = [double]$parProg[$nom] + [double]$x.DedicatedUsage / 1MB
                }
                $sync.VramProgs = @($parProg.Keys | ForEach-Object { @{ Nom = $_; Mo = [Math]::Round($parProg[$_]) } })
            }
            # RAM du PC et sessions ouvertes (toutes les 3 secondes environ)
            if ($tour % 2 -eq 0) {
                $m = [QwenUi.Natif]::Ram()
                if ($m) { $ram = @{ Libre = $m[0]; Total = $m[1] } }
                $progs = [QwenUi.Natif]::Programmes(@('powershell.exe', 'claude.exe', 'Atelier Agent - Mobile.exe'))
                # les lignes de commande ne sont relues que si un de ces programmes s'est ouvert ou ferme
                if ($null -eq $progs -or $progs -cne $sigProg) {
                    $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='claude.exe'" -Property ProcessId, ParentProcessId, Name, CommandLine)
                    $lanceurs = @($procs | Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*qwen-claude.ps1*' -and $_.CommandLine -match '-Action\s+(Lancer|Menu|Terminal)' })
                    $claudes = @($procs | Where-Object { $_.Name -eq 'claude.exe' } | ForEach-Object { $_.ParentProcessId })
                    $sessions = @($lanceurs | Where-Object { $claudes -contains $_.ProcessId }).Count
                    $menus = @($lanceurs | Where-Object { $_.CommandLine -match '-Action\s+Menu' -and $claudes -notcontains $_.ProcessId }).Count
                    $sigProg = if ($procs.Count) { $progs } else { $null }
                }
            }
            $charge = [QwenUi.Natif]::Cpu()
            $cpu = if ($charge -ge 0) { $charge } else { $null }
            $e.Ram = $ram; $e.Cpu = $cpu; $e.Sessions = $sessions; $e.Menus = $menus
            # Claude Desktop branche sur Qwen ?
            $e.Desktop = [bool](Get-ItemProperty 'HKCU:\SOFTWARE\Policies\Claude' -Name 'inferenceGatewayBaseUrl' -ErrorAction SilentlyContinue).inferenceGatewayBaseUrl
            # dernieres reponses (journal du serveur, lu depuis la fin, seulement s'il a change)
            if ($e.Props -and (Test-Path $c.Log)) {
                $len = (Get-Item $c.Log).Length
                if ($len -ne $logLen) {
                    $logLen = $len
                    $fs = [IO.File]::Open($c.Log, 'Open', 'Read', 'ReadWrite')
                    $n = [Math]::Min($len, 196608); [void]$fs.Seek($len - $n, 'Begin')
                    $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n); $fs.Close()
                    $taches = [ordered]@{}
                    foreach ($l in ([Text.Encoding]::UTF8.GetString($buf) -split "`n")) {
                        if ($l -notmatch '\| task (\d+) \|') { continue }
                        $k = 't' + $Matches[1]
                        if (-not $taches.Contains($k)) { $taches[$k] = @{ id = $k; pn = 0; pms = 0.0; gn = 0; gms = 0.0; ntok = 0 } }
                        $x = $taches[$k]
                        if ($l -match 'prompt eval time =\s+([\d.]+) ms /\s+(\d+) tokens') { $x.pms = [double]$Matches[1]; $x.pn = [int]$Matches[2] }
                        elseif ($l -match '\|\s+eval time =\s+([\d.]+) ms /\s+(\d+) tokens') { $x.gms = [double]$Matches[1]; $x.gn = [int]$Matches[2] }
                        elseif ($l -match 'stop processing: n_tokens = (\d+)') { $x.ntok = [int]$Matches[1] }
                    }
                    $reqs = @($taches.Values | Where-Object { $_.gn -gt 1 -or $_.pn -gt 0 } | Select-Object -Last 20)
                }
            } elseif (-not $e.Props) { $logLen = -1; $reqs = @() }
            $e.Reqs = $reqs
            # Atelier Agent ouvert ?
            $at = if ($progs -match 'Atelier Agent') { @(Get-Process -Name 'Atelier Agent - Mobile' -ErrorAction SilentlyContinue) } else { @() }
            $e.Atelier = $at.Count -gt 0
            if ($at.Count) { $e.AtelierDebut = $at[0].StartTime }
            # acces telephone (Tailscale + Bureau a distance) et disque : toutes les ~15 s
            if ($tour % 10 -eq 0) {
                $ts = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
                $t2 = @{ Installe = (Test-Path $ts); Etat = ''; Nom = ''; Ip = ''; Appareils = @() }
                if ($t2.Installe) {
                    try {
                        $j = (& $ts status --json 2>$null | Out-String) | ConvertFrom-Json
                        $t2.Etat = [string]$j.BackendState; $t2.Nom = ([string]$j.Self.DNSName).TrimEnd('.'); $t2.Ip = [string]@($j.Self.TailscaleIPs)[0]
                        if ($j.Peer) { $t2.Appareils = @($j.Peer.PSObject.Properties | ForEach-Object { $_.Value } | ForEach-Object { '{0}{1}' -f $(if ($_.DNSName) { ([string]$_.DNSName -split '\.')[0] } else { $_.HostName }), $(if ($_.Online) { ' (en ligne)' } else { ' (hors ligne)' }) }) }
                    } catch {}
                }
                $t2.Rdp = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -ErrorAction SilentlyContinue).fDenyTSConnections -eq 0)
                $tel = $t2
                $dk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -Property Size, FreeSpace
                $disque = @{ Total = [double]$dk.Size; Libre = [double]$dk.FreeSpace }
            }
            $e.Tel = $tel; $e.Disque = $disque
            # Labo LLM : resume de son API (toutes les ~6 s, a chaque tour quand son onglet est affiche ;
            # "garder" le maintient en marche tant que l'onglet est affiche)
            if ($sync.LaboVisible -or $tour % 4 -eq 0) {
                try { $labo = Invoke-RestMethod ($c.Labo + '/api/hub/status' + $(if ($sync.LaboVisible) { '?garder=1' } else { '' })) -TimeoutSec 2 } catch { $labo = $null }
            }
            # Compatibilité avec un Labo déjà lancé avant la mise à jour. Ne jamais le
            # redémarrer pour lire son état. La version actuelle le joint à /hub/status.
            if ($labo -and !$labo.PSObject.Properties['fil'] -and $tour % 4 -eq 0 -and
                ($e.Busy -or $sync.LaboVisible -or !$ancienFil -or $ancienFil.etat -ne 'arrete')) {
                try {
                    $ancien = Invoke-RestMethod ($c.Labo + '/api/conv/state?v=2147483647') -TimeoutSec 1
                    $ancienFil = @{etat=$ancien.etat; occupe=$ancien.occupe; gen=$ancien.session}
                } catch { $ancienFil = $null }
            }
            $e.FilLabo = if (!$labo) { $null } elseif ($labo.PSObject.Properties['fil']) { $labo.fil } else { $ancienFil }
            $e.Labo = $labo
            # tailles des dossiers : au 2e tour puis toutes les ~10 min
            if ($tour % 400 -eq 1) {
                $t3 = [ordered]@{}
                foreach ($k in $c.Tailles.Keys) {
                    $racine = $c.Tailles[$k]
                    $fic = if ($k -like 'llama.cpp*') { Get-ChildItem -LiteralPath $racine -Directory -Filter 'llama.cpp-b*' | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue } }
                           else { Get-ChildItem -LiteralPath $racine -Recurse -File -Force -ErrorAction SilentlyContinue }
                    $t3[$k] = [double](@($fic) | Measure-Object Length -Sum).Sum
                }
                $tailles = $t3
            }
            $e.Tailles = $tailles
        } catch { $e.Erreur = $_.Exception.Message }
        # serveur arrete : code de sortie (0 / fermeture / arret force = voulu ; autre = plantage)
        if ($srv -and $srv.HasExited) { $code = $null; try { $code = [int]$srv.ExitCode } catch {}; $sync.DernierArret = @{ Id = $srv.Id; Code = $code; Quand = Get-Date }; $srv = $null }
        $e.Mini = @(Read-SignauxAgents $c.MiniDir)
        try { Update-ChargeHub $e $sync } catch { $e.ChargeErreur = $_.Exception.Message }
        $sync.Etat = $e
        $tour++
        Start-Sleep -Milliseconds 1500
    }
}
$Rs = [runspacefactory]::CreateRunspace(); $Rs.Open()
$Ps = [powershell]::Create(); $Ps.Runspace = $Rs
[void]$Ps.AddScript($Surveillance).AddArgument($Sync)
$PsHandle = $Ps.BeginInvoke()
