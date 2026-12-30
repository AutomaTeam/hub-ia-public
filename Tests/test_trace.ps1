if (-not $ModeTest) { throw 'Test requis' }
# La Trace : couleur selon l'état, hauteur selon la vitesse, rangée sous la réponse ; et le travail remis après l'ouverture
function Send-VersClaude($objet) { return $true }
function Test-Trace([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Trace : $quoi" } }
function Get-Teintes($el, [string]$fichier) {   # couleurs vraiment dessinées
    Save-ImageElement $el $fichier
    $bmp = New-Object Drawing.Bitmap $fichier
    try { $vu = @{}; for ($x = 0; $x -lt $bmp.Width; $x++) { for ($y = 0; $y -lt $bmp.Height; $y++) { $p = $bmp.GetPixel($x, $y); $vu["#{0:X2}{1:X2}{2:X2}" -f $p.R, $p.G, $p.B] = 1 } }; return $vu }
    finally { $bmp.Dispose() }
}
function Attendre-Image([int]$ms = 700) { $f = New-Object Windows.Threading.DispatcherFrame; $m = New-Object Windows.Threading.DispatcherTimer; $m.Interval = [TimeSpan]::FromMilliseconds($ms); $m.Add_Tick({ param($s) $s.Stop(); $f.Continue = $false }.GetNewClosure()); $m.Start(); [Windows.Threading.Dispatcher]::PushFrame($f) }
function Lire($o) { Read-EvenementChat ($o | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }
function Flux($ev) { Lire @{ type = 'stream_event'; event = $ev } }
function Poser-Releve { Start-Sleep -Milliseconds 260; Step-TraceChat }

Test-Trace ($script:Apres.Count -eq 0 -and $Ui.RaccourcisGrid.Children.Count -gt 10 -and $Ui.LectureLignes.Children.Count -and $Ui.LabRacTrouver.Children.Count -eq 3 -and $script:Tray -and -not $script:Tray.Visible) 'travail remis après l''ouverture'

# ---------- le dessin seul ----------
$t = New-Object QwenUi.Natif+Trace; $t.Width = 400
$t.Ajouter(0, 0, 0); $t.Ajouter(7, 10, 1); $t.Ajouter(1, [double]::NaN, 1); Test-Trace ($t.Nombre -eq 1 -and $t.Pointe -eq 0) 'relevés absurdes'
$t = New-Object QwenUi.Natif+Trace; $t.Width = 400; $t.HorizontalAlignment = 'Left'
foreach ($i in 1..8) { $t.Ajouter(0, 0, 1) }; foreach ($i in 1..12) { $t.Ajouter(1, 25 + 8 * [Math]::Sin($i), 1) }; foreach ($i in 1..5) { $t.Ajouter(2, 0, 1) }; foreach ($i in 1..4) { $t.Ajouter(3, 0, 1) }
$t.Measure([Windows.Size]::new(400, 50)); $t.Arrange([Windows.Rect]::new(0, 0, 400, 24))
$vu = Get-Teintes $t (Join-Path $Test 'trace.png')
foreach ($n in '#Glace', '#Menthe', '#Ambre', '#Corail') {
    $h = [QwenUi.Natif]::Couleur($n); $v = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($h.Substring($_, 2), 16) })
    $proche = @($vu.Keys | Where-Object { $k = $_; $e = 0; foreach ($j in 0..2) { $e = [Math]::Max($e, [Math]::Abs([Convert]::ToInt32($k.Substring(1 + 2 * $j, 2), 16) - $v[$j])) }; $e -le 12 })
    Test-Trace ($proche.Count) "couleur $n absente"
}
# une heure de réponse : légère, durée exacte, l'attente reste visible
$t = New-Object QwenUi.Natif+Trace
$m = Measure-Command { foreach ($i in 1..3600) { $t.Ajouter($(if ($i -eq 1800) { 2 } else { 1 }), 30, 1) } }
Test-Trace ($t.Nombre -le 240 -and [Math]::Abs($t.Total - 3600) -lt 0.01 -and $t.DureeEtat(2) -eq 1 -and $m.TotalSeconds -lt 3) "une heure : $($t.Nombre) relevés, $([int]$m.TotalMilliseconds) ms"

# ---------- dans une discussion ----------
New-FilChat; Reset-Chat 'new' ''; Show-FilChat
$c = $script:Chat; $c.Timer.Stop()
Test-Trace ($c.Ui.CTrace.Visibility -eq 'Collapsed') 'visible sans réponse'
try {
    Set-ChatOccupe $true; Set-ChatEtat 'Qwen lit…' 'Bleu' $true
    Test-Trace ($c.Ui.CTrace.Child -eq $c.Trace -and $c.Ui.CTrace.Visibility -eq 'Visible' -and $c.Ui.CDot.Fill -eq (Get-Brosse '#Glace')) 'début'
    $trace = $c.Trace; Poser-Releve
    Test-Trace ($trace.DureeEtat(0) -gt 0.2 -and $trace.Pointe -eq 0) 'lecture'
    Flux @{ type = 'message_start'; message = @{ usage = @{ input_tokens = 10 } } }
    Flux @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'text'; text = '' } }
    Test-Trace ($c.Ui.CDot.Fill -eq (Get-Brosse '#Menthe')) 'il écrit en vert'
    Flux @{ type = 'content_block_delta'; index = 0; delta = @{ type = 'text_delta'; text = 'Bonjour, voici la réponse.' } }
    Poser-Releve; $ecrit = $trace.DureeEtat(1)
    Test-Trace ($ecrit -gt 0.2 -and $trace.Pointe -gt 5 -and $trace.Pointe -lt 9) "écriture : $ecrit s, $($trace.Pointe)"
    # outil préparé : ses lettres comptent aussi, sans bloc de texte
    Flux @{ type = 'content_block_start'; index = 1; content_block = @{ type = 'tool_use'; id = 'o1'; name = 'Bash' } }
    Flux @{ type = 'content_block_delta'; index = 1; delta = @{ type = 'input_json_delta'; partial_json = '{"command":"dir"}' } }
    Poser-Releve; Test-Trace ($trace.DureeEtat(1) -gt $ecrit + 0.2) 'écriture d''un outil'
    Lire @{ type = 'control_request'; request_id = 'r1'; request = @{ subtype = 'can_use_tool'; tool_name = 'Bash'; input = @{ command = 'dir' } } }
    Start-Sleep -Milliseconds 400; Poser-Releve; Test-Trace ($trace.DureeEtat(2) -gt 0.2 -and $c.Ui.CDot.Fill -eq (Get-Brosse '#Ambre')) 'attente de ton accord'
    Send-ReponsePermission $c.Attente[0] 'oui'
    Lire @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 'o1'; is_error = $true; content = 'raté' }) } }
    Poser-Releve; Test-Trace ($trace.DureeEtat(3) -gt 0.2) 'outil en erreur'
    Save-ImageElement $Win.Content (Join-Path $Test 'trace-direct.png')
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 4000; num_turns = 1; result = 'ok' }
    $fil = @($c.Ui.CFil.Children); $rang = [array]::IndexOf($fil, $trace)
    Test-Trace ($rang -ge 0 -and $rang -eq $fil.Count - 2 -and $trace.Finie -and -not $c.Trace -and $c.Ui.CTrace.Visibility -eq 'Collapsed') "rangée sous la réponse ($rang sur $($fil.Count))"
    # ---------- les points : outil, texte, accord ; le clavier les parcourt, un clic y ramène ----------
    $rep = @($trace.Reperes); $sortes = @($rep | ForEach-Object { $_.Sorte }) -join ','
    Test-Trace ($sortes -eq 'texte,commande,accord' -and $rep[1].Etat -eq 3) "points : $sortes, $($rep[1].Etat)"
    Test-Trace ($trace.TexteRepere(0) -eq 'Qwen : Bonjour, voici la réponse.' -and $trace.TexteRepere(1) -match '^Commande' -and $trace.TexteRepere(1) -match 'erreur' -and $trace.TexteRepere(2) -match '^Accord demandé : dir') "textes : $($trace.TexteRepere(0)) / $($trace.TexteRepere(1)) / $($trace.TexteRepere(2))"
    Test-Trace ($rep[0].Instant -lt $rep[1].Instant -and $rep[1].Instant -lt $rep[2].Instant -and $rep[2].Instant -le $trace.Total) 'ordre des points'
    $c.Ui.CFil.UpdateLayout(); Test-Trace ($trace.ActualHeight -eq 32 -and $trace.Pres($trace.Position(2)) -eq 2 -and $trace.Pres(400) -eq -1) 'viser un point'
    $trace.Viser(1); $touche = { param($k) $e = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($Win.Content), 0, $k); $e.RoutedEvent = [Windows.UIElement]::KeyDownEvent; $trace.RaiseEvent($e) }
    & $touche 'Right'; Test-Trace ($trace.Choix -eq $rep[2] -and [QwenUi.Natif]::DerniereAnnonce -match 'Repère 3 sur 3') 'flèche'
    & $touche 'Home'; Test-Trace ($trace.Choix -eq $rep[0]) 'début'
    foreach ($i in 1..40) { [void](Add-Note "remplissage $i") }; $c.Ui.CFil.UpdateLayout(); $c.Ui.CDefil.ScrollToEnd(); $c.Ui.CDefil.UpdateLayout(); $bas = $c.Ui.CDefil.VerticalOffset
    & $touche 'Return'; $c.Ui.CDefil.UpdateLayout()
    $y = $rep[0].Cible.TranslatePoint([Windows.Point]::new(0, 0), $c.Ui.CDefil).Y
    Test-Trace ($c.Ui.CDefil.VerticalOffset -lt $bas -and $y -ge 0 -and $y -lt 200 -and -not $c.ABas) "retour au moment : $y"
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'trace-retour.png')
    foreach ($e in @($c.Ui.CFil.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -like 'remplissage*' })) { $c.Ui.CFil.Children.Remove($e) }; $c.Ui.CDefil.ScrollToEnd(); Attendre-Image 300
    $trace.Viser(-1)
    Test-Trace ($trace.ToolTip -match 'Écriture : ' -and $trace.ToolTip -match 'accord') "détail : $($trace.ToolTip)"
    Save-ImageElement $Win.Content (Join-Path $Test 'trace-finie.png')
    # message en file : une nouvelle trace commence aussitôt ; discussion changée : rien ne traîne
    Set-ChatOccupe $true; $c.EnFile = 1; $avant = $c.Trace
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 900; num_turns = 1; result = 'ok' }
    Test-Trace ($c.Trace -and $c.Trace -ne $avant -and $c.Occupe) 'message en file'
    # la réponse au message en file commence : on l'attend ; puis elle finit
    Flux @{ type = 'message_start'; message = @{ usage = @{ input_tokens = 10 } } }; Test-Trace ($null -eq $c.FileA) 'réponse suivante commencée'
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 900; num_turns = 1; result = 'ok' }
    Test-Trace (-not $c.Occupe -and $c.Ui.CEtat.Text -eq 'Prêt') 'fin de la file'
    # message lu pendant la réponse : aucune autre ne vient, la discussion se libère et la relecture part
    $script:Relus = 0; function Start-RelectureChat([switch]$Auto, [switch]$Claude, [string]$HeureTour) { $script:Relus++ }
    $garde = $HP.relecture; $HP.relecture = $true
    Set-ChatOccupe $true; $c.EnFile = 1; $c.Modifie = $true
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 900; num_turns = 1; result = 'ok' }
    Test-FileChat; Test-Trace ($c.Occupe -and $script:Relus -eq 0) 'libérée trop tôt'
    $c.FileA = [datetime]::UtcNow.AddSeconds(-9); Test-FileChat
    Test-Trace (-not $c.Occupe -and $c.EnFile -eq 0 -and -not $c.Trace -and $c.Ui.CEtat.Text -eq 'Prêt' -and $c.Ui.CStop.Visibility -eq 'Collapsed' -and $script:Relus -eq 1) "bloquée après un message absorbé ($($c.Ui.CEtat.Text), $($script:Relus))"
    $HP.relecture = $garde
    Set-ChatOccupe $true
    Reset-Chat 'new' ''; Test-Trace (-not $c.Trace -and $null -eq $c.Ui.CTrace.Child) 'nouvelle discussion'
} finally { $c.Occupe = $false; $c.Timer.Start(); Close-FilChat }
