$Ui.BtnGithubHub.Add_Click({ Start-Process 'https://github.com/AutomaTeam/hub-ia-public/releases/latest' })
$Ui.BtnMajHub.Add_Click({
    if ($ModeTest -or !$Ui.BtnMajHub.IsEnabled) { return }
    $Ui.BtnMajHub.IsEnabled=$false
    $Ui.BtnMajHub.Content='Mise à jour…'
    try {
        $f=Join-Path $Ici 'maj-hub.ps1'
        Start-Cache ('-File "'+$f+'" -Action Installer') {
            param($texte,$statut)
            $Ui.BtnMajHub.IsEnabled=$true
            $Ui.BtnMajHub.Content='Mettre à jour le Hub'
            if ($texte -eq 'OK'){Show-Toast 'Le Hub est à jour.' 'Vert';return}
            if ($statut -or $texte -notlike 'Hub * installé.*'){
                Show-Texte 'Échec de la mise à jour' $texte
                return
            }
            Show-Texte 'Hub mis à jour' $texte
        } 'Vérification et mise à jour depuis GitHub…'
    } catch {
        $Ui.BtnMajHub.IsEnabled=$true
        $Ui.BtnMajHub.Content='Mettre à jour le Hub'
        Show-Texte 'Échec de la mise à jour' $_.Exception.Message
    }
})
