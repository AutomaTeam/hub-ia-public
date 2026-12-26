# Recherche dans les messages chargés, uniquement sur demande.
function Clear-RepereChat {
    $c=$script:Chat
    if ($c.Repere) {
        $c.Repere.BorderBrush=$c.BordInitial
        $c.Repere=$null
    }
}
function Set-RechercheFil([bool]$visible) {
    $c=$script:Chat
    Clear-RepereChat
    $c.Ui.CFindBox.Visibility = if ($visible) { 'Visible' } else { 'Collapsed' }
    if ($visible) {
        [void]$c.Ui.CFindInput.Focus()
        $c.Ui.CFindInput.SelectAll()
    } else {
        $c.Ui.CFindInput.Clear()
        [void]$c.Ui.CSaisie.Focus()
    }
}
function Find-DansFil([int]$sens=1) {
    $c=$script:Chat
    $mot=$c.Ui.CFindInput.Text.Trim()
    if (-not $mot) { [void]$c.Ui.CFindInput.Focus(); return }
    $repere=$c.Repere
    Clear-RepereChat
    $hits=New-Object 'Collections.Generic.List[object]'
    foreach ($el in $c.Ui.CFil.Children) {
        if ($el.Tag -isnot [hashtable] -or $null -eq $el.Tag.Recherche) { continue }
        if ($el.Tag.Recherche.ToString().IndexOf($mot,[StringComparison]::CurrentCultureIgnoreCase) -ge 0) { $hits.Add($el) }
    }
    if (-not $hits.Count) { $c.Ui.CFindCount.Text='Aucun résultat';return }
    $index = $hits.IndexOf($repere)
    if ($index -lt 0) { $index = if ($sens -lt 0) { $hits.Count-1 } else { 0 } }
    else { $index = ($index+$sens+$hits.Count)%$hits.Count }
    $c.Ui.CFindCount.Text = "$($index+1) / $($hits.Count)"
    $hit=$hits[$index]
    $c.BordInitial=$hit.BorderBrush
    $c.Repere=$hit
    $hit.BorderBrush=Get-Brosse '#E0B15A'
    $c.ABas=$false
    $c.Ui.CDefil.UpdateLayout()
    $offset=$hit.TransformToAncestor($c.Ui.CDefil.Content).Transform([Windows.Point]::new(0,0)).Y
    $c.Ui.CDefil.ScrollToVerticalOffset([Math]::Max(0.0,$offset-8))
}
function Initialize-LectureChat($w,$ui) {
    foreach ($key in 'CFindBox','CFindInput','CFindCount','CDown','CStarter','CWelcome','CWelcomeNote','CTuto','CTutoVoir','CTutoNon') { $ui[$key]=$w.FindName($key) }
    $w.FindName('CFind').Add_Click({ Set-RechercheFil $true })
    $w.FindName('CFindClose').Add_Click({ Set-RechercheFil $false })
    $w.FindName('CFindNext').Add_Click({ Find-DansFil 1 })
    $w.FindName('CFindPrev').Add_Click({ Find-DansFil -1 })
    $ui.CFindInput.Add_TextChanged({ Clear-RepereChat; $script:Chat.Ui.CFindCount.Text='Entrée' })
    $ui.CFindInput.Add_PreviewKeyDown({ param($sender,$eventArgs)
        if ($eventArgs.Key -eq 'Return') {
            $eventArgs.Handled=$true
            if ([Windows.Input.Keyboard]::Modifiers -eq 'Shift') { Find-DansFil -1 } else { Find-DansFil 1 }
        }
    })
    $ui.CDown.Add_Click({
        $script:Chat.ABas=$true
        $script:Chat.Ui.CDefil.ScrollToEnd()
        [void]$script:Chat.Ui.CSaisie.Focus()
    })
    foreach ($key in 'CPlan','CInspect','CExplain') {
        $w.FindName($key).Add_Click({ param($sender)
            $box=$script:Chat.Ui.CSaisie
            if ($box.IsReadOnly -or -not $box.IsEnabled) { return }
            $box.AppendText($(if ($box.Text.Length) { [Environment]::NewLine } else { '' }) + $sender.Tag)
            $box.CaretIndex=$box.Text.Length
            [void]$box.Focus()
        })
    }
}

