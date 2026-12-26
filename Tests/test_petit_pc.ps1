if (-not $ModeTest) { throw 'Test requis' }
# Le hub sur un petit PC simulé (portable sans carte graphique, 16 Go de RAM), sans aucun modèle : rien d'inutile, et la marche à suivre est dite.
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }
Assert-Vrai ($Machine.backend -eq 'cpu' -and -not $MachineReglee -and (Get-NiveauMachine $Machine) -eq 'legere') 'PC simulé'
Assert-Vrai ($Modeles.Count -eq 0 -and -not $AgentsPresents) 'aucun modèle'
Assert-Vrai ((@($Contextes.Keys) -join ',') -eq '65536,131072' -and $Ui.PanContexte.Children.Count -eq 2) 'contextes proposés'
Assert-Vrai ($NavRb['agents'].Visibility -eq 'Collapsed') 'onglet Agents masqué'
Select-PageHub 'claude'
$Sync.Etat = $null   # le vrai serveur Qwen peut tourner sur ce PC pendant l'essai
Update-AccueilChat; Update-ChoixChat
$c = $script:Chat
Assert-Vrai ($c.Ui.CModeleNom.Text -eq 'Aucun modèle' -and $c.Ui.CWelcomeNote.Text -match 'Ajouter un modèle' -and $c.Ui.CWelcomeNote.Visibility -eq 'Visible') "accueil : $($c.Ui.CWelcomeNote.Text)"
Assert-Vrai (@(Get-LignesModele | Where-Object { $_.texte -match '^Ajouter un mod' }).Count -eq 1) 'menu des modèles'
$script:AjoutDemande = $false
$Ui.BtnAjoutHub.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $Ui.BtnAjoutHub))
Assert-Vrai $script:AjoutDemande 'bouton « Ajouter… » des Réglages'

# l'assistant a fini : le hub trouve le modèle, le choisit et retire l'avertissement
$garde = $DemandeModeleFile
try {
    $DemandeModeleFile = Join-Path $Test 'demande.txt'
    $d = Join-Path $ModelesDir 'qwen3.5-4b-q4_k_m'; [void](New-Item -ItemType Directory -Force $d)
    [IO.File]::WriteAllBytes((Join-Path $d 'Qwen3.5-4B-Q4_K_M.gguf'), (New-Object byte[] 64))
    [IO.File]::WriteAllText($DemandeModeleFile, 'hf-qwen3.5-4b-q4_k_m')
    Watch-DemandeModele
    # Qwen4 35B ajouté hub ouvert : reconnu sous sa clé habituelle
    $d = Join-Path $ModelesDir 'qwen4-35b-a3b-ud-q4_k_m'; [void](New-Item -ItemType Directory -Force $d)
    [IO.File]::WriteAllBytes((Join-Path $d 'Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf'), (New-Object byte[] 64))
    Assert-Vrai ((@(Update-ListeModeles) -join ',') -eq 'q4' -and $Modeles['q4'].auto) 'Qwen4 35B ajouté'
} finally { $DemandeModeleFile = $garde }
Assert-Vrai ($P.modele -eq 'hf-qwen3.5-4b-q4_k_m' -and $c.Ui.CModeleNom.Text -ne 'Aucun modèle' -and -not $script:TxtSansModele) "modèle ajouté : $($P.modele)"
$Sync.Etat = $null; Update-AccueilChat
Assert-Vrai ($c.Prep -or $c.Proc -or $c.Ui.CWelcomeNote.Text -match 'deux à trois minutes') "délai annoncé : $($c.Ui.CWelcomeNote.Text)"
