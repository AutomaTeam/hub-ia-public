<#
.SYNOPSIS
  Ferme les applications Windows qui occupent de la VRAM sur la carte NVIDIA (navigateurs, ChatGPT, Copilot...),
  pour laisser toute la memoire video au serveur Qwen (llama-server). Verifie ensuite que la VRAM est liberee.
.DESCRIPTION
  - Mesure la VRAM dediee de chaque processus (compteurs Windows "GPU Process Memory").
  - Ne touche jamais aux processus proteges : llama-server, Claude, Windows (dwm, explorer...), terminaux,
    python, node, Godot. Fermeture par PID uniquement.
  - Fermeture douce d'abord (comme cliquer sur la croix), puis forcee apres -Attente secondes.
  -Simulation : affiche seulement ce qui serait ferme.
  Sortie : un resume JSON sur la derniere ligne (avant_mo, apres_mo, liberes_mo, fermes).

  Pour la fenetre « Liberer la carte graphique » du hub (hub\liberer.ps1), ou l'utilisateur choisit lui-meme :
  -Liste            dit qui occupe la carte, ne ferme rien.
  -Fermer 'a|b'     demande a ces programmes de se fermer, comme la croix de leurs fenetres : ils peuvent proposer d'enregistrer.
                    Jamais force : ceux qui restent ouverts sont rendus dans « restent ».
  -Forcer           avec -Fermer : arret immediat (le hub le demande une 2e fois avant).
#>
param(
    [int]$SeuilMo = 10,
    [int]$Attente = 15,
    [switch]$Simulation,
    [string[]]$Proteger = @(),
    [switch]$Liste,
    [string]$Fermer = '',
    [switch]$Forcer
)
$ErrorActionPreference = 'Stop'

$proteges = @(
    'llama-server', 'llama-bench', 'claude', 'Claude', 'dwm', 'csrss', 'explorer', 'System', 'Idle', 'svchost', 'audiodg',
    'ShellExperienceHost', 'StartMenuExperienceHost', 'SearchHost', 'TextInputHost', 'ApplicationFrameHost', 'ShellHost',
    'sihost', 'LockApp', 'LogonUI', 'winlogon', 'fontdrvhost', 'ctfmon', 'Widgets', 'WidgetService',
    'powershell', 'pwsh', 'WindowsTerminal', 'OpenConsole', 'conhost', 'cmd', 'bash', 'python', 'pythonw', 'node',
    'msedgewebview2', 'Godot*', 'NVIDIA*', 'nvcontainer', 'NVDisplay.Container', 'SystemSettings', 'CrossDeviceResume',
    'Docker Desktop', 'com.docker.*', 'vmmem*', 'Code', 'devenv'
) + $Proteger

function Get-NvidiaLuid {
    $a = (Get-Counter '\GPU Adapter Memory(*)\Dedicated Usage').CounterSamples | Sort-Object CookedValue -Descending
    if ($a[0].InstanceName -match 'luid_\w+?_(\w+?)_phys') { return $matches[1] }
}

function Get-VramUtilisee {
    $s = nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits
    return [int]($s | Select-Object -First 1)
}

function Get-VramParProcessus($luid) {
    $res = @{}
    foreach ($c in (Get-Counter '\GPU Process Memory(*)\Dedicated Usage').CounterSamples) {
        if ($c.InstanceName -match "pid_(\d+)_luid_\w+?_$luid" -and $c.CookedValue -gt 0) {
            $p = [int]$matches[1]
            $res[$p] = [math]::Max(($res[$p] | ForEach-Object { $_ }), [math]::Round($c.CookedValue / 1MB))
        }
    }
    return $res
}

function Test-Protege($nom) {
    foreach ($m in $proteges) { if ($nom -like $m) { return $true } }
    return $false
}

