param([string]$Dossier = '')
# Installateur : modèle conseillé selon le PC, pages de l'assistant sur des PC simulés, téléchargement coupé puis repris.
# Rien n'est installé ni téléchargé sur Internet.
$ErrorActionPreference = 'Stop'
$Racine = Split-Path $PSScriptRoot -Parent
if (-not $Dossier) { $Dossier = Join-Path $env:TEMP ('hub-installateur-' + [guid]::NewGuid().ToString('N')) }
[void](New-Item -ItemType Directory -Force $Dossier)
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }
. (Join-Path $Racine 'Qwen pour Claude\machine.ps1')
. (Join-Path $Racine 'Qwen pour Claude\composants.ps1')

# ---- modèle conseillé : backend, carte (Go), RAM (Go), cœurs -> modèle attendu ----
function New-Pc($b, $vram, $ram, $coeurs) { [pscustomobject]@{ arch = 'x64'; backend = $b; ram = $ram; coeurs = $coeurs; logiques = 2 * $coeurs; processeur = 'Essai'
    gpu = $(if ($vram) { [pscustomobject]@{ nom = "Carte $vram Go"; fabricant = $(if ($b -eq 'vulkan') { 'amd' } else { 'nvidia' }); vram = $vram; pilote = '560'; smi = ($b -eq 'cuda') } }) } }
$cas = @(
    @('cpu', 0, 4, 2, ''), @('cpu', 0, 8, 4, 'qwen3.5-4b'), @('cpu', 0, 16, 8, 'qwen3.5-4b'), @('cpu', 0, 32, 8, 'qwen3.5-4b')
    @('cuda', 4, 16, 6, 'qwen3.5-4b'), @('cuda', 6, 16, 8, 'qwen3.5-4b'), @('cuda', 8, 16, 8, 'qwen3.5-9b'), @('cuda', 8, 32, 8, 'qwen3.5-9b')
    @('cuda', 12, 32, 8, 'gemma-4-26b'), @('vulkan', 16, 32, 8, 'qwen4-35b'), @('cuda', 24, 32, 16, 'qwen4-35b'), @('cuda', 8, 160, 10, 'qwen4-35b')
)
foreach ($c in $cas) {
    $m = New-Pc $c[0] $c[1] $c[2] $c[3]
    $r = @(Get-ModelesConseilles $m); $x = @($r | Where-Object conseille)
    $nom = "$($c[0]) $($c[1]) Go, RAM $($c[2]) Go"
    if (-not $c[4]) { Assert-Vrai ($x.Count -eq 0) "$nom : aucun modèle attendu" }
    else { Assert-Vrai ($x.Count -eq 1 -and $x[0].modele.cle -like "$($c[4])*" -and $x[0].verdict -ne 'impossible') "$nom : $($x.modele.cle) au lieu de $($c[4])" }
    # le cache des conversations laisse toujours de la place à Windows et au modèle
    $cache = Get-CacheRamMo $m $(if ($x.Count) { $x[0].modele.poids } else { 0 })
    Assert-Vrai ($cache -ge 256 -and $cache -le 49152 -and $cache / 1024 -le 0.31 * $c[2]) "$nom : cache de $cache Mo"
}
Assert-Vrai (@(Get-ModelesConseilles (New-Pc 'cuda' 8 160 10) 10 | Where-Object { $_.verdict -ne 'impossible' }).Count -le 2) 'disque presque plein'
Assert-Vrai ((Get-CacheRamMo (New-Pc 'cuda' 8 160 10) 33.6) -eq 49152) 'cache du PC de référence inchangé'
foreach ($x in $ModelesConseilles) { Assert-Vrai ($x.cle -eq $x.cle.ToLower() -and $x.fichiers.Count -ge 2 -and $x.taille -gt $x.poids) "fiche $($x.cle)" }
foreach ($x in $Composants) { Assert-Vrai ($x.nom -and $x.url -like 'https://*' -and ($x.genre -eq 'requis' -or $x.winget)) "composant $($x.cle)" }

