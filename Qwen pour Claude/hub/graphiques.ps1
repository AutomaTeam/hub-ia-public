# Graphiques d'activite (carte graphique, vitesses)
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- graphiques d'activite ----------
$script:HistGpu = New-Object 'System.Collections.Generic.List[double]'
$script:HistGpuA = New-Object 'System.Collections.Generic.List[datetime]'   # heure de chaque mesure (78 mesures : environ 2 minutes)
$script:GpuVu = $null
$script:SourisGpu = $null; $script:SigVit = ''
function Update-Graphes($e) {
    if (-not [object]::ReferenceEquals($script:GpuVu, $e)) {
        $script:GpuVu = $e
        $script:HistGpu.Add($(if ($e.VramTotal) { [double]$e.GpuUtil } else { 0 })); $script:HistGpuA.Add((Get-Date))
        while ($script:HistGpu.Count -gt 78) { $script:HistGpu.RemoveAt(0); $script:HistGpuA.RemoveAt(0) }
    }
    if (-not $Win.IsVisible -or $Ui.Page5.Visibility -ne 'Visible') { return }
    Show-GrapheGpu
    Show-GrapheVitesse @($e.Reqs)
}
# calcul de la carte : une ligne (0-100 %), la plus recente a droite ; survol = valeur a cet instant
function Show-GrapheGpu {
    $c = $Ui.GraphGpu; $w = $c.ActualWidth; $h = $c.ActualHeight
    if ($w -lt 20) { return }
    $c.Children.Clear()
    $n = $script:HistGpu.Count; $pas = $w / 77
    foreach ($niv in 0, 50, 100) {
        $l = New-Object Windows.Shapes.Line; $l.X1 = 0; $l.X2 = $w; $l.Y1 = $l.Y2 = [Math]::Round($h - 2 - $niv / 100 * ($h - 4)) + 0.5
        $l.Stroke = Get-Brosse '#262C31'; $l.StrokeThickness = 1; [void]$c.Children.Add($l)
    }
    if ($n -lt 2) { return }
    $x0 = $w - ($n - 1) * $pas
    $xs = New-Object double[] $n; $ys = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) { $xs[$i] = $x0 + $i * $pas; $ys[$i] = $h - 2 - $script:HistGpu[$i] / 100 * ($h - 4) }
    $ligne, $aire = [QwenUi.Natif]::Courbe($xs, $ys, $h)
    $pg = New-Object Windows.Shapes.Polygon; $pg.Points = $aire; $pg.Fill = Get-Brosse '#2657E8C3'; [void]$c.Children.Add($pg)
    $pl = New-Object Windows.Shapes.Polyline; $pl.Points = $ligne; $pl.Stroke = Get-Brosse '#6FD6BB'; $pl.StrokeThickness = 2
    $pl.StrokeLineJoin = 'Round'; [void]$c.Children.Add($pl)
    $dernier = $script:HistGpu[$n - 1]
    if ($null -ne $script:SourisGpu -and $script:SourisGpu -ge $x0) {
        $i = [int][Math]::Round(($script:SourisGpu - $x0) / $pas); $i = [Math]::Max(0, [Math]::Min($n - 1, $i))
        $x = $x0 + $i * $pas; $y = $h - 2 - $script:HistGpu[$i] / 100 * ($h - 4)
        $v = New-Object Windows.Shapes.Line; $v.X1 = $v.X2 = $x; $v.Y1 = 0; $v.Y2 = $h; $v.Stroke = Get-Brosse '#3A4249'; $v.StrokeThickness = 1; [void]$c.Children.Add($v)
        $m = New-Object Windows.Shapes.Ellipse; $m.Width = $m.Height = 9; $m.Fill = Get-Brosse '#6FD6BB'; $m.Stroke = Get-Brosse '#0C0F11'; $m.StrokeThickness = 2
        [Windows.Controls.Canvas]::SetLeft($m, $x - 4.5); [Windows.Controls.Canvas]::SetTop($m, $y - 4.5); [void]$c.Children.Add($m)
        $Ui.GpuInfo.Text = $(if ($i -eq $n - 1) { 'maintenant' } else { "il y a $([int]((Get-Date) - $script:HistGpuA[$i]).TotalSeconds) s" }) + ('  ·  {0:N0} %' -f $script:HistGpu[$i])
    } else {
        $moy = ($script:HistGpu | Measure-Object -Average).Average
        $Ui.GpuInfo.Text = 'maintenant {0:N0} %  ·  moyenne {1:N0} %' -f $dernier, $moy
    }
}
$Ui.GraphGpu.Add_MouseMove({ param($s, $ev) $script:SourisGpu = $ev.GetPosition($Ui.GraphGpu).X; Show-GrapheGpu })
$Ui.GraphGpu.Add_MouseLeave({ $script:SourisGpu = $null; Show-GrapheGpu })
$Ui.GraphGpu.Add_SizeChanged({ Show-GrapheGpu })
$Ui.GraphVit.Add_SizeChanged({ $script:SigVit = '' })

