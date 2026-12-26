# Appelé depuis le lanceur -Test, après test_pilotage.ps1.
if (-not $ModeTest) { throw 'Mode de test requis.' }
$testCarte = Join-Path $Test 'impact.tsv'
[IO.File]::WriteAllLines($testCarte, [string[]]@(
    (@('3','2','0','.gd  3') -join [char]9)
    (@('fichier','unit.gd','unit.gd','1') -join [char]9)
    (@('fichier','game.gd','game.gd','1') -join [char]9)
    (@('fichier','hud.gd','hud.gd','1') -join [char]9)
    (@('fonction','chargerInventaire','unit.gd','18') -join [char]9)
    (@('fonction','charger_partie','game.gd','62') -join [char]9)
    (@('lien','unit.gd','game.gd','3') -join [char]9)
    (@('lien','game.gd','hud.gd','9') -join [char]9)
    (@('lien','hud.gd','unit.gd','1') -join [char]9)
))
$testIndex = [QwenUi.Natif+Carte]::new($P.dossiers[0],$testCarte)
if ($testIndex.Indices('peux-tu charger cet inventaire') -ne 'unit.gd:18' -or
    $testIndex.Indices('charger ceci') -or $testIndex.Indices('charger partie inventaire') -or
    $testIndex.Recherche('charger partie') -notmatch 'game.gd:62') { throw 'Correspondances RAM incorrectes.' }
$impact = $testIndex.Impact('unit.gd')
if ($impact -notmatch 'DIRECTS' -or $impact -notmatch 'INDIRECTS' -or $impact -match 'NIVEAU 3' -or $testIndex.Liens -ne 3) { throw 'Graphe cyclique incorrect.' }
$perfSim = @{Owner=123; Props=$true; ModelFile='test'; Cpu=4; Ram=@{Libre=8GB}; Reqs=@()}
foreach ($seq in 1..4) { $perfSim.Reqs += @{gn=90; gms=3000; id="t$seq"; ntok=6000} }
$instant = Get-Date
Update-DebitHub $perfSim $instant
if ($perfSim.DebitHub.Reference -ne 30 -or $perfSim.DelaiDebit -ne 0) { throw 'Référence de débit incorrecte.' }
$perfSim.Reqs += @{gn=90; gms=5000; id='t5'; ntok=6300}
Update-DebitHub $perfSim $instant
if ((Get-ProfilCharge $perfSim 'auto' 500 10 $false) -ne 'ralenti' -or $perfSim.DelaiDebit -ne 120) { throw 'Débit faible non détecté.' }
Update-DebitHub $perfSim $instant.AddSeconds(121)
if ((Get-ProfilCharge $perfSim 'auto' 500 10 $false) -ne 'repos') { throw 'Pause prolongée.' }
$perfSim.Reqs += @{gn=90; gms=7000; id='t6'; ntok=112000}
Update-DebitHub $perfSim $instant.AddSeconds(122)
if ($perfSim.DelaiDebit -or $perfSim.DebitHub.Reference) { throw 'Contextes non comparables.' }
foreach ($onglet in 'Impact','Game','Sandbox') {
    Open-PerformanceHub $onglet
    if ($Ui.APerfText.Text.Length -lt 6 -or $Ui.APerfPanel.Visibility -ne 'Visible') { throw "Panneau absent $onglet" }
}
$script:PerfMode=''
$Ui.APerfPanel.Visibility='Collapsed'
$watch=[Diagnostics.Stopwatch]::StartNew()
for ($iTest=0; $iTest -lt 1000; $iTest++) { $null=$testIndex.Indices('peux-tu charger cet inventaire') }
$watch.Stop()
[IO.File]::WriteAllText((Join-Path $Test 'performance.txt'), ('Supervision, reprise, RAM, cycles et panneaux vérifiés. {0:N4} ms par recherche de termes sur la carte de test.' -f ($watch.Elapsed.TotalMilliseconds/1000)))
Update-AgentsHub $Sync.Etat
