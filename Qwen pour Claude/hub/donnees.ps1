# Donnees : modeles, contextes, permissions, preferences, conversations
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- donnees ----------
$Modeles = [ordered]@{
    uncensored = @{ fichier = 'OpenUncensored_Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf'; nom = 'Qwen4 35B Uncensored'; dossier = 'qwen4-35b-a3b-uncensored-q4_k_m' }
    q4         = @{ fichier = 'Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf'; nom = 'Qwen4 35B Q4 (MTP)'; dossier = 'qwen4-35b-a3b-ud-q4_k_m' }
}
# les deux Qwen4 35B ne sont « integres » (regles a la main) que sur une machine comme celle des mesures (machine.ps1) ;
# absents du disque : retires ; ailleurs : traites comme les autres modeles (reglages automatiques)
$MachineReglee = Test-MachineRegleeQwen35 $Machine
foreach ($k in @('uncensored', 'q4')) {
    if (-not (Test-Path -LiteralPath (Join-Path $ModelesDir "$($Modeles[$k].dossier)\$($Modeles[$k].fichier)"))) { $Modeles.Remove($k); continue }
    if (-not $MachineReglee) { $Modeles[$k].auto = $true; $Modeles[$k].nom = $Modeles[$k].nom -replace ' \(MTP\)$', '' }
}
$DelaiServeur = if ($MachineReglee) { '~25 s' } else { 'environ une minute' }
$DelaiQwen = if ($MachineReglee) { '40 s' } elseif ($Machine.backend -eq 'cpu') { 'deux à trois minutes' } else { 'une minute' }   # attente annoncee (mesuree sur le PC de reference, prudente ailleurs)
$ProfilsServeurFile = Join-Path $DonneesDir 'LaboLLM\profils-serveur.json'     # reglages mesures par le Labo LLM
$DemandeModeleFile  = Join-Path $QwenConfigDir 'lanceur-graphique.modele.txt'  # modele choisi depuis le Labo (« Utiliser pour Claude Code »)
# autres modeles installes (Labo LLM, Atelier...) : un par dossier de HuggingFace, cle "hf-<dossier>" comme dans qwen-claude.ps1
function Update-ListeModeles {
    $connus = @($Modeles.Values | ForEach-Object { $_.dossier })
    $nouveaux = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $ModelesDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $dl = $d.Name.ToLower()
        if ($connus -contains $dl) { continue }
        $g = @(Get-ChildItem -LiteralPath $d.FullName -Filter *.gguf -File -ErrorAction SilentlyContinue |
               Where-Object { Test-PoidsModele $_.Name } | Sort-Object Name)
        if (-not $g.Count) { continue }
        $nom = $d.Name
        $inst = Join-Path $d.FullName 'installed.json'
        if (Test-Path -LiteralPath $inst) { try { $n = [string]([IO.File]::ReadAllText($inst) | ConvertFrom-Json).Name; if ($n) { $nom = $n } } catch {} }
        # les deux Qwen4 35B gardent leur cle, meme ajoutes pendant que le hub est ouvert
        $k = switch ($dl) { 'qwen4-35b-a3b-ud-q4_k_m' { 'q4' } 'qwen4-35b-a3b-uncensored-q4_k_m' { 'uncensored' } default { 'hf-' + $dl } }
        $script:Modeles[$k] = @{ fichier = $g[0].Name; nom = $nom; dossier = $dl; auto = ($k -like 'hf-*' -or -not $MachineReglee) }
        $nouveaux += $k
    }
    return $nouveaux
}
[void](Update-ListeModeles)
# mini-agents et agent de fond : seulement si un de leurs modeles est installe (sinon rien ne tourne et l'onglet est masque)
$AgentsPresents = [bool]@('godot-qwen2.5-coder-3b-q4_k_m', 'godot-qwen2.5-coder-7b-q4_k_m', 'qwen3-coder-30b-a3b-q4_k_m', 'qwen4-35b-a3b-ud-q4_k_m' |
    Where-Object { Test-Path -LiteralPath (Join-Path $ModelesDir "$_\*.gguf") -ErrorAction SilentlyContinue }).Count
