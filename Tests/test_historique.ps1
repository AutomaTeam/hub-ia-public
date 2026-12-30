if (-not $ModeTest) { throw 'Test requis' }
# Longues discussions (historique.ps1) : la fin tout de suite, le reste au-dessus par morceaux, dans l'ordre, sans bouger ce qu'on lit.
# Puis ce qui ne doit plus figer la fenêtre : fermeture de Claude Code, remise des fichiers, Atelier, appels au Labo.
function Test-Histo([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Historique : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Wait-Que([scriptblock]$si, [string]$quoi, [int]$ms = 15000) {
    $t = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $si)) { if ($t.ElapsedMilliseconds -gt $ms) { throw "Historique : rien après $ms ms : $quoi" }; Start-Sleep -Milliseconds 20; Wait-Rendu }
}
$u8 = [Text.UTF8Encoding]::new($false)
function Texte-Element($x) { if ($x.Tag -is [hashtable] -and $x.Tag.Recherche) { [string]$x.Tag.Recherche } else { '' } }
function Ecrire-Discussion([string]$id, $objets) {
    $d = Join-Path $QwenConfigDir ('projects\' + ($P.dossiers[0] -replace '[^A-Za-z0-9]', '-')); [void][IO.Directory]::CreateDirectory($d)
    [IO.File]::WriteAllText((Join-Path $d "$id.jsonl"), ((@($objets | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 9 }) -join "`n") + "`n"), $u8)
}
function Un-Echange([int]$i) {
    @{ type = 'user'; message = @{ role = 'user'; content = "Demande $i." } }
    @{ type = 'assistant'; timestamp = '2026-12-20T10:00:00Z'; message = @{ content = @(@{ type = 'text'; text = "Je m'occupe du point $i." }, @{ type = 'tool_use'; id = "h$i"; name = 'Read'; input = @{ file_path = "C:\site\f$i.txt" } }) } }
    @{ type = 'user'; timestamp = '2026-12-20T10:00:02Z'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = "h$i"; content = "contenu $i" }) } }
    @{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = "Le point $i est fini." }) } }
}
$configAvant = $QwenConfigDir; $dossiersAvant = $P.dossiers; $suiviAvant = $SuiviTours; $urlAvant = $LaboUrl
$QwenConfigDir = Join-Path $Test 'config-historique'; $projet = Join-Path $Test 'Projet Long'; [void][IO.Directory]::CreateDirectory($projet)
$SuiviTours = Join-Path $Test 'tours-historique'; $script:SuiviEssai = $true; [void][IO.Directory]::CreateDirectory($SuiviTours)
try {
    $P.dossiers = @($projet) + @($dossiersAvant); if (-not $script:Chat) { New-FilChat }; $c = $script:Chat
    Ecrire-Discussion 'longue-1' @(foreach ($i in 1..45) { Un-Echange $i })
    # changements notés aux réponses 3, 30 et 44 : les deux premières ne sont pas dans les derniers messages
    $tours = foreach ($i in 3, 30, 44) { @{ avant = 'a' * 40; apres = 'b' * 40; heure = '2026-12-20T10:00:00'; message = "Demande $i."; nb = 1; plus = 2; moins = 1; titre = "1 fichier au point $i"; noms = @(@{ chemin = 'f.txt'; nom = 'f.txt'; libelle = 'Modifié'; plus = 2; moins = 1 }); hors = @() } }
    [IO.File]::WriteAllText((Join-Path $SuiviTours 'longue-1.json'), (@{ dossier = $projet; tours = @($tours) } | ConvertTo-Json -Depth 6 -Compress), $u8)

    # ---------- la fin d'abord ----------
    Reset-Chat 'id' 'longue-1'; $fil = $c.Ui.CFil.Children
    $vus = (@($fil | ForEach-Object { Texte-Element $_ }) -join "`n")
    Test-Histo ($vus -match 'point 45 est fini' -and $vus -notmatch 'Demande 20\.' -and $c.HistoriqueReste) 'les derniers messages seulement, tout de suite'
    Test-Histo ($c.Suivi.Tours[2].Carte -and -not $c.Suivi.Tours[1].Carte) 'carte du point 44 seulement'
    # ce qu'on lit ne bouge pas quand le reste arrive
    $Win.UpdateLayout(); $repere = @($fil | Where-Object { (Texte-Element $_) -match '^Demande 43' })[0]
    $c.ABas = $false; $c.Ui.CDefil.ScrollToVerticalOffset($c.Ui.CDefil.VerticalOffset - 60); $c.Ui.CDefil.UpdateLayout(); $c.ABas = $false
    $y = $repere.TranslatePoint([Windows.Point]::new(0, 0), $c.Ui.CDefil).Y
    Test-Histo (Add-HistoriqueAvant $c 5) 'il reste des messages'
    $c.Ui.CDefil.UpdateLayout(); $y2 = $repere.TranslatePoint([Windows.Point]::new(0, 0), $c.Ui.CDefil).Y
    Test-Histo ([Math]::Abs($y - $y2) -lt 1.5) "la lecture bouge de $($y2 - $y)"
    # une page à la fois, puis le bouton
    Wait-Que { -not $script:HistoriquesEnCours.Count } 'première page'
    $b = $c.HistoriqueReste.Haut.Children[0]; Test-Histo ($b -is [Windows.Controls.Button] -and $b.Content -match 'plus anciens') 'bouton des messages plus anciens'
    Test-Histo ($c.Suivi.Tours[1].Carte -and -not $c.Suivi.Tours[0].Carte) 'carte du point 30 placée après coup'
    $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Que { -not $c.HistoriqueReste } 'tout le reste'
    $ordre = @($fil | ForEach-Object { if ((Texte-Element $_) -match '^Demande (\d+)\.') { [int]$Matches[1] } })
    Test-Histo (($ordre -join ',') -eq ((1..45) -join ',')) "ordre des demandes : $($ordre -join ',')"
    Test-Histo ($c.Outils.Count -eq 45 -and @($c.Outils.Values | Where-Object { $_.statut -ne 'ok' }).Count -eq 0) 'chaque étape a son résultat'
    # chaque carte est sous sa réponse, juste avant la demande suivante
    foreach ($x in @(0, 4), @(1, 31), @(2, 45)) { $k = $fil.IndexOf($c.Suivi.Tours[$x[0]].Carte); Test-Histo ($k -gt 0 -and (Texte-Element $fil[$k + 1]) -match "^Demande $($x[1])\.") "carte avant la demande $($x[1])" }
    $c.Ui.CDefil.ScrollToHome(); Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'historique-debut.png')
    # chercher un mot montre d'abord toute la discussion ; un compactage arrête la lecture
    Reset-Chat 'id' 'longue-1'; Complete-HistoriqueChat $c; $n = $c.HistoriqueReste.Montres; Test-Histo ($n -ge 120 -or -not $c.HistoriqueReste) 'recherche : page complète'
    Ecrire-Discussion 'compactee-1' @(@(foreach ($i in 1..5) { Un-Echange $i }) + @{ type = 'system'; subtype = 'compact_boundary' } + @(foreach ($i in 6..9) { Un-Echange $i }))
    Reset-Chat 'id' 'compactee-1'; Wait-Que { -not $c.HistoriqueReste } 'discussion compactée'
    $vus = (@($fil | ForEach-Object { Texte-Element $_ }) -join "`n"); Test-Histo ($vus -match 'Demande 6\.' -and $vus -notmatch 'Demande 5\.' -and $fil[0].Children[0].Text -match 'compactée') 'arrêt au compactage'

    # ---------- fermeture de Claude Code : la fenêtre reste libre, la suite attend ----------
    $i = New-Object Diagnostics.ProcessStartInfo 'powershell.exe', '-NoProfile -Command "Start-Sleep 30"'; $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.RedirectStandardInput = $true
    $lent = [Diagnostics.Process]::Start($i); $c.Proc = $lent; $c.Entree = $lent.StandardInput
    $t = [Diagnostics.Stopwatch]::StartNew(); Stop-ClaudeChat; $ms = $t.ElapsedMilliseconds
    Test-Histo ($ms -lt 400 -and (Test-FermetureChat) -and $null -eq $c.Proc) "fermeture : fenêtre prise $ms ms"
    Wait-Que { -not (Test-FermetureChat) } 'programme arrêté'; Test-Histo ($lent.HasExited) 'le programme lent est arrêté'

    # surveillance : rythme selon ce que fait la fenêtre
    foreach ($x in @($true, $true, $false, $false, 6), @($true, $false, $true, $true, 6), @($true, $false, $true, $false, 12), @($false, $false, $false, $false, 20), @($false, $false, $true, $false, 12), @($false, $false, $true, $true, 6)) {
        Test-Histo ((Get-RythmeSuivi $x[0] $x[1] $x[2] $x[3]) -eq $x[4]) "rythme des relevés : $x"
    }

    # ---------- remise des fichiers ----------
    $c.Ui.CSaisie.Text = 'Suite'; $c.Restaure = Join-Path $Test 'remise.json'; $n = $fil.Count; Send-MessageChat
    Test-Histo ($c.Ui.CSaisie.Text -eq 'Suite' -and $fil.Count -eq $n + 1 -and $fil[$n].Text -match 'en train d.être remis') 'envoi refusé pendant la remise, message gardé'
    $c.Ui.CSaisie.Text = ''; Complete-RestaurationChat; Test-Histo ($null -eq $c.Restaure -and $c.Ui.CRevenir.IsEnabled) 'remise terminée, même sans réponse'

    # ---------- Labo : réponse, refus expliqué, silence, discussion changée ----------
    $faux = Join-Path $Test 'faux-labo.py'; $fport = Join-Path $Test 'faux-labo.port'
    [IO.File]::WriteAllText($faux, @"
import http.server, json, sys, time
class S(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def rendre(self, code, o):
        b = json.dumps(o).encode(); self.send_response(code); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): time.sleep(1); self.rendre(200, {'projects': [{'id': 'a' * 20, 'dossier': sys.argv[2], 'rev': 1}]})
    def do_POST(self):
        o = json.loads(self.rfile.read(int(self.headers['Content-Length'])) or b'{}'); time.sleep(1)
        self.rendre(400, {'error': 'D\u00e9j\u00e0 pris'}) if o.get('non') else self.rendre(200, {'recu': o})
s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), S); open(sys.argv[1], 'w').write(str(s.server_port)); s.serve_forever()
"@, $u8)
    $serveur = Start-Process (Join-Path (Split-Path (Get-Pythonw)) 'python.exe') "-I -S `"$faux`" `"$fport`" `"$projet`"" -WindowStyle Hidden -PassThru
    try {
        Wait-Que { (Test-Path $fport) -and (Get-Item $fport).Length } 'faux Labo'
        $LaboUrl = "http://127.0.0.1:$([IO.File]::ReadAllText($fport))"; $script:Vu = @{}
        $t.Restart()
        Invoke-Labo 'x' @{ a = 1 } { param($r, $corps) $script:Vu.ok = "$($r.recu.a) $($corps.a)" }
        Invoke-Labo 'x' @{ non = $true } { $script:Vu.faux = $true } { param($e) $script:Vu.refus = $e }
        Get-ProjetChat { param($p, $x) $script:Vu.projet = "$($p.id) $x" } { param($e) $script:Vu.projetRate = $e } 'suite'
        $ms = $t.ElapsedMilliseconds; Test-Histo ($ms -lt 400) "appels au Labo : fenêtre prise $ms ms"
        Wait-Que { $script:Vu.Count -ge 3 } 'réponses du Labo'
        Test-Histo ($script:Vu.ok -eq '1 1' -and $script:Vu.refus -eq 'Déjà pris' -and -not $script:Vu.faux) "réponse et refus : $($script:Vu.ok) / $($script:Vu.refus)"
        Test-Histo ($script:Vu.projet -eq ('a' * 20 + ' suite') -and $c.ProjetId -eq 'a' * 20) 'projet de l''Atelier'
        # la discussion passe à un autre dossier avant la réponse : rien ne s'ouvre
        $script:Vu = @{}; Get-ProjetChat { $script:Vu.trop = $true } { $script:Vu.trop = $true } $null; $c.Dossier = $Test; Start-Sleep -Milliseconds 1300; Wait-Rendu; Step-Suivi
        Test-Histo (-not $script:Vu.trop) 'réponse arrivée trop tard : ignorée'; $c.Dossier = $projet
    } finally { Stop-Process -Id $serveur.Id -Force -ErrorAction SilentlyContinue }
    $script:Vu = @{}; Invoke-Labo 'x' @{} {} { param($e) $script:Vu.muet = $e }; Wait-Que { $script:Vu.muet } 'Labo fermé'
} finally {
    $QwenConfigDir = $configAvant; $P.dossiers = $dossiersAvant; $SuiviTours = $suiviAvant; $script:SuiviEssai = $false; $LaboUrl = $urlAvant
    Close-FilChat -Attendre
}
