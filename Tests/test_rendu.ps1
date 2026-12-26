if (-not $ModeTest) { throw 'Test requis' }
# Affichage des réponses : tableaux Markdown. Envoi : le nom des photos jointes part avec elles (aucun serveur, aucun Claude Code)
$envois = New-Object Collections.ArrayList
function Send-VersClaude($objet) { [void]$envois.Add($objet); return $true }
function Get-ContexteProjetChat { return $null }
function Get-ReperesCarte { return $null }
function Test-Rendu([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Rendu : $quoi" } }
function Get-Tableaux($doc) { @($doc.Blocks | Where-Object { $_ -is [Windows.Documents.Table] }) }
function Get-TexteElement($e) { (New-Object Windows.Documents.TextRange($e.ContentStart, $e.ContentEnd)).Text.Trim() }
function Get-TexteTableau($t) { (@($t.RowGroups[0].Rows | ForEach-Object { @($_.Cells | ForEach-Object { Get-TexteElement $_ }) -join ' ; ' }) -join ' / ') }
$md = @"
Voici le résumé :

| Papier | Détail | Montant |
|:--|---|--:|
| **Loyer** | ``quittance.docx`` | 690,00 € |
| Électricité | Total TTC, à régler avant la fin du mois prochain au plus tard, par virement ou par chèque | 128,40 € |
| Choix a\|b | ``x | y`` | |

Fin du tableau.

| Oui | Non |
| :-: | --- |
| 1<br>2 | 3 |
"@
$faux = [Diagnostics.Process]::Start((New-Object Diagnostics.ProcessStartInfo 'cmd.exe', '/c pause' -Property @{ UseShellExecute = $false; CreateNoWindow = $true; RedirectStandardInput = $true }))
New-FilChat
try {
    # ---------- tableaux ----------
    $doc = ConvertTo-Document $md; $t = Get-Tableaux $doc
    Test-Rendu ($t.Count -eq 2) "$($t.Count) tableaux au lieu de 2"
    $lu = Get-TexteTableau $t[0]
    Test-Rendu ($lu -eq 'Papier ; Détail ; Montant / Loyer ; quittance.docx ; 690,00 € / Électricité ; Total TTC, à régler avant la fin du mois prochain au plus tard, par virement ou par chèque ; 128,40 € / Choix a|b ; x | y ; ') "cellules : $lu"
    $r = $t[0].RowGroups[0].Rows
    Test-Rendu ($r[1].Cells[2].Blocks.FirstBlock.TextAlignment -eq 'Right' -and $r[1].Cells[0].Blocks.FirstBlock.TextAlignment -eq 'Left' -and $t[1].RowGroups[0].Rows[1].Cells[0].Blocks.FirstBlock.TextAlignment -eq 'Center') 'alignement'
    Test-Rendu ($t[0].Columns[1].Width.IsStar -and $t[0].Columns[0].Width.IsAbsolute -and $t[0].Columns[2].Width.IsAbsolute) 'colonnes courtes à leur taille, la longue prend le reste'
    $tout = Get-TexteElement $doc
    Test-Rendu ($tout -match 'Voici le résumé' -and $tout -match 'Fin du tableau' -and $tout -notmatch '--') 'texte autour'
    # colonnes à leur place une fois affichées, dans une discussion large ou étroite
    foreach ($large in 700, 360) {
        $rt = New-Object Windows.Controls.RichTextBox; $rt.Document = ConvertTo-Document $md; $rt.IsReadOnly = $true; $rt.Background = Get-Brosse '#14171A'; $rt.BorderThickness = 0; $rt.Width = $large; $rt.Padding = '16'
        $rt.Measure([Windows.Size]::new($large, 5000)); $haut = $rt.DesiredSize.Height; $rt.Arrange([Windows.Rect]::new(0, 0, $large, $haut)); $rt.UpdateLayout()
        $x = @((Get-Tableaux $rt.Document)[0].RowGroups[0].Rows[2].Cells | ForEach-Object { $_.ContentStart.GetCharacterRect('Forward').X })
        Test-Rendu ($x[1] -gt $x[0] + 60 -and $x[2] -gt $x[1] + 90 -and $x[2] -lt $large - 60 -and $haut -lt 700) "colonnes à $large : $($x -join ', '), hauteur $haut"
        Save-ImageElement $rt (Join-Path $Test "rendu-tableaux-$large.png")
    }
    # lignes trop courtes ou trop longues : rien n'est perdu
    $lu = Get-TexteTableau (Get-Tableaux (ConvertTo-Document "| a | b |`n|---|---|`n| 1 |`n| 2 | 3 | 4 |"))[0]
    Test-Rendu ($lu -eq 'a ; b / 1 ;  / 2 ; 3 | 4') "lignes inégales : $lu"
    # pas des tableaux : texte gardé tel quel ; dans un bloc de code aussi
    $doc = ConvertTo-Document "| seule ligne`nsuite"; Test-Rendu (-not (Get-Tableaux $doc).Count -and (Get-TexteElement $doc) -match '\| seule ligne') 'barre isolée'
    $doc = ConvertTo-Document ("``````text`n| a | b |`n|---|---|`n``````"); Test-Rendu (-not (Get-Tableaux $doc).Count -and (Get-TexteElement $doc) -match '\|---\|---\|') 'tableau dans un bloc de code'
    # réponse qui arrive lettre par lettre : même résultat qu'affichée d'un coup, et le tableau se forme pendant l'écriture
    $e = [QwenUi.Natif]::NouveauDocument(); $sb = New-Object Text.StringBuilder; $vu = 0
    foreach ($ch in $md.Replace("`r", '').ToCharArray()) { [void]$sb.Append($ch); [QwenUi.Natif]::Completer($e, $sb); $vu = [Math]::Max($vu, (Get-Tableaux $e.Document).Count) }
    Test-Rendu ($vu -eq 2 -and (Get-TexteElement $e.Document) -eq (Get-TexteElement (ConvertTo-Document $md))) 'écriture en direct'
    $gros = "| n | valeur |`n|---|---|`n" + ((1..400 | ForEach-Object { "| $_ | ligne numéro $_ |" }) -join "`n"); $m = Measure-Command { [void](ConvertTo-Document $gros) }
    Test-Rendu ($m.TotalMilliseconds -lt 1500) "400 lignes en $([int]$m.TotalMilliseconds) ms"

    # ---------- photos jointes ----------
    $c = $script:Chat; $c.Dossier = $Test; $c.Proc = $faux
    $c.Desc = [pscustomobject]@{ vision = $true; tools = $true; codeMode = $false; env = [pscustomobject]@{}; contexte = 131072; permissions = 'manual'; modele = 'Essai' }
    $photo = Join-Path $Test 'façade du café.png'; $points = [Windows.Media.Imaging.BitmapSource]::Create(2, 2, 96, 96, [Windows.Media.PixelFormats]::Bgra32, $null, [byte[]]::new(16), 8)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($points)); $fs = [IO.File]::Create($photo); $enc.Save($fs); $fs.Close()
    function Add-PhotoEssai { $b = New-Object Windows.Media.Imaging.BitmapImage; $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.UriSource = New-Object Uri($photo); $b.EndInit(); Add-ImageChat $b }
    Add-ImageChat $points; Add-PhotoEssai
    $c.Ui.CSaisie.Text = 'Quel est le nom de la photo ?'; Send-MessageChat
    $m = @($envois[-1].message.content); $bloc = [string]@($m | Where-Object { $_.type -eq 'text' -and $_.text -like '<hub-images>*' })[0].text
    Test-Rendu (@($m | Where-Object { $_.type -eq 'image' }).Count -eq 2 -and $bloc -match '1\. \(pasted screenshot' -and $bloc.Contains("2. $photo")) "noms envoyés : $bloc"
    # discussion rouverte : le bloc technique ne se voit pas
    $h = @(Get-ElementsHistorique ([pscustomobject]@{ type = 'user'; message = [pscustomobject]@{ content = @($m | ForEach-Object { [pscustomobject]$_ }) } }))
    Test-Rendu ($h[0][1] -eq 'Quel est le nom de la photo ?') "historique : $($h[0][1])"
    # une capture collée seule : aucun nom à donner, aucun bloc
    $c.Occupe = $false; Add-ImageChat $points; $c.Ui.CSaisie.Text = 'Et ça ?'; Send-MessageChat
    Test-Rendu ($envois.Count -eq 2 -and -not @($envois[-1].message.content | Where-Object { $_.text -like '<hub-images>*' }).Count) 'capture collée seule'
} finally {
    Set-ChatOccupe $false; Clear-ImagesChat; $script:Chat.Ui.CSaisie.Clear()
    $faux.StandardInput.Close(); if (-not $faux.WaitForExit(3000)) { $faux.Kill() }
    $script:Chat.Proc = $null; $script:Chat.Desc = $null
}
