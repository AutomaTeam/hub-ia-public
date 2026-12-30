# Carte « Sauvegarde » de la page Reglages : une archive datee, faite par ..\sauvegarde.py, dans le dossier choisi
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$SauvScript = Join-Path $Ici 'sauvegarde.py'
$script:SauvEnCours = $false; $script:SauvAuto = $false; $script:SauvEssaiA = [datetime]::MinValue
$SauvJours = 7   # la sauvegarde automatique part au bout d'une semaine

function Get-LecteurSauvegarde([string]$chemin) { try { return [IO.Path]::GetPathRoot($chemin).ToUpperInvariant() } catch { return '' } }
function Update-Sauvegarde {
    $d = $HP.sauvegarde
    $quand = $null
    try { if ($HP.sauvegardeLe) { $quand = [datetime]::Parse($HP.sauvegardeLe, [Globalization.CultureInfo]::InvariantCulture) } } catch {}
    $jours = if ($quand) { [int][Math]::Floor(((Get-Date) - $quand).TotalDays) } else { -1 }
    $couleur = 'Jaune'
    $Ui.SauvEtat.Text = if ($script:SauvEnCours) { $couleur = 'Texte'; 'Sauvegarde en cours…' }
        elseif (-not $quand) { 'Aucune sauvegarde pour le moment.' }
        elseif ($jours -gt 14) { "Dernière sauvegarde il y a $jours jours.$(if ($HP.sauvegardeAuto -and $d -and -not (Test-DisqueSauvegarde)) { " Branche le disque $(Get-LecteurSauvegarde $d) : elle se fera toute seule." })" }
        else { $couleur = 'Vert'; "Dernière sauvegarde le $($quand.ToString('dd/MM à HH:mm'))." }
    $Ui.SauvEtat.Foreground = Get-Brosse $Couleurs[$couleur]
    $Ui.SauvDossier.Text = if (-not $d) { 'Choisis un dossier, de préférence sur un disque externe.' }
        elseif ((Get-LecteurSauvegarde $d) -eq (Get-LecteurSauvegarde $HubRoot)) { "$d`nMême disque que le Hub : protège d'une erreur, pas d'une panne du disque." }
        else { $d }
    $Ui.BtnSauvegarder.IsEnabled = -not $script:SauvEnCours
    $Ui.BtnSauvOuvrir.Visibility = if ($d) { 'Visible' } else { 'Collapsed' }
}
function Test-DisqueSauvegarde { $r = Get-LecteurSauvegarde $HP.sauvegarde; return [bool]($r -and (Test-Path -LiteralPath $r)) }
# appele chaque minute : une fois par semaine, dans le dossier choisi, quand Qwen ne travaille pas et que le disque est branche
function Step-SauvegardeAuto([datetime]$maintenant = (Get-Date)) {
    if (-not $HP.sauvegardeAuto -or -not $HP.sauvegarde -or $script:SauvEnCours -or ($maintenant - $script:SauvEssaiA).TotalHours -lt 6) { return }
    $quand = [datetime]::MinValue
    if ($HP.sauvegardeLe) { [void][datetime]::TryParse($HP.sauvegardeLe, [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$quand) }
    if (($maintenant - $quand).TotalDays -lt $SauvJours -or (Test-ChatActif) -or $Sync.Etat.Busy -or -not (Test-DisqueSauvegarde)) { return }
    $script:SauvEssaiA = $maintenant   # apres un echec, nouvel essai 6 h plus tard
    Start-Sauvegarde -Auto
}
function Select-DossierSauvegarde {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Où ranger les sauvegardes du Hub IA ? De préférence sur un disque externe ou un NAS.'
    if ($HP.sauvegarde) { $dlg.SelectedPath = $HP.sauvegarde }
    if ($dlg.ShowDialog() -ne 'OK') { return $false }
    $script:HP.sauvegarde = $dlg.SelectedPath; Save-HubPrefs; Update-Sauvegarde
    return $true
}
function Start-Sauvegarde([switch]$Auto) {
    if ($script:SauvEnCours) { return }
    $script:SauvAuto = [bool]$Auto
    if (-not $HP.sauvegarde -and -not (Select-DossierSauvegarde)) { return }
    $racine = Get-LecteurSauvegarde $HP.sauvegarde
    if ($racine -and -not (Test-Path -LiteralPath $racine)) { Show-Toast "Le disque $racine n'est pas branché." 'Rouge'; return }
    $py = Get-Pythonw
    if ($py) { $py = Join-Path (Split-Path $py) 'python.exe' }
    if (-not $py -or -not (Test-Path -LiteralPath $py)) { Show-Toast 'Python est requis pour la sauvegarde (il est installé avec le Labo).' 'Rouge'; return }
    $script:SauvJson = Join-Path $env:TEMP ("hub-sauvegarde-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $q = { param($x) "'" + ([string]$x).Replace('\', '/').Replace("'", "''") + "'" }
    $cmd = "& $(& $q $py) -B $(& $q $SauvScript) --destination $(& $q $HP.sauvegarde) --sortie $(& $q $script:SauvJson)$(if ($Auto) { ' --auto' }) | Out-Null; exit `$LASTEXITCODE"
    $script:SauvEnCours = $true
    Start-Cache "-EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd)))" { Complete-Sauvegarde } $(if ($Auto) { 'Sauvegarde de la semaine…' } else { 'Sauvegarde du Hub en cours…' })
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
        if ($script:SauvAuto) { Show-Toast "Sauvegarde de la semaine faite, et restaurée à l'essai." 'Vert' }
        else { Show-Toast ("Sauvegarde restaurée à l'essai, tout est là : {0}  ·  {1:N0} Mo  ·  {2} discussions{3}" -f [IO.Path]::GetFileName($r.fichier), ($r.octets / 1MB), $r.conversations, $note) 'Vert' }
    } else { Show-Toast "La sauvegarde a échoué. $(if ($r) { $r.erreur } else { 'Aucun résultat reçu.' })" 'Rouge' }
    Update-Sauvegarde
}
$Ui.BtnSauvegarder.Add_Click({ Start-Sauvegarde })
$Ui.CbSauvAuto.IsChecked = $HP.sauvegardeAuto
$Ui.CbSauvAuto.Add_Click({ $script:HP.sauvegardeAuto = [bool]$Ui.CbSauvAuto.IsChecked; Save-HubPrefs; Update-Sauvegarde })
$Ui.BtnSauvDossier.Add_Click({ [void](Select-DossierSauvegarde) })
$Ui.BtnSauvOuvrir.Add_Click({ Open-Dossier $HP.sauvegarde })
Update-Sauvegarde