# ---------- fenetre du hub : choix de l'utilisateur ----------
# Jamais fermables : Windows, Claude, le hub et ses outils. Godot, les editeurs et les jeux le sont : c'est l'utilisateur qui coche.
$Interdits = @(
    'llama-*', 'claude', 'dwm', 'csrss', 'explorer', 'System', 'Idle', 'svchost', 'TabTip', 'TextInputHost', 'Widgets', 'WidgetService',
    'powershell*', 'pwsh', 'WindowsTerminal', 'OpenConsole', 'conhost', 'cmd', 'bash', 'python*', 'node', 'msedgewebview2', 'NVIDIA*',
    'nvcontainer', 'NVDisplay*', 'Docker Desktop', 'com.docker.*', 'vmmem*', 'tailscale*', 'Atelier Agent - Mobile', 'CrossDeviceResume'
) + $Proteger
function Test-Interdit($pr) {
    foreach ($m in $Interdits) { if ($pr.ProcessName -like $m) { return $true } }
    if ($pr.SessionId -ne $MaSession) { return $true }   # services, autre utilisateur
    # tout ce qui vit dans C:\Windows fait partie du systeme
    return [bool]($pr.Path -and $pr.Path.StartsWith($env:SystemRoot + '\', [StringComparison]::OrdinalIgnoreCase))
}
function Get-VramTotaleMo {
    try { $n = [int](@(& nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>$null)[0]); if ($n -gt 0) { return $n } } catch { }
    return [int]((Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -Property DedicatedUsage | Measure-Object DedicatedUsage -Sum).Sum / 1MB)
}
# Mo par programme (nom de processus) ; un navigateur a plusieurs processus
function Get-VramParProgramme {
    $h = @{}
    foreach ($x in @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory -Property Name, DedicatedUsage)) {
        if ([string]$x.Name -notmatch '^pid_(\d+)_') { continue }
        $nom = [string](Get-Process -Id ([int]$Matches[1]) -ErrorAction SilentlyContinue).ProcessName
        if ($nom) { $h[$nom] = [double]$h[$nom] + [double]$x.DedicatedUsage / 1MB }
    }
    return $h
}
function Get-TitreProgramme($prs, [string]$nom) {
    foreach ($p in $prs) { $d = ([string]$p.Description).Trim(); if ($d) { return $d } }
    return $nom
}
if ($Liste -or $Fermer) {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
    $MaSession = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $total = Get-VramTotaleMo
}
if ($Liste) {
    $h = Get-VramParProgramme
    $progs = foreach ($nom in $h.Keys) {
        $prs = @(Get-Process -Name $nom -ErrorAction SilentlyContinue)
        if (-not $prs.Count -or $h[$nom] -lt $SeuilMo) { continue }
        $fen = [string](@($prs | Where-Object { $_.MainWindowTitle } | ForEach-Object { $_.MainWindowTitle })[0])
        [pscustomobject]@{ nom = $nom; titre = (Get-TitreProgramme $prs $nom); fenetre = $fen; mo = [int][math]::Round($h[$nom]); fermable = -not @($prs | Where-Object { Test-Interdit $_ }).Count }
    }
    ConvertTo-Json -InputObject ([pscustomobject]@{ utilise_mo = $total; programmes = @($progs | Sort-Object mo -Descending) }) -Compress -Depth 4
    exit 0
}
if ($Fermer) {
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class FenetresVram {
    delegate bool Rappel(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(Rappel r, IntPtr p);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out int pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    // toutes les fenetres principales de ces processus (un navigateur en a souvent plusieurs) recoivent WM_CLOSE
    public static int Fermer(int[] pids) {
        var s = new HashSet<int>(pids); int n = 0;
        EnumWindows((h, p) => { int pid; GetWindowThreadProcessId(h, out pid);
            if (s.Contains(pid) && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero) { PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero); n++; } return true; }, IntPtr.Zero);
        return n;
    }
}
'@
    $cibles = [ordered]@{}; $refuses = @()
    foreach ($nom in @($Fermer -split '\|' | Where-Object { $_ } | Select-Object -Unique)) {
        $prs = @(Get-Process -Name ([Management.Automation.WildcardPattern]::Escape($nom)) -ErrorAction SilentlyContinue)   # nom exact, jamais un filtre
        if (-not $prs.Count) { continue }
        if (@($prs | Where-Object { Test-Interdit $_ }).Count) { $refuses += $nom; continue }
        $cibles[$nom] = @{ titre = (Get-TitreProgramme $prs $nom); prs = $prs }
    }
    $tous = @($cibles.Values | ForEach-Object { $_.prs })
    if ($tous.Count) {
        if ($Forcer) { foreach ($p in $tous) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { } } }
        else { [void][FenetresVram]::Fermer([int[]]@($tous | ForEach-Object { $_.Id })) }
        $fin = (Get-Date).AddSeconds($(if ($Forcer) { 5 } else { $Attente }))
        while ((Get-Date) -lt $fin -and @($tous | Where-Object { -not $_.HasExited }).Count) { Start-Sleep -Milliseconds 400 }
        Start-Sleep -Milliseconds 800   # le pilote rend la memoire juste apres
    }
    # ferme = plus aucun processus, ou plus de fenetre ni de memoire video (processus d'arriere-plan des navigateurs)
    $h = Get-VramParProgramme; $fermes = @(); $restent = @()
    foreach ($nom in $cibles.Keys) {
        $prs = @(Get-Process -Name ([Management.Automation.WildcardPattern]::Escape($nom)) -ErrorAction SilentlyContinue)
        if ($prs.Count -and (@($prs | Where-Object { $_.MainWindowHandle -ne 0 }).Count -or [double]$h[$nom] -ge $SeuilMo)) {
            $restent += [pscustomobject]@{ nom = $nom; titre = $cibles[$nom].titre }
        } else { $fermes += $cibles[$nom].titre }
    }
    $apres = Get-VramTotaleMo
    ConvertTo-Json -InputObject ([pscustomobject]@{ avant_mo = $total; apres_mo = $apres; liberes_mo = [math]::Max(0, $total - $apres); fermes = @($fermes); restent = @($restent); refuses = @($refuses) }) -Compress -Depth 4
    exit 0
}

