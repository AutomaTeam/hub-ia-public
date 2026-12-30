# Cache des conversations sur disque : garde a l'arret, recharge a la reprise
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
# ---------- Cache des conversations sur disque ----------
# Mesure 10/12/2026 (uncensored, conversation de 34 959 tokens) : apres un redemarrage du serveur, la reprise relisait
# toute la conversation (plus d'une minute) ; avec le cache recharge (1,8 s) : 76 tokens relus, reponse en 13 s.
# Sauvegarde 1,7 s, ~36 Ko par token (1,2 Go pour 35k tokens). Sauvegarde a la fin de chaque session (si >= 8 000
# tokens), rechargement avant "Reprendre la derniere". Fichiers : $KvDir\<modele>-<conversation>.bin.
$KvMinTokens = 8000
$KvMaxGo = 20          # au-dela, les plus anciens sont supprimes
$KvMaxJours = 14
$KvEtat = Join-Path $KvDir 'slot.txt'   # "<PID du serveur> <conversation>" : ce que contient l'emplacement du serveur

function Get-DerniereSession($dossier) {
    $cle = $dossier -replace '[^A-Za-z0-9]', '-'
    return Get-ChildItem (Join-Path $QwenConfigDir "projects\$cle") -Filter '*.jsonl' -ErrorAction SilentlyContinue |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

# cle du modele charge par le serveur (q4 / uncensored), ou $null
function Get-ModeleServeur {
    try { $f = [IO.Path]::GetFileName([string](Invoke-RestMethod "$BaseUrl/props" -TimeoutSec 3).model_path) } catch { return $null }
    return @($Models.Keys | Where-Object { [IO.Path]::GetFileName($Models[$_].file) -eq $f }) | Select-Object -First 1
}

# Conversation d'essai (banc agent, essais dans %TEMP%) : jamais reprise, son cache de ~3 Go ne sert a rien. Le 26/12/2026,
# pres de la moitie des 20 Go venait du banc et chassait de vraies conversations.
function Test-ConversationEssai([string]$dossierProjet) {
    $nom = [IO.Path]::GetFileName($dossierProjet)
    foreach ($t in [IO.Path]::GetTempPath(), "$env:LOCALAPPDATA\Temp") {   # GetTempPath peut rendre un nom court (BENJAM~1)
        if ($nom.StartsWith(($t.TrimEnd('\') -replace '[^A-Za-z0-9]', '-'), [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Limit-CacheConversations {
    # les conversations d'essai deja gardees partent les premieres, puis les plus anciennes
    $essais = @{}
    Get-ChildItem (Join-Path $QwenConfigDir 'projects') -Directory -ErrorAction SilentlyContinue | Where-Object { Test-ConversationEssai $_.FullName } |
        ForEach-Object { Get-ChildItem $_.FullName -Filter '*.jsonl' -File -ErrorAction SilentlyContinue } | ForEach-Object { $essais[$_.BaseName] = $true }
    $fic = @(Get-ChildItem $KvDir -Filter '*.bin' -ErrorAction SilentlyContinue |
             Sort-Object @{ Expression = { [bool]$essais[$_.BaseName.Substring([Math]::Max(0, $_.BaseName.Length - 36))] } }, @{ Expression = 'LastWriteTime'; Descending = $true })
    $total = 0
    foreach ($f in $fic) {
        $total += $f.Length
        if ($f.LastWriteTime -lt (Get-Date).AddDays(-$KvMaxJours) -or $total -gt $KvMaxGo * 1GB) { Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue }
    }
}

# Fin de session : sauvegarde l'emplacement du serveur sous le nom de la conversation qui vient d'etre utilisee.
function Save-CacheConversation($dossier, [datetime]$depuis) {
    $conv = Get-DerniereSession $dossier
    if (-not $conv -or $conv.LastWriteTime -lt $depuis -or (Test-ConversationEssai $conv.DirectoryName)) { return }
    $m = Get-ModeleServeur
    $owner = Get-PortOwner
    if (-not $m -or -not (Test-ServerOwned $owner)) { return }   # serveur d'un autre programme : pas d'option de sauvegarde
    try { $slot = @(Invoke-RestMethod "$BaseUrl/slots" -TimeoutSec 3) | ForEach-Object { $_ } | Select-Object -First 1 } catch { return }
    if (-not $slot -or $slot.is_processing) { return }
    [IO.File]::WriteAllText($KvEtat, "$owner $($conv.BaseName)")
    if ([int]$slot.n_prompt_tokens -lt $KvMinTokens) { return }
    if ((Get-Item $KvDir).PSDrive.Free -lt 30GB) { Say "Cache de la conversation non sauvegarde : moins de 30 Go libres sur le disque." DarkYellow; return }
    try {
        $body = @{ filename = "$m-$($conv.BaseName).bin" } | ConvertTo-Json
        $r = Invoke-RestMethod "$BaseUrl/slots/0?action=save" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 180
        Say ("Cache de la conversation sauvegarde ({0:N0} tokens, {1:N1} Go, {2:N1} s) : reprise immediate, meme apres un redemarrage du serveur." -f $r.n_saved, ($r.n_written / 1GB), ($r.timings.save_ms / 1000)) DarkGray
    } catch { Say "Cache de la conversation non sauvegarde ($($_.Exception.Message))." DarkYellow }
    Limit-CacheConversations
}

# $true s'il existe un cache disque pour la derniere conversation du dossier et le modele choisi
function Test-CacheConversation($dossier) {
    $conv = Get-DerniereSession $dossier
    return [bool]($conv -and (Test-Path (Join-Path $KvDir "$Modele-$($conv.BaseName).bin")))
}

# Avant "Reprendre la derniere" : recharge le cache de cette conversation, sauf si l'emplacement du serveur la contient deja.
function Restore-CacheConversation($dossier) {
    $conv = Get-DerniereSession $dossier
    if (-not $conv) { return }
    $f = Join-Path $KvDir "$Modele-$($conv.BaseName).bin"
    if (-not (Test-Path $f)) { return }
    $owner = Get-PortOwner
    $etat = if (Test-Path $KvEtat) { [string](Get-Content $KvEtat -TotalCount 1) } else { '' }
    if ($etat -eq "$owner $($conv.BaseName)") { return }
    Say ("Rechargement du cache de la conversation ({0:N1} Go)..." -f ((Get-Item $f).Length / 1GB)) Cyan
    try {
        $body = @{ filename = [IO.Path]::GetFileName($f) } | ConvertTo-Json
        $r = Invoke-RestMethod "$BaseUrl/slots/0?action=restore" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 180
        [IO.File]::WriteAllText($KvEtat, "$owner $($conv.BaseName)")
        Say ("Cache recharge : {0:N0} tokens en {1:N1} s, la conversation ne sera pas relue." -f $r.n_restored, ($r.timings.restore_ms / 1000)) Green
    } catch { Say "Cache non recharge ($($_.Exception.Message)) : la conversation sera relue au 1er message." Yellow }
}

# ---------- Sauvegarde a l'arret, rechargement a la reprise (16/12/2026) ----------
# Un serveur arrete (bouton, arret automatique, Labo, reglages changes) perd la memoire de la derniere conversation :
# a 250k, la relire prend ~8 min (banc du 16/12/2026). On la sauvegarde donc juste avant chaque arret (~6 s pour 135k
# jetons, 4 Go) et on la recharge quand cette conversation est reprise apres un redemarrage. Pas de sauvegarde apres
# chaque reponse : 4 Go ecrits a chaque tour useraient le SSD, et tant que le serveur tourne, --cache-ram garde deja
# les conversations recentes en RAM. Nom : <modele>-c<contexte>-<conversation>.bin (un cache ne se recharge que
# dans un serveur de meme modele et meme contexte). Journal : $KvDir\journal.txt.
$KvDemande = Join-Path $KvDir 'a-recharger.txt'
$KvJournal = Join-Path $KvDir 'journal.txt'

function Write-JournalCache([string]$action, $jetons, $secondes, [string]$conv) {
    $l = '{0:yyyy-MM-dd HH:mm:ss};{1};{2};{3:0.0};{4}' -f (Get-Date), $action, $jetons, $secondes, $conv
    try { [IO.File]::AppendAllText($KvJournal, "$l`r`n") } catch {}
}

# Derniere conversation Qwen ecrite, tous projets confondus : c'est elle qui occupe l'unique emplacement du serveur
function Get-ConversationRecente {
    return Get-ChildItem (Join-Path $QwenConfigDir 'projects') -Directory -ErrorAction SilentlyContinue |
           ForEach-Object { Get-ChildItem $_.FullName -Filter '*.jsonl' -File -ErrorAction SilentlyContinue } |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Get-ConversationParId([string]$id) {
    return Get-ChildItem (Join-Path $QwenConfigDir 'projects') -Directory -ErrorAction SilentlyContinue |
           ForEach-Object { Get-Item (Join-Path $_.FullName "$id.jsonl") -ErrorAction SilentlyContinue } | Select-Object -First 1
}

function Get-NomCache([string]$modele, [int]$ctx, [string]$conv) { return "$modele-c$ctx-$conv.bin" }

# Avant un arret : sauvegarde la conversation de l'emplacement si elle a servi depuis le demarrage du serveur.
# Avant une autre conversation (-Suivante) : la meme chose, sans attendre (Complete-SauvegardeSlot lit la reponse). Seulement
# si elle a change depuis sa derniere sauvegarde : ~2 s et 1 a 4 Go, quelques fois par jour ; $KvMaxGo et $KvMaxJours bornent le disque.
$script:SauvegardeSlot = $null
function Save-SlotAvantArret([switch]$Changement, [string]$Suivante = '') {
    try {
        $owner = Get-PortOwner
        if (-not $owner -or -not (Test-ServerOwned $owner)) { return }
        $debut = (Get-Process -Id $owner -ErrorAction Stop).StartTime
        $conv = Get-ConversationRecente
        if (-not $conv -or $conv.LastWriteTime -lt $debut) { return }   # rien de neuf depuis le demarrage
        if ($Changement -and $conv.BaseName -eq $Suivante) { return }
        if (Test-ConversationEssai $conv.DirectoryName) { Write-JournalCache 'essai-ignore' 0 0 $conv.BaseName; return }
        $slot = @(Invoke-RestMethod "$BaseUrl/slots" -TimeoutSec 3) | ForEach-Object { $_ } | Select-Object -First 1
        if (-not $slot -or $slot.is_processing -or [int]$slot.n_prompt_tokens -lt $KvMinTokens) { return }
        $m = Get-ModeleServeur
        if (-not $m) { return }
        if ((Get-Item $KvDir).PSDrive.Free -lt 30GB) { Write-JournalCache 'pas-de-place' $slot.n_prompt_tokens 0 $conv.BaseName; return }
        $nom = Get-NomCache $m ([int]$slot.n_ctx) $conv.BaseName
        if (-not $Changement) { $script:ConversationArretee = $conv.FullName }
        $deja = Get-Item -LiteralPath (Join-Path $KvDir $nom) -ErrorAction SilentlyContinue
        if ($deja -and $deja.LastWriteTime -ge $conv.LastWriteTime) { return }
        if ($Changement) {
            Add-Type -AssemblyName System.Net.Http   # Invoke-RestMethod et WebRequest.BeginGetResponse attendraient la fin de l'ecriture
            $client = New-Object Net.Http.HttpClient; $client.Timeout = [TimeSpan]::FromSeconds(30)
            $corps = New-Object Net.Http.StringContent (@{ filename = $nom } | ConvertTo-Json), ([Text.Encoding]::UTF8), 'application/json'
            $script:SauvegardeSlot = @{ Suite = $client.PostAsync("$BaseUrl/slots/0?action=save", $corps); Conv = $conv.BaseName }
            return
        }
        $r = Invoke-RestMethod "$BaseUrl/slots/0?action=save" -Method Post -ContentType 'application/json' -Body (@{ filename = $nom } | ConvertTo-Json) -TimeoutSec 180
        Write-JournalCache 'sauvegarde' $r.n_saved ($r.timings.save_ms / 1000) $conv.BaseName
        Say ("Conversation gardee sur disque avant l'arret ({0:N0} jetons, {1:N1} s) : elle ne sera pas relue a la reprise." -f $r.n_saved, ($r.timings.save_ms / 1000)) DarkGray
        Limit-CacheConversations
    } catch { Write-JournalCache 'echec-sauvegarde' 0 0 $_.Exception.Message }
}

function Complete-SauvegardeSlot {
    $s = $script:SauvegardeSlot; $script:SauvegardeSlot = $null
    if (-not $s) { return }
    try {
        $rep = $s.Suite.Result
        if (-not $rep.IsSuccessStatusCode) { throw "reponse $([int]$rep.StatusCode)" }
        $r = $rep.Content.ReadAsStringAsync().Result | ConvertFrom-Json
        Write-JournalCache 'changement' $r.n_saved ($r.timings.save_ms / 1000) $s.Conv
        Limit-CacheConversations
    } catch { Write-JournalCache 'echec-sauvegarde' 0 0 $_.Exception.Message }
}

# A la preparation d'une conversation reprise : note quel cache recharger, puis le recharge si le serveur est pret
# (sinon le demarrage en arriere-plan le fera, voir Start-QwenServer).
function Request-RechargementConversation([string]$mode, [string]$id, [string]$dossier) {
    $conv = if ($mode -eq 'pick' -and $id -match '^[0-9a-fA-F-]{8,}$') { Get-ConversationParId $id }
            elseif ($mode -eq 'continue') { Get-DerniereSession $dossier } else { $null }
    Remove-Item $KvDemande -Force -ErrorAction SilentlyContinue
    if (-not $conv) { return }
    [IO.File]::WriteAllText($KvDemande, $conv.FullName)
    if (-not (Get-DemarrageEnCours)) { Invoke-RechargementDemande }
}

function Invoke-RechargementDemande {
    if (-not (Test-Path $KvDemande)) { return }
    $fic = [string](Get-Content $KvDemande -TotalCount 1)
    Remove-Item $KvDemande -Force -ErrorAction SilentlyContinue
    try {
        $conv = Get-Item -LiteralPath $fic -ErrorAction Stop
        $owner = Get-PortOwner
        if (-not $owner -or -not (Test-ServerOwned $owner)) { return }
        $debut = (Get-Process -Id $owner -ErrorAction Stop).StartTime
        # conversation deja utilisee depuis ce demarrage : elle est dans le serveur (emplacement ou RAM), ne rien ecraser
        if ($conv.LastWriteTime -ge $debut) { return }
        $m = Get-ModeleServeur
        $ctx = Get-ServerCtx
        if (-not $m -or $ctx -le 0) { return }
        $bin = Join-Path $KvDir (Get-NomCache $m $ctx $conv.BaseName)
        if (-not (Test-Path $bin) -or (Get-Item $bin).LastWriteTime -ge $debut) { return }
        $etat = if (Test-Path $KvEtat) { [string](Get-Content $KvEtat -TotalCount 1) } else { '' }
        if ($etat -eq "$owner $($conv.BaseName)") { return }
        Say ("Rechargement de la conversation ({0:N1} Go)..." -f ((Get-Item $bin).Length / 1GB)) Cyan
        $r = Invoke-RestMethod "$BaseUrl/slots/0?action=restore" -Method Post -ContentType 'application/json' -Body (@{ filename = [IO.Path]::GetFileName($bin) } | ConvertTo-Json) -TimeoutSec 180
        [IO.File]::WriteAllText($KvEtat, "$owner $($conv.BaseName)")
        Write-JournalCache 'rechargement' $r.n_restored ($r.timings.restore_ms / 1000) $conv.BaseName
        Say ("Conversation rechargee : {0:N0} jetons en {1:N1} s, elle ne sera pas relue." -f $r.n_restored, ($r.timings.restore_ms / 1000)) Green
    } catch { Write-JournalCache 'echec-rechargement' 0 0 $_.Exception.Message }
}
