if (-not $ModeTest) { throw 'Test requis' }
# File de missions : une à la fois, dans son projet, jamais par-dessus un travail ou un message commencé
function Verif($vrai, [string]$quoi) { if (-not $vrai) { throw "Missions : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
$FichierMissions = Join-Path $Test 'missions.json'; $script:Missions = $null
$A = Join-Path $Test 'Site'; $B = Join-Path $Test 'Jeu'; foreach ($d in $A, $B) { [void][IO.Directory]::CreateDirectory($d) }
Set-DossierActif $B; Set-DossierActif $A; Reset-Chat 'new' ''; Select-PageHub 'claude'
$script:partis = New-Object Collections.Generic.List[string]
function Send-MessageChat([switch]$ApresPreparation) { $c = $script:Chat; $script:partis.Add("$($c.Dossier)|$($c.Ui.CSaisie.Text)"); $c.Ui.CSaisie.Clear(); $c.Commence = $true; $c.SessionId = [guid]::NewGuid().ToString(); Set-ChatOccupe $true }
$script:avis = @(); function Send-Notif($t, $x) { $script:avis += $t }
function Test-FilVisible { return $false }
function Tour { $script:MissionVue = [datetime]::MinValue; Step-Missions }
$MissionReposSec = 0; $Sync.Stop = $true; Start-Sleep -Milliseconds 300; $Sync.Etat = @{}
function Fin([string]$texte, [bool]$erreur = $false) {
    $c = $script:Chat; if ($texte) { $b = New-BlocTexte; [void]$b.texte.Append($texte); $c.Blocs[0] = $b }
    Read-EvenementChat (@{ type = 'result'; subtype = $(if ($erreur) { 'error_during_execution' } else { 'success' }); is_error = $erreur; result = $(if ($erreur) { 'le serveur ne répond plus' } else { $texte }); duration_ms = 1000 } | ConvertTo-Json | ConvertFrom-Json)
}
$c = $script:Chat; $s = $c.Ui.CSaisie

Add-Mission $B; Verif (-not (Get-Missions).Count) 'mission vide'
$s.Text = 'Ajoute un menu au jeu'; Add-Mission $B
Verif ((Get-Missions).Count -eq 1 -and -not $s.Text -and $c.Ui.CFile.Visibility -eq 'Visible' -and $c.Ui.CFile.Content -eq '1 mission') 'ajout'
$s.Text = 'Corrige le site'; Add-Mission $A
$script:Missions = $null; Verif ((Get-Missions).Count -eq 2 -and (Get-Missions)[0].texte -eq 'Ajoute un menu au jeu') 'relues après fermeture'

# rien ne part par-dessus un travail, une question ou un message commencé
Set-ChatOccupe $true; Tour; Set-ChatOccupe $false
$s.Text = 'je tape'; Tour; $s.Clear()
$c.Attente = @(@{}); Tour; $c.Attente = @()
$c.Relecture = @{}; Tour; $c.Relecture = $null
Verif (-not $script:partis.Count) 'départ trop tôt'
Update-AccueilChat; Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'attente.png')

Tour; $c = $script:Chat
Verif ($script:partis.Count -eq 1 -and $script:partis[0] -eq "$B|Ajoute un menu au jeu" -and $script:P.dossiers[0] -eq $B) "première mission : $($script:partis -join ' ; ')"
Verif ((Get-MissionEnCours).texte -eq 'Ajoute un menu au jeu') 'en cours'
Tour; Verif ($script:partis.Count -eq 1) 'une seule à la fois'
Fin 'Le menu est prêt : trois boutons, testés.'
$m = (Get-Missions)[0]; Verif ($m.etat -eq 'finie' -and $m.bilan -match 'trois boutons' -and $m.session -eq $c.SessionId) "bilan : $($m.etat) $($m.bilan)"
Verif (-not $script:avis.Count) 'avis avant la fin de la file'
Tour; Verif ($script:partis.Count -eq 2 -and $script:partis[1] -eq "$A|Corrige le site") 'mission suivante'
Fin '' $true
Verif ((Get-Missions)[1].etat -eq 'echec' -and (Get-Missions)[1].bilan -match 'ne répond plus') 'échec dit'
Verif ($script:avis.Count -eq 1 -and $script:avis[0] -match '2 missions') "avis : $($script:avis -join ',')"
Reset-Chat 'new' ''; Update-AccueilChat; Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'bilan.png')
Verif ($script:Chat.Ui.CMissionsListe.Children.Count -eq 2 -and $script:Chat.Ui.CFile.Visibility -eq 'Collapsed') 'bilan à l''accueil'
Open-MenuChoix $script:Chat.Ui.CAjouter @(Get-LignesMissions); Wait-Rendu; $script:Chat.Ui.CMenuChoix.IsOpen = $false

# retirer une mission la rend au message ; une discussion fermée ou un Hub fermé ne bloque pas la file
$s = $script:Chat.Ui.CSaisie; $s.Text = 'Plus tard'; Add-Mission $A; Open-Mission (Get-Missions)[2]; Verif ((Get-Missions).Count -eq 2 -and $s.Text -eq 'Plus tard') 'retirée'
Add-Mission $A; Tour; Verif ((Get-MissionEnCours).texte -eq 'Plus tard') 'troisième'
$script:Missions = $null; Verif ((Get-Missions)[2].etat -eq 'arretee') 'Hub fermé pendant une mission'
$script:Missions = $null; $script:Chat.Mission = $null; Set-ChatOccupe $false
$script:Chat.Ui.CSaisie.Text = 'Dernière'; Add-Mission $A; Tour; Set-ChatOccupe $false; $script:MissionSeule = $null
Tour; $script:MissionSeule = [datetime]::UtcNow.AddMinutes(-1); Tour
Verif (-not (Get-MissionEnCours) -and (Get-Missions)[3].etat -eq 'echec') 'Qwen arrêté sans réponse'
[void]((Get-Missions)[3].dossier = 'C:\nulle-part'); (Get-Missions)[3].etat = 'attente'; Tour
Verif ((Get-Missions)[3].bilan -match 'introuvable') 'dossier disparu'
'missions : ok'
