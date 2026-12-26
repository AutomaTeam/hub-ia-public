# Commandes locales, sans dépendance au serveur de génération.
function Show-SectionAgents([string]$target) {
    Open-Plis $Ui[$target]
    $pos = $Ui[$target].TransformToAncestor($Ui.Page6.Content).Transform([Windows.Point]::new(0,0))
    $Ui.Page6.ScrollToVerticalOffset([Math]::Max(0.0,$pos.Y-6))
}

function Update-FiltreDisque {
    $filtre = ConvertTo-CleRecherche $Ui.DiskFilter.Text
    $nb = 0
    foreach ($card in $Ui.ModelesPanel.Children) {
        $ok = (-not $filtre -or (ConvertTo-CleRecherche $card.Tag).Contains($filtre))
        if ($ok) { $nb++ }
        $card.Visibility = if ($ok) { 'Visible' } else { 'Collapsed' }
    }
    $Ui.DiskGhost.Visibility = if ($Ui.DiskFilter.Text.Length) { 'Collapsed' } else { 'Visible' }
    $Ui.DiskClear.IsEnabled = [bool]$Ui.DiskFilter.Text.Length
    $Ui.DiskCount.Text = "$nb / $($Ui.ModelesPanel.Children.Count)"
    $Ui.DiskEmpty.Visibility = if ($nb) { 'Collapsed' } else { 'Visible' }
    $Ui.DiskEmpty.Text = if ($filtre) { 'Aucun résultat. Essaie un nom plus court ou efface le filtre.' } else { 'Aucun fichier GGUF détecté. Le catalogue est disponible dans le Labo.' }
}
$Ui.DiskFilter.Add_TextChanged({ Update-FiltreDisque })
$Ui.DiskClear.Add_Click({ $Ui.DiskFilter.Clear(); [void]$Ui.DiskFilter.Focus() })
$Ui.DiskFilter.Add_PreviewKeyDown({ param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'Escape') { $sender.Clear(); $eventArgs.Handled = $true }
})
function Update-FiltreServeur {
    $filtre = ConvertTo-CleRecherche $Ui.ServerFilter.Text
    $nb = 0
    foreach ($item in $Ui.PanModele.Children) {
        if ($item -isnot [Windows.Controls.RadioButton]) { continue }
        $ok = (-not $filtre -or (ConvertTo-CleRecherche $item.Content).Contains($filtre))
        if ($ok) { $nb++ }
        $item.Visibility = if ($ok) { 'Visible' } else { 'Collapsed' }
    }
    $Ui.ServerFilterHint.Text = if (-not $filtre) { 'Filtrer par nom   ·   Choix appliqué au prochain démarrage' } elseif ($nb) { "$nb résultat(s)" } else { 'Aucun modèle correspondant.' }
}
function Set-ChoixServeur([bool]$open) {
    $Ui.ModelPicker.Visibility = if ($open) { 'Visible' } else { 'Collapsed' }
    $Ui.ToggleModels.Content = if ($open) { 'Fermer' } else { 'Changer' }
    $Ui.ServerFilter.Clear()
    if ($open) { Update-FiltreServeur; [void]$Ui.ServerFilter.Focus() }
    else { [void]$Ui.ToggleModels.Focus() }
}
$Ui.ServerFilter.Add_TextChanged({ Update-FiltreServeur })
$Ui.ToggleModels.Add_Click({ Set-ChoixServeur ($Ui.ModelPicker.Visibility -ne 'Visible') })
$Ui.ServerFilter.Add_PreviewKeyDown({ param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'Escape') {
        if ($sender.Text) { $sender.Clear() } else { Set-ChoixServeur $false }
        $eventArgs.Handled=$true
    }
})
$Ui.ServerChoice.Text = if ($Modeles[[string]$P.modele]) { $Modeles[[string]$P.modele].nom } else { 'Aucun modèle sélectionné' }


function Step-PageHub([bool]$back) {
    $keys = @($Pages.Keys | Where-Object { $_ -ne 'freefall' -or $HP.essai })
    $step = if ($back) { -1 } else { 1 }
    $idx = ([array]::IndexOf($keys,$script:PageCourante)+$step+$keys.Count) % $keys.Count
    Select-PageHub $keys[$idx]
}