# reglage mesure par le Labo pour ce modele et ce contexte ($null = reglages automatiques du serveur)
function Get-ProfilServeur([string]$cle, [int]$ctx) {
    if (-not $Modeles.Contains($cle) -or -not $Modeles[$cle].auto -or -not (Test-Path -LiteralPath $ProfilsServeurFile)) { return $null }
    try {
        $j = [IO.File]::ReadAllText($ProfilsServeurFile) | ConvertFrom-Json
        $m = $j.PSObject.Properties[$Modeles[$cle].dossier]
        if ($m) { $c = $m.Value.PSObject.Properties[[string]$ctx]; if ($c) { return $c.Value } }
    } catch {}
    return $null
}
# vitesses mesurees le 22/12/2026 avec llama.cpp b13604 (Uncensored, bench-resultats.txt) ; textes generaux sur une autre machine
$Contextes = [ordered]@{
    '65536'  = @{ court = '64k'; desc = 'Écriture la plus rapide, ~45 tok/s. Compacte vers ~56k tokens, donc deux fois plus souvent.' }
    '131072' = @{ court = '128k'; desc = 'Le bon équilibre : écriture ~41 tok/s, lecture ~1300 tok/s. Compacte vers ~120k tokens.' }
    '262144' = @{ court = '256k'; desc = 'Compacte deux fois moins souvent (vers ~250k). Écriture ~26 tok/s, lecture ~900 tok/s : pas de place pour le cache d''experts.' }
    '524288' = @{ court = '512k'; desc = 'Très longues sessions (compacte vers ~512k). Cache compressé ; lecture lente au-delà de ~200k, écriture 24 puis 10 tok/s.' }
}
if (-not $MachineReglee) {
    $Contextes['65536'].desc = 'Pour une petite machine : le moins de mémoire. Compacte vers ~56k tokens (plus souvent).'
    $Contextes['131072'].desc = 'Bon équilibre : compacte vers ~120k tokens. Demande plus de mémoire que 64k.'
    $Contextes['262144'].desc = 'Longues sessions (compacte vers ~250k). Beaucoup de mémoire : plus lent si la carte graphique est petite.'
    $Contextes['524288'].desc = 'Très longues sessions (compacte vers ~512k). Cache compressé, réservé aux grosses machines.'
    # les contextes qui ne tiendraient pas en memoire ne sont pas proposes
    $niveau = Get-NiveauMachine $Machine
    if ($niveau -ne 'grosse') { $Contextes.Remove('524288') }
    if ($niveau -eq 'legere') { $Contextes.Remove('262144') }
}
$Permissions = [ordered]@{
    autoLocal         = @{ court = 'Auto'; desc = 'Modifie les fichiers et lance les commandes courantes sans demander ; le reste est demandé.'; rouge = $false }
    manual            = @{ court = 'Demander'; desc = 'Demande avant chaque modification de fichier ou commande.'; rouge = $false }
    acceptEdits       = @{ court = 'Modifs auto'; desc = 'Modifie les fichiers sans demander ; demande avant les commandes.'; rouge = $false }
    plan              = @{ court = 'Plan'; desc = 'Lecture seule : Qwen propose un plan avant d''agir.'; rouge = $false }
    bypassPermissions = @{ court = 'Tout accepter'; desc = 'Qwen peut modifier les fichiers et lancer des commandes sans confirmation. Seules certaines commandes à risque sont bloquées.'; rouge = $true }
}
$Reflexions = [ordered]@{ '4096' = 'Normale'; '1024' = 'Courte'; '0' = 'Désactivée' }

function Get-Fenetre([int]$c) { if ($c -le 131072) { return [Math]::Min(120000, $c - 8192) } else { return $c - 12288 } }
function Format-K([double]$n) { if ($n -ge 1000) { return ('{0:N0}k' -f ($n / 1000)) } return ('{0:N0}' -f $n) }

