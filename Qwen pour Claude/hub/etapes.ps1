# Fil d'exécution : les lectures, modifications, commandes et tests de Qwen, reliés par un rail, avec leur durée.
# Un groupe réunit les étapes qui se suivent ; un texte, une demande d'accord ou une note le ferme.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$EtapesVisibles = 3   # au-delà, les plus anciennes se rangent sous une ligne de résumé
$LecturesSimultanees = 'Read', 'Glob', 'Grep', 'WebFetch', 'WebSearch', 'Task', 'Agent', 'mcp__fichiers__lire'   # Qwen peut les lancer ensemble
$CouleursEtape = @{ encours = '#Glace'; accord = '#Ambre'; ok = '#Menthe'; erreur = '#Corail'; refus = '#Corail'; arret = '#Gris' }
$SortesEtape = @( @('lecture', 'lectures', '^(Read|mcp__fichiers__lire)$'), @('recherche', 'recherches', '^(Glob|Grep|WebSearch|mcp__codemode__search)$'),
    @('modification', 'modifications', '^(Write|Edit|MultiEdit|NotebookEdit)$'), @('test', 'tests', '^test$'), @('commande', 'commandes', '^Bash$'), @('autre', 'autres', '.') )

# une commande qui lance vraiment des tests ; chercher ou afficher un fichier de test reste une commande
function Test-CommandeTests([string]$c) {
    return $c -match '(^|[|;&(]\s*|-m\s+|npx\s+|run\s+)(pytest|unittest|vitest|jest|mocha|phpunit|ctest)\b' -or
           $c -match '\b(npm|pnpm|yarn|bun|cargo|go|dotnet|make|deno|mvn|gradle)\s+(run\s+)?test\b' -or
           $c -match '\b(python3?|py|node|powershell|pwsh)(\.exe)?["'']?(?=\s)[^|;&]*[\\/\s"'']tests?([_\\/][\w\\/.-]*)?\.(py|js|mjs|ts|ps1)\b'
}
function Format-DureeEtape([double]$s) {
    if ($s -lt 0.1) { return '< 0,1 s' }
    if ($s -lt 9.95) { return ([Math]::Round($s, 1)).ToString('0.0', [Globalization.CultureInfo]::GetCultureInfo('fr-FR')) + ' s' }
    return Format-DureeTrace ([Math]::Round($s))
}

