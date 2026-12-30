# Hub d'essai : powershell -STA -File "Qwen pour Claude\qwen-lanceur.ps1" -Test <dossier> -TestScript Tests\test_tactile.ps1
# Defilement au doigt (doigt simule dans le processus, aucun evenement envoye a Windows), mesures natives,
# affichage progressif d'une reponse et cache de la liste des modeles.
if (-not $ModeTest) { throw 'Test requis' }
Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml -TypeDefinition @'
using System; using System.Windows; using System.Windows.Input; using System.Windows.Media;
public class DoigtEssai : TouchDevice {
    Point p; readonly Window w;
    public DoigtEssai(int id, Window f) : base(id) { w = f; SetActiveSource(PresentationSource.FromVisual(f)); }
    public override TouchPointCollection GetIntermediateTouchPoints(IInputElement e) { return new TouchPointCollection(); }
    public override TouchPoint GetTouchPoint(IInputElement e) {
        Point q = e == null ? p : w.TransformToDescendant((Visual)e) != null ? w.TransformToDescendant((Visual)e).Transform(p) : w.TransformToVisual((Visual)e).Transform(p);
        return new TouchPoint(this, q, new Rect(q, new Size(1, 1)), TouchAction.Move);
    }
    public void Poser(Point q) { p = q; Activate(); ReportDown(); }
    public void Glisser(Point q) { p = q; ReportMove(); }
    public void Lever() { ReportUp(); Deactivate(); }
}
'@
$script:NumDoigt = 100
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
# glisse le doigt de $dy (et $dx) points depuis le centre de l'element
function Move-Doigt($element, [double]$dy, [double]$dx = 0) {
    Wait-Rendu
    $c = $element.TransformToAncestor($Win).Transform([Windows.Point]::new($element.ActualWidth / 2, $element.ActualHeight / 2))
    $d = [DoigtEssai]::new($script:NumDoigt++, $Win)
    $d.Poser($c)
    foreach ($i in 1..10) { Start-Sleep -Milliseconds 12; $d.Glisser([Windows.Point]::new($c.X + $dx * $i / 10, $c.Y + $dy * $i / 10)); Wait-Rendu }
    Start-Sleep -Milliseconds 120; $d.Glisser([Windows.Point]::new($c.X + $dx, $c.Y + $dy)); $d.Lever()
    foreach ($i in 1..12) { Start-Sleep -Milliseconds 25; Wait-Rendu }   # laisse finir l'elan
}
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" }; $script:Reussis += $quoi }
$script:Reussis = @()

$Win.Width = 1100; $Win.Height = 620
foreach ($k in 'claude', 'agents', 'serveur', 'fichiers', 'outils', 'freefall') {
    Select-PageHub $k; Wait-Rendu
    $page = $Pages[$k][1]
    if ($page.ScrollableHeight -lt 80) { $script:Reussis += "page $k : tient dans la fenetre"; continue }
    $page.ScrollToTop(); Wait-Rendu
    Move-Doigt $page -150
    Assert-Vrai ($page.VerticalOffset -gt 60) "page $k : le doigt fait defiler ($([int]$page.VerticalOffset))"
    $avant = $page.VerticalOffset
    Move-Doigt $page 90
    Assert-Vrai ($page.VerticalOffset -lt $avant) "page $k : retour vers le haut"
}
# zone de texte dans une page : elle defile elle-meme, puis la page prend la suite au bout
Select-PageHub 'agents'; $Ui.AObsPanel.Visibility = 'Visible'; Wait-Rendu
$zone = $Ui.AObsText; $zone.Text = (1..80 | ForEach-Object { "ligne $_ " + ('x' * 200) }) -join "`n"
Show-SectionAgents 'AnchorObserve'; $zone.BringIntoView(); Wait-Rendu
$zone.ScrollToHome(); Wait-Rendu; $avantPage = $Ui.Page6.VerticalOffset
Move-Doigt $zone -120
Assert-Vrai ($zone.VerticalOffset -gt 40) 'zone de texte : defile au doigt'
Assert-Vrai ([Math]::Abs($Ui.Page6.VerticalOffset - $avantPage) -lt 1) 'zone de texte : la page ne bouge pas'
Move-Doigt $zone 0 -150
Assert-Vrai ($zone.HorizontalOffset -gt 40) 'zone de texte : lignes longues, defilement horizontal'
$zone.ScrollToHome(); Wait-Rendu
Move-Doigt $zone 90
Assert-Vrai ($Ui.Page6.VerticalOffset -lt $avantPage) 'zone de texte au bout : la page prend la suite'
$zone.Clear()

