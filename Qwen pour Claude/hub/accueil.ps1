# Accueil d'une discussion vide : modèle, mémoire, vitesse, et la dernière discussion avec sa Trace, à reprendre en un clic.
# Quatre informations, pas plus. Rien n'est lancé ni mesuré exprès : tout vient de la surveillance et de derniere-trace.json.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
function Get-NbFr([double]$n, [int]$dec = 1) { return $n.ToString("N$dec", [Globalization.CultureInfo]::GetCultureInfo('fr-FR')) }
# une fois par seconde tant que l'accueil est affiché
function Update-TableauAccueil($e) {
    $u = $script:Chat.Ui
    $u.CTableau.Visibility = $(if ($Modeles.Count) { 'Visible' } else { 'Collapsed' })
    if (-not $Modeles.Count) { return }
    $m = $Modeles[[string]$script:P.modele]
    $u.CTabModele.Text = $(if ($m) { $m.nom } else { 'Aucun modèle' }); $u.CTabModele.ToolTip = $u.CTabModele.Text
    $etat = if (-not $e) { 'Lecture…', '#Gris' } elseif ($e.Starting -or ($e.Owner -and -not $e.Props)) { 'Démarre…', '#Ambre' } elseif ($e.Busy) { 'Occupé', '#Glace' } elseif ($e.Props) { 'Prêt', '#Menthe' } else { 'Arrêté', '#Gris' }
    $u.CTabEtat.Text = $etat[0]; $u.CTabPoint.Fill = Get-Brosse $etat[1]
    # mémoire de la carte graphique, ou du PC s'il n'en a pas
    $carte = $e.VramTotal -gt 0
    $pris = if ($carte) { $e.VramUsed / 1024 } elseif ($e.Ram.Total) { ($e.Ram.Total - $e.Ram.Libre) / 1GB } else { $null }
    $total = if ($carte) { $e.VramTotal / 1024 } elseif ($e.Ram.Total) { $e.Ram.Total / 1GB } else { 0 }
    $u.CTabMemoireNom.Text = $(if ($carte -or -not $e) { 'Mémoire graphique' } else { 'Mémoire du PC' })
    $u.CTabMemoire.Text = $(if ($total) { "$(Get-NbFr $pris) / $(Get-NbFr $total 0) Go" } else { '—' })
    Set-Barre $u.CTabJauge $(if ($total) { $pris / $total } else { 0 }) $(if ($total -and 100 * $pris / $total -ge $SeuilVram) { '#Ambre' } else { '#Menthe' })
    # vitesse d'écriture : dernière réponse vue par le moteur, sinon celle de la dernière Trace
    $r = @($e.Reqs | Where-Object { $_.gn -ge 32 -and $_.gms -gt 0 })[-1]
    $v = if ($r) { $r.gn / $r.gms * 1000 } else { [double](Get-DerniereTrace).vitesse }
    $u.CTabVitesse.Text = $(if ($v -gt 0) { "$(Get-NbFr $v 0) jetons/s" } else { '—' })
    $u.CTabVitesseNote.Text = $(if ($v -gt 0) { 'Dernière réponse' } else { 'Après ta première réponse' })
}
# La discussion à reprendre : celle de la dernière Trace, sauf si une autre a servi depuis (téléphone, terminal).
# Appelé par Update-Conversations, avec la liste qu'il vient de lire ; et quand l'accueil revient.
function Update-RepriseAccueil($groupes) {
    if ($null -ne $groupes) { $script:GroupesReprise = $groupes }
    $c = $script:Chat
    if (-not $c -or -not $c.Ui.CReprise -or $c.Ui.CStarter.Visibility -ne 'Visible') { return }
    $f = @($script:GroupesReprise | ForEach-Object { $g = $_; @($g.Fichiers)[0] | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ F = $_; Dossier = $g.Dossier } } } | Sort-Object { $_.F.LastWriteTime } -Descending)[0]
    $t = Get-DerniereTrace; $trace = $null
    if ($f -and $t.session -and $f.F.BaseName -eq $t.session) { $trace = [QwenUi.Natif+Trace]::DepuisTexte([string]$t.trace) }
    $c.Ui.CReprise.Visibility = $(if ($f) { 'Visible' } else { 'Collapsed' })
    $cle = if ($f) { "$($f.F.FullName)|$($f.F.LastWriteTime.Ticks)|$($trace -ne $null)" } else { '' }
    if ($c.CleReprise -eq $cle) { return }
    $c.CleReprise = $cle
    $c.Ui.CRepTrace.Child = $trace; $c.Ui.CRepTrace.Visibility = $(if ($trace) { 'Visible' } else { 'Collapsed' })
    if (-not $f) { return }
    $titre = Get-ApercuCache $f.F
    $c.Ui.CReprise.Tag = @($f.Dossier, $f.F.BaseName)
    $c.Ui.CRepTitre.Text = $(if ($titre.Length -gt 200) { $titre.Substring(0, 199) + '…' } else { $titre })
    $c.Ui.CRepSous.Text = "$(Get-NomProjet $f.Dossier)  ·  $(Format-Depuis $f.F.LastWriteTime)"
    [Windows.Automation.AutomationProperties]::SetName($c.Ui.CReprise, "Reprendre la dernière discussion : $($c.Ui.CRepTitre.Text)")
}