# ---------- groupe ----------
function New-GroupeEtapes {
    $g = @{ etapes = New-Object Collections.Generic.List[object]; ouvert = $false; ferme = $false; duree = 0.0; fin = [datetime]::MinValue }
    $g.el = New-Object Windows.Controls.Grid; $g.el.Margin = '0,5,30,8'
    $rail = New-Object Windows.Controls.Border; $rail.Width = 1.5; $rail.HorizontalAlignment = 'Left'; $rail.Margin = '13.7,14,0,14'; $rail.Background = Get-Brosse '#Bord'
    $g.pile = New-Object Windows.Controls.StackPanel
    $g.tete = New-LigneEtape; $g.tete.b.Visibility = 'Collapsed'; $g.tete.b.Tag = $g
    $g.tete.point.Fill = Get-Brosse '#Gris'
    $g.tete.b.Add_Click({ param($s) $g = $s.Tag; $g.ouvert = -not $g.ouvert; Update-GroupeEtapes $g })
    [void]$g.pile.Children.Add($g.tete.b)
    [void]$g.el.Children.Add($rail); [void]$g.el.Children.Add($g.pile)
    return $g
}
# une ligne du rail : point, nom, résumé, durée ; un vrai bouton, donc Tab puis Entrée ou Espace la déplient
function New-LigneEtape {
    $b = New-Object Windows.Controls.Primitives.ToggleButton; $b.Style = $script:Chat.Vue.FindResource('Etape')
    $dp = New-Object Windows.Controls.DockPanel
    $point = New-Object Windows.Shapes.Ellipse; $point.Width = 13; $point.Height = 13; $point.Stroke = Get-Brosse '#Fond'; $point.StrokeThickness = 3; $point.Margin = '0,0,12,0'; $point.VerticalAlignment = 'Center'
    $duree = New-Object Windows.Controls.TextBlock; $duree.Style = $script:Chat.Vue.FindResource('Mesure'); $duree.Margin = '12,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($duree, 'Right')
    $texte = New-Object Windows.Controls.TextBlock; $texte.TextTrimming = 'CharacterEllipsis'; $texte.FontSize = 13; $texte.VerticalAlignment = 'Center'
    $nom = New-Object Windows.Documents.Run; $nom.FontWeight = 'SemiBold'; $nom.Foreground = Get-Brosse '#Doux'
    $resume = New-Object Windows.Documents.Run; $resume.Foreground = Get-Brosse '#Gris'; $resume.FontFamily = 'Cascadia Mono, Consolas'; $resume.FontSize = 12
    [void]$texte.Inlines.Add($nom); [void]$texte.Inlines.Add($resume)
    foreach ($x in $point, $duree, $texte) { [void]$dp.Children.Add($x) }
    $b.Content = $dp
    return @{ b = $b; point = $point; nom = $nom; resume = $resume; duree = $duree }
}
function Add-Etape([string]$sorte, [string]$nom, $etape) {
    $c = $script:Chat
    if (-not $c.Groupe) { $g = New-GroupeEtapes; Add-AuFil $g.el; $c.Groupe = $g }
    $g = $c.Groupe; $l = New-LigneEtape
    $l.nom.Text = $nom; $l.b.Tag = $etape
    $details = New-TexteSelectionnable '' '#Gris' 12 'Cascadia Mono, Consolas'
    $details.Visibility = 'Collapsed'; $details.Margin = '33,4,0,8'; $details.MaxHeight = 320; $details.VerticalScrollBarVisibility = 'Auto'
    $el = New-Object Windows.Controls.StackPanel; [void]$el.Children.Add($l.b); [void]$el.Children.Add($details)
    $etape.sorte = $sorte; $etape.ligne = $l; $etape.details = $details; $etape.el = $el; $etape.groupe = $g; $etape.resume = $l.resume; $etape.etat = $l.duree; $etape.statut = 'encours'; $etape.debut = [datetime]::UtcNow
    $l.b.Add_Click({ param($s) $e = $s.Tag; $voir = $e.details.Visibility -ne 'Visible'; if ($voir) { Update-DetailsEtape $e }
        $e.details.Visibility = $(if ($voir) { 'Visible' } else { 'Collapsed' }); $s.IsChecked = $voir; Set-NomEtape $e })
    $g.etapes.Add($etape); [void]$g.pile.Children.Add($el)
    $c.EtapesEnCours += , $etape
    Add-RepereTrace $sorte $nom $el $etape
    Set-StatutEtape $etape 'encours'
    Update-GroupeEtapes $g
}
# appelé par Add-AuFil : ce qui suit n'est plus une étape
function Close-GroupeEtapes {
    $g = $script:Chat.Groupe
    if (-not $g) { return }
    $script:Chat.Groupe = $null; $g.ferme = $true
    Update-GroupeEtapes $g
}
function Update-GroupeEtapes($g) {
    if ($script:Chat.Relit -and -not $g.ferme) { return }   # discussion reprise : une seule fois, à la fermeture du groupe
    $n = $g.etapes.Count; $long = $n -gt $EtapesVisibles; $caches = 0; $rates = 0; $compte = @{}
    for ($i = 0; $i -lt $n; $i++) {
        $e = $g.etapes[$i]; $s = $e.statut; $compte[$e.sorte] = 1 + $compte[$e.sorte]
        if ($s -eq 'erreur' -or $s -eq 'refus') { $rates++ }
        # restent visibles : le travail en cours, une image, une étape dépliée ou celle qui a le clavier
        $voir = -not $long -or $g.ouvert -or $s -eq 'encours' -or $s -eq 'accord' -or (-not $g.ferme -and $i -ge $n - $EtapesVisibles) -or $e.visuel -or $e.details.Visibility -eq 'Visible' -or $e.el.IsKeyboardFocusWithin
        if (-not $voir) { $caches++ }
        if ($voir -ne ($e.voir -ne $false)) { $e.voir = $voir; $e.el.Visibility = $(if ($voir) { 'Visible' } else { 'Collapsed' }) }
    }
    $t = $g.tete; $t.b.Visibility = $(if ($long) { 'Visible' } else { 'Collapsed' }); $t.b.IsChecked = $g.ouvert
    if (-not $long) { return }
    $parts = @(foreach ($x in $SortesEtape) { $k = $compte[$x[0]]; if ($k) { "$k $(if ($k -gt 1) { $x[1] } else { $x[0] })" } })
    $t.nom.Text = "$n étapes"; $t.resume.Text = '   ' + ($parts -join ' · ')
    $t.duree.Text = $(if ($rates) { "$rates erreur$(if ($rates -gt 1) { 's' })$(if ($g.duree) { ' · ' })" }) + $(if ($g.duree) { Format-DureeEtape $g.duree })
    $t.duree.Foreground = Get-Brosse $(if ($rates) { '#Corail' } else { '#Gris' })
    $t.point.Fill = Get-Brosse $(if ($rates) { '#Corail' } else { '#Gris' })
    $aide = $(if ($g.ouvert) { 'Ranger les étapes' } elseif ($caches) { "Montrer aussi $caches étape$(if ($caches -gt 1) { 's' }) rangée$(if ($caches -gt 1) { 's' })" } else { 'Garder toutes les étapes affichées' })
    $t.b.ToolTip = $aide
    [Windows.Automation.AutomationProperties]::SetName($t.b, "$n étapes : $($parts -join ', '). $($t.duree.Text). $aide")
}

