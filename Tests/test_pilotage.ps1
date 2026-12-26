# À exécuter avec qwen-lanceur.ps1 -Test <dossier temporaire> -TestScript <ce fichier>
if (-not $ModeTest) { throw 'Exécuter dans le Hub d''essai.' }
Select-PageHub 'agents'
if ($script:ReposProcess) { throw 'Processus de production lancé dans un test' }
if ($Sync.Etat.ChargeErreur) { throw $Sync.Etat.ChargeErreur }
. (Join-Path $HubDir 'charge.ps1')
$eTest = @{ Cpu=11; GpuUtil=15; Ram=@{Libre=8GB} }
$projetTest = $P.dossiers[0]
[IO.File]::WriteAllLines((Join-Path $Test 'carte.tsv'), [string[]]@(
    (@('1','2','0','.py  1') -join [char]9)
    (@('fichier','tour.py','tour.py','1') -join [char]9)
    (@('fonction','jouerTour','tour.py','15') -join [char]9)
    (@('classe','Moteur','tour.py','7') -join [char]9)
))
$sTest = @{ModeCharge='auto';SignalCharge=(Join-Path $Test 'charge.txt');ProjetCarte=@{dossier=$projetTest;dir=$Test}}
Update-ChargeHub $eTest $sTest
$mTest = $eTest.Carte
if (-not $mTest -or $mTest.Indices('corrige jouerTour()') -ne 'tour.py:15' -or $mTest.Recherche('moteur') -notmatch 'tour.py:7') { throw 'Erreur de recherche' }
if ($mTest.Architecture() -notmatch 'Moteur') { throw 'Architecture' }
if ((Get-ProfilCharge $eTest 'auto' 150 1 $false) -ne 'nuit' -or (Get-ProfilCharge $eTest 'auto' 150 9 $false) -ne 'repos') { throw 'Horaires' }
$eTest.Busy = $true
Update-ChargeHub $eTest $sTest
if ([IO.File]::ReadAllText($sTest.SignalCharge) -ne 'qwen') { throw 'Priorité Qwen' }
$eTest.Busy=$false; $eTest.GpuUtil=75
Update-ChargeHub $eTest $sTest
if ([IO.File]::ReadAllText($sTest.SignalCharge) -ne 'gpu') { throw 'Priorité GPU' }
$eTest.Ram.Libre=1GB; $eTest.GpuUtil=0
Update-ChargeHub $eTest $sTest
if ($eTest.Carte -or $eTest.ProfilCharge -ne 'ram') { throw 'Mémoire non libérée' }
$script:FichierSuivi = Join-Path $Test 'projets.json'
$script:MemoStamp = $null
Close-FilChat
$script:Chat = @{Dossier=$projetTest;Desc=@{codeMode=$true};IndicesEnvoyes=@{}}
$autoTest = @{abc=@{dossier=$projetTest;goal='Essai partage';notes='Prive'}}
[IO.File]::WriteAllText($script:FichierSuivi, ($autoTest | ConvertTo-Json -Depth 8))
$script:Chat.Desc.modele = 'Qwen4'
$autoBloc = (Get-ContexteProjetChat).block
if (-not $autoBloc.Contains('Essai partage') -or $autoBloc.Contains('Prive')) { throw 'Partage par défaut' }
$script:Chat.Desc.modele = 'Muse'
if (Get-ContexteProjetChat) { throw 'Partage automatique hors Qwen' }
$script:Chat.Desc.modele = 'Qwen4'
$script:MemoStamp = $null
$script:Chat.MemoVersion = $null
$contenuTest = @{abc=@{dossier=$projetTest;rev=1;remember=$true;memory='Conserver <test>';tasks=@(@{title='Finir';state='todo'})}}
[IO.File]::WriteAllText($script:FichierSuivi, ($contenuTest | ConvertTo-Json -Depth 8))
$ctx = Get-ContexteProjetChat
[IO.File]::WriteAllText((Join-Path $Test 'ctx.txt'), $ctx.block)
if (-not $ctx.block.Contains('\u003ctest') -or -not $ctx.block.Contains('Finir')) { throw 'Repères absents' }
$script:Chat.ContexteProjet = $ctx.context
if (Get-ContexteProjetChat) { throw 'Données envoyées deux fois' }
if (Get-MemoireLocale 'D:\Autre') { throw 'Projet non isolé' }
$chrono = [Diagnostics.Stopwatch]::StartNew()
for ($it=0; $it -lt 200; $it++) { $null=Get-ContexteProjetChat; $null=$mTest.Indices('corrige jouerTour()') }
$chrono.Stop()
[IO.File]::WriteAllText((Join-Path $Test 'mesure.txt'), ('{0:N3} ms par recherche et contrôle de mémoire en cache' -f ($chrono.Elapsed.TotalMilliseconds/200)))
$contenuTest.abc.remember = $false
[IO.File]::WriteAllText($script:FichierSuivi, ($contenuTest | ConvertTo-Json -Depth 8))
$script:MemoStamp = $null
if ((Get-ContexteProjetChat).block -notmatch 'Forget') { throw 'Désactivation non transmise' }
$script:Chat = $null
$script:MemoStamp = $null
$script:FichierSuivi = Join-Path $LaboDonnees 'suivi-projets.json'
Update-AgentsHub $Sync.Etat
Open-MemoireHub
$Ui.AMemoryPanel.Visibility = 'Collapsed'
Find-SymbolesHub

