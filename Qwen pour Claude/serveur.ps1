# Serveur Qwen : options de llama-server, place libre sur la carte, lancement
# (charge par qwen-claude.ps1, dans son etendue : memes variables et fonctions)
function Get-ServerArgs {
    $profil = Get-ProfilContexte $Ctx
    $moteur = Get-ReglagesMoteur
    $srvArgs = @(
        '--model', "`"$Model`"", '--alias', $ModelId, '--host', '127.0.0.1', '--port', $Port,
        '--jinja', '--flash-attn', 'on',
        # q4_0 a 512k seulement (voir $ProfilsContexte) : en q8_0 le cache ne tiendrait pas sur la carte
        '--cache-type-k', $profil.kv, '--cache-type-v', $profil.kv, '--ctx-size', $Ctx, '--parallel', '1',
        # --cache-ram : RAM gardee pour les caches des conversations recentes (reprise sans relecture). 16 Go evincaient deja
        # des conversations de 2,8 Go (journal du 12/12/2026) et la RAM libre depasse 100 Go : 48 Go.
        # (taille et coeurs selon la machine : 48 Go et 10 coeurs sur le PC ou tout a ete mesure)
        '--batch-size', $(if ($Ctx -le 65536 -and $moteur.ub -le 2048) { '2048' } else { '4096' }), '--cache-ram', (Get-CacheRamMo $Machine (Get-TailleModeleGo)), '--threads', (Get-ThreadsServeur $Machine),
        # lots de 1024 tokens au lieu de 2048 : les tampons de calcul (qui grossissent avec lot x contexte) tiennent en VRAM.
        # Mesure : ecriture 47,2 -> 50,3 tok/s, lecture d'un prompt de 21k tokens 38 -> 40 s. 512 a 512k (tampons ~2,2 Go).
        # (llama.cpp recent : lots plus gros, voir $ReglagesRecents)
        '--ubatch-size', $moteur.ub,
        # charge le modele en RAM (160 Go dispo) au lieu du mmap : conseille par llama.cpp quand les experts sont sur CPU.
        # Avec peu de RAM : mmap (le systeme ne garde en memoire que ce qui sert).
        '--load-mode', $(if (Test-ChargerEnRam $Machine (Get-TailleModeleGo)) { 'none' } else { 'auto' }),
        # Plafond des demandes qui n'en fixent pas : le mode « Rapide » du hub (Claude Code n'en demande alors plus). En mode Normal,
        # Claude Code envoie le sien (MAX_THINKING_TOKENS), qui passe avant celui-ci. 0 / court / normal ne changent donc plus
        # la ligne de lancement, sauf « Desactivee ».
        # Un plafond reste indispensable : sans lui, Qwen a deja reflechi 17 375 tokens (tout le code du jeu redige dans sa
        # reflexion) puis s'est arrete sans rien faire. Le plafond s'applique aussi aux demandes de Claude (teste).
        # NB : ne pas remettre --no-reasoning-preserve : sur ce modele hybride il casse la reutilisation du cache.
        # 0 = pas de reflexion du tout : '--reasoning-budget 0' ne suffit pas (mesure 10/12/2026 : ~600 tokens de
        # reflexion quand meme), '--reasoning off' la coupe dans le modele de conversation.
        $(if ($ReflexionMax -eq 0) { '--reasoning' } else { '--reasoning-budget' }), $(if ($ReflexionMax -eq 0) { 'off' } else { $ReflexionRapide }),
        # niveaux du modele Qwen4 : high (defaut), low ; Claude Code n'envoie pas d'effort pour claude-sonnet-4-5
        '--log-file', "`"$LogFile`"",
        # sauvegarde / rechargement du cache d'une conversation sur disque (voir Save-CacheConversation)
        '--slot-save-path', "`"$KvDir`""
    )
    if ($Models[$Modele].gpuAttn) {
        # Toute l'attention + le cache sur la RTX 3060 Ti, les 40 couches d'experts sur le CPU.
        # Mesure (Q4, 08/12/2026) : 25,6 tok/s au lieu de 6,9 avec --fit ; 19,5 au lieu de 3,5 a 64k tokens.
        # --fit ne mettait que 10 couches sur 40 sur le GPU : l'attention des 30 autres tournait sur le CPU.
        # 41 = les 40 couches + la couche MTP (blk.40), dont les experts ne tiennent plus en VRAM.
        # MTP (prediction multi-tokens integree au modele) : ~36 tok/s au lieu de ~25 (mesure 08/12/2026),
        # au prix d'une lecture de prompt un peu plus lente (echauffement ~545 tok/s au lieu de ~630). Pour l'enlever : -SansMTP.
        $srvArgs += @('--fit', 'off', '-ngl', '99', '--n-cpu-moe', '41')
        # Uncensored : la modification du modele desaccorde sa couche MTP (43 % de tokens acceptes) -> plus lent avec, donc pas de MTP.
        # MTP seulement a 128k : son contexte de brouillon prend de la VRAM, et a 256k / 512k la carte est deja pleine.
        if ((Test-MtpActif)) {
            # contexte de brouillon MTP : lots de 512 et cache q8_0 (sinon il reserve ~2 Go de tampons pour rien)
            # + ngram-mod (mesure 16/12/2026, UD 128k) : reecriture 33,5 -> 49,8 tok/s, code neuf inchange (28,7 -> 29,0)
            $srvArgs += @('--spec-type', 'draft-mtp,ngram-mod', '--spec-draft-n-max', [string]$moteur.mtp, '--spec-draft-n-ubatch', '512', '-ctkd', 'q8_0', '-ctvd', 'q8_0')
        } else {
            # sans MTP : predicteur par repetition du texte deja present (aucune VRAM). Mesure 16/12/2026 (Uncensored, 256k) :
            # reecriture d'un fichier 22,6 -> 48,3 tok/s, code neuf inchange (22,5). Un petit modele devineur (Qwen3 0.6B) est refuse : vocabulaire incompatible.
            # Suites devinees de 16 a 30 mots au lieu de 48 a 64 (30/12/2026, 128k, cache 1536, deux passes) : correction de code
            # 37,9 -> 43,5 tok/s, reecriture 45,8 -> 43,9, code neuf inchange ; ensemble 40,5 -> 41,4. Sans aucune devinette : 35,8. 4 a 7 : 38,9.
            $srvArgs += @('--spec-type', 'ngram-mod', '--spec-ngram-mod-n-min', '16', '--spec-ngram-mod-n-max', '30')
        }
    } else {
        # autre modele : couches sur la carte mesurees par le Labo LLM pour ce contexte, sinon --fit (automatique)
        $pr = Get-ProfilModele $Modele $Ctx
        if ($pr -and $null -ne $pr.ngl) {
            $srvArgs += @('--fit', 'off', '-ngl', [string]$pr.ngl)
            if ([int]$pr.n_cpu_moe -gt 0) { $srvArgs += @('--n-cpu-moe', [string]$pr.n_cpu_moe) }
        } else { $srvArgs += @('--fit', 'on', '--fit-target', [string](Get-MargeCarte $Machine)) }
    }
    # Un profil de répartition CPU/GPU ne modifie pas le choix du projecteur.
    $capacites = Get-CapacitesModele $Model
    if ($capacites.vision) {
        $srvArgs += @('--mmproj', "`"$($capacites.projector)`"")
        # Les profils du Labo sont mesurés sans projecteur. Préserver la VRAM réservée au modèle.
        # Petite carte : le projecteur (~0,9 Go) prendrait la place de couches du modele ; seules les images sont lues moins vite.
        # Qwen 9B sur ce portable : garder le projecteur en RAM pour laisser la place a Whisper.
        $visionCPU = ([IO.Path]::GetFileName($Model) -eq 'Qwen3.5-9B-Q4_K_M.gguf' -and (Get-VramUtile $Machine) -le 12)
        if ($visionCPU -or $Models[$Modele].gpuAttn -or $pr -or $Model -match 'qwen4-35b-a3b' -or (Get-VramUtile $Machine) -lt 10) { $srvArgs += '--no-mmproj-offload' }
        # Images de 1 024 tokens au plus (mesure 30/12/2026, image lue par le processeur) : capture plein ecran lue en 14 s au lieu de 36,
        # textes de 14 points recopies sans faute ; en 4K, 1 chiffre faux sur 8. 768 : 10 s, meme exactitude, moins de marge.
        if ($Model -match 'qwen4-35b-a3b') { $srvArgs += @('--image-max-tokens', '1024') }
    }
    if ($Effort -eq 'bas') { $srvArgs += @('--reasoning-effort', 'low') }
    if (Test-Path $UiConfig) { $srvArgs += @('--ui-config-file', "`"$((Resolve-Path $UiConfig).Path)`"") }
    return $srvArgs
}

function Get-TailleModeleGo {
    $d = Split-Path $Model -Parent
    $n = [IO.Path]::GetFileName($Model) -replace '-0000\d-of-(\d{5})\.gguf$', '-*-of-$1.gguf'
    return ((Get-ChildItem -LiteralPath $d -Filter $n -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1GB)
}
function Test-MtpActif { return (-not $SansMTP) -and $Models[$Modele].mtp -and $Ctx -le 131072 }

# Memoire des essais de cache : { cle, taille, libre } = "cette taille a deborde quand la carte avait <libre> Mo libres".
# Au demarrage suivant, une taille qui a deja deborde avec autant ou moins de place n'est plus essayee : le modele n'est
# charge qu'une fois (~30 s de gagnees). Un essai reussi efface les echecs qu'il contredit, et un echec est oublie apres 7 jours :
# un accident isole ne doit pas priver le serveur de son meilleur cache pour toujours.
$EssaisVram = Join-Path $AiDir 'claude-llama-8080.essais-vram.json'
function Get-VramLibre {
    try { return [int](@(& nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>$null)[0]) } catch { return -1 }
}
# la carte calcule deja pour un autre logiciel (jeu, rendu 3D) : la mesure de l'echauffement ne dit alors rien de la place
function Test-CarteOccupee {
    try {
        $m = foreach ($i in 1..4) { [int](@(& nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>$null)[0]); Start-Sleep -Milliseconds 200 }
        return (($m | Measure-Object -Average).Average -ge 30)
    } catch { return $false }
}
function Read-EssaisVram {
    if (-not (Test-Path -LiteralPath $EssaisVram)) { return @() }
    try { return @([IO.File]::ReadAllText($EssaisVram) | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.cle -and $_.libre -gt 0 -and [string]$_.jour -ge (Get-Date).AddDays(-7).ToString('yyyy-MM-dd') }) } catch { return @() }
}
function Select-TaillesCache($tailles, $essais, [string]$cle, [int]$libre) {
    if ($libre -le 0) { return @($tailles) }
    return @($tailles | Where-Object { $t = $_; $t -eq 0 -or -not @($essais | Where-Object { $_.cle -eq $cle -and [int]$_.taille -eq $t -and [int]$_.libre -ge $libre }).Count })
}
function Add-EssaiVram($essais, [string]$cle, [int]$taille, [int]$libre, [bool]$ok) {
    if ($libre -le 0 -or $taille -le 0) { return @($essais) }
    if ($ok) { return @($essais | Where-Object { $_ -and -not ($_.cle -eq $cle -and [int]$_.taille -le $taille -and [int]$_.libre -ge $libre) }) }
    $reste = @($essais | Where-Object { $_ -and -not ($_.cle -eq $cle -and [int]$_.taille -eq $taille -and [int]$_.libre -le $libre) })
    return @(@($reste) + @([pscustomobject]@{ cle = $cle; taille = $taille; libre = $libre; jour = (Get-Date).ToString('yyyy-MM-dd') }) | Select-Object -Last 40)
}
function Save-EssaiVram([string]$cle, [int]$taille, [int]$libre, [bool]$ok) {
    try { [IO.File]::WriteAllText($EssaisVram, (ConvertTo-Json -InputObject @(Add-EssaiVram (Read-EssaisVram) $cle $taille $libre $ok) -Compress)) } catch { }
}

function Start-ServerProcess($srvArgs, $signature) {
    # Cache GPU des experts (seulement quand les experts sont sur le CPU). Tailles essayees dans l'ordre :
    # si l'echauffement lit trop lentement, la VRAM a deborde en memoire partagee et le serveur est relance avec
    # un cache plus petit (seuil et taille : voir Get-ReglagesMoteur).
    # Une autre appli qui occupe la carte (jeu, editeur Godot...) peut provoquer ce repli.
    $moteur = Get-ReglagesMoteur
    $seuil = $moteur.seuil
    # 256k / 512k : pas de cache d'experts (la VRAM est prise par le cache d'attention, voir $ProfilsContexte)
    $plafond = $moteur.cache
    $tailles = @(0)
    if ($Models[$Modele].gpuAttn -and $plafond -gt 0) {
        $tailles = @(@($plafond, 1536, 1024, 768, 512) | Where-Object { $_ -le $plafond } | Select-Object -Unique) + 0
    }
    $cleVram = '{0}|{1}|{2}|{3}' -f [IO.Path]::GetFileName($Model), $Ctx, $moteur.ub, $VersionMoteur
    $prevues = $tailles
    $tailles = Select-TaillesCache $tailles (Read-EssaisVram) $cleVram (Get-VramLibre)
    if ($tailles[0] -ne $prevues[0]) { Say "La carte graphique est deja en partie occupee : cache de $($tailles[0]) Mo choisi d'emblee (les plus gros ont deja deborde)." DarkGray }
    foreach ($taille in $tailles) {
        $libreAvant = Get-VramLibre; $occupee = Test-CarteOccupee
        $args2 = $srvArgs
        # cpu-share 0.9 : le CPU calcule 90 % des experts absents du cache au lieu de les envoyer au GPU
        # (mesure : 47,9 tok/s a 0.9, 47,4 a 0.95, 40,9 a 1.0 ; sans ce reglage le cache RALENTIT : 28 tok/s)
        # llama.cpp recent : 0 sans MTP (voir $ReglagesRecents)
        if ($taille -gt 0) { $args2 = $srvArgs + @('--moe-cache-mib', $taille, '--moe-cache-cpu-share', $moteur.part) }
        $txt = if ($taille -gt 0) { "cache GPU des experts $taille Mo" } else { 'sans cache GPU des experts' }
        Say "Demarrage du serveur Qwen, $txt (fenetre reduite 'llama-server'; la fermer arrete le serveur)..." Cyan
        # variable lue par llama-server au demarrage, remise ensuite comme avant
        $grapheAvant = $env:LLAMA_MOE_CACHE_IN_GRAPH
        $env:LLAMA_MOE_CACHE_IN_GRAPH = if ($moteur.graphe) { $moteur.graphe } else { $null }
        $visionAvant = $env:HUB_VISION_AUTO
        # journal detaille (4) : le Hub y lit l'avancement de la lecture (LectureMoteur, hub\mesures.cs). Au niveau normal (3), le nombre
        # de tokens a lire n'est pas ecrit. En variable et pas en option : la signature ne change pas, donc aucun redemarrage demande.
        $journalAvant = $env:LLAMA_ARG_LOG_VERBOSITY; $env:LLAMA_ARG_LOG_VERBOSITY = '4'
        try {
            $binaire = $Server
            $env:HUB_VISION_AUTO = $null
            if ($signature -match ' vision=([0-9A-F]{64}) ') {
                try {
                    $binaire = New-MoteurVisionHub $Matches[1]
                    $env:HUB_VISION_AUTO = '1'
                } catch { Say "Vision CPU : $($_.Exception.Message)" Yellow }
            }
            $proc = Start-Process -FilePath $binaire -ArgumentList $args2 -WindowStyle Minimized -PassThru
        } finally {
            $env:HUB_VISION_AUTO = $visionAvant
            $env:LLAMA_ARG_LOG_VERBOSITY = $journalAvant
            $env:LLAMA_MOE_CACHE_IN_GRAPH = $grapheAvant
        }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $pret = $false
        for ($i = 0; $i -lt 300; $i++) {
            Start-Sleep -Seconds 1
            # le serveur s'est arrete pendant le chargement (option inconnue, VRAM pleine...) : inutile d'attendre 5 minutes.
            # (teste avant de l'interroger : un autre serveur a pu prendre le port entre-temps)
            if ($proc.HasExited) {
                Say "llama-server s'est arrete pendant le chargement (code $($proc.ExitCode)). Fin du journal :" Red
                if (Test-Path $LogFile) { Get-Content $LogFile -Tail 15 | ForEach-Object { Say "  $_" DarkGray } }
                if ($taille -gt 0) { Say "Nouvel essai avec un cache plus petit." Yellow; break }
                throw "Le serveur Qwen n'a pas demarre. Journal complet : $LogFile"
            }
            if ((Get-ServerCtx) -ge $MinCtx) {
                $owner = Get-PortOwner
                if ($owner -ne $proc.Id) { throw "Un autre serveur (PID $owner) a pris le port $Port pendant le chargement. Fermez les fenetres 'llama-server' puis relancez." }
                $pret = $true; break
            }
            if ($i -gt 0 -and $i % 30 -eq 0) { Say ("  ... chargement en cours ({0:N0} s)" -f $watch.Elapsed.TotalSeconds) DarkGray }
        }
        if (-not $pret) {
            if ($proc.HasExited) { continue }
            throw "Le serveur Qwen n'a pas repondu apres 5 minutes. Voir le journal : $LogFile"
        }
        Say ("Serveur Qwen pret sur $BaseUrl (contexte $Ctx, $txt, charge en {0:N0} s)." -f $watch.Elapsed.TotalSeconds) Green
        $vitesse = Invoke-Warmup $(if ($moteur.ecrit) { 64 } else { 1 })
        if ($vitesse -lt 0) { Start-Sleep -Seconds 2 }
        if ($proc.HasExited) {
            # plante pendant le 1er gros lot (memoire GPU insuffisante, par exemple)
            Say "llama-server s'est arrete pendant l'echauffement (code $($proc.ExitCode)). Fin du journal :" Red
            if (Test-Path $LogFile) { Get-Content $LogFile -Tail 15 | ForEach-Object { Say "  $_" DarkGray } }
            if ($taille -gt 0) { Say "Nouvel essai avec un cache plus petit." Yellow; continue }
            throw "Le serveur Qwen s'est arrete. Journal complet : $LogFile"
        }
        if ($vitesse -lt 0) { Say "Le serveur reste en marche, sans echauffement (il peut etre plus lent au debut)." Yellow }
        # un cache reduit ecrit normalement un peu moins vite : limite plus basse pour les essais suivants
        $minEcr = if ($taille -eq $plafond) { $moteur.ecrit } else { [Math]::Min($moteur.ecrit, 26) }
        $ecr = $script:EcritureEchauffement
        $ecrLente = $ecr -gt 0 -and $ecr -lt $minEcr
        if ($taille -eq 0 -or $vitesse -lt 0 -or ($vitesse -ge $seuil -and -not $ecrLente)) {
            # 3e ligne : le cache vraiment charge (plus petit que demande si la carte etait occupee). L'empreinte garde le demande :
            # c'est elle qu'on compare pour savoir si les reglages ont change. La suite sert a savoir si la place est revenue (hub\place-carte.ps1).
            [IO.File]::WriteAllLines($SrvState, [string[]]@($proc.Id, $signature, "cache-reel=$taille", "libre-avant=$libreAvant", "libre-apres=$(Get-VramLibre)", "occupee=$([int]$occupee)"))
            if ($vitesse -ge $seuil -and -not $ecrLente) { Save-EssaiVram $cleVram $taille $libreAvant $true }
            Invoke-RechargementDemande   # conversation reprise pendant ce demarrage en arriere-plan
            return
        }
        $lent = if ($ecrLente) { 'Ecriture a {0:N0}' -f $ecr } else { 'Lecture a {0:N0}' -f $vitesse }
        if (-not $occupee) { Save-EssaiVram $cleVram $taille $libreAvant $false }   # un autre calcul en cours : l'echec ne prouve rien
        Say "$lent tok/s seulement : la VRAM deborde avec $taille Mo de cache. Redemarrage avec moins de cache..." Yellow
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; if (-not $proc.WaitForExit(15000)) { throw 'Le moteur precedent est encore actif.' }; Start-Sleep -Seconds 1
    }
}