# ---------- état et durée ----------
function Set-NomEtape($e) {
    [Windows.Automation.AutomationProperties]::SetName($e.ligne.b, "$($e.ligne.nom.Text), $(([string]$e.resume.Text).Trim()). $($e.etat.Text). $(if ($e.details.Visibility -eq 'Visible') { 'Détail affiché' } else { 'Détail replié' })")
}
function Set-StatutEtape($e, [string]$statut) {
    $e.statut = $statut
    $e.ligne.point.Fill = Get-Brosse $CouleursEtape[$statut]
    $d = if ($null -ne $e.duree) { Format-DureeEtape $e.duree }
    $e.etat.Text = switch ($statut) { 'encours' { '…' } 'accord' { 'attend ton accord' } 'ok' { if ($d) { $d } else { 'ok' } } 'arret' { 'arrêté' }
        default { $(if ($statut -eq 'refus') { 'refusé' } else { 'erreur' }) + $(if ($d -and $statut -eq 'erreur') { " · $d" }) } }
    $e.etat.Foreground = Get-Brosse $(if ($statut -in 'ok', 'encours', 'arret') { '#Gris' } else { $CouleursEtape[$statut] })
    Set-NomEtape $e
}
# $quand : heure de fin connue (discussion reprise) ; $debut : heure de début connue
function Complete-Etape($e, [string]$statut, $debut, $fin) {
    $c = $script:Chat; $g = $e.groupe
    $c.EtapesEnCours = @($c.EtapesEnCours | Where-Object { $_ -ne $e })
    $e.duree = $null
    if ($null -ne $debut -and $null -ne $fin -and $statut -in 'ok', 'erreur') {
        # Qwen demande souvent plusieurs outils d'un coup : hors lectures, chacun attend la fin du précédent
        if ($e.sorte -ne 'reflexion' -and $e.nom -notin $LecturesSimultanees -and $g.fin -gt $debut) { $debut = $g.fin }
        $e.duree = [Math]::Max(0.0, ($fin - $debut).TotalSeconds)
        $depuis = if ($g.fin -gt $debut) { $g.fin } else { $debut }
        if ($fin -gt $depuis) { $g.duree += ($fin - $depuis).TotalSeconds; $g.fin = $fin }
    }
    Set-StatutEtape $e $statut
    if ($e.repere) { $e.repere.Sorte = $e.sorte; $e.repere.Etat = $(if ($statut -in 'erreur', 'refus') { 3 } elseif ($statut -eq 'ok') { 1 } else { 0 }); $e.traceur.InvalidateVisual() }
    Update-GroupeEtapes $g
}
# une fois par seconde : le temps qui passe, pour ce qui dure
function Step-EtapesChat {
    foreach ($e in $script:Chat.EtapesEnCours) {
        if ($e.statut -ne 'encours') { continue }
        $s = ([datetime]::UtcNow - $e.debut).TotalSeconds
        if ($s -ge 2) { $e.etat.Text = Format-DureeTrace ([Math]::Floor($s)) }
    }
}
# la réponse est finie ou arrêtée : ce qui n'a jamais rendu de résultat ne tourne plus
function Stop-EtapesChat {
    foreach ($e in @($script:Chat.EtapesEnCours)) { Complete-Etape $e 'arret' }
    $script:Chat.EtapesEnCours = @()
    Close-GroupeEtapes
}