# discussion : doigt pose sur le texte d'une reponse
New-FilChat; Show-FilChat; Wait-Rendu
$c = $script:Chat
$md = (1..25 | ForEach-Object { "## Partie $_`r`n`r`nTexte **gras** et ``code`` numero $_.`n- un`n  - deux`n1. trois`n`n| a | b |`n|---|---|`n| 1 | 2 |`n> citation`n" + '```py' + "`nfor i in range($_):`n`n    print(i)`n" + '```' }) -join "`n`n"
$b = New-BlocTexte ''; $c.Blocs = @{ 0 = $b }
$sigDoc = { param($d) ($d.Blocks | ForEach-Object { $t = [Windows.Documents.TextRange]::new($_.ContentStart, $_.ContentEnd).Text; "$($_.Margin)|$($_.FontSize)|$($_.Padding)|$($_.TextIndent)|$($_.Inlines.Count)|$t" }) -join "`n" }
$hasard = [Random]::new(7); $pos = 0; $lent = 0.0; $n = 0
while ($pos -lt $md.Length) {
    $k = [Math]::Min($hasard.Next(1, 60), $md.Length - $pos)
    [void]$b.texte.Append($md, $pos, $k); $pos += $k
    $w = [Diagnostics.Stopwatch]::StartNew(); Update-DocumentFlux $b; $lent += $w.Elapsed.TotalMilliseconds; $n++
    if ($n % 12 -eq 0 -and (& $sigDoc $b.rtb.Document) -cne (& $sigDoc (ConvertTo-Document $b.texte.ToString()))) { throw "ECHEC : rendu progressif different a $pos" }
}
Assert-Vrai ((& $sigDoc $b.rtb.Document) -ceq (& $sigDoc (ConvertTo-Document $md))) 'reponse : rendu progressif identique au rendu complet'
$w = [Diagnostics.Stopwatch]::StartNew(); foreach ($i in 1..3) { [void](ConvertTo-Document $md) }
$script:Reussis += ('reponse de {0} caracteres : {1:n1} ms par mise a jour, {2:n1} ms pour tout refaire' -f $md.Length, ($lent / $n), ($w.Elapsed.TotalMilliseconds / 3))
$b.sale = $false; $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd(); Wait-Rendu
$avant = $c.Ui.CDefil.VerticalOffset
Move-Doigt $c.Ui.CDefil 200
Assert-Vrai ($c.Ui.CDefil.VerticalOffset -lt $avant - 80 -and -not $c.ABas) 'discussion : remonter au doigt sur le texte'
$r = New-BlocReflexion; [void]$r.texte.Append('idee'); $r.sale = $true; $c.Blocs = @{ 0 = $r }; Update-BlocsChat
Assert-Vrai ($r.tb.Text -eq '') 'reflexion repliee : texte non calcule'
$r.tete.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
Assert-Vrai ($r.tb.Text -eq 'idee' -and $r.el.Children[1].Visibility -eq 'Visible') 'reflexion : texte present a l''ouverture'
$c.Blocs = @{}

# mesures natives comparees aux outils de Windows et de NVIDIA
$N = [QwenUi.Natif]
$tcp = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object LocalAddress -in '127.0.0.1', '0.0.0.0' | Select-Object -First 6
$compares = 0
foreach ($x in $tcp) {
    $lu = $N::EcouteurPort($x.LocalPort); $qui = @(Get-NetTCPConnection -State Listen -LocalPort $x.LocalPort -ErrorAction SilentlyContinue).OwningProcess
    if (-not $qui) { continue }   # programme fermé entre les deux lectures : rien à comparer
    Assert-Vrai ($lu -in $qui) "port $($x.LocalPort)"; $compares++
}
Assert-Vrai ($compares -gt 0) 'au moins un port comparé'
Assert-Vrai ($N::EcouteurPort(1) -eq 0) 'port libre'
$os = Get-CimInstance Win32_OperatingSystem; $ram = $N::Ram()
Assert-Vrai ([Math]::Abs($ram[1] - $os.TotalVisibleMemorySize * 1KB) -lt 1MB -and [Math]::Abs($ram[0] - $os.FreePhysicalMemory * 1KB) -lt 2GB) 'RAM'
$g = $N::Nvidia()
if ($g) {
    $s = [string](& nvidia-smi '--query-gpu=memory.used,memory.total,utilization.gpu,temperature.gpu,memory.free' '--format=csv,noheader,nounits' | Select-Object -First 1)
    $a = $g -split ',\s*'; $z = $s -split ',\s*'
    Assert-Vrai ($a[1] -eq $z[1] -and [Math]::Abs([int]$a[0] - [int]$z[0]) -le 60 -and [Math]::Abs([int]$a[4] - [int]$z[4]) -le 60 -and [Math]::Abs([int]$a[3] - [int]$z[3]) -le 4) "NVIDIA : $g / $s"
}
$progEssai = @($N::Programmes(@('powershell.exe')) -split ';' | Where-Object { $_ })
Assert-Vrai (@($progEssai | Where-Object { $_ -like "powershell.exe:${PID}:*" }).Count -eq 1) 'liste des programmes'
Assert-Vrai ($Sync.Etat.Ram.Total -gt 0 -and $Sync.Etat.Cpu -ge 0 -and -not $Sync.Etat.Erreur) 'surveillance'

# liste des modeles : gardee si rien n'a change, refaite sinon
Select-PageHub 'fichiers'; $premier = $Ui.ModelesPanel.Children[0]
Update-Modeles; Assert-Vrai ([object]::ReferenceEquals($premier, $Ui.ModelesPanel.Children[0])) 'modeles : liste conservee'
$script:P.contexte = if ($P.contexte -eq 65536) { 131072 } else { 65536 }
Update-Modeles; Assert-Vrai (-not $premier -or -not [object]::ReferenceEquals($premier, $Ui.ModelesPanel.Children[0])) 'modeles : liste refaite apres un changement'
[IO.File]::WriteAllLines((Join-Path $Test 'resultats.txt'), $script:Reussis)
$script:EssaiEtape = 6
