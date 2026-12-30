if (-not $ModeTest) { throw 'Test requis' }
# Cadrans du PC (cadran.cs) et mouvements courts (mouvement.cs)
function Test-Cadran([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Cadrans : $quoi" } }
function New-CadranPose([bool]$segments, [double]$seuil, [double[]]$valeurs) {
    $k = [Activator]::CreateInstance([QwenUi.Natif+Cadran], @($segments, $seuil))
    foreach ($v in $valeurs) { $k.Ajouter($v) }
    $k.Measure([Windows.Size]::new(240, 26)); $k.Arrange([Windows.Rect]::new(0, 0, 240, 26)); return $k
}
function Get-Points($el, [string]$nom) {   # nombre de points proches d'une couleur du Hub
    $f = Join-Path $Test "$nom.png"; Save-ImageElement $el $f; $bmp = New-Object Drawing.Bitmap $f
    $cible = @{}; foreach ($n in '#Menthe', '#Ambre') { $h = [QwenUi.Natif]::Couleur($n); $cible[$n] = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($h.Substring($_, 2), 16) }) }
    $r = @{ '#Menthe' = 0; '#Ambre' = 0 }
    try { for ($x = 0; $x -lt $bmp.Width; $x++) { for ($y = 0; $y -lt $bmp.Height; $y++) { $p = $bmp.GetPixel($x, $y)
        foreach ($n in $cible.Keys) { $v = $cible[$n]; if ([Math]::Abs($p.R - $v[0]) + [Math]::Abs($p.G - $v[1]) + [Math]::Abs($p.B - $v[2]) -le 12) { $r[$n]++ } } } } } finally { $bmp.Dispose() }
    return $r
}
# ---------- le dessin seul ----------
$k = New-CadranPose $true 97 @(20, 50); $a = Get-Points $k 'cadran-moitie'
Test-Cadran ($a['#Menthe'] -gt 1200 -and $a['#Ambre'] -ge 40 -and $a['#Ambre'] -le 60 -and -not $k.AuSeuil) "moitié : $($a['#Menthe']) verts, $($a['#Ambre']) jaunes (le trait du seuil seulement)"
$k = New-CadranPose $true 97 @(98); $b = Get-Points $k 'cadran-pleine'
Test-Cadran ($k.AuSeuil -and $b['#Menthe'] -eq 0 -and $b['#Ambre'] -gt 2 * $a['#Menthe'] * 0.8) "pleine : $($b['#Menthe']) verts, $($b['#Ambre']) jaunes"
$k = New-CadranPose $true 97 @(50, [double]::NaN); $v = Get-Points $k 'cadran-absent'
Test-Cadran ($v['#Menthe'] -eq 0 -and $k.Nombre -eq 1 -and -not $k.AuSeuil -and [double]::IsNaN($k.Valeur)) 'mesure absente : rien de rempli, relevés gardés'
$k = New-CadranPose $false 0 @(foreach ($i in 1..200) { 50 + 40 * [Math]::Sin($i / 5) }); $c = Get-Points $k 'cadran-courbe'
Test-Cadran ($k.Nombre -eq 60 -and $c['#Menthe'] -gt 100 -and $c['#Ambre'] -eq 0) "courbe : $($k.Nombre) relevés"
$k = New-CadranPose $false 0 @(-5, 300); Test-Cadran ($k.Valeur -eq 100 -and $k.Pointe -eq 100) 'valeurs hors limites'

