# Discussion : images jointes et export en Markdown
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
# ---------- images jointes (Ctrl+V, glisser une image) ----------
# La session ouverte peut utiliser un autre modèle que celui choisi pour la prochaine.
function Get-CapacitesChat {
    $c = $script:Chat
    if ($c.Desc -and $c.Proc -and -not $c.Proc.HasExited) { return $c.Desc }
    return Get-CapacitesChoisies
}
function Test-ModeleImages {
    if ((Get-CapacitesChat).vision) { return $true }
    [void](Add-Note 'Vision inactive pour cette conversation. Vérifie « Vision et outils » dans le Hub et ouvre une nouvelle session pour appliquer les changements.' '#Ambre')
    return $false
}
# image reduite a 1568 px au plus (cote le plus long), en PNG base64, et miniature dans la bande au-dessus de la saisie
# le nom du fichier part avec l'image (Get-BlocImages) : sinon Qwen en invente un
function Add-ImageChat($src, [string]$chemin = '') {
    $c = $script:Chat
    if (-not (Test-ModeleImages)) { return }
    if (@($c.Images).Count -ge 6) { [void](Add-Note '6 images au plus par message.' '#Ambre'); return }
    $max = [Math]::Max($src.PixelWidth, $src.PixelHeight)
    $bmp = if ($max -gt 1568) { New-Object Windows.Media.Imaging.TransformedBitmap($src, (New-Object Windows.Media.ScaleTransform((1568 / $max), (1568 / $max)))) } else { $src }
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms)
    $gel = $bmp.Clone(); $gel.Freeze()
    if (-not $chemin -and $src -is [Windows.Media.Imaging.BitmapImage] -and $src.UriSource -and $src.UriSource.IsFile) { $chemin = $src.UriSource.LocalPath }
    $im = @{ b64 = [Convert]::ToBase64String($ms.ToArray()); bmp = $gel; chemin = $chemin }
    $c.Images = @($c.Images) + @($im)
    Update-RailChat
    # miniature avec une croix pour la retirer
    $g = New-Object Windows.Controls.Grid; $g.Margin = '0,0,8,4'
    $b = New-Object Windows.Controls.Border; $b.CornerRadius = 8; $b.BorderBrush = Get-Brosse '#Bord'; $b.BorderThickness = 1; $b.ClipToBounds = $true
    $i = New-Object Windows.Controls.Image; $i.Source = $gel; $i.Height = 64; $i.MaxWidth = 140; $b.Child = $i
    if ($chemin) { $b.ToolTip = [IO.Path]::GetFileName($chemin) }
    $x = New-Object Windows.Controls.Button; $x.Style = $c.Vue.FindResource('BtnDanger'); $x.Content = '✕'; $x.Padding = '5,0'; $x.Margin = '0'; $x.FontSize = 10
    $x.HorizontalAlignment = 'Right'; $x.VerticalAlignment = 'Top'; $x.ToolTip = 'Retirer cette image'; $x.Tag = @($im, $g)
    $x.Add_Click({ param($s) $script:Chat.Images = @($script:Chat.Images | Where-Object { $_ -ne $s.Tag[0] }); $script:Chat.Ui.CImages.Children.Remove($s.Tag[1]); Update-RailChat; Update-BandeJointe })
    [void]$g.Children.Add($b); [void]$g.Children.Add($x)
    [void]$c.Ui.CImages.Children.Add($g); $c.Ui.CImages.Visibility = 'Visible'
}
# Ctrl+V : une image (capture d'ecran) ou des fichiers copies ; $false = collage normal du texte
function Add-ImagePressePapiers {
    try {
        if ([Windows.Clipboard]::ContainsImage()) { Add-ImageChat ([Windows.Clipboard]::GetImage()); return $true }
        if ([Windows.Clipboard]::ContainsFileDropList()) {
            Add-FichiersChat @([Windows.Clipboard]::GetFileDropList())
            return $true
        }
    } catch { Add-Erreur "Collage impossible : $($_.Exception.Message)" ; return $true }
    return $false
}
function Get-BlocImages($images) {
    if (-not @($images | Where-Object { $_.chemin }).Count) { return }   # captures collées : pas de nom à donner
    $n = 0
    return "<hub-images>The attached images are, in order:`n" + (($images | ForEach-Object { $n++; "$n. $(if ($_.chemin) { $_.chemin } else { '(pasted screenshot, no file name)' })" }) -join "`n") + "`n</hub-images>"
}
function Clear-ImagesChat { $c = $script:Chat; $c.Images = @(); $c.Fichiers = @(); $c.Ui.CImages.Children.Clear(); $c.Ui.CImages.Visibility = 'Collapsed' }

