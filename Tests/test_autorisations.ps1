if (-not $ModeTest) { throw 'Test requis' }
# Niveau d'autorisation par projet, mode développeur et accord pour les tests d'un projet, dans le hub d'essai
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Save-Image([string]$n) { Save-ImageElement $Win.Content (Join-Path $Test "$n.png") }
$d = Join-Path $Test 'projets'; $a = Join-Path $d 'Connu'; $b = Join-Path $d 'Téléchargé'; [void][IO.Directory]::CreateDirectory($a); [void][IO.Directory]::CreateDirectory($b)
$prefs0 = [IO.File]::ReadAllText($PrefsFile)
Set-DossierActif $a
$RbPerm['bypassPermissions'].IsChecked = $true
if ($P.niveaux[(Get-CleNiveau $a)] -ne 'bypassPermissions') { throw 'Niveau non retenu pour le projet' }
Set-DossierActif $b
if ($P.permissions -ne 'autoLocal' -or -not $RbPerm['autoLocal'].IsChecked) { throw "Nouveau projet ouvert avec « $($P.permissions) »" }
if ($Ui.Toast.Text -notmatch 'Nouveau projet') { throw "Changement de niveau non dit : $($Ui.Toast.Text)" }
$RbPerm['manual'].IsChecked = $true
Set-DossierActif $a
if ($P.permissions -ne 'bypassPermissions' -or -not $RbPerm['bypassPermissions'].IsChecked) { throw "Retour au projet connu : $($P.permissions)" }
Set-DossierActif $b
if ($P.permissions -ne 'manual') { throw "Niveau du 2e projet perdu : $($P.permissions)" }
$relu = Read-Prefs
if ($relu.permissions -ne 'manual' -or $relu.niveaux[(Get-CleNiveau $a)] -ne 'bypassPermissions') { throw 'Niveaux mal relus' }

# accord pour les tests du projet
Reset-Chat 'new' ''; $script:Chat.Commence = $true; $script:Chat.Ui.CStarter.Visibility = 'Collapsed'; Select-PageHub 'claude'
$env:HUB_TESTS_CONFIG = $d; $DossierVerif = $d
try {
    $c = $script:Chat; $c.SessionId = 'essai-tests'; $n = $c.Ui.CFil.Children.Count
    Add-DemandeTests
    if ($c.Ui.CFil.Children.Count -ne $n) { throw 'Carte sans demande' }
    [IO.File]::WriteAllText("$d\essai-tests.demande.json", (@{ dossier = $b; commande = 'npm test' } | ConvertTo-Json))
    Add-DemandeTests
    if ([IO.File]::Exists("$d\essai-tests.demande.json")) { throw 'Demande gardée' }
    $carte = $c.Ui.CFil.Children[$c.Ui.CFil.Children.Count - 1]
    $boutons = @($carte.Child.Children[3].Children)
    if (($boutons.Content -join '|') -ne 'Lancer ces tests|Jamais ici') { throw "Boutons : $($boutons.Content -join '|')" }
    Wait-Rendu; Save-Image 'demande-tests'
    $boutons[0].RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    . (Join-Path $Ici 'tests-approuves.ps1')
    if ((Get-AccordTests $b 'npm test') -ne 'oui') { throw 'Accord non retenu' }
    if ($carte.Child.Children[3].Children[0].Text -notmatch 'Accepté') { throw 'Réponse non montrée' }
} finally { $env:HUB_TESTS_CONFIG = $null }
# refus d'écrire dans le Hub : dit en clair dans la discussion
Select-PageHub 'outils'; Wait-Rendu; $Ui.CbSauvAuto.BringIntoView(); Wait-Rendu
if ($Ui.CbDeveloppeur.IsChecked) { throw 'Mode développeur allumé par défaut' }
Save-Image 'reglages-developpeur'
[IO.File]::WriteAllText($PrefsFile, $prefs0)
'autorisations : ok'
