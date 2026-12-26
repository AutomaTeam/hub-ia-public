# Carte « Sauvegarde » de la page Reglages : une archive datee, faite par ..\sauvegarde.py, dans le dossier choisi
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$SauvScript = Join-Path $Ici 'sauvegarde.py'
$script:SauvEnCours = $false

function Get-LecteurSauvegarde([string]$chemin) { try { return [IO.Path]::GetPathRoot($chemin).ToUpperInvariant() } catch { return '' } }
function Update-Sauvegarde {
    $d = $HP.sauvegarde
    $quand = $null
    try { if ($HP.sauvegardeLe) { $quand = [datetime]::Parse($HP.sauvegardeLe, [Globalization.CultureInfo]::InvariantCulture) } } catch {}
    $jours = if ($quand) { [int][Math]::Floor(((Get-Date) - $quand).TotalDays) } else { -1 }
    $couleur = 'Jaune'
    $Ui.SauvEtat.Text = if ($script:SauvEnCours) { $couleur = 'Texte'; 'Sauvegarde en cours…' }
        elseif (-not $quand) { 'Aucune sauvegarde pour le moment.' }
        elseif ($jours -gt 14) { "Dernière sauvegarde il y a $jours jours." }
        else { $couleur = 'Vert'; "Dernière sauvegarde le $($quand.ToString('dd/MM à HH:mm'))." }
    $Ui.SauvEtat.Foreground = Get-Brosse $Couleurs[$couleur]
    $Ui.SauvDossier.Text = if (-not $d) { 'Choisis un dossier, de préférence sur un disque externe.' }
        elseif ((Get-LecteurSauvegarde $d) -eq (Get-LecteurSauvegarde $HubRoot)) { "$d`nMême disque que le Hub : protège d'une erreur, pas d'une panne du disque." }
        else { $d }
    $Ui.BtnSauvegarder.IsEnabled = -not $script:SauvEnCours
    $Ui.BtnSauvOuvrir.Visibility = if ($d) { 'Visible' } else { 'Collapsed' }
}
function Select-DossierSauvegarde {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Où ranger les sauvegardes du Hub IA ? De préférence sur un disque externe ou un NAS.'
    if ($HP.sauvegarde) { $dlg.SelectedPath = $HP.sauvegarde }
    if ($dlg.ShowDialog() -ne 'OK') { return $false }
    $script:HP.sauvegarde = $dlg.SelectedPath; Save-HubPrefs; Update-Sauvegarde
    return $true
}
function Start-Sauvegarde {
    if ($script:SauvEnCours) { return }
    if (-not $HP.sauvegarde -and -not (Select-DossierSauvegarde)) { return }
    $racine = Get-LecteurSauvegarde $HP.sauvegarde
    if ($racine -and -not (Test-Path -LiteralPath $racine)) { Show-Toast "Le disque $racine n'est pas branché." 'Rouge'; return }
    $py = Get-Pythonw
    if ($py) { $py = Join-Path (Split-Path $py) 'python.exe' }
    if (-not $py -or -not (Test-Path -LiteralPath $py)) { Show-Toast 'Python est requis pour la sauvegarde (il est installé avec le Labo).' 'Rouge'; return }
    $script:SauvJson = Join-Path $env:TEMP ("hub-sauvegarde-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $q = { param($x) "'" + ([string]$x).Replace('\', '/').Replace("'", "''") + "'" }
    $cmd = "& $(& $q $py) -B $(& $q $SauvScript) --destination $(& $q $HP.sauvegarde) --sortie $(& $q $script:SauvJson) | Out-Null; exit `$LASTEXITCODE"
    $script:SauvEnCours = $true
    Start-Cache "-EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd)))" { Complete-Sauvegarde } 'Sauvegarde du Hub en cours…'
    Update-Sauvegarde
}
function Complete-Sauvegarde {
    $script:SauvEnCours = $false
    $r = $null
    try { $r = [IO.File]::ReadAllText($script:SauvJson) | ConvertFrom-Json } catch {}
    Remove-Item -LiteralPath $script:SauvJson -Force -ErrorAction SilentlyContinue
    if ($r -and $r.ok) {
        $script:HP.sauvegardeLe = [string]$r.date; Save-HubPrefs
        $note = if (@($r.avis).Count) { "  ·  $(@($r.avis).Count) fichier(s) non copié(s)" } else { '' }
        Show-Toast ("Sauvegarde vérifiée : {0}  ·  {1:N0} Mo  ·  {2} discussions{3}" -f [IO.Path]::GetFileName($r.fichier), ($r.octets / 1MB), $r.conversations, $note) 'Vert'
    } else { Show-Toast "La sauvegarde a échoué. $(if ($r) { $r.erreur } else { 'Aucun résultat reçu.' })" 'Rouge' }
    Update-Sauvegarde
}
$Ui.BtnSauvegarder.Add_Click({ Start-Sauvegarde })
$Ui.BtnSauvDossier.Add_Click({ [void](Select-DossierSauvegarde) })
$Ui.BtnSauvOuvrir.Add_Click({ Open-Dossier $HP.sauvegarde })
Update-Sauvegarde