# ---- assistant : toutes ses pages, pour un petit et un moyen PC, et en ajout depuis le hub ----
$essais = @(@{ nom = 'portable'; pc = (New-Pc 'cpu' 0 16 8); pages = 7 }, @{ nom = 'joueur'; pc = (New-Pc 'cuda' 8 16 8); pages = 7 }, @{ nom = 'ajout'; pc = $null; pages = 4 })
foreach ($e in $essais) {
    $d = Join-Path $Dossier $e.nom; $a = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$Racine\Installateur\install.ps1`" -Capture `"$d`""
    if ($e.pc) { [IO.File]::WriteAllText("$d.json", ($e.pc | ConvertTo-Json)); $a += " -FauxMachine `"$d.json`"" } else { $a += ' -Ajout' }
    $e.p = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardError "$d.err"; [void]$e.p.Handle
}
foreach ($e in $essais) {
    if (-not $e.p.WaitForExit(60000)) { $e.p.Kill(); throw "ECHEC : assistant $($e.nom) trop long" }
    $n = @(Get-ChildItem (Join-Path $Dossier $e.nom) -Filter 'page*.png' -ErrorAction SilentlyContinue).Count
    Assert-Vrai ($e.p.ExitCode -eq 0 -and $n -eq $e.pages) "assistant $($e.nom) : $n pages, code $($e.p.ExitCode) $([IO.File]::ReadAllText((Join-Path $Dossier "$($e.nom).err")))"
}

# ---- téléchargement du moteur : la connexion coupe deux fois, il reprend et l'empreinte est juste ----
$arbre = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Racine 'Qwen pour Claude\maj-llama.ps1'), [ref]$null, [ref]$null)
foreach ($f in $arbre.FindAll({ param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -in 'Get-Telechargement', 'Receive-Fichier' }, $true)) { Invoke-Expression $f.Extent.Text }
$script:Journal = @(); function Set-Etat([string]$phase, $fait = 0, $total = 0) { $script:Journal += $phase }
function Start-Sleep { }
$octets = New-Object byte[] 3000000; (New-Object Random 7).NextBytes($octets)
$port = 0; $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $l.Start(); $port = $l.LocalEndpoint.Port
$serveur = [powershell]::Create().AddScript({
    param($l, $octets)
    for ($i = 0; $i -lt 3; $i++) {
        $c = $l.AcceptTcpClient(); $s = $c.GetStream(); $r = New-Object IO.StreamReader($s); $debut = 0
        while (($x = $r.ReadLine())) { if ($x -match '^Range: bytes=(\d+)-') { $debut = [int]$Matches[1] } }
        $reste = $octets.Length - $debut
        $t = "HTTP/1.1 $(if ($debut) { '206 Partial Content' } else { '200 OK' })`r`nContent-Length: $reste`r`nConnection: close`r`n" + $(if ($debut) { "Content-Range: bytes $debut-$($octets.Length - 1)/$($octets.Length)`r`n" }) + "`r`n"
        $b = [Text.Encoding]::ASCII.GetBytes($t); $s.Write($b, 0, $b.Length)
        $n = if ($i -lt 2) { [Math]::Min($reste, 1100000) } else { $reste }
        $s.Write($octets, $debut, $n); $s.Flush(); $c.Client.Shutdown('Send'); $c.Close()
        $debut
    }
}).AddArgument($l).AddArgument($octets)
$suivi = $serveur.BeginInvoke()
$sha = -join ([Security.Cryptography.SHA256]::Create().ComputeHash($octets) | ForEach-Object { $_.ToString('x2') })
$cible = Join-Path $Dossier 'moteur.zip'
Get-Telechargement "http://127.0.0.1:$port/moteur.zip" $cible "sha256:$sha" 'Téléchargement'
$l.Stop(); $departs = @($serveur.EndInvoke($suivi))
Assert-Vrai ((Get-Item $cible).Length -eq $octets.Length -and -not (Test-Path "$cible.part")) 'fichier complet'
Assert-Vrai ($departs.Count -eq 3 -and $departs[0] -eq 0 -and $departs[1] -gt 0 -and $departs[2] -gt $departs[1]) "reprise : $($departs -join ', ')"
'installateur : ok'
