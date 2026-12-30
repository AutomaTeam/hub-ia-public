if (-not $ModeTest) { throw 'Test requis' }
# Fil d'exécution (etapes.ps1) : rail, durées, résumé, clavier, accord, discussion reprise
function Send-VersClaude($objet) { return $true }
function Test-Etape([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Étapes : $quoi" } }
function Lire($o) { Read-EvenementChat ($o | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }
function Outil([string]$id, [string]$nom, $entree) { Lire @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = $id; name = $nom; input = $entree }) } } }
function Rendu([string]$id, [bool]$err = $false, [string]$t = 'ok') { Lire @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = $id; is_error = $err; content = $t }) } } }
function Cliquer($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
function Vues($g) { return @($g.etapes | Where-Object { [string]$_.el.Visibility -eq 'Visible' }).Count }

foreach ($x in 'pytest -q', 'cd app && python -m pytest tests', 'npm test', 'npm run test', 'python Tests/lancer.py', 'node tests/calcul.test.js', 'npx vitest run', 'cargo test') { Test-Etape (Test-CommandeTests $x) "« $x » lance des tests" }
foreach ($x in 'cat tests/test_a.py', 'grep -r pytest .', 'git status', 'ls tests', 'python app.py', 'npm install', 'echo test') { Test-Etape (-not (Test-CommandeTests $x)) "« $x » n'en lance pas" }
foreach ($x in @(0.02, '< 0,1 s'), @(0.44, '0,4 s'), @(9.94, '9,9 s'), @(9.96, '10 s'), @(59.7, '1 min 00 s'), @(125, '2 min 05 s')) { Test-Etape ((Format-DureeEtape $x[0]) -eq $x[1]) "durée $($x[0]) : $(Format-DureeEtape $x[0])" }

New-FilChat; Reset-Chat 'new' ''; Select-PageHub 'claude'
$c = $script:Chat; $c.Timer.Stop(); Add-BulleUtilisateur 'Corrige le total du panier et vérifie avec les tests.'
try {
Set-ChatOccupe $true
Lire @{ type = 'stream_event'; event = @{ type = 'message_start'; message = @{ usage = @{ input_tokens = 10 } } } }
Lire @{ type = 'stream_event'; event = @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'thinking'; thinking = '' } } }
Lire @{ type = 'stream_event'; event = @{ type = 'content_block_delta'; index = 0; delta = @{ type = 'thinking_delta'; thinking = 'Je cherche le calcul du total.' } } }
$g = $c.Groupe; $r = $g.etapes[0]; Test-Etape ($r.sorte -eq 'reflexion' -and $r.statut -eq 'encours' -and $r.ligne.point.Fill -eq (Get-Brosse '#Glace')) 'réflexion en cours'
Start-Sleep -Milliseconds 300
Lire @{ type = 'stream_event'; event = @{ type = 'content_block_stop'; index = 0 } }; Update-BlocsChat
Test-Etape ($r.statut -eq 'ok' -and $r.duree -ge 0.25 -and $r.duree -lt 3) "réflexion : $($r.duree) s"
Cliquer $r.ligne.b; Test-Etape ($r.details.Text -match 'calcul du total') 'réflexion dépliée'; Cliquer $r.ligne.b

# deux outils demandés ensemble : la modification attend la fin de la lecture, sa durée ne compte pas cette attente
Outil 'a' 'Read' @{ file_path = 'C:\projet\panier.py' }; Outil 'b' 'Edit' @{ file_path = 'C:\projet\panier.py'; old_string = 'x'; new_string = 'y' }
Test-Etape ($c.Ui.CFil.Children.Count -eq 2 -and $g.etapes.Count -eq 3 -and $c.EtapesEnCours.Count -eq 2) 'un seul groupe'
$a = $c.Outils['a']; $b = $c.Outils['b']; $a.debut = $a.debut.AddSeconds(-3); $b.debut = $b.debut.AddSeconds(-3); Step-EtapesChat
Test-Etape ($a.etat.Text -eq '3 s') "temps qui passe : $($a.etat.Text)"
Rendu 'a'; Start-Sleep -Milliseconds 250; Rendu 'b'
Test-Etape ($a.duree -ge 3 -and $a.duree -lt 4 -and $b.duree -ge 0.2 -and $b.duree -lt 2) "lecture $($a.duree), modification $($b.duree)"
Test-Etape ($g.tete.b.Visibility -eq 'Collapsed' -and (Vues $g) -eq 3) 'trois étapes : pas de résumé'

