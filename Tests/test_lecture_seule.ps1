if (-not $ModeTest) { throw 'Test requis' }
# Lire une ancienne discussion pendant que Qwen travaille (lecture-seule.ps1) : pendant une réponse, une demande d'accord et un
# message en file. Un vrai programme joue Claude Code : il note tout ce que le Hub lui envoie, donc aussi une interruption.
function Test-Lecture([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Lecture seule : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Wait-Que([scriptblock]$si, [string]$quoi) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $si)) { if ($t.ElapsedMilliseconds -gt 8000) { throw "Lecture seule : rien après 8 s : $quoi" }; Start-Sleep -Milliseconds 20; Wait-Rendu }
}
function Cliquer($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
function Touche($el, [string]$k) {
    $e = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($el), 0, [Windows.Input.Key]$k)
    $e.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent; $el.RaiseEvent($e); Wait-Rendu
}
function Texte-Fil($c) { return (@($c.Ui.CFil.Children | ForEach-Object { if ($_.Tag -is [hashtable] -and $_.Tag.Recherche) { [string]$_.Tag.Recherche } elseif ($_ -is [Windows.Controls.TextBlock]) { $_.Text } }) -join "`n") }
function Recus { return @([IO.File]::ReadAllLines($recu) | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
function Bouton-Liste([string]$id) { return @($Ui.ConvListe.Children | Where-Object { $_.Tag -is [array] -and $_.Tag[1] -eq $id })[0] }
$script:Questions = @(); $script:Reponse = $false
function Confirm-FinChat([string]$action) { $script:Questions += $action; return $script:Reponse }
$script:Copies = 0; function Show-AtelierChat { $script:Copies++ }

$A = Join-Path $Test 'Projet Actif'; $B = Join-Path $Test 'Projet Ancien'; $configAvant = $QwenConfigDir; $sauve = $P.dossiers; $permAvant = $P.permissions
$QwenConfigDir = Join-Path $Test 'config-lecture'; $recu = Join-Path $Test 'recu.txt'; [IO.File]::WriteAllText($recu, '')
function Ecrire-Journal($dossier, $id, $lignes) {
    $d = Join-Path $QwenConfigDir ('projects\' + ($dossier -replace '[^A-Za-z0-9]', '-')); [void][IO.Directory]::CreateDirectory($d); [void][IO.Directory]::CreateDirectory($dossier)
    [IO.File]::WriteAllText((Join-Path $d "$id.jsonl"), ((@($lignes | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 9 }) -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
}
$png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
$ancien = @(@{ type = 'user'; cwd = $B; message = @{ role = 'user'; content = 'Range les photos du site par saison.' } })
foreach ($i in 1..12) {
    $ancien += @{ type = 'assistant'; timestamp = "2026-12-20T10:00:$('{0:00}' -f $i)Z"; message = @{ content = @(@{ type = 'text'; text = "Étape $i : je regarde le dossier numéro $i, puis je classe ses photos.`n`n- printemps`n- été`n- automne" }, @{ type = 'tool_use'; id = "o$i"; name = 'Read'; input = @{ file_path = "C:\site\photos$i.txt" } }) } }
    $ancien += @{ type = 'user'; timestamp = "2026-12-20T10:01:$('{0:00}' -f $i)Z"; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = "o$i"; content = "contenu $i" }) } }
}
$ancien += @{ type = 'user'; message = @{ content = @(@{ type = 'text'; text = 'Voici le résultat.' }, @{ type = 'image'; source = @{ type = 'base64'; media_type = 'image/png'; data = $png } }) } }
$ancien += @{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = 'Les photos sont rangées par saison.' }) } }
Ecrire-Journal $B 'ancienne-1' $ancien
Ecrire-Journal $A 'ancienne-2' @(@{ type = 'user'; cwd = $A; message = @{ role = 'user'; content = 'Change la couleur du titre.' } }, @{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = 'Le titre est maintenant bleu.' }) } })

