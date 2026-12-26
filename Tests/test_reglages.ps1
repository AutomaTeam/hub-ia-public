if (-not $ModeTest) { throw 'Test requis' }
# Fonctions à l'essai : Freefall masqué partout par défaut, et de retour avec l'interrupteur
Set-FonctionsEssai $false
if ($NavRb['freefall'].Visibility -ne 'Collapsed') { throw 'Freefall visible dans la barre' }
Select-PageHub 'claude'
Select-PageHub 'freefall'
if ($script:PageCourante -ne 'claude') { throw 'Freefall accessible par raccourci' }
Step-PageHub $true
if ($script:PageCourante -ne 'fichiers') { throw "Page precedente : $($script:PageCourante)" }
if (@(Get-AccesHub | Where-Object Onglet -eq 'freefall').Count) { throw 'Freefall dans la recherche' }
if (@(Get-AccesHub | Where-Object Onglet -eq 'fichiers')[0].Indice -ne 'Ctrl+8') { throw 'Raccourcis de la recherche' }
Set-FonctionsEssai $true
Select-PageHub 'freefall'
if ($script:PageCourante -ne 'freefall' -or -not @(Get-AccesHub | Where-Object Onglet -eq 'freefall').Count) { throw 'Freefall introuvable une fois active' }
Set-FonctionsEssai $false
if ($script:PageCourante -ne 'outils') { throw 'Page masquee encore affichee' }

if ($MiFreefall.Visible) { throw 'Freefall dans le menu près de l''horloge' }

# Le hub d'essai ne touche pas aux vrais réglages
$avant = if (Test-Path $HubPrefsFile) { [IO.File]::ReadAllText($HubPrefsFile) } else { '' }
Save-HubPrefs
$apres = if (Test-Path $HubPrefsFile) { [IO.File]::ReadAllText($HubPrefsFile) } else { '' }
if ($avant -cne $apres) { throw 'Vrais reglages modifies' }

# Sauvegarde : textes selon l'état, puis un vrai aller-retour avec un faux script Python
$HP.sauvegarde = ''; $HP.sauvegardeLe = ''; Update-Sauvegarde
if ($Ui.SauvEtat.Text -notmatch 'Aucune' -or $Ui.BtnSauvOuvrir.Visibility -ne 'Collapsed') { throw 'Sauvegarde : etat vide' }
$HP.sauvegarde = 'Q:\Copies'; $HP.sauvegardeLe = (Get-Date).AddDays(-20).ToString('s'); Update-Sauvegarde
if ($Ui.SauvEtat.Text -notmatch '20 jours' -or $Ui.SauvDossier.Text -match 'Même disque') { throw 'Sauvegarde : rappel' }
Start-Sauvegarde
if ($script:SauvEnCours -or $Ui.ToastBox.Visibility -ne 'Visible' -or $Ui.Toast.Text -notmatch 'branché') { throw 'Sauvegarde : disque absent' }
$HP.sauvegarde = Join-Path $Test "copies d'essai"; Update-Sauvegarde
if ($Ui.SauvDossier.Text -notmatch 'Même disque') { throw 'Sauvegarde : meme disque' }
$SauvScript = Join-Path $Test 'faux.py'
[IO.File]::WriteAllText($SauvScript, @'
import json, sys
a = dict(zip(sys.argv[1::2], sys.argv[2::2]))
ok = "copies d'essai" in a["--destination"]
r = {"ok": ok, "erreur": "destination " + a["--destination"], "fichier": "Hub IA essai.zip", "octets": 5e7, "conversations": 3, "avis": [], "date": "2026-12-26T10:00:00"}
open(a["--sortie"], "w", encoding="utf-8").write(json.dumps(r))
'@)
Start-Sauvegarde
if (-not $script:SauvEnCours -or $Ui.BtnSauvegarder.IsEnabled) { throw 'Sauvegarde : lancement' }
$limite = (Get-Date).AddSeconds(30)
while ($script:SauvEnCours -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 200; Step-Taches }
if ($HP.sauvegardeLe -ne '2026-12-26T10:00:00' -or $Ui.Toast.Text -notmatch 'vérifiée.*3 discussions' -or -not $Ui.BtnSauvegarder.IsEnabled) { throw "Sauvegarde : fin ($($Ui.Toast.Text))" }

# Relecture par Claude : bouton présent, refusé pendant que Qwen écrit, sans rien lancer
New-FilChat
$c = $script:Chat
if (-not $c.Ui.CRelireClaude) { throw 'Bouton Claude absent' }
$c.Occupe = $true
Start-RelectureChat -Claude
if ($c.Relecture) { throw 'Relecture lancee pendant une reponse' }
$c.Occupe = $false
Set-BoutonsRelecture $false
if ($c.Ui.CRelire.IsEnabled -or $c.Ui.CRelireClaude.IsEnabled) { throw 'Boutons de relecture' }
Set-BoutonsRelecture $true
Close-FilChat
