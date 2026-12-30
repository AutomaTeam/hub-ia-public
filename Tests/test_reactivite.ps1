if (-not $ModeTest) { throw 'Test requis' }
# Réactivité : bouton « Rapide », tâches en arrière-plan, alerte de ralentissement (aucun serveur, aucun Claude Code)
$envois = New-Object Collections.ArrayList
function Send-VersClaude($objet) { [void]$envois.Add($objet); return $true }
$P.reflexion = 4096; $HP.rapide = $false
New-FilChat
$c = $script:Chat
$c.Desc = [pscustomobject]@{ env = [pscustomobject]@{ MAX_THINKING_TOKENS = '4096' }; contexte = 131072; permissions = 'manual'; modele = 'Essai' }
$c.Dossier = $Test

# Rapide : agit sur la session en cours, dans les deux sens, sans toucher aux vrais réglages
if ($c.Ui.CRapide.Content -ne 'Normal' -or $c.Ui.CRapide.Visibility -ne 'Visible') { throw 'Rapide : depart' }
Switch-RapideChat
if (-not $HP.rapide -or $c.Ui.CRapide.Content -notmatch 'Rapide') { throw 'Rapide : bouton' }
if ($envois[-1].request.subtype -ne 'set_max_thinking_tokens' -or $envois[-1].request.max_thinking_tokens -ne 0) { throw 'Rapide : demande envoyee' }
Switch-RapideChat
if ($HP.rapide -or $envois[-1].request.max_thinking_tokens -ne 4096) { throw 'Normal : demande envoyee' }
# réflexion désactivée dans les réglages : le bouton n'a pas de sens
$P.reflexion = 0; $c.Desc.env.MAX_THINKING_TOKENS = '0'; $n = $envois.Count
Update-RapideChat; Send-ReflexionChat
if ($c.Ui.CRapide.Visibility -ne 'Collapsed' -or $envois.Count -ne $n) { throw 'Rapide sans reflexion' }
$P.reflexion = 4096

# Changer Normale / Courte ne demande plus de redémarrer le serveur ; désactiver, si
$e = @{ Props = $true; ModelFile = $Modeles[[string]$P.modele].fichier; NCtx = $P.contexte; Cmd = 'llama-server --reasoning-budget 256' }
if (@(Get-Differences $e) -match 'réflexion') { throw 'Avis de redemarrage inutile' }
$e.Cmd = 'llama-server --reasoning off'
if (-not (@(Get-Differences $e) -match 'réflexion')) { throw 'Avis de redemarrage manquant' }

# Arrière-plan : la tâche se voit, et la reprise automatique remet Qwen en marche
$c.Occupe = $false
Read-EvenementChat ('{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"a"},{"task_id":"b"}]}' | ConvertFrom-Json)
if ($c.Fond -ne 2 -or $c.Ui.CEtat.Text -notmatch '2 tâches en fond') { throw "Taches en fond : $($c.Ui.CEtat.Text)" }
Read-EvenementChat ('{"type":"system","subtype":"background_tasks_changed","tasks":[]}' | ConvertFrom-Json)
if ($c.Fond -ne 0 -or $c.Ui.CEtat.Text -ne 'Prêt') { throw "Fin des taches : $($c.Ui.CEtat.Text)" }
Read-EvenementChat ('{"type":"stream_event","event":{"type":"message_start","message":{"usage":{"input_tokens":5}}}}' | ConvertFrom-Json)
if (-not $c.Occupe -or $c.Ui.CStop.Visibility -ne 'Visible') { throw 'Reprise automatique' }
Set-ChatOccupe $false

# Ralentissement : deux longues réponses lentes -> une note qui nomme le logiciel, une seule fois
$modele = @($Modeles.Keys | Where-Object { -not $Modeles[$_].auto })[0]
if ($modele) {
    function New-Rep($id, $vit, $gn = 400) { @{ id = $id; gn = $gn; gms = $gn / $vit * 1000; pn = 10; pms = 10 } }
    # la surveillance remplace l'état toutes les ~1,5 s : arrêtée pour ce test (dernier de ce hub d'essai)
    $Sync.Stop = $true; Start-Sleep -Seconds 4
    $garde = $Sync.Etat
    $Sync.Etat = @{ Props = $true; ModelFile = $Modeles[$modele].fichier; NCtx = 131072; Owner = 4242; Reqs = @((New-Rep 't1' 33), (New-Rep 't2' 30)) }
    Test-Ralentissement
    if ($c.Ralenti) { throw 'Alerte a vitesse normale' }
    $Sync.Etat.Reqs = @((New-Rep 't1' 33), (New-Rep 't2' 9 40), (New-Rep 't3' 22))
    Test-Ralentissement
    if ($c.Ralenti) { throw 'Alerte sur une reponse courte' }
    $Sync.Etat.Reqs = @((New-Rep 't3' 15), (New-Rep 't4' 16))
    $Sync.DemandeVram = $false; Test-Ralentissement
    if (-not $c.Ralenti) { throw 'Ralentissement non vu' }
    if (-not (Test-ServeurRalenti $Sync.Etat) -or (Test-ServeurRalenti @{ Owner = 4243 })) { throw 'Redemarrer propose pour ce serveur seulement' }
    $Sync.VramProgs = @(@{ Nom = 'blender'; Mo = 2150 }, @{ Nom = 'explorer'; Mo = 40 })
    $avant = $c.Ui.CFil.Children.Count
    Test-Ralentissement; Test-Ralentissement; Test-Ralentissement
    $note = @($c.Ui.CFil.Children)[-2].Text
    if (@($c.Ui.CFil.Children)[-1].Content -notmatch 'Libérer la carte') { throw 'Bouton de la note' }
    if ($c.Ui.CFil.Children.Count -ne $avant + 2 -or $note -notmatch 'blender \(2[.,]1 Go\)' -or $note -match 'explorer') { throw "Note : $note" }
    if ((Get-TexteRalenti 15 40 @()) -notmatch 'aucun autre logiciel') { throw 'Note sans logiciel' }
    if ((Get-TexteRalenti 27 40 @() @{ Voulu = 1536; Reel = 768 }) -notmatch '768 Mo de mémoire rapide au lieu de 1.536') { throw 'Note : mémoire réduite' }
    # 27 au lieu de 40, relevé pendant deux jours sans un mot : maintenant dit
    $c.Ralenti = $null; $c.RalentiVu = $null; $c.RalentiReqs = @(); $Sync.Etat.Reqs = @((New-Rep 'u1' 27), (New-Rep 'u2' 27)); Test-Ralentissement
    if (-not $c.Ralenti) { throw 'Lenteur moyenne non vue' }
    $c.Ralenti = $null
    $Sync.Etat = $garde
}
Close-FilChat
