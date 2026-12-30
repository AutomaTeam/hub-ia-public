# La Trace d'une réponse (dessin : trace.cs) : en direct au-dessus du message, puis gardée sous la réponse.
# Un relevé par seconde, depuis Step-Chat. Vitesse estimée au nombre de lettres reçues (~3,6 par jeton).
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
function Start-TraceChat {
    $c = $script:Chat
    if ($c.EnAttente) { return }   # Qwen démarre : pas encore une réponse
    $c.Trace = New-Object QwenUi.Natif+Trace
    $c.Trace.AvecReperes(); $c.Trace.Decrire = $DecrireRepere; $c.Trace.Add_Choisi({ param($s) Show-RepereTrace $s.Choix })
    $c.Trace.Aide = "Vitesse de Qwen, en direct.`nBleu : il lit, réfléchit ou utilise un outil.  Vert : il écrit.  Jaune : il attend ton accord.  Rouge : erreur."
    [Windows.Automation.AutomationProperties]::SetName($c.Trace, 'Trace de la réponse en cours')
    $c.TraceLettres = 0; $c.TraceJetons = 0; $c.TraceEcrit = $false; $c.TraceErreur = $false; $c.TraceA = [Diagnostics.Stopwatch]::StartNew()
    $c.Ui.CTrace.Child = $c.Trace; $c.Ui.CTrace.Visibility = 'Visible'
}
# Un moment à retrouver : étape, texte ou demande d'accord. Rien pour une discussion relue (pas de Trace).
function Add-RepereTrace([string]$sorte, [string]$texte, $cible, $source = $null) {
    $c = $script:Chat
    if ($c.Relit -or -not $c.Trace) { return }
    $r = $c.Trace.Marquer($sorte, $texte, $cible, $source, $c.TraceA.Elapsed.TotalSeconds)
    if ($source) { $source.repere = $r; $source.traceur = $c.Trace }
}
# le texte se lit au moment où on regarde le point : une étape a alors son résultat, un texte ses premiers mots
$DecrireRepere = [Func[QwenUi.Natif+Trace+Repere, string]]{ param($r)
    $x = $r.Source
    if (-not $x) { return $r.Texte }
    if ($x.type -eq 'text') { $m = ($x.texte.ToString() -replace '[#*`>]', '' -replace '\s+', ' ').Trim(); return $(if ($m) { 'Qwen : ' + $(if ($m.Length -gt 80) { $m.Substring(0, 79) + '…' } else { $m }) } else { $r.Texte }) }
    $res = ([string]$x.resume.Text).Trim(); if ($res.Length -gt 80) { $res = $res.Substring(0, 79) + '…' }
    return $x.ligne.nom.Text + $(if ($res -and $res -ne '…') { " : $res" }) + $(if ($x.etat.Text -and $x.etat.Text -ne '…') { "`n$($x.etat.Text)" })
}
function Show-RepereTrace($r) {
    $c = $script:Chat; $el = $r.Cible
    if (-not $el -or -not $el.IsDescendantOf($c.Ui.CFil)) { Show-Toast 'Ce moment n''est plus affiché.'; return }
    $g = $r.Source.groupe
    if ($g -and $el.Visibility -ne 'Visible') { $g.ouvert = $true; Update-GroupeEtapes $g }
    $c.ABas = $false
    $c.Ui.CFil.UpdateLayout()
    $c.Ui.CDefil.ScrollToVerticalOffset([Math]::Max(0.0, $el.TranslatePoint([Windows.Point]::new(0, 0), $c.Ui.CFil).Y - 60))
    # l'endroit s'éclaire un instant
    $v = New-Object Windows.Media.Animation.DoubleAnimation 0.25, 1, ([Windows.Duration]::new([TimeSpan]::FromMilliseconds(600))); $v.FillBehavior = 'Stop'
    if ([Windows.SystemParameters]::ClientAreaAnimation) { $el.BeginAnimation([Windows.UIElement]::OpacityProperty, $v) }
}
function Step-TraceChat {
    $c = $script:Chat
    if (-not $c.Trace -or -not $c.Occupe) { return }
    $s = $c.TraceA.Elapsed.TotalSeconds
    if ($s -lt 0.2) { return }
    $c.TraceA.Restart()
    $etat = if ($c.TraceErreur) { 3 } elseif ($c.Attente.Count) { 2 } elseif ($c.TraceEcrit) { 1 } else { 0 }
    # au moins une seconde : le dernier petit bout d'une réponse ne fait pas un faux pic
    $c.Trace.Ajouter($etat, [Math]::Max($c.TraceLettres / 3.6, $c.TraceJetons) / [Math]::Max($s, 1), $s)
    $c.TraceLettres = 0; $c.TraceJetons = 0; $c.TraceEcrit = $false; $c.TraceErreur = $false
}
function Format-DureeTrace([double]$s) { if ($s -ge 60) { return '{0} min {1:00} s' -f [Math]::Floor($s / 60), [Math]::Floor($s % 60) } else { return '{0:N0} s' -f $s } }
# -Jeter : rien à garder (discussion fermée ou changée)
function Complete-TraceChat([switch]$Erreur, [switch]$Jeter) {
    $c = $script:Chat; $t = $c.Trace
    if (-not $t) { return }
    if (-not $Jeter) { Step-TraceChat }
    $c.Trace = $null; $c.Ui.CTrace.Child = $null; $c.Ui.CTrace.Visibility = 'Collapsed'
    if ($Jeter -or $t.Total -lt 1) { return }
    $t.Finir([bool]$Erreur)
    $parts = @(foreach ($x in @(0, 'Lecture, réflexion et outils'), @(1, 'Écriture'), @(2, 'Attente de ton accord')) {
        $d = $t.DureeEtat($x[0]); if ($d -ge 0.5) { "$($x[1]) : $(Format-DureeTrace $d)" } })
    if ($t.Pointe -ge 1) { $parts += 'Vitesse la plus haute : environ {0:N0} jetons par seconde' -f $t.Pointe }
    if ($t.Reperes.Count) { $parts += "Les points sont les étapes : un clic y ramène (clavier : flèches, puis Entrée)" }
    $t.Aide = $parts -join "`n"
    [Windows.Automation.AutomationProperties]::SetName($t, 'Trace de la réponse. ' + ($parts -join '. '))
    $t.MaxWidth = 420; $t.HorizontalAlignment = 'Left'; $t.Margin = '0,8,0,2'
    Add-AuFil $t
    Save-DerniereTrace $t
}
# La dernière Trace est gardée sur ce PC, pour l'accueil (accueil.ps1).
$FichierTrace = Join-Path $(if ($ModeTest) { $Test } else { $QwenConfigDir }) 'derniere-trace.json'
function Save-DerniereTrace($t) {
    $c = $script:Chat
    if (-not $c.SessionId) { return }
    $script:DerniereTrace = @{ session = [string]$c.SessionId; dossier = [string]$c.Dossier; titre = [string]$c.Ui.CTitre.Text; date = (Get-Date).ToString('s'); vitesse = [double]$c.Vitesse; trace = $t.Texte() }
    try { [IO.File]::WriteAllText($FichierTrace, ([pscustomobject]$script:DerniereTrace | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false))) }
    catch { Add-Content $JournalErreurs "$(Get-Date -Format s) trace : $($_.Exception.Message)" }
}
function Get-DerniereTrace {
    if ($null -eq $script:DerniereTrace) {
        $script:DerniereTrace = @{}
        try { if ([IO.File]::Exists($FichierTrace)) { $o = [IO.File]::ReadAllText($FichierTrace) | ConvertFrom-Json; foreach ($k in 'session', 'dossier', 'titre', 'date', 'vitesse', 'trace') { $script:DerniereTrace[$k] = $o.$k } } }
        catch { $script:DerniereTrace = @{} }
    }
    return $script:DerniereTrace
}