. (Join-Path $Ici 'niveaux.ps1')   # niveau d'autorisation de chaque projet
function Read-Prefs {
    $p = [ordered]@{ modele = $(if ($Modeles.Count) { @($Modeles.Keys)[0] } else { '' }); permissions = 'manual'; web = $false; reflexion = 4096; sons = $true; contexte = 65536; dossiers = @(); niveaux = $null }
    if (Test-Path $PrefsFile) {
        try {
            $o = [IO.File]::ReadAllText($PrefsFile) | ConvertFrom-Json
            foreach ($k in @($p.Keys)) { if ($o.PSObject.Properties[$k]) { $p[$k] = $o.$k } }
        } catch {}
    }
    $p.dossiers = @(@($p.dossiers) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique)
    if ($p.dossiers.Count -eq 0) { $b = [Environment]::GetFolderPath('Desktop'); $p.dossiers = @($(if ($b) { $b } else { $env:USERPROFILE })) }
    if (-not $Modeles.Contains([string]$p.modele)) { $p.modele = $(if ($Modeles.Count) { @($Modeles.Keys)[0] } else { '' }) }
    if (-not $Permissions.Contains([string]$p.permissions)) { $p.permissions = 'manual' }
    if (-not $Contextes.Contains([string]$p.contexte)) { $p.contexte = 65536 }
    if (-not $Reflexions.Contains([string]$p.reflexion)) { $p.reflexion = 4096 }
    $p.niveaux = ConvertTo-Niveaux $p.niveaux
    if ($null -eq $p.niveaux) { $p.niveaux = @{}; foreach ($d in $p.dossiers) { $p.niveaux[(Get-CleNiveau $d)] = [string]$p.permissions } }   # 1re fois : les projets connus gardent leur niveau
    $p.permissions = Get-NiveauProjet $p $p.dossiers[0]
    $p.contexte = [int]$p.contexte; $p.reflexion = [int]$p.reflexion; $p.web = [bool]$p.web; $p.sons = [bool]$p.sons
    return $p
}
function Save-Prefs {
    if ($null -ne $script:P.niveaux) { $script:P.niveaux[(Get-CleNiveau $script:P.dossiers[0])] = [string]$script:P.permissions }
    [IO.File]::WriteAllText($PrefsFile, ([pscustomobject]$script:P | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
    if (-not $ModeTest -and -not $script:ApplicationProfil -and (Get-Command Save-ProfilProjet -ErrorAction SilentlyContinue)) { Save-ProfilProjet }
}
function Get-NomProjet([string]$d) { $n = [IO.Path]::GetFileName($d.TrimEnd('\')); return $(if ($n) { $n } else { $d }) }
function Set-DossierActif([string]$d, [switch]$SansFil) {
    $d = $d.Trim().Trim('"')
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { Show-Toast "Dossier introuvable : $d" 'Rouge'; return }
    $d = (Resolve-Path -LiteralPath $d).ProviderPath
    $nouveau = -not $script:P.niveaux.ContainsKey((Get-CleNiveau $d)); $avant = $script:P.permissions
    $script:P.permissions = Get-NiveauProjet $script:P $d   # avant tout enregistrement : le niveau de l'ancien projet ne passe pas au nouveau
    $script:P.dossiers = @(@($d) + @($script:P.dossiers | Where-Object { $_ -ne $d }) | Select-Object -First 8)
    if ($RbPerm) { $RbPerm[[string]$script:P.permissions].IsChecked = $true }
    if ($nouveau -and $avant -ne $script:P.permissions) { Show-Toast "Nouveau projet : autorisations sur « $($Permissions[$script:P.permissions].court) ». Tu peux les changer sous le message." 'Bleu' }
    Use-ProfilProjet   # reglages retenus pour ce projet (hub\profils.ps1)
    Save-Prefs
    Update-Projet
    if (-not $SansFil) { Sync-ProjetChat }   # une discussion pas encore commencée change de projet avec lui
}

# options propres au hub (fichier a part : le menu terminal reecrit lanceur.json avec ses seules cles)
function Read-HubPrefs {
    # petite machine : la relecture automatique doublerait le temps de chaque demande, elle se demande a la main
    $h = @{ arretAuto = 0; notifs = $true; zone = $true; bulleVue = $false; relance = $true; relecture = ((Get-NiveauMachine $Machine) -ne 'legere'); rapide = $false; recharge = $false; essai = $false; developpeur = $false; railPlie = $false; claudeOk = $false; tutoVu = $false; sauvegarde = ''; sauvegardeLe = ''; sauvegardeAuto = $true }
    if (Test-Path $HubPrefsFile) {
        try { $o = [IO.File]::ReadAllText($HubPrefsFile) | ConvertFrom-Json; foreach ($k in @($h.Keys)) { if ($o.PSObject.Properties[$k]) { $h[$k] = $o.$k } } } catch {}
    }
    $h.arretAuto = [int]$h.arretAuto; $h.notifs = [bool]$h.notifs; $h.recharge = [bool]$h.recharge; $h.zone = [bool]$h.zone; $h.bulleVue = [bool]$h.bulleVue; $h.relance = [bool]$h.relance; $h.relecture = [bool]$h.relecture
    $h.sauvegardeAuto = [bool]$h.sauvegardeAuto; $h.developpeur = [bool]$h.developpeur; $h.rapide = [bool]$h.rapide; $h.essai = [bool]$h.essai; $h.railPlie = [bool]$h.railPlie -and -not $ModeTest; $h.claudeOk = [bool]$h.claudeOk; $h.tutoVu = [bool]$h.tutoVu; $h.sauvegarde = [string]$h.sauvegarde; $h.sauvegardeLe = [string]$h.sauvegardeLe
    return $h
}
function Save-HubPrefs { if ($ModeTest) { return }; [IO.File]::WriteAllText($HubPrefsFile, ([pscustomobject]$script:HP | ConvertTo-Json), (New-Object Text.UTF8Encoding($false))) }
$HP = Read-HubPrefs

# conversations Qwen d'un dossier (Claude Code les range dans projects\<chemin, caracteres speciaux -> '-'>)
function Get-Conversations($dossier) {
    $cle = $dossier -replace '[^A-Za-z0-9]', '-'
    return @(Get-ChildItem (Join-Path $QwenConfigDir "projects\$cle") -Filter '*.jsonl' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
}
function Get-Apercu($fic) {
    try {
        $sr = New-Object IO.StreamReader($fic.FullName, [Text.Encoding]::UTF8)
        try {
            for ($i = 0; $i -lt 400 -and -not $sr.EndOfStream; $i++) {
                $l = $sr.ReadLine()
                if ($l -notmatch '"type":"user"') { continue }
                $o = $l | ConvertFrom-Json
                if ($o.isMeta) { continue }
                $c = $o.message.content
                $t = if ($c -is [string]) { $c } else { [string](@($c | Where-Object { $_.type -eq 'text' -and -not ([string]$_.text).TrimStart().StartsWith('<') } | ForEach-Object { $_.text }) -join ' ') }
                $t = ($t -replace '\s+', ' ').Trim()
                if ($t -and -not $t.StartsWith('<')) { return $t }
            }
        } finally { $sr.Close() }
    } catch {}
    return ''
}
function Format-Depuis([datetime]$d) {
    $m = ((Get-Date) - $d).TotalMinutes
    if ($m -lt 1) { return "à l'instant" }
    if ($m -lt 60) { return "il y a $([int][Math]::Floor($m)) min" }
    if ($m -lt 1440) { return "il y a $([int][Math]::Floor($m / 60)) h" }
    if ($m -lt 2880) { return "hier à $($d.ToString('HH:mm'))" }
    return "le $($d.ToString('dd/MM')) à $($d.ToString('HH:mm'))"
}
