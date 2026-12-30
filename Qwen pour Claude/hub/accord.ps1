# Demande d'accord : ce que Qwen veut changer dans un fichier, en vert et rouge, avant d'autoriser. Rien n'est écrit : le
# changement est calculé en fond (SuiviDossier.Proposer, suivi.cs) d'après le fichier actuel et ce que Qwen demande.
# (charge par qwen-lanceur.ps1, dans son etendue)
$AccordMax = 30; $AccordExtrait = 24   # jusqu'à 30 lignes tout est montré ; au-delà, les 24 premières et un bouton
function Get-Proposition([string]$nom, $entree) {
    $f = [string]$entree.file_path
    if (-not $f -or $nom -notin 'Write', 'Edit', 'MultiEdit') { return }
    if (-not [IO.Path]::IsPathRooted($f)) { $f = Join-Path ([string]$script:Chat.Dossier) $f }
    $m = @(if ($nom -eq 'Edit') { $entree } elseif ($nom -eq 'MultiEdit') { @($entree.edits) })
    return [QwenUi.Natif+SuiviDossier]::Proposer($f, ($nom -eq 'Write'), [string]$entree.content, [string[]]@($m | ForEach-Object { [string]$_.old_string }), [string[]]@($m | ForEach-Object { [string]$_.new_string }), [bool[]]@($m | ForEach-Object { [bool]$_.replace_all }))
}
function New-ApercuAccord($carte, $tache) {
    if (-not $script:GabaritsLigne) {
        $script:GabaritsLigne = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs('<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">' + $LignesXaml + '</ResourceDictionary>'))
    }
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '0,0,0,10'
    $ap = @{ El = $sp; P = $null; Mode = 'extrait'; Compte = (New-Object Windows.Controls.StackPanel); Note = (New-Object Windows.Controls.TextBlock); Cadre = (New-Object Windows.Controls.Border); Bouton = (New-Object Windows.Controls.Button) }
    $ap.Compte.Orientation = 'Horizontal'
    $ap.Note.TextWrapping = 'Wrap'; $ap.Note.FontSize = 12; $ap.Note.Foreground = Get-Brosse '#Gris'; $ap.Note.Margin = '0,4,0,0'
    $ap.Cadre.Background = Get-Brosse '#Rail'; $ap.Cadre.CornerRadius = 8; $ap.Cadre.Padding = '0,4'; $ap.Cadre.Margin = '0,8,0,0'
    $ap.Cadre.SetValue([Windows.Controls.TextBlock]::FontFamilyProperty, [Windows.Media.FontFamily]'Cascadia Mono, Consolas')
    $ap.Bouton.Style = $script:Chat.Vue.FindResource('BtnNu'); $ap.Bouton.Foreground = Get-Brosse '#Menthe'; $ap.Bouton.FontSize = 12.5; $ap.Bouton.Padding = '8,4'; $ap.Bouton.Margin = '0,4,0,0'; $ap.Bouton.HorizontalAlignment = 'Left'
    $ap.Bouton.Tag = $ap; $ap.Bouton.Add_Click({ param($b) $a = $b.Tag; Set-ApercuAccord $a $(if ($a.Mode -eq 'replie') { 'extrait' } elseif ($a.Mode -eq 'extrait' -and $a.P.Lignes.Count -gt $AccordMax) { 'tout' } elseif ($a.Repondu) { 'replie' } else { 'extrait' }) })
    foreach ($x in $ap.Compte, $ap.Note, $ap.Cadre, $ap.Bouton) { [void]$sp.Children.Add($x) }
    foreach ($x in $ap.Cadre, $ap.Bouton) { $x.Visibility = 'Collapsed' }
    $carte.apercu = $ap
    # presque toujours prêt tout de suite : les boutons ne bougent pas après coup
    if ($tache.Wait(150)) { Set-PropositionAccord $ap $tache.Result }
    else { $ap.Note.Text = "Préparation de l'aperçu…"; Add-AttenteSuivi $tache { param($r, $err, $ap) if ($err) { $ap.Note.Text = "Aperçu impossible : $err" } else { Set-PropositionAccord $ap $r } } $ap }
    return $sp
}
function Set-PropositionAccord($ap, $p) {
    $ap.P = $p
    foreach ($x in @($(if ($p.Nouveau) { 'Nouveau fichier' }), '#Doux'), @($(if ($p.Plus) { "+$($p.Plus)" }), '#Menthe'), @($(if ($p.Moins) { "−$($p.Moins)" }), '#Corail')) {
        if ($x[0]) { $t = New-TexteModifs $x[0] $x[1] 12.5; $t.Margin = '0,0,10,0'; [void]$ap.Compte.Children.Add($t) }
    }
    $ap.Note.Text = $p.Message; $ap.Note.Visibility = $(if ($p.Message) { 'Visible' } else { 'Collapsed' })
    Set-ApercuAccord $ap $ap.Mode
}
# extrait, tout, ou replié (après ta réponse)
function Set-ApercuAccord($ap, [string]$mode) {
    $ap.Mode = $mode
    if (-not $ap.P) { return }
    $n = $ap.P.Lignes.Count; $long = $n -gt $AccordMax
    $ap.Cadre.Visibility = $(if ($n -and $mode -ne 'replie') { 'Visible' } else { 'Collapsed' })
    $ap.Bouton.Visibility = $(if ($n -and ($long -or $mode -eq 'replie' -or $ap.Repondu)) { 'Visible' } else { 'Collapsed' })
    $ap.Bouton.Content = $(if ($mode -eq 'replie') { 'Revoir les changements' } elseif ($mode -eq 'tout' -and $long) { 'Réduire' } elseif ($long) { "Afficher les $(Get-NbFr $n 0) lignes" } else { 'Masquer' })
    if (-not $n -or $mode -eq 'replie') { $ap.Cadre.Child = $null; return }
    if ($mode -eq 'tout' -and $long) {
        $l = New-Object Windows.Controls.ListBox; $l.MaxHeight = 460; $l.Background = [Windows.Media.Brushes]::Transparent; $l.BorderThickness = 0; $l.Padding = '0'
        $l.ItemContainerStyle = $script:GabaritsLigne['RangLigne']
        [Windows.Controls.ScrollViewer]::SetHorizontalScrollBarVisibility($l, 'Disabled')
        [Windows.Controls.VirtualizingPanel]::SetScrollUnit($l, 'Pixel'); [Windows.Controls.VirtualizingPanel]::SetVirtualizationMode($l, 'Recycling')
        # arrivée au bout de la liste, la molette fait défiler la discussion
        $l.Add_PreviewMouseWheel({ param($s, $ev) $d = Get-DefilementModifs $s; if (-not $d -or ($ev.Delta -lt 0 -and $d.VerticalOffset -ge $d.ScrollableHeight - 1) -or ($ev.Delta -gt 0 -and $d.VerticalOffset -le 0)) { $ev.Handled = $true; $f = $script:Chat.Ui.CDefil; $f.ScrollToVerticalOffset($f.VerticalOffset - $ev.Delta) } })
        $l.ItemsSource = $ap.P.Lignes
    } else {
        $l = New-Object Windows.Controls.ItemsControl; $l.Focusable = $false
        $l.ItemsSource = $(if ($long) { , $ap.P.Lignes.GetRange(0, $AccordExtrait) } else { , $ap.P.Lignes })
    }
    $l.ItemTemplate = $script:GabaritsLigne['UneLigne']; $l.Foreground = Get-Brosse '#Texte'
    [Windows.Automation.AutomationProperties]::SetName($l, 'Changements proposés')
    $ap.Cadre.Child = $l
}