# vitesse d'ecriture : une barre par reponse (la plus recente a droite), detail au survol
function Show-GrapheVitesse($reqs) {
    $c = $Ui.GraphVit; $w = $c.ActualWidth; $h = $c.ActualHeight
    $rep = @($reqs | Where-Object { $_.gn -gt 1 -and $_.gms -gt 0 })
    $sig = "$([int]$w)|" + (($rep | ForEach-Object { "$($_.gn)/$($_.gms)" }) -join ';')
    if ($w -lt 20 -or $sig -eq $script:SigVit) { return }
    $script:SigVit = $sig
    $c.Children.Clear()
    $base = New-Object Windows.Shapes.Line; $base.X1 = 0; $base.X2 = $w; $base.Y1 = $base.Y2 = $h - 0.5; $base.Stroke = Get-Brosse '#262C31'; $base.StrokeThickness = 1
    [void]$c.Children.Add($base)
    if ($rep.Count -eq 0) { $Ui.VitInfo.Text = 'pas encore de réponse'; return }
    $vit = @($rep | ForEach-Object { $_.gn / $_.gms * 1000 })
    $max = [Math]::Max(10, [Math]::Ceiling((($vit | Measure-Object -Maximum).Maximum) / 10) * 10)
    $slot = $w / 20; $larg = [Math]::Max(3, $slot - 2)
    $x = $w - $rep.Count * $slot
    for ($i = 0; $i -lt $rep.Count; $i++) {
        $r = $rep[$i]; $bh = [Math]::Max(2, $vit[$i] / $max * ($h - 4))
        $b = New-Object Windows.Controls.Border
        $b.Width = $larg; $b.Height = $bh; $b.CornerRadius = '3,3,0,0'
        $b.Background = Get-Brosse $(if ($i -eq $rep.Count - 1) { '#6FD6BB' } else { '#C6CED4' })
        $b.ToolTip = "Écrit : {0:N0} tokens à {1:N1} tok/s`nLu : {2:N0} tokens{3}`nConversation : {4:N0} tokens" -f $r.gn, $vit[$i], $r.pn, $(if ($r.pms -gt 0) { ' à {0:N0} tok/s' -f ($r.pn / $r.pms * 1000) } else { '' }), $r.ntok
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($b, 0)
        [Windows.Controls.Canvas]::SetLeft($b, $x + $i * $slot + 1); [Windows.Controls.Canvas]::SetTop($b, $h - 1 - $bh)
        [void]$c.Children.Add($b)
    }
    $Ui.VitInfo.Text = 'dernière {0:N1}  ·  moyenne {1:N1}' -f $vit[-1], (($vit | Measure-Object -Average).Average)
}

