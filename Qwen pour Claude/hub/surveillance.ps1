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
    LaboVisible = $false; TelVisible = $false; Rythme = 6; DernierArret = $null; DemandeVram = $false; VramProgs = $null })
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
    $lecture = $null; $lectureVitesse = 0; $tel = $null; $disque = $null; $tailles = $null; $labo = $null; $sigProg = $null; $progs = ''
    [void][QwenUi.Natif]::Cpu()   # point de depart de la mesure
    $props = $null; $propsDe = 0; $propsTour = 0; $telTour = -1000
    $srv = $null   # llama-server du port 8080, poignee gardee ouverte pour lire son code de sortie (plantage ?)
    while (-not $sync.Stop) {
        $e = @{ Owner = 0; Props = $false; Busy = $false; NPrompt = 0; NDecoded = 0; Starting = $false; StartMsg = ''; StartFail = '' }
        try {
            $ecoute = [QwenUi.Natif]::EcouteurPort(8080)
            if ($ecoute) {
                $e.Owner = $ecoute
                if (-not $srv -or $srv.Id -ne $e.Owner) { try { $srv = [Diagnostics.Process]::GetProcessById($e.Owner); if ($srv.ProcessName -eq 'llama-server') { [void]$srv.Handle } else { $srv = $null } } catch { $srv = $null } }
                if ($srv) { $pr = $srv; $pr.Refresh() } else { $pr = Get-Process -Id $e.Owner -ErrorAction SilentlyContinue }
                $e.OwnerName = [string]$pr.ProcessName; $e.Debut = $pr.StartTime; $e.RamSrv = [double]$pr.WorkingSet64
                if ($cmdCache.id -ne $e.Owner) { $cmdCache = @{ id = $e.Owner; cmd = [string](Get-CimInstance Win32_Process -Filter "ProcessId=$($e.Owner)").CommandLine } }
                $e.Cmd = $cmdCache.cmd
                $etat = @(Get-Content $c.SrvState -Encoding UTF8 -ErrorAction SilentlyContinue)
                $e.AnotreScript = ($etat.Count -ge 1 -and [string]$etat[0] -eq [string]$e.Owner)
                if ($e.AnotreScript) { $e.EtatMoteur = $etat }
                # modele et contexte ne changent pas tant que ce serveur tourne : relus toutes les 8 boucles, ou s'il n'a pas repondu
                if ($propsDe -ne $e.Owner -or $tour -ge $propsTour) {
                    $propsDe = 0
                    try { $props = [QwenUi.Natif]::HttpLire("$base/props", $null, 2000) | ConvertFrom-Json; $propsDe = $e.Owner; $propsTour = $tour + 8 } catch {}
                }
                try {
                    if (-not $propsDe) { throw 'pas de reponse' }
                    $e.Props = $true; $e.ModelFile = [IO.Path]::GetFileName([string]$props.model_path); $e.NCtx = [int]$props.default_generation_settings.n_ctx
                } catch {}
                if ($e.Props) {
                    try {
                        $sl = @([QwenUi.Natif]::HttpLire("$base/slots", $null, 2000) | ConvertFrom-Json | ForEach-Object { $_ })[0]
                        $e.Busy = [bool]$sl.is_processing
                        $e.NPrompt = [int]$sl.n_prompt_tokens
                        $nt = @($sl.next_token)[0]; if ($nt) { $e.NDecoded = [int]$nt.n_decoded }
                    } catch { $propsDe = 0 }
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
            # RAM du PC et sessions ouvertes (toutes les 6 secondes environ)
            if ($tour % 4 -eq 0) {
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
            $e.Desktop = [bool][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\SOFTWARE\Policies\Claude', 'inferenceGatewayBaseUrl', $null)
            # dernieres reponses (journal du serveur, lu depuis la fin, seulement s'il a change)
            if ($e.Props -and (Test-Path $c.Log)) {
                $len = (Get-Item $c.Log).Length
                if ($len -ne $logLen) {
                    $fs = [IO.File]::Open($c.Log, 'Open', 'Read', 'ReadWrite')
                    # le moteur note chaque releve (« all slots are idle ») : sans rien d'une tache dans la suite, rien a relire
                    $ajout = $len - $logLen; $utile = $true
                    if ($logLen -ge 0 -and $ajout -gt 0 -and $ajout -lt 65536) {
                        [void]$fs.Seek($logLen, 'Begin'); $buf = New-Object byte[] $ajout; $n = $fs.Read($buf, 0, $ajout)
                        $utile = [Text.Encoding]::UTF8.GetString($buf, 0, $n) -match 'task|prompt'
                    }
                    $logLen = $len
                    if ($utile) {
                        $n = [Math]::Min($len, 196608); [void]$fs.Seek($len - $n, 'Begin')
                        $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n)
                        $journal = [Text.Encoding]::UTF8.GetString($buf)
                        # avancement de la lecture en cours : utile des le premier morceau, avec la vitesse de la derniere longue lecture
                        $m = [QwenUi.Natif]::LectureMoteur($journal)
                        if ($m) {
                            $duree = $m[2] - $m[1]; if ($m[5] -ge 500 -and $duree -gt 0.5) { $lectureVitesse = $m[5] / $duree }
                            if (-not $lecture -or $lecture.Id -ne [string]$m[0] -or $lecture.Lus -ne $m[5] -or $lecture.ALire -ne $m[4] -or $lecture.Fini -ne [bool]$m[6]) {
                                # heure du dernier point : horloge du journal (depuis le demarrage du moteur), sinon maintenant
                                $vu = [datetime]::UtcNow; if ($e.Debut) { $h = $e.Debut.ToUniversalTime().AddSeconds($m[2]); if ($h -lt $vu -and ($vu - $h).TotalSeconds -lt 6) { $vu = $h } }
                                $lecture = @{ Id = [string]$m[0]; Total = $m[3]; ALire = $m[4]; Lus = $m[5]; Fini = [bool]$m[6]; Vitesse = $lectureVitesse; Vu = $vu }
                            }
                        } else { $lecture = $null }
                        $reqs = @([QwenUi.Natif]::ReponsesMoteur($journal, 20) | ForEach-Object { @{ id = "t$($_[0])"; pn = [int]$_[1]; pms = $_[2]; gn = [int]$_[3]; gms = $_[4]; ntok = [int]$_[5] } })
                    }
                    $fs.Close()
                }
            } elseif (-not $e.Props) { $logLen = -1; $reqs = @(); $lecture = $null }
            $e.Reqs = $reqs; $e.Lecture = $lecture
            if ($lecture -and -not $lecture.Fini) { $e.Busy = $true }   # pendant un long morceau, /slots ne repond pas a temps
            # Atelier Agent ouvert ?
            $at = if ($progs -match 'Atelier Agent') { @(Get-Process -Name 'Atelier Agent - Mobile' -ErrorAction SilentlyContinue) } else { @() }
            $e.Atelier = $at.Count -gt 0
            if ($at.Count) { $e.AtelierDebut = $at[0].StartTime }
            # acces telephone (Tailscale + Bureau a distance) et disque : toutes les ~15 s si la page est affichee, sinon ~1 min 30
            # (interroger Tailscale lance un programme)
            if ($tour - $telTour -ge $(if ($sync.TelVisible) { 10 } else { 60 })) {
                $telTour = $tour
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
                try { $labo = [QwenUi.Natif]::HttpLire($c.Labo + '/api/hub/status' + $(if ($sync.LaboVisible) { '?garder=1' } else { '' }), $null, 2000) | ConvertFrom-Json } catch { $labo = $null }
            }
            # Compatibilité avec un Labo déjà lancé avant la mise à jour. Ne jamais le
            # redémarrer pour lire son état. La version actuelle le joint à /hub/status.
            if ($labo -and !$labo.PSObject.Properties['fil'] -and $tour % 4 -eq 0 -and
                ($e.Busy -or $sync.LaboVisible -or !$ancienFil -or $ancienFil.etat -ne 'arrete')) {
                try {
                    $ancien = [QwenUi.Natif]::HttpLire($c.Labo + '/api/conv/state?v=2147483647', $null, 1000) | ConvertFrom-Json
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
        # quarts de seconde avant le releve suivant (Get-RythmeSuivi) ; des que la fenetre revient ou que Qwen travaille, il est immediat
        $agit = $e.Busy -or $e.Starting
        for ($i = 0; $i -lt $(if ($agit) { 6 } else { $sync.Rythme }) -and -not $sync.Stop; $i++) { Start-Sleep -Milliseconds 250 }
    }
}
# 1,5 s devant la fenetre ou pendant une reponse ; 3 s quand un autre logiciel est devant ; 5 s quand elle est reduite ou cachee
function Get-RythmeSuivi([bool]$affiche, [bool]$devant, [bool]$ouvert, [bool]$occupe) {
    if ($occupe) { return 6 }
    if (-not $affiche -and -not $ouvert) { return 20 }
    if (-not $devant) { return 12 }
    return 6
}
$Rs = [runspacefactory]::CreateRunspace(); $Rs.Open()
$Ps = [powershell]::Create(); $Ps.Runspace = $Rs
[void]$Ps.AddScript($Surveillance).AddArgument($Sync)
$PsHandle = $Ps.BeginInvoke()