# ---------- réflexion ----------
function New-BlocReflexion {
    $bloc = @{ type = 'thinking'; nom = 'reflexion'; texte = New-Object Text.StringBuilder; sale = $true }
    Add-Etape 'reflexion' 'Réflexion' $bloc
    $bloc.tete = $bloc.ligne.b; $bloc.tb = $bloc.details
    $bloc.tb.FontFamily = 'Segoe UI Variable Text, Segoe UI'; $bloc.tb.FontSize = 12.5
    return $bloc
}
function Update-EtapeReflexion($b) {
    if ($b.details.Visibility -eq 'Visible') { Update-DetailsEtape $b }   # repliee : remplie a l'ouverture
    if ($b.fini -and $b.statut -eq 'encours') { Complete-Etape $b 'ok' $b.debut $(if ($b.finA) { $b.finA } else { [datetime]::UtcNow }) }
}

# ---------- outils ----------
function New-BlocOutil([string]$nom, [string]$id, $entree = $null, $debut = $null) {
    $outil = @{ nom = $nom; id = $id; entree = $null; resultat = $null; erreur = $false }
    $sorte = 'autre'; foreach ($x in $SortesEtape) { if ($nom -match $x[2]) { $sorte = $x[0]; break } }
    Add-Etape $sorte $(if ($NomsOutils.ContainsKey($nom)) { $NomsOutils[$nom] } else { $nom }) $outil
    $outil.resume.Text = '   …'
    if ($entree) { Set-EntreeOutil $outil $entree }
    $outil.debut = $debut
    if ($null -eq $debut -and -not $script:Chat.Relit) { $outil.debut = [datetime]::UtcNow }
    $script:Chat.Outils[$id] = $outil
    return $outil
}
# l'outil est complet : c'est maintenant qu'il commence
function Set-EntreeOutil($o, $entree) {
    $o.entree = $entree; $o.resume.Text = '   ' + (Get-ResumeOutil $o.nom $entree); $o.debut = [datetime]::UtcNow
    if ($o.nom -eq 'Bash' -and (Test-CommandeTests ([string]$entree.command))) { $o.sorte = 'test'; $o.ligne.nom.Text = 'Tests' }
    Set-NomEtape $o
}
function Set-ResultatOutil($o, $res, [bool]$err, $fin = $null) {
    $o.resultat = $res; $o.erreur = $err
    if ($null -eq $fin -and -not $script:Chat.Relit) { $fin = [datetime]::UtcNow }
    Complete-Etape $o $(if ($o.refuse) { 'refus' } elseif ($err) { 'erreur' } else { 'ok' }) $o.debut $fin
    if ($o.details.Visibility -eq 'Visible') { Update-DetailsEtape $o }
}
# demande d'accord : l'outil concerné passe en jaune, et le temps de ta réponse ne compte pas dans sa durée
function Get-OutilDemande($req) {
    $c = $script:Chat; $id = [string]$req.request.tool_use_id
    if ($id -and $c.Outils.ContainsKey($id)) { return $c.Outils[$id] }
    return @($c.EtapesEnCours | Where-Object { $_.nom -eq [string]$req.request.tool_name })[-1]
}
function Set-AccordEtape($o, [string]$rep) {
    if (-not $o -or $o.statut -notin 'encours', 'accord') { return }
    if ($rep -eq 'attend') { Set-StatutEtape $o 'accord'; return }
    if ($rep -eq 'non') { $o.refuse = $true }
    $o.debut = [datetime]::UtcNow; Set-StatutEtape $o 'encours'
}
function Update-DetailsEtape($o) {
    if ($o.type -eq 'thinking') { $o.details.Text = $(if ($o.texte.Length) { $o.texte.ToString() } elseif ($o.fini) { 'Le texte de cette réflexion n''a pas été transmis.' } else { '…' }); return }
    $e = if ($o.entree) { if ($o.nom -eq 'Bash') { [string]$o.entree.command } elseif ($o.nom -eq 'Write') { "$($o.entree.file_path)`n`n$($o.entree.content)" }
                          elseif ($o.nom -eq 'Edit') { "$($o.entree.file_path)`n`n- $($o.entree.old_string)`n+ $($o.entree.new_string)" }
                          else { $o.entree | ConvertTo-Json -Depth 6 } } else { '' }
    $r = [string]$o.resultat
    if ($r.Length -gt 8000) { $r = $r.Substring(0, 8000) + "`n… (tronqué)" }
    if ($e.Length -gt 6000) { $e = $e.Substring(0, 6000) + "`n… (tronqué)" }
    $o.details.Text = $e + $(if ($null -ne $o.resultat) { "`n`n── résultat ──`n" + $r } else { '' })
}