# ---------- utilisation sur 7 jours (stats-usage.ps1 en arriere-plan, recalcule au plus toutes les 10 min) ----------
$UsageScript = Join-Path $Ici 'stats-usage.ps1'
$script:UsageA = [datetime]::MinValue; $script:Usage = $null
function Update-Usage {
    if (((Get-Date) - $script:UsageA).TotalMinutes -lt 10) { return }
    $script:UsageA = Get-Date
    Start-Cache "-File `"$UsageScript`"" { param($t, $code) if ($code -eq 0 -and $t) { try { Show-Usage ($t | ConvertFrom-Json) } catch { $Ui.UsageTxt.Text = "Statistiques illisibles : $($_.Exception.Message)" } } else { $Ui.UsageTxt.Text = 'Statistiques indisponibles.' } }
}
function Format-Jetons([double]$n) { if ($n -ge 1e6) { return ('{0:N1} M' -f ($n / 1e6)) } if ($n -ge 1000) { return ('{0:N0} k' -f ($n / 1000)) } return ('{0:N0}' -f $n) }
function Show-Usage($u) {
    $script:Usage = $u
    $cv = $Ui.GraphUsage; $cv.Children.Clear()
    $w = $cv.ActualWidth; if ($w -lt 50) { $w = 300 }
    $jours = @($u.jours); $max = [Math]::Max(1, ($jours | Measure-Object sortie -Maximum).Maximum)
    $pas = $w / [Math]::Max(1, $jours.Count); $haut = 52
    for ($i = 0; $i -lt $jours.Count; $i++) {
        $j = $jours[$i]; $d = [datetime]$j.date
        $h = if ($j.sortie) { [Math]::Max(3, $haut * $j.sortie / $max) } else { 1 }
        $r = New-Object Windows.Shapes.Rectangle; $r.Width = [Math]::Max(4, $pas - 10); $r.Height = $h; $r.RadiusX = 3; $r.RadiusY = 3
        $r.Fill = Get-Brosse $(if ($j.sortie) { $Couleurs.Violet } else { '#262C31' })
        $r.ToolTip = "{0} : {1} jetons écrits, {2} lus, {3} demande{4}" -f $d.ToString('dddd d MMMM'), (Format-Jetons $j.sortie), (Format-Jetons $j.entree), $j.demandes, $(if ($j.demandes -gt 1) { 's' })
        [Windows.Controls.Canvas]::SetLeft($r, $i * $pas + 5); [Windows.Controls.Canvas]::SetTop($r, $haut - $h)
        [void]$cv.Children.Add($r)
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $(if ($i -eq $jours.Count - 1) { 'auj.' } else { $d.ToString('ddd').TrimEnd('.') }); $tb.FontSize = 11; $tb.Foreground = Get-Brosse $Couleurs.Gris
        $tb.Width = $pas; $tb.TextAlignment = 'Center'
        [Windows.Controls.Canvas]::SetLeft($tb, $i * $pas); [Windows.Controls.Canvas]::SetTop($tb, $haut + 4)
        [void]$cv.Children.Add($tb)
    }
    $tot = ($jours | Measure-Object sortie -Sum).Sum; $lus = ($jours | Measure-Object entree -Sum).Sum
    $Ui.UsageInfo.Text = "$(Format-Jetons $tot) au total"
    $l = @("$($u.demandes) demande$(if ($u.demandes -gt 1) { 's' })  ·  $($u.reponses) réponse$(if ($u.reponses -gt 1) { 's' }) du modèle  ·  $(Format-Jetons $lus) jetons lus (hors cache)")
    if ($null -ne $u.dureeMediane) { $s = [double]$u.dureeMediane; $l += "Durée médiane d'une demande : $(if ($s -ge 60) { '{0:N0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { '{0:N0} s' -f $s })  ·  compactage$(if ($u.compactages -gt 1) { 's' }) : $($u.compactages)" }
    $pr = @($u.projets | Where-Object { $_.sortie -gt 0 } | Select-Object -First 3)
    if ($pr.Count -and $tot) { $l += 'Projets : ' + (($pr | ForEach-Object { '{0} {1:N0} %' -f $_.nom, (100 * $_.sortie / $tot) }) -join '  ·  ') }
    if (-not $tot) { $l = @('Aucune conversation avec Qwen ces 7 derniers jours.') }
    $Ui.UsageTxt.Text = $l -join "`n"
}
$Ui.GraphUsage.Add_SizeChanged({ if ($script:Usage) { Show-Usage $script:Usage } })
