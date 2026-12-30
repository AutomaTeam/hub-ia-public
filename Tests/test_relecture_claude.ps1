# Relecture par Claude et tri du cache, dans un faux profil temporaire : aucun appel à Anthropic ni au serveur Qwen.
# Un faux claude.exe vérifie ce qui lui est envoyé et répond comme Claude Code.
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude\qwen-claude.ps1'
$dir = Join-Path ([IO.Path]::GetTempPath()) ('HubRelecture-' + [guid]::NewGuid().ToString('N'))
$garde = @{}
foreach ($k in 'USERPROFILE', 'FAUX_CLAUDE', 'ANTHROPIC_BASE_URL') { $garde[$k] = [Environment]::GetEnvironmentVariable($k) }
try {
    # --- faux claude.exe, au premier endroit où le script le cherche
    $bin = Join-Path $dir '.local\bin'; [void][IO.Directory]::CreateDirectory($bin)
    Add-Type -OutputType ConsoleApplication -OutputAssembly (Join-Path $bin 'claude.exe') -TypeDefinition @'
using System; using System.IO; using System.Text;
class Faux {
    static int Main(string[] a) {
        string mode = Environment.GetEnvironmentVariable("FAUX_CLAUDE");
        if (a.Length > 1 && a[0] == "auth") { Console.WriteLine("{ \"loggedIn\": " + (mode == "absent" ? "false" : "true") + " }"); return 0; }
        string t = " " + String.Join(" ", a) + " ";
        string diff = new StreamReader(Console.OpenStandardInput(), Encoding.UTF8).ReadToEnd();
        string r = "RAPPORT";
        if (mode == "expire") { Console.WriteLine("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":true,\"result\":\"Not logged in - Please run /login\"}"); return 1; }
        if (!t.Contains(" --tools Read,Grep,Glob ") || t.Contains("dangerously") || t.Contains("--allowedTools")) r += " OUTILS";
        if (Array.IndexOf(a, "--setting-sources") < 0 || a[Array.IndexOf(a, "--setting-sources") + 1] != "") r += " REGLAGES";
        if (!t.Contains(" --strict-mcp-config ") || !t.Contains(" --no-session-persistence ")) r += " OPTIONS";
        if (Environment.GetEnvironmentVariable("ANTHROPIC_BASE_URL") != null) r += " ENVOYE-A-QWEN";
        if (!diff.Contains("ligne_ajoutee")) r += " DIFF";
        if (!t.Contains("RELECTEUR")) r += " CONSIGNE";
        Console.WriteLine("{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"x\"}");
        // une entorse aux options se voit dans le titre du constat
        string c = "```json\\n{\\\"constats\\\":[{\\\"titre\\\":\\\"" + r + "\\\",\\\"gravite\\\":\\\"important\\\",\\\"fichier\\\":\\\"a.py\\\",\\\"ligne\\\":2,\\\"probleme\\\":\\\"p\\\",\\\"correction\\\":\\\"c\\\",\\\"sur\\\":true}]}\\n```";
        Console.WriteLine("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"" + (mode == "illisible" ? "desole" : c) + "\"}");
        return 0;
    }
}
'@
    $projet = Join-Path $dir 'projet'; [void][IO.Directory]::CreateDirectory($projet)
    [IO.File]::WriteAllText((Join-Path $projet 'a.py'), "a = 1`n")
    $ErrorActionPreference = 'Continue'
    & git -C $projet init -q 2>$null; & git -C $projet add -A 2>$null
    & git -C $projet -c user.name=t -c user.email=t@t commit -q -m un 2>$null
    $ErrorActionPreference = 'Stop'
    [IO.File]::WriteAllText((Join-Path $projet 'a.py'), "a = 1`nligne_ajoutee = 2`n")
    $env:USERPROFILE = $dir; $env:ANTHROPIC_BASE_URL = 'http://127.0.0.1:1'
    function Relire([string]$mode) {
        $env:FAUX_CLAUDE = $mode; $f = Join-Path $dir "$mode.md"
        $log = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -Action RelireClaude -Dossier $projet -Sortie $f) -join "`n"
        return @{ log = $log; code = $LASTEXITCODE; rapport = $(if (Test-Path $f) { [IO.File]::ReadAllText($f) } else { '' }) }
    }
    $r = Relire 'connecte'
    $j = if (Test-Path "$dir\connecte.md.json") { [IO.File]::ReadAllText("$dir\connecte.md.json") | ConvertFrom-Json }
    if ($r.code -ne 0 -or $j.source -ne 'claude' -or @($j.constats).Count -ne 1 -or $j.constats[0].titre -cne 'RAPPORT' -or $r.rapport -notmatch 'RAPPORT') { throw "Relecture : $($r.code) $($r.rapport) $($r.log)" }
    # deja relu : rien n'est renvoye a Claude, et l'index comme la branche de l'utilisateur n'ont pas bouge
    $r = Relire 'encore'
    if ($r.code -ne 0 -or $r.rapport -or $r.log -notmatch 'HUB_RIEN_A_RELIRE') { throw "Deja relu : $($r.log)" }
    if ((& git -C $projet rev-list --count HEAD) -ne '1' -or (& git -C $projet diff --cached --name-only)) { throw 'Depot de l utilisateur modifie' }
    [IO.File]::WriteAllText((Join-Path $projet 'a.py'), "a = 1`nligne_ajoutee = 3`n")
    # reponse illisible : une erreur, jamais « aucun probleme », et le changement reste a relire
    $r = Relire 'illisible'
    if ($r.code -ne 1 -or $r.rapport) { throw "Reponse illisible acceptee : $($r.rapport)" }
    if (-not @(Get-ChildItem (Join-Path $dir '.claude-qwen\relectures') -Filter '*-claude.md').Count) { throw 'Copie du rapport absente' }
    foreach ($m in 'absent', 'expire') {
        $r = Relire $m
        if ($r.code -ne 1 -or $r.rapport -or $r.log -notmatch 'CLAUDE_NON_CONNECTE\|.+claude\.exe\|') { throw "Compte $m : $($r.log)" }
    }

    # --- cache : une conversation d'essai part avant une vraie, même plus récente
    . (Join-Path $PSScriptRoot 'fonctions-qwen.ps1')
    foreach ($n in 'Test-ConversationEssai', 'Limit-CacheConversations') {
        . ([scriptblock]::Create((Get-FonctionQwen $n)))
    }
    $QwenConfigDir = Join-Path $dir 'config'; $KvDir = Join-Path $QwenConfigDir 'cache-conversations'
    [void][IO.Directory]::CreateDirectory($KvDir)
    $KvMaxJours = 14; $KvMaxGo = 2.5MB / 1GB
    $vrai = [guid]::NewGuid().ToString(); $essai = [guid]::NewGuid().ToString(); $vrai2 = [guid]::NewGuid().ToString()
    $cleTemp = [IO.Path]::GetTempPath().TrimEnd('\') -replace '[^A-Za-z0-9]', '-'
    foreach ($x in @(@($vrai, 'C--Projet', 5), @($vrai2, 'C--Projet', 3), @($essai, "$cleTemp-banc-agent-1", 0))) {
        $p = Join-Path $QwenConfigDir "projects\$($x[1])"; [void][IO.Directory]::CreateDirectory($p)
        [IO.File]::WriteAllText((Join-Path $p "$($x[0]).jsonl"), '{}')
        $b = Join-Path $KvDir "qwen-c131072-$($x[0]).bin"
        [IO.File]::WriteAllBytes($b, (New-Object byte[] 1MB)); (Get-Item $b).LastWriteTime = (Get-Date).AddDays(-$x[2])
    }
    Limit-CacheConversations
    $reste = @(Get-ChildItem $KvDir -Filter '*.bin' | ForEach-Object { $_.BaseName.Substring($_.BaseName.Length - 36) } | Sort-Object)
    if (($reste -join ' ') -ne ((@($vrai, $vrai2) | Sort-Object) -join ' ')) { throw "Cache : $reste" }
    Write-Output 'OK : relecture par Claude, compte absent ou expiré, tri du cache.'
} finally {
    foreach ($k in $garde.Keys) { [Environment]::SetEnvironmentVariable($k, $garde[$k]) }
    if ((Split-Path $dir -Leaf) -match '^HubRelecture-[a-f0-9]{32}$') { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