$luid = Get-NvidiaLuid
$avant = Get-VramUtilisee
$vram = Get-VramParProcessus $luid
$cibles = @{}
foreach ($pid_ in $vram.Keys) {
    if ($vram[$pid_] -lt $SeuilMo) { continue }
    $pr = Get-Process -Id $pid_ -ErrorAction SilentlyContinue
    if (-not $pr -or (Test-Protege $pr.ProcessName)) { continue }
    $cibles[$pr.ProcessName] = 1
}

# toutes les instances des applications ciblees (un navigateur a plusieurs processus)
$aFermer = @(Get-Process | Where-Object { $cibles.ContainsKey($_.ProcessName) })
Write-Host ("VRAM utilisee : {0} Mo. Applications a fermer : {1}" -f $avant, (($cibles.Keys | Sort-Object) -join ', '))
foreach ($nom in ($cibles.Keys | Sort-Object)) {
    $pids = @($aFermer | Where-Object ProcessName -eq $nom)
    $mo = ($pids | ForEach-Object { $vram[$_.Id] } | Measure-Object -Sum).Sum
    Write-Host ("  - {0} ({1} processus, {2} Mo de VRAM)" -f $nom, $pids.Count, $mo)
}

$fermes = @()
if (-not $Simulation -and $aFermer.Count) {
    foreach ($p in $aFermer) { try { if ($p.MainWindowHandle -ne 0) { [void]$p.CloseMainWindow() } } catch {} }
    $fin = (Get-Date).AddSeconds($Attente)
    while ((Get-Date) -lt $fin -and @($aFermer | Where-Object { -not $_.HasExited }).Count) { Start-Sleep -Milliseconds 500; $aFermer | ForEach-Object { $_.Refresh() } }
    foreach ($p in @($aFermer | Where-Object { -not $_.HasExited })) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch {}
    }
    $fermes = @($cibles.Keys | Sort-Object)
    Start-Sleep -Seconds 3
}

$apres = Get-VramUtilisee
Write-Host ("VRAM utilisee apres : {0} Mo (liberes : {1} Mo)" -f $apres, ($avant - $apres))
$reste = Get-VramParProcessus $luid
$restes = foreach ($k in $reste.Keys) { if ($reste[$k] -ge $SeuilMo) { $pr = Get-Process -Id $k -ErrorAction SilentlyContinue; if ($pr) { "{0} {1} Mo" -f $pr.ProcessName, $reste[$k] } } }
Write-Host ("Restent sur la carte : {0}" -f ($restes -join ', '))
[pscustomobject]@{ avant_mo = $avant; apres_mo = $apres; liberes_mo = $avant - $apres; fermes = $fermes; simulation = [bool]$Simulation } | ConvertTo-Json -Compress
