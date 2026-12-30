# Tests d'un projet : la premiere fois, Qwen ne les lance pas a la fin de sa réponse. La discussion montre la commande et
# demande l'accord, une fois par projet et par commande (..\tests-approuves.ps1, rempli par ..\verif-tests.ps1).
# (charge par qwen-lanceur.ps1, dans son etendue)
$DossierVerif = Join-Path $env:TEMP 'qwen-verif-tests'
function Add-DemandeTests {
    $c = $script:Chat
    $sid = ([string]$c.SessionId) -replace '[^\w-]', ''
    if (-not $sid) { return }
    $f = Join-Path $DossierVerif "$sid.demande.json"
    if (-not [IO.File]::Exists($f)) { return }
    $d = $null
    try { $d = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { }
    Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    if ($d.commande) { [void](New-CarteTests ([string]$d.dossier) ([string]$d.commande)) }
}
function New-CarteTests([string]$dossier, [string]$commande) {
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#AmbreFond'; $b.BorderBrush = Get-Brosse '#AmbreBord'; $b.BorderThickness = 1
    $b.CornerRadius = 12; $b.Padding = '14,11'; $b.Margin = '0,6,30,8'
    $sp = New-Object Windows.Controls.StackPanel
    $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#Ambre'; $t.FontWeight = 'SemiBold'
    $t.Text = "Vérifier le travail de Qwen avec les tests de « $(Get-NomProjet $dossier) » ?"
    [void]$sp.Children.Add($t)
    $x = New-TexteSelectionnable $(if ($commande.Length -gt 1500) { $commande.Substring(0, 1500) + '…' } else { $commande }) '#Texte' 12.5 'Cascadia Mono, Consolas'; $x.Margin = '0,6,0,4'; [void]$sp.Children.Add($x)
    $n = New-Object Windows.Controls.TextBlock; $n.TextWrapping = 'Wrap'; $n.FontSize = 12; $n.Foreground = Get-Brosse '#Gris'; $n.Margin = '0,0,0,10'
    $n.Text = 'Cette commande vient du projet. Elle serait lancée à la fin de chaque réponse où Qwen agit. Accepte si tu connais ce projet ; si elle change, le Hub redemandera.'
    [void]$sp.Children.Add($n)
    $wp = New-Object Windows.Controls.WrapPanel
    foreach ($y in @('Lancer ces tests', $true, 'BtnAccent'), @('Jamais ici', $false, 'Btn')) {
        $bt = New-Object Windows.Controls.Button; $bt.Style = $script:Chat.Vue.FindResource($y[2]); $bt.Content = $y[0]; $bt.Padding = '13,6'
        $bt.Tag = @{ dossier = $dossier; commande = $commande; oui = $y[1]; panneau = $wp; el = $b }
        $bt.Add_Click({ param($s) Set-ReponseTests $s.Tag })
        [void]$wp.Children.Add($bt)
    }
    [void]$sp.Children.Add($wp); $b.Child = $sp
    Add-AuFil $b
    return $b
}
function Set-ReponseTests($r) {
    . (Join-Path $Ici 'tests-approuves.ps1')
    try { Set-AccordTests $r.dossier $r.commande $r.oui } catch { Add-Erreur "Réponse non enregistrée. $($_.Exception.Message)"; return }
    $r.panneau.Children.Clear()
    $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'
    $t.Text = $(if ($r.oui) { 'Accepté : ils seront lancés dès la fin de la prochaine réponse.' } else { 'Refusé : ces tests ne seront pas lancés.' })
    $t.Foreground = Get-Brosse $(if ($r.oui) { '#Menthe' } else { '#Gris' }); [void]$r.panneau.Children.Add($t)
    $r.el.BorderBrush = Get-Brosse '#Trait'
}
