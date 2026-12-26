# Fermeture des logiciels qui occupent la carte (liberer-vram.ps1), avec de faux logiciels fabriqués ici : aucun vrai programme touché
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'Qwen pour Claude\liberer-vram.ps1'

# --- ce qui n'est jamais fermable (fonction seule, processus inventés : rien n'est fermé)
$ast = [Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$null)
$Proteger = @(); $MaSession = 1
$a = $ast.Find({ param($x) $x -is [Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$Interdits' }, $true)
$f = $ast.Find({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Test-Interdit' }, $true)
. ([scriptblock]::Create($a.Extent.Text)); . ([scriptblock]::Create($f.Extent.Text))
function Faux($nom, $chemin = 'D:\Logiciels\x.exe', $session = 1) { [pscustomobject]@{ ProcessName = $nom; Path = $chemin; SessionId = $session } }
foreach ($n in 'explorer', 'dwm', 'csrss', 'Claude', 'llama-server', 'powershell', 'WindowsTerminal', 'python', 'pythonw', 'node', 'msedgewebview2', 'TabTip', 'Docker Desktop', 'vmmemWSL', 'Atelier Agent - Mobile') {
    if (-not (Test-Interdit (Faux $n))) { throw "Devrait être protégé : $n" }
}
if (-not (Test-Interdit (Faux 'outil' "$env:SystemRoot\System32\outil.exe"))) { throw 'Programme de Windows non protégé' }
if (-not (Test-Interdit (Faux 'blender' 'D:\x.exe' 2))) { throw 'Programme d''une autre session non protégé' }
foreach ($n in 'blender', 'Godot_v4.6-stable_win64', 'chrome', 'msedge', 'Code', 'Discord') { if (Test-Interdit (Faux $n)) { throw "Devrait être fermable : $n" } }

# --- vraies fermetures, sur de faux logiciels hors de l'écran
$id = [guid]::NewGuid().ToString('N').Substring(0, 8)
$dir = Join-Path ([IO.Path]::GetTempPath()) "HubCarte-$id"; [void][IO.Directory]::CreateDirectory($dir)
$doux = "HubDoux$id"; $tetu = "HubTetu$id"; $muet = "HubMuet$id"
function Appel([string]$reste) {
    $s = & powershell -NoProfile -ExecutionPolicy Bypass -Command "& '$script' $reste"
    return @($s | Where-Object { $_ -like '{*' })[-1] | ConvertFrom-Json
}
function Vivant($nom) { return @(Get-Process -Name $nom -ErrorAction SilentlyContinue).Count -gt 0 }
try {
    Add-Type -OutputType WindowsApplication -OutputAssembly (Join-Path $dir "$doux.exe") -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Reflection; using System.Threading; using System.Windows.Forms;
[assembly: AssemblyTitle("Faux logiciel du test")]
class F : Form {
    bool tetu;
    F(bool t) { tetu = t; Text = "projet non enregistre"; StartPosition = FormStartPosition.Manual; Location = new Point(-9000, -9000); Size = new Size(200, 100); }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void OnFormClosing(FormClosingEventArgs e) { e.Cancel = tetu; base.OnFormClosing(e); }
    static void Main() {
        string n = System.Diagnostics.Process.GetCurrentProcess().ProcessName;
        new System.Threading.Timer(_ => Environment.Exit(3), null, 90000, -1);   // jamais oublie en memoire
        if (n.StartsWith("HubMuet")) { Thread.Sleep(90000); return; }
        if (n.StartsWith("HubDoux")) new F(false).Show();                        // deux fenetres : les deux doivent se fermer
        var f = new F(n.StartsWith("HubTetu")); f.FormClosed += (s, e) => { if (Application.OpenForms.Count == 0) Application.Exit(); }; f.Show();
        foreach (Form x in Application.OpenForms) x.FormClosed += (s, e) => { if (Application.OpenForms.Count == 0) Application.Exit(); };
        Application.Run();
    }
}
'@
    foreach ($n in $tetu, $muet) { Copy-Item (Join-Path $dir "$doux.exe") (Join-Path $dir "$n.exe") }
    foreach ($n in $doux, $tetu, $muet) { [void](Start-Process (Join-Path $dir "$n.exe") -PassThru) }
    for ($i = 0; $i -lt 40; $i++) { if (@(Get-Process -Name $doux, $tetu -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }).Count -eq 2) { break }; Start-Sleep -Milliseconds 200 }

    $r = Appel "-Fermer '$doux|$tetu' -Attente 3"
    if ((Vivant $doux) -or @($r.fermes).Count -ne 1 -or $r.fermes[0] -ne 'Faux logiciel du test') { throw "Fermeture douce : $($r | ConvertTo-Json -Compress)" }
    if (-not (Vivant $tetu) -or @($r.restent).Count -ne 1 -or $r.restent[0].nom -ne $tetu) { throw "Un logiciel qui refuse doit rester ouvert : $($r | ConvertTo-Json -Compress)" }
    if (-not (Vivant $muet)) { throw 'Un logiciel non demandé a été fermé' }

    $r = Appel "-Fermer '$tetu' -Forcer -Proteger '$tetu'"
    if (-not (Vivant $tetu) -or $r.refuses[0] -ne $tetu) { throw 'Un programme protégé ne doit jamais être forcé' }
    $r = Appel "-Fermer 'HubTetu*' -Forcer"
    if (-not (Vivant $tetu)) { throw 'Un filtre * ne doit rien fermer' }

    $r = Appel "-Fermer '$tetu|$muet|HubAbsent$id' -Forcer"
    if ((Vivant $tetu) -or (Vivant $muet) -or @($r.restent).Count -or @($r.fermes).Count -ne 2) { throw "Arrêt forcé : $($r | ConvertTo-Json -Compress)" }
    $r = Appel '-Liste'
    if ($null -eq $r.utilise_mo -or @($r.programmes | Where-Object { $_.nom -in 'explorer', 'dwm', 'claude' -and $_.fermable }).Count) { throw 'Liste' }
} finally {
    Get-Process -Name $doux, $tetu, $muet -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 300
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
'Liberer la carte : fermeture douce, refus, protections et arret force OK'
