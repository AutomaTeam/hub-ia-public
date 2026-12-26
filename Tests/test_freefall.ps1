if (!$ModeTest) { throw 'Test requis' }
function Wait-FFPreview {
    for ($i=0;$i -lt 100 -and $script:FFJob.Mode -eq 'plan';$i++) { Start-Sleep -Milliseconds 40; Update-Freefall }
    if ($script:FFJob.Mode -ne 'review' -or $Ui.FFApply.Visibility -ne 'Visible') {
        throw "Aperçu $($Ui.FFTitle.Text) $($Ui.FFDetail.Text)"
    }
}
Set-FonctionsEssai $true
Select-PageHub 'freefall'
if ($Ui.FFGpu.IsChecked -or $Ui.FFEngine.Text -notmatch 'CPU direct') { throw 'Freefall doit démarrer sur CPU' }
& {
    . (Join-Path $HubDir 'charge.ps1')
    $mesure = @{}
    Set-MesureNvidia $mesure '7839, 8192, 12, 42, 186'
    if ($mesure.VramFree -ne 186 -or (Get-FFRepli $mesure $false) -notmatch 'insuffisante') {throw 'Réservation NVIDIA ignorée'}
    foreach ($val in '0','191','192','300') {
        Set-MesureNvidia $mesure "7839, 8192, 12, 42, $val"
        if ($null -eq $mesure.VramFree -or $mesure.VramFree -ne [int]$val) {throw "Lecture $val"}
        if ([bool](Get-FFRepli $mesure $false) -ne ([int]$val -lt 192)) {throw "Seuil $val"}
    }
    if ((Get-FFRepli $mesure $true) -notmatch 'prioritaire') {throw 'Priorité'}
    $mesure.VramStamp=[datetime]::UtcNow.AddSeconds(-10)
    if ((Get-FFRepli $mesure $false) -notmatch 'inconnue') {throw 'Ancienne mesure'}
    foreach ($val in 'N/A','','-1','9000') {
        Set-MesureNvidia $mesure "7839, 8192, 12, 42, $val"
        if ($null -ne $mesure.VramFree -or !(Get-FFRepli $mesure $false)) {throw "Mesure invalide $val"}
    }
}
$Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
Set-FFWindows @([PSCustomObject]@{app='Bloc-notes';title='Sans titre'},[PSCustomObject]@{app='Explorateur';title='Documents'})
$sample=$Ui.FFSamples.Children[1].Children[0]
$sample.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent,$sample))
if ($Ui.FFText.Text -ne 'Ouvre le Bloc-notes') { throw 'Exemple' }
Start-Freefall 'plan'
Wait-FFPreview
if ($Ui.FFStep.Text -notmatch 'COMMANDE DIRECTE') {throw 'CPU direct attendu'}
if ($Ui.FFTitle.Text -ne 'Ouvrir Bloc-notes') { throw 'Aperçu en français' }
$Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
Save-ImageElement $Win.Content (Join-Path $Test 'freefall.png')
$Ui.FFText.Text='Monte le son'
if ($script:FFJob -or $script:FFTimer.IsEnabled) { throw 'Annulation texte' }
Start-Freefall 'plan'
Wait-FFPreview
$Ui.FFWindows.SelectedIndex=1
if ($script:FFJob -or $script:FFTimer.IsEnabled) { throw 'Annulation cible' }
$Ui.FFText.Text='Ouvre les agents'
$Ui.FFGpu.IsChecked=$true
$Ui.FFGpu.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent,$Ui.FFGpu))
Update-FFMoteur @{VramFree=186;VramStamp=[datetime]::UtcNow}
if ($Ui.FFEngine.Text -notmatch 'CPU.*186 Mio') {throw 'Affichage VRAM faible'}
Update-FFMoteur @{VramFree=192;VramStamp=[datetime]::UtcNow}
if ($Ui.FFEngine.Text -notmatch 'GPU max') { throw 'Option GPU' }
Start-Freefall 'plan'
Wait-FFPreview
if ($Ui.FFStep.Text -notmatch 'prioritaire') { throw 'Priorité Qwen' }
$script:FFJob.End=[datetime]::UtcNow.AddSeconds(-1)
Update-Freefall
if ($script:FFJob -or $script:FFTimer.IsEnabled) { throw 'Expiration' }
Start-Freefall 'plan'
Wait-FFPreview
Select-PageHub 'claude'
if ($script:FFJob -or $script:FFTimer.IsEnabled) { throw 'Annulation navigation' }