# quatrième étape : les plus anciennes se rangent ; l'accord attendu est en jaune et ne compte pas
Outil 'c' 'Bash' @{ command = 'python -m pytest tests -q' }; $t = $c.Outils['c']
Test-Etape ($t.ligne.nom.Text -eq 'Tests' -and $t.sorte -eq 'test' -and $g.tete.b.Visibility -eq 'Visible' -and (Vues $g) -eq 3 -and [string]$r.el.Visibility -eq 'Collapsed') 'résumé à partir de quatre'
$t.debut = $t.debut.AddSeconds(-60)
Lire @{ type = 'control_request'; request_id = 'r1'; request = @{ subtype = 'can_use_tool'; tool_name = 'Bash'; tool_use_id = 'c'; input = @{ command = 'python -m pytest tests -q' } } }
Test-Etape ($t.statut -eq 'accord' -and $t.ligne.point.Fill -eq (Get-Brosse '#Ambre') -and $t.etat.Text -eq 'attend ton accord' -and $g.ferme -and (Vues $g) -eq 1) "attente de l'accord : $(Vues $g) visibles"
Send-ReponsePermission $c.Attente[0] 'oui'; Start-Sleep -Milliseconds 150; Rendu 'c' $true '1 failed'
Test-Etape ($t.statut -eq 'erreur' -and $t.duree -lt 5 -and $t.etat.Text -match '^erreur · ' -and $t.ligne.point.Fill -eq (Get-Brosse '#Corail')) "tests ratés : $($t.etat.Text)"
Test-Etape ($g.tete.resume.Text.Trim() -eq '1 lecture · 1 modification · 1 test' -and $g.tete.duree.Text -match '^1 erreur · ' -and (Vues $g) -eq 0) "résumé : $($g.tete.resume.Text) / $($g.tete.duree.Text)"

# dépliage : au clic et au clavier (un vrai bouton, avec un nom pour les lecteurs d'écran)
$n = [Windows.Automation.AutomationProperties]::GetName($g.tete.b); Test-Etape ($n -match '^4 étapes : 1 lecture' -and $n -match 'Montrer aussi 4 étapes rangées') "nom : $n"
Cliquer $g.tete.b; Test-Etape ((Vues $g) -eq 4 -and $g.tete.b.IsChecked) 'groupe déplié'
$pair = [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($a.ligne.b); Test-Etape ($a.ligne.b.Focusable -and $a.ligne.b.IsTabStop -and $pair.GetName() -match '^Lecture, .*panier\.py\. 3,\d s\. Détail replié') "ligne au clavier : $($pair.GetName())"
Cliquer $b.ligne.b; Test-Etape ($b.details.Visibility -eq 'Visible' -and $b.details.Text -match '\+ y' -and $b.details.Text -match 'résultat') 'détail'
Save-ImageElement $Win.Content (Join-Path $Test 'etapes-deplie.png')
# la touche Entrée, comme un clic
$source = [Windows.PresentationSource]::FromVisual($a.ligne.b)
if ($source) {
    foreach ($attendu in 'Visible', 'Collapsed') {
        $k = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, $source, 0, 'Return'); $k.RoutedEvent = [Windows.Input.Keyboard]::KeyDownEvent; $a.ligne.b.RaiseEvent($k)
        Test-Etape ([string]$a.details.Visibility -eq $attendu) "Entrée : $($a.details.Visibility) au lieu de $attendu"
    }
}
'clavier vérifié : ' + [bool]$source | Set-Content (Join-Path $Test 'clavier.txt')
Cliquer $g.tete.b; Test-Etape ((Vues $g) -eq 1) 'une étape dépliée reste visible'
Cliquer $b.ligne.b