# ---------- page Agents : redessiné seulement quand un relevé arrive ----------
$sauve = $script:MiniLast; Select-PageHub 'agents'; $Win.UpdateLayout()
$e = @{}; foreach ($n in $Sync.Etat.Keys) { $e[$n] = $Sync.Etat[$n] }
$e.VramUsed = 8100; $e.VramTotal = 8192; $e.VramFree = 92; $e.Cpu = 37; $e.GpuUtil = 61; $e.Ram = @{ Total = 64GB; Libre = 40GB }
$script:MiniLast = $null; Update-AgentsHub $e; $Win.UpdateLayout()
$vram = $script:Cadrans.Vram; $n = $vram.Nombre; $d = $vram.Dessins
Test-Cadran ($Ui.AVramZone.Child -eq $vram -and $vram.AuSeuil -and $Ui.AVramInfo.Text -match '^Pleine' -and $Ui.AVramInfo.Foreground -eq (Get-Brosse '#Ambre')) "mémoire pleine : $($Ui.AVramInfo.Text)"
foreach ($i in 1..5) { Update-AgentsHub $e; $Win.UpdateLayout(); $Win.Dispatcher.Invoke([Action]{}, 'Background') }
Test-Cadran ($vram.Nombre -eq $n -and $vram.Dessins -eq $d) "redessiné sans relevé : $d puis $($vram.Dessins)"
$f = @{}; foreach ($x in $e.Keys) { $f[$x] = $e[$x] }; $f.VramUsed = 6100; $f.VramFree = 2092; Update-AgentsHub $f; $Win.UpdateLayout()
Test-Cadran ($vram.Nombre -eq $n + 1 -and -not $vram.AuSeuil -and $Ui.AVramInfo.Text -notmatch 'Pleine') 'mémoire libérée'
Save-ImageElement $Win.Content (Join-Path $Test 'cadrans.png')

# ---------- mouvements courts ----------
$sources = @(Get-ChildItem $HubDir -Include *.ps1, *.xaml, *.cs -Recurse -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'RepeatBehavior|Storyboard' })
Test-Cadran ($sources.Count -eq 0) "animation permanente : $($sources.Name -join ', ')"
function Wait-Repos($el) { $fin = (Get-Date).AddSeconds(2); while ((Get-Date) -lt $fin) { $Win.Dispatcher.Invoke([Action]{}, 'Background'); Start-Sleep -Milliseconds 15; if ($el.Opacity -eq 1 -and [double]$el.RenderTransform.Y -eq 0) { return } }; throw 'mouvement jamais fini' }
$page = $Pages['outils'][1]; $debut = [QwenUi.Natif]::Mouvements
try {
    [QwenUi.Natif]::MouvementsForces = $false
    Select-PageHub 'outils'; [QwenUi.Natif]::Glisser($page, 0, 10, 180); [QwenUi.Natif]::Eclairer($page)
    Test-Cadran ([QwenUi.Natif]::Mouvements -eq $debut -and -not $page.HasAnimatedProperties) 'coupés : rien ne bouge'
    [QwenUi.Natif]::MouvementsForces = $true
    Select-PageHub 'agents'; Select-PageHub 'outils'
    if ($Win.IsVisible) { Test-Cadran ($page.HasAnimatedProperties) 'la page glisse' }
    [QwenUi.Natif]::Glisser($page, 0, 10, 5000); $t = [Diagnostics.Stopwatch]::StartNew(); Wait-Repos $page
    Test-Cadran ($t.ElapsedMilliseconds -lt 600 -and $page.RenderTransform.Y -eq 0) "un mouvement finit seul : $($t.ElapsedMilliseconds) ms"
    # survol : tous les boutons qui réagissent ont leur voile
    foreach ($x in $NavEntree['serveur'], $Ui.BtnNouvelle) { $x.ApplyTemplate() | Out-Null; Test-Cadran ([QwenUi.Natif]::Survoler($x, $true)) "voile de $($x.Name)$($x.Tag)" }
    $decale = New-Object Windows.Controls.Border; $decale.RenderTransform = New-Object Windows.Media.ScaleTransform(2, 2)
    [QwenUi.Natif]::Glisser($decale, 0, 10, 120); Test-Cadran ($decale.RenderTransform -is [Windows.Media.ScaleTransform]) 'élément déjà transformé'
} finally { [QwenUi.Natif]::MouvementsForces = $null }
