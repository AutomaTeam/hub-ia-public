# Discussions gardées sur disque : la discussion quittée est sauvegardée aussi, une seule fois, et reprise après un redémarrage
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'fonctions-qwen.ps1')
foreach ($n in 'Test-ConversationEssai', 'Limit-CacheConversations', 'Write-JournalCache', 'Get-ConversationRecente', 'Get-NomCache', 'Save-SlotAvantArret', 'Complete-SauvegardeSlot') {
    . ([scriptblock]::Create((Get-FonctionQwen $n)))
}
function Verif($vrai, $quoi) { if (-not $vrai) { throw "Cache : $quoi" } }
$dir = Join-Path ([IO.Path]::GetTempPath()) ('cache-disc-' + [guid]::NewGuid().ToString('N'))
$QwenConfigDir = $dir; $KvDir = Join-Path $dir 'cache'; $KvJournal = Join-Path $KvDir 'journal.txt'
$KvMinTokens = 8000; $KvMaxJours = 14; $KvMaxGo = 20
$proj = Join-Path $dir 'projects\C--Projet'; [void][IO.Directory]::CreateDirectory($proj); [void][IO.Directory]::CreateDirectory($KvDir)
$port = & { $t = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0; $t.Start(); $t.LocalEndpoint.Port; $t.Stop() }
$BaseUrl = "http://127.0.0.1:$port"
# faux moteur : 40 000 tokens dans l'emplacement ; note chaque sauvegarde et écrit le fichier
$vu = [hashtable]::Synchronized(@{ noms = (New-Object Collections.ArrayList); jetons = 40000; attente = 0 })
$ecoute = New-Object Net.HttpListener; $ecoute.Prefixes.Add("$BaseUrl/"); $ecoute.Start()
$rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $ps = [powershell]::Create(); $ps.Runspace = $rs
[void]$ps.AddScript({ param($e, $vu, $kv)
    while ($e.IsListening) {
        try { $c = $e.GetContext() } catch { return }
        $r = if ($c.Request.HttpMethod -eq 'GET') { '[{"id":0,"n_ctx":131072,"is_processing":false,"n_prompt_tokens":' + $vu.jetons + '}]' } else {
            $n = ((New-Object IO.StreamReader $c.Request.InputStream).ReadToEnd() | ConvertFrom-Json).filename
            Start-Sleep -Milliseconds $vu.attente; [IO.File]::WriteAllText((Join-Path $kv $n), 'x'); [void]$vu.noms.Add($n); '{"n_saved":40000,"n_written":10,"timings":{"save_ms":1500}}'
        }
        $b = [Text.Encoding]::UTF8.GetBytes($r); $c.Response.ContentType = 'application/json'; $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close()
    } }).AddArgument($ecoute).AddArgument($vu).AddArgument($KvDir)
$fil = $ps.BeginInvoke()
function Get-PortOwner { return $PID }
function Test-ServerOwned($o) { return $true }
function Get-ModeleServeur { return 'uncensored' }
function Quitte([string]$suivante) { Save-SlotAvantArret -Changement -Suivante $suivante; Complete-SauvegardeSlot }
try {
    $a = [guid]::NewGuid().ToString(); $b = [guid]::NewGuid().ToString(); $fa = Join-Path $proj "$a.jsonl"; $fb = Join-Path $proj "$b.jsonl"
    [IO.File]::WriteAllText($fa, '{}'); [IO.File]::SetLastWriteTime($fa, (Get-Process -Id $PID).StartTime.AddMilliseconds(20))

    Quitte $a; Verif ($vu.noms.Count -eq 0) 'même discussion reprise : rien à garder'
    $vu.attente = 600; $t = [Diagnostics.Stopwatch]::StartNew(); Save-SlotAvantArret -Changement -Suivante $b; $lance = $t.ElapsedMilliseconds; Complete-SauvegardeSlot
    Verif ($vu.noms.Count -eq 1 -and $vu.noms[0] -eq "uncensored-c131072-$a.bin") 'discussion quittée gardée'
    Verif ($t.ElapsedMilliseconds -ge 550 -and $t.ElapsedMilliseconds - $lance -ge 300) "la préparation continue pendant la sauvegarde ($lance ms)"
    $vu.attente = 0
    Quitte $b; Verif ($vu.noms.Count -eq 1) 'inchangée : pas réécrite'
    Verif ([IO.File]::ReadAllText($KvJournal) -match "changement;40000;1.5;$a") 'journal'

    # deux discussions gardées, plus seulement la dernière ; l'arrêt dit laquelle reprendre, même déjà gardée
    [IO.File]::WriteAllText($fb, '{}'); [IO.File]::SetLastWriteTime($fb, (Get-Date).AddSeconds(5)); Quitte ''
    Verif (@(Get-ChildItem $KvDir -Filter *.bin).Count -eq 2) 'deux discussions gardées'
    [IO.File]::SetLastWriteTime((Join-Path $KvDir "uncensored-c131072-$b.bin"), (Get-Date).AddSeconds(9))
    $script:ConversationArretee = ''; $n = $vu.noms.Count; Save-SlotAvantArret
    Verif ($vu.noms.Count -eq $n -and $script:ConversationArretee -eq $fb) 'arrêt sans réécriture'
    [IO.File]::SetLastWriteTime($fb, (Get-Date).AddSeconds(20)); Save-SlotAvantArret; Verif ($vu.noms.Count -eq $n + 1) 'arrêt après du nouveau'

    $vu.jetons = 3000; [IO.File]::SetLastWriteTime($fb, (Get-Date).AddSeconds(40)); Quitte ''; Verif ($vu.noms.Count -eq $n + 1) 'courte : relue plus vite que rechargée'
    # au-delà du plafond, la plus ancienne part
    $KvMaxGo = 1 / 1GB; Limit-CacheConversations; Verif (@(Get-ChildItem $KvDir -Filter *.bin).Count -eq 1) 'plafond du disque'
    # moteur disparu : la préparation continue
    $vu.jetons = 40000; $ecoute.Stop(); [IO.File]::SetLastWriteTime($fb, (Get-Date).AddSeconds(60)); Quitte ''
    'Cache des discussions : OK'
} finally { $ecoute.Close(); $ps.Stop(); $rs.Close(); Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