# refus, puis texte : nouveau groupe ensuite
Outil 'd' 'Bash' @{ command = 'del cache' }; $d = $c.Outils['d']; Test-Etape ($c.Groupe -ne $g) 'nouveau groupe après la carte'
Lire @{ type = 'control_request'; request_id = 'r2'; request = @{ subtype = 'can_use_tool'; tool_name = 'Bash'; input = @{ command = 'del cache' } } }
Test-Etape ($d.statut -eq 'accord') 'sans identifiant : le dernier outil du même nom'
Send-ReponsePermission $c.Attente[0] 'non'; Rendu 'd' $true 'refus'; Test-Etape ($d.etat.Text -eq 'refusé') "refus : $($d.etat.Text)"
$x = New-BlocTexte 'Le total comptait deux fois la livraison. Je corrige.'; $x.rtb.Document = ConvertTo-Document $x.texte.ToString()
foreach ($i in 1..9) { Outil "l$i" 'Read' @{ file_path = "C:\projet\module_$i.py" }; Rendu "l$i" }
Outil 'z' 'Bash' @{ command = 'python serveur.py' }
$h = $c.Groupe; Test-Etape ($h.etapes.Count -eq 10 -and (Vues $h) -eq 3) "en direct : les 3 dernières ($(Vues $h))"
Save-ImageElement $Win.Content (Join-Path $Test 'etapes-direct.png')
Set-ChatOccupe $false; Test-Etape ($c.Outils['z'].etat.Text -eq 'arrêté' -and $c.EtapesEnCours.Count -eq 0 -and -not $c.Groupe -and (Vues $h) -eq 0) 'réponse arrêtée'

# une centaine d'étapes : léger
Set-ChatOccupe $true; $m = Measure-Command { foreach ($i in 1..100) { Outil "m$i" 'Read' @{ file_path = "C:\projet\m$i.py" }; Rendu "m$i" } }
Test-Etape ($m.TotalSeconds -lt 6) "100 étapes : $([int]$m.TotalMilliseconds) ms"; "100 étapes : $([int]$m.TotalMilliseconds) ms" | Set-Content (Join-Path $Test 'mesure.txt')
Set-ChatOccupe $false
} finally { if ($c.Occupe) { $c.Occupe = $false }; $c.Attente = @() }

# ---------- discussion reprise : durées du journal ----------
$id = [guid]::NewGuid().ToString(); $projet = Join-Path $Test 'projet-etapes'; [void][IO.Directory]::CreateDirectory($projet)
$sauve = $P.dossiers; $P.dossiers = @($projet); $dossier = Join-Path $QwenConfigDir ('projects\' + ($projet -replace '[^A-Za-z0-9]', '-'))
[void][IO.Directory]::CreateDirectory($dossier); $journal = Join-Path $dossier "$id.jsonl"
try {
    $t0 = [datetime]::new(2026, 12, 20, 10, 0, 0, [DateTimeKind]::Utc); $lignes = @(@{ type = 'user'; timestamp = $t0.ToString('o'); message = @{ content = 'Vérifie le projet' } })
    foreach ($i in 1..4) {
        $lignes += @{ type = 'assistant'; timestamp = $t0.AddSeconds(10 * $i).ToString('o'); message = @{ content = @(@{ type = 'tool_use'; id = "h$i"; name = 'Grep'; input = @{ pattern = "motif $i" } }) } }
        $lignes += @{ type = 'user'; timestamp = $t0.AddSeconds(10 * $i + 2.5).ToString('o'); message = @{ content = @(@{ type = 'tool_result'; tool_use_id = "h$i"; content = 'ok' }) } }
    }
    $lignes += @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 'h5'; name = 'Read'; input = @{ file_path = 'a.py' } }) } }
    $lignes += @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 'h5'; content = 'ok' }) } }
    [IO.File]::WriteAllLines($journal, [string[]]@($lignes | ForEach-Object { $_ | ConvertTo-Json -Depth 8 -Compress }))
    Reset-Chat 'id' $id; $c = $script:Chat; $g = $c.Outils['h1'].groupe
    Test-Etape ($c.Outils['h1'].etat.Text -eq '2,5 s' -and $c.Outils['h5'].etat.Text -eq 'ok' -and [Math]::Abs($g.duree - 10) -lt 0.01) "reprise : $($c.Outils['h1'].etat.Text), $($c.Outils['h5'].etat.Text), $($g.duree)"
    Test-Etape ((Vues $g) -eq 0 -and $g.tete.resume.Text.Trim() -eq '1 lecture · 4 recherches' -and -not $c.Relit) "reprise rangée : $($g.tete.resume.Text)"
    Save-ImageElement $Win.Content (Join-Path $Test 'etapes-reprise.png')
} finally { [IO.File]::Delete($journal); try { [IO.Directory]::Delete($dossier) } catch {}; $P.dossiers = $sauve; Reset-Chat 'new' '' }