# ---------- export de la conversation en Markdown (fichier .jsonl de Claude Code, du debut a la fin) ----------
function ConvertTo-MarkdownConversation([string]$fic, [string]$titre) {
    $sb = New-Object Text.StringBuilder
    $c = $script:Chat
    [void]$sb.AppendLine("# $titre").AppendLine()
    [void]$sb.AppendLine("*Projet : $($c.Dossier)  ·  exporté le $((Get-Date).ToString('dd/MM/yyyy à HH:mm'))  ·  Qwen local (Claude Code)*").AppendLine()
    $qui = ''
    foreach ($l in [IO.File]::ReadLines($fic, [Text.Encoding]::UTF8)) {
        if ($l -match '"subtype":"compact_boundary"') { [void]$sb.AppendLine().AppendLine('> *— conversation compactée : Qwen n''a gardé qu''un résumé de ce qui précède —*').AppendLine(); continue }
        if ($l -notmatch '"type":"(user|assistant)"') { continue }
        try { $o = $l | ConvertFrom-Json } catch { continue }
        if ($o.isMeta -or $o.isSidechain -or $o.isCompactSummary) { continue }
        $quand = try { ([datetime]$o.timestamp).ToLocalTime().ToString('dd/MM HH:mm') } catch { '' }
        $contenu = $o.message.content
        if ($o.type -eq 'user') {
            $morceaux = @()
            if ($contenu -is [string]) { if (-not $contenu.TrimStart().StartsWith('<')) { $morceaux += $contenu } }
            else {
                foreach ($x in @($contenu)) {
                    if ($x.type -eq 'text' -and $x.text -and -not ([string]$x.text).TrimStart().StartsWith('<')) { $morceaux += [string]$x.text }
                    elseif ($x.type -eq 'text') { foreach ($n in @(Get-NomsFichiers $x)) { $morceaux += "*[fichier joint : $n]*" } }
                    elseif ($x.type -eq 'image') { $morceaux += '*[image jointe]*' }
                }
            }
            if ($morceaux.Count) { [void]$sb.AppendLine().AppendLine('---').AppendLine().AppendLine("### Toi  ·  $quand").AppendLine().AppendLine(($morceaux -join "`n`n")); $qui = 'toi' }
        } else {
            foreach ($x in @($contenu)) {
                if ($qui -ne 'qwen' -and ($x.type -eq 'text' -or $x.type -eq 'tool_use')) { [void]$sb.AppendLine().AppendLine("### Qwen  ·  $quand").AppendLine(); $qui = 'qwen' }
                if ($x.type -eq 'text' -and ([string]$x.text).Trim()) { [void]$sb.AppendLine(([string]$x.text).Trim()).AppendLine() }
                elseif ($x.type -eq 'tool_use') {
                    $nom = if ($NomsOutils.ContainsKey([string]$x.name)) { $NomsOutils[[string]$x.name] } else { [string]$x.name }
                    $res = (Get-ResumeOutil ([string]$x.name) $x.input).Replace([string][char]96, "'")
                    [void]$sb.AppendLine("- *$nom* : " + [char]96 + $res + [char]96)
                }
            }
        }
    }
    return $sb.ToString()
}
function Export-ConversationChat {
    $c = $script:Chat
    if (-not $c.SessionId) { [void](Add-Note 'Rien à exporter : la conversation n''a pas encore commencé.' '#Ambre'); return }
    $fic = Join-Path $QwenConfigDir ("projects\{0}\{1}.jsonl" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'), $c.SessionId)
    if (-not (Test-Path -LiteralPath $fic)) { [void](Add-Note 'Fichier de la conversation introuvable.' '#Ambre'); return }
    $titre = $c.Ui.CTitre.Text
    $nom = (($titre -replace '[\\/:*?"<>|]', ' ') -replace '\s+', ' ').Trim(); if ($nom.Length -gt 60) { $nom = $nom.Substring(0, 60).Trim() }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Exporter la conversation'; $dlg.Filter = 'Markdown (*.md)|*.md|Texte (*.txt)|*.txt'
    $dlg.FileName = "Conversation - $nom - $((Get-Date).ToString('yyyy-MM-dd')).md"
    $dlg.InitialDirectory = $c.Dossier
    if (-not $dlg.ShowDialog($script:Win)) { return }
    try {
        [IO.File]::WriteAllText($dlg.FileName, (ConvertTo-MarkdownConversation $fic $titre), (New-Object Text.UTF8Encoding($false)))
        [void](Add-Note "Conversation exportée : $($dlg.FileName)" '#Menthe')
    } catch { Add-Erreur "Export impossible : $($_.Exception.Message)" }
}
