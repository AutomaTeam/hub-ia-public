# Moteur C# du Hub (QwenUi.Natif) : compile une fois, garde dans Données\Cache, recompile si le code change.
# Compiler a chaque ouverture coutait 0,55 s. Sans cache utilisable (disque plein, antivirus...), compilation en memoire.
$membresNatifs = @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
'@
foreach ($n in 'carte', 'mesures', 'tactile', 'document', 'suivi', 'recherche', 'couleurs', 'trace', 'cadran', 'mouvement', 'reseau', 'fil') { $membresNatifs += [Environment]::NewLine + [IO.File]::ReadAllText((Join-Path $PSScriptRoot "$n.cs")) }
$NatifRefs = 'PresentationFramework', 'PresentationCore', 'WindowsBase', 'System.Xaml', 'Microsoft.VisualBasic', 'System.Core', 'System.Web.Extensions', 'UIAutomationTypes', 'UIAutomationProvider'
function Get-CheminNatif([string]$dossier) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $h = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$($PSVersionTable.CLRVersion)|$([Environment]::Is64BitProcess)|$($NatifRefs -join ',')|$membresNatifs"))).Replace('-', '').Substring(0, 24).ToLowerInvariant()
    return Join-Path $dossier "natif-$h.dll"
}
function Import-Natif([string]$dossier) {
    $dll = Get-CheminNatif $dossier
    try {
        if (-not [IO.File]::Exists($dll)) {
            [void][IO.Directory]::CreateDirectory($dossier)
            # nom provisoire : deux ouvertures a la fois ne lisent jamais un fichier a moitie ecrit
            $tmp = Join-Path $dossier ("natif-$([guid]::NewGuid().ToString('N')).tmp.dll")
            Add-Type -Namespace QwenUi -Name Natif -MemberDefinition $membresNatifs -ReferencedAssemblies $NatifRefs -OutputAssembly $tmp -OutputType Library
            try { [IO.File]::Move($tmp, $dll) } catch { if (-not [IO.File]::Exists($dll)) { throw } }
            # anciennes versions ; celle d'un Hub encore ouvert est verrouillee et partira plus tard
            foreach ($f in [IO.Directory]::GetFiles($dossier, 'natif-*.dll')) { if ([IO.Path]::GetFileName($f) -ne [IO.Path]::GetFileName($dll)) { try { [IO.File]::Delete($f) } catch {} } }
        }
        [void][Reflection.Assembly]::LoadFrom($dll)
        if (-not ([Management.Automation.PSTypeName]'QwenUi.Natif').Type) { throw 'moteur illisible' }
    } catch {
        try { [IO.File]::Delete($dll) } catch {}
        Add-Type -Namespace QwenUi -Name Natif -MemberDefinition $membresNatifs -ReferencedAssemblies $NatifRefs
    }
}