function Start-PreparationChat([string]$id) {
    $c = $script:Chat; $c.FicPrep = Join-Path $Test 'lecture-prep.json'; $c.LogPrep = Join-Path $Test 'lecture-prep.log'; $faux = Join-Path $Test 'faux-claude.py'
    [IO.File]::WriteAllText($faux, @"
import json, sys, threading, time
sys.stdin.reconfigure(encoding='utf-8'); sys.stdout.reconfigure(encoding='utf-8')
verrou = threading.Lock(); marche = threading.Event()
def dire(kind, **f):
    with verrou: print(json.dumps(dict(type=kind, **f)), flush=True)
def flux(kind, **f): dire('stream_event', event=dict(type=kind, index=0, **f))
def ecrire():
    n = 0
    while True:
        marche.wait(); n += 1
        flux('content_block_delta', delta={'type': 'text_delta', 'text': 'mot%d ' % n}); time.sleep(0.03)
threading.Thread(target=ecrire, daemon=True).start()
def debut(): flux('message_start', message={'usage': {'input_tokens': 10}}); flux('content_block_start', content_block={'type': 'text'}); marche.set()
dire('system', subtype='init', session_id='active')
for l in sys.stdin:
    l = l.strip()
    if l == 'accord':
        marche.clear(); time.sleep(0.1); flux('content_block_stop')
        dire('assistant', message={'content': [{'type': 'tool_use', 'id': 'cmd', 'name': 'Bash', 'input': {'command': 'npm run build'}}]})
        dire('control_request', request_id='r1', request={'subtype': 'can_use_tool', 'tool_name': 'Bash', 'tool_use_id': 'cmd', 'input': {'command': 'npm run build'}}); continue
    if l == 'fin':
        marche.clear(); time.sleep(0.1); flux('content_block_delta', delta={'type': 'text_delta', 'text': 'FIN'}); flux('content_block_stop')
        dire('result', subtype='success', result='ok', duration_ms=2300); continue
    if l == 'suite': debut(); continue
    open(sys.argv[1], 'a', encoding='utf-8').write(l + '\n')
    o = json.loads(l)
    if o['type'] == 'control_response': dire('user', message={'content': [{'type': 'tool_result', 'tool_use_id': 'cmd', 'content': 'construit'}]}); debut()
    elif o['type'] == 'user' and not globals().get('vu'): vu = True; debut()
"@, [Text.UTF8Encoding]::new($false))
    $cfg = @{ exe = (Join-Path (Split-Path (Get-Pythonw)) 'python.exe'); args = @('-B', '-I', '-S', $faux, $recu); dossier = $Test; modele = 'Test'; permissions = $P.permissions; vision = $true; env = @{} }
    [IO.File]::WriteAllText($c.FicPrep, ($cfg | ConvertTo-Json -Depth 4)); Start-ClaudeChat
}
$HPr = $HP.relecture; $HP.relecture = $false
try {
    $P.dossiers = @($A, $B); $Win.Width = 1390; Close-FilChat; Update-Projet; Open-Discussion $A ''; $c = $script:Chat
    # au repos : une ancienne discussion s'ouvre comme avant, pour y écrire
    $script:Reponse = $true; Open-Discussion $A 'ancienne-2'; Wait-Rendu; Test-Lecture ($null -eq $script:Lecture -and $c.SessionId -eq 'ancienne-2' -and $c.Vue.IsVisible) "ouverture habituelle au repos : $($null -eq $script:Lecture) $($c.SessionId) $($c.Vue.IsVisible) $($c -eq $script:Chat)"
    Open-Discussion $A ''; $script:Reponse = $false; $script:Questions = @()

    # ---------- pendant une réponse ----------
    $c.Ui.CSaisie.Text = 'Prépare la page des horaires d''hiver'; Send-MessageChat
    Wait-Que { $c.Blocs[0] -and $c.Blocs[0].texte.Length -gt 30 } 'réponse commencée'
    $proc = $c.Proc; $c.Ui.CSaisie.Text = 'Et ajoute le jour férié'
    $avant = $c.Blocs[0].texte.Length; $nFil = $c.Ui.CFil.Children.Count
    $t = [Diagnostics.Stopwatch]::StartNew(); Cliquer (Bouton-Liste 'ancienne-1'); $ouvert = $t.ElapsedMilliseconds
    $l = $script:Lecture
    Test-Lecture ($l -and $l.Vue.IsVisible -and -not $c.Vue.IsVisible -and $script:Chat -eq $c) 'page de lecture affichée'
    Test-Lecture ($ouvert -lt 4000) "ouverture en $ouvert ms"
    Test-Lecture (-not $script:Questions.Count) 'aucune question posée'
    $fil = Texte-Fil $l
    Test-Lecture ($fil -match 'Range les photos' -and $fil -match 'Étape 12' -and $fil -match 'rangées par saison' -and $fil -notmatch 'mot\d|reprise de la conversation') 'contenu de l''ancienne discussion'
    Test-Lecture ($l.Outils.Count -eq 12 -and $l.Ui.CTitre.Text -match 'Range les photos' -and $l.Ui.LSous.Text -match 'Lecture seule.+Projet Ancien') "en-tête : $($l.Ui.LSous.Text)"
    Test-Lecture ($c.Ui.CFil.Children.Count -eq $nFil -and (Texte-Fil $c) -notmatch 'photos' -and -not $c.Outils.Count -and $c.SessionId -eq 'active') 'rien ajouté à la discussion active'
    Wait-Que { $c.Blocs[0].texte.Length -gt $avant + 60 } 'la réponse continue pendant la lecture'
    Test-Lecture ($c.Occupe -and $c.Proc.Id -eq $proc.Id -and -not $proc.HasExited -and $P.dossiers[0] -eq $A -and $c.Ui.CSaisie.Text -eq 'Et ajoute le jour férié') 'processus, projet et brouillon intacts'
    Test-Lecture ($l.Ui.LEtat.Text -match 'écrit' -and $l.Ui.LOu.Text -match 'horaires d.hiver') "bandeau : $($l.Ui.LEtat.Text) $($l.Ui.LOu.Text)"
    Test-Lecture ((Bouton-Liste 'ancienne-1').BorderBrush -eq (Get-Brosse '#Menthe') -and $Ui.RailChat.BorderBrush -ne (Get-Brosse '#Menthe')) 'liste de gauche : la discussion lue est marquée'
    Test-Lecture (-not (Test-FilVisible)) 'réponse cachée : les notifications restent permises'
    Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'lecture-reponse.png')

    # rien ici n'agit sur l'autre discussion : étapes, molette, recherche, Échap, images, copie
    $e = $l.Outils['o3']; Cliquer $e.ligne.b; Test-Lecture ($e.details.Text -match 'contenu 3') 'étape dépliée'; Cliquer $e.ligne.b
    $l.Ui.CDefil.ScrollToEnd(); Wait-Rendu; $y = $l.Ui.CDefil.VerticalOffset; $yActif = $c.Ui.CDefil.VerticalOffset
    $m = [Windows.Input.MouseWheelEventArgs]::new([Windows.Input.Mouse]::PrimaryDevice, 0, 240); $m.RoutedEvent = [Windows.UIElement]::PreviewMouseWheelEvent; $e.details.RaiseEvent($m); Wait-Rendu
    Test-Lecture ($y -gt 0 -and $l.Ui.CDefil.VerticalOffset -lt $y -and $c.Ui.CDefil.VerticalOffset -eq $yActif -and [string]$l.Ui.CDown.Visibility -eq 'Visible') "molette : $y puis $($l.Ui.CDefil.VerticalOffset)"
    Set-RechercheFil $true; $l.Ui.CFindInput.Text = 'numéro 7'; Find-DansFil 1
    Test-Lecture ($l.Ui.CFindCount.Text -eq '1 / 1' -and [string]$c.Ui.CFindBox.Visibility -eq 'Collapsed') "recherche : $($l.Ui.CFindCount.Text)"
    Touche $l.Ui.CDefil 'Escape'; Test-Lecture ([string]$l.Ui.CFindBox.Visibility -eq 'Collapsed' -and $l.Vue.IsVisible) 'Échap ferme la recherche'
    Touche $l.Ui.CDefil 'Escape'; Touche $l.Ui.CDefil 'Escape'
    Test-Lecture ($c.Occupe -and -not $c.Interrompu -and $l.Vue.IsVisible) 'Échap n''arrête pas la réponse'

    # une autre ancienne discussion, puis le retour
    Cliquer (Bouton-Liste 'ancienne-2'); $l2 = $script:Lecture
    Test-Lecture ($l2 -ne $l -and (Texte-Fil $l2) -match 'maintenant bleu' -and (Texte-Fil $l2) -notmatch 'photos' -and $l2.Vue.IsVisible) 'deuxième discussion lue'
    Cliquer $l2.Ui.LRevenir
    Test-Lecture ($c.Vue.IsVisible -and $null -eq $script:Lecture -and $null -eq $Ui.LectureHost.Content -and -not $Ui.LectureHost.IsVisible) 'retour à la réponse'
    Test-Lecture ((Bouton-Liste 'ancienne-2').BorderBrush -ne (Get-Brosse '#Menthe') -and $c.Ui.CSaisie.Text -eq 'Et ajoute le jour férié') 'liste et brouillon après le retour'

    # ---------- message en file ----------
    Send-MessageChat; Test-Lecture ($c.EnFile -eq 1) 'message en file'
    # ---------- demande d'accord, arrivée pendant la lecture ----------
    Open-Discussion $B 'ancienne-1'; $l = $script:Lecture
    Wait-Que { -not $l.HistoriqueReste } 'messages plus anciens tous affichés'; $nLu = $l.Ui.CFil.Children.Count   # ils arrivent par morceaux (historique.ps1)
    $c.Entree.WriteLine('accord'); Wait-Que { $c.Attente.Count -eq 1 } 'demande d''accord'
    Test-Lecture ($l.Vue.IsVisible -and $l.Ui.LEtat.Text -eq 'Qwen attend ton accord' -and $l.Ui.LRevenir.Content -eq 'Voir la demande' -and $l.Ui.LPoint.Fill -eq (Get-Brosse '#Ambre')) 'demande annoncée dans le bandeau'
    Test-Lecture ($l.Ui.CFil.Children.Count -eq $nLu -and $l.Attente.Count -eq 0) 'demande absente de la discussion lue'
    Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'lecture-accord.png')
    Open-Discussion $A 'ancienne-2'; Test-Lecture ($c.Attente.Count -eq 1 -and $script:Lecture.Ui.LEtat.Text -eq 'Qwen attend ton accord' -and -not $script:Questions.Count) 'changer de lecture garde la demande'
    Cliquer $script:Lecture.Ui.LRevenir; $carte = $c.Attente[0]
    Test-Lecture ($c.Vue.IsVisible -and $c.Ui.CFil.Children.Contains($carte.el) -and $carte.panneau.Children.Count -ge 2) 'demande toujours là, avec ses boutons'
    Test-Lecture (@(Recus | Where-Object type -eq 'control_response').Count -eq 0) 'aucune réponse donnée à ta place'
    Cliquer $carte.panneau.Children[0]
    Open-Discussion $B 'ancienne-1'; Wait-Que { $c.Outils['cmd'].statut -eq 'ok' -and $c.Occupe } 'commande autorisée, réponse reprise'
    $r = @(Recus | Where-Object type -eq 'control_response'); Test-Lecture ($r.Count -eq 1 -and $r[0].response.request_id -eq 'r1' -and $r[0].response.response.behavior -eq 'allow') 'accord transmis'

    # la première réponse finit pendant la lecture : le message en file part, puis sa réponse est annoncée
    $c.Entree.WriteLine('fin'); Wait-Que { $c.EnFile -eq 0 } 'première réponse finie'
    Test-Lecture ($c.Occupe -and (Test-ChatTravaille) -and $script:Lecture.Vue.IsVisible -and -not $c.NonLu) 'message en file toujours en cours'
    $c.Entree.WriteLine('suite'); Wait-Que { $c.Blocs[0] -and $c.Blocs[0].texte.Length -gt 20 } 'réponse au message en file'
    $c.Entree.WriteLine('fin'); Wait-Que { $c.NonLu } 'deuxième réponse finie'
    $l = $script:Lecture
    Test-Lecture (-not $c.Occupe -and $l.Vue.IsVisible -and $l.Ui.LEtat.Text -match 'est prête' -and $l.Ui.LRevenir.Content -eq 'Voir la réponse' -and $Ui.RailChatState.Text -eq 'Nouvelle réponse') "réponse annoncée : $($l.Ui.LEtat.Text)"
    Cliquer $l.Ui.LRevenir; $fil = Texte-Fil $c
    Test-Lecture (-not $c.NonLu -and ([regex]::Matches($fil, 'FIN')).Count -eq 2 -and $fil -notmatch 'photos|bleu' -and $fil -match 'jour férié') 'les deux réponses complètes, au bon endroit'
    $mots = @([regex]::Matches($fil, 'mot(\d+)') | ForEach-Object { [int]$_.Groups[1].Value }); $trous = 0; for ($i = 0; $i -lt $mots.Count; $i++) { if ($mots[$i] -ne $i + 1) { $trous++ } }
    Test-Lecture ($mots.Count -gt 40 -and $trous -eq 0) "aucun mot perdu : $($mots.Count) mots, $trous trous"
    $r = @(Recus); Test-Lecture ($r.Count -eq 3 -and @($r | Where-Object type -eq 'user').Count -eq 2 -and -not @($r | Where-Object type -eq 'control_request').Count) "Qwen n'a reçu que les deux messages et l'accord : $(($r | ForEach-Object type) -join ', ')"
    Test-Lecture ($c.Proc.Id -eq $proc.Id -and -not $proc.HasExited -and $script:Copies -eq 0) 'même processus du début à la fin'

    # ---------- continuer l'ancienne discussion : la question d'avant, et un refus ne change rien ----------
    $c.Entree.WriteLine('suite'); Wait-Que { $c.Occupe } 'Qwen travaille de nouveau'
    Open-Discussion $B 'ancienne-1'; Cliquer $script:Lecture.Ui.LContinuer
    Test-Lecture ($script:Questions.Count -eq 1 -and $script:Lecture.Vue.IsVisible -and $c.SessionId -eq 'active' -and -not $proc.HasExited) 'refus : la lecture continue, Qwen aussi'
    Select-PageHub 'agents'; Test-Lecture ($null -eq $script:Lecture -and -not $Ui.LectureHost.IsVisible -and $Ui.Page6.IsVisible) 'autre page : lecture refermée'
    Open-Discussion $B 'disparue'; Test-Lecture ($null -eq $script:Lecture -and $c.Occupe) 'discussion effacée du disque'
    Open-Discussion $B 'ancienne-1'; $script:Reponse = $true; Cliquer $script:Lecture.Ui.LContinuer
    Test-Lecture ($null -eq $script:Lecture -and $c.Vue.IsVisible -and $c.SessionId -eq 'ancienne-1' -and $c.Dossier -eq $B -and $P.dossiers[0] -eq $B -and -not $c.Occupe -and (Texte-Fil $c) -match 'rangées par saison') 'accepté : discussion reprise pour écrire'
    Test-Lecture ($proc.WaitForExit(5000)) 'ancien processus arrêté'
    [IO.File]::WriteAllText((Join-Path $Test 'mesure.txt'), "$ouvert ms")
    "Lecture seule : ouverte en $ouvert ms ; $($mots.Count) mots reçus sans trou, accord et message en file intacts."
} finally {
    $c = $script:Chat; if ($c) { $c.Occupe = $false; $c.Attente = @(); $c.EnFile = 0; Close-FilChat }
    $HP.relecture = $HPr; $QwenConfigDir = $configAvant; $P.dossiers = $sauve; $P.permissions = $permAvant
}
