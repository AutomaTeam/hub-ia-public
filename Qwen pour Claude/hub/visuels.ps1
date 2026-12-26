# Images de la conversation. Les aperçus ne chargent ni URL ni chemin donné par le modèle.
function Get-SourcesChat($blocs) {
    $n = 0
    foreach ($x in @($blocs)) {
        if ($x.type -ne 'image') { continue }
        $data = if ($x.source) { $x.source.data } else { $x.data }
        if ($data -is [string] -and $data.Length -gt 0 -and $data.Length -le 8388608) {
            @{ b64 = $data }
            if ((++$n) -ge 6) { break }
        }
    }
}

function Read-BitmapChat($im, [bool]$mini = $false) {
    if ($im.bmp -and -not $mini) { return $im.bmp }
    $ms = [IO.MemoryStream]::new([Convert]::FromBase64String($im.b64), $false)
    try {
        $frame = [Windows.Media.Imaging.BitmapDecoder]::Create($ms, 'IgnoreColorProfile', 'OnDemand').Frames[0]
        if (([long]$frame.PixelWidth * $frame.PixelHeight) -gt 24000000) { throw 'Taille excessive' }
        $ms.Position = 0
        $b = New-Object Windows.Media.Imaging.BitmapImage
        $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.StreamSource = $ms
        if ($mini -and [Math]::Max($frame.PixelWidth, $frame.PixelHeight) -gt 640) {
            if ($frame.PixelWidth -gt $frame.PixelHeight) { $b.DecodePixelWidth = 640 } else { $b.DecodePixelHeight = 640 }
        }
        $b.EndInit(); $b.Freeze()
        return $b
    } finally { $ms.Dispose() }
}

function Show-VisuelChat($im) {
    try { $bmp = Read-BitmapChat $im } catch { Add-Erreur 'Impossible de décoder cette image.'; return }
    $dlg = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="Aperçu" Background="#0F1214" WindowStartupLocation="CenterOwner" MinWidth="475" MinHeight="280">
 <DockPanel>
  <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Background="#16191C">
   <Button x:Name="Zoom" Content="100 %"/><Button x:Name="Copier" Content="Copier"/>
   <Button x:Name="Joindre" Content="Joindre"/><Button x:Name="Sauver" Content="Enregistrer…"/>
  </StackPanel>
  <ScrollViewer x:Name="Zone" HorizontalScrollBarVisibility="Disabled" VerticalScrollBarVisibility="Disabled">
    <Image x:Name="Apercu" Stretch="Uniform" Margin="8"/>
  </ScrollViewer>
 </DockPanel>
</Window>
'@)
    $dlg.Owner = $script:Win
    $dlg.Width = [Math]::Min(1150, [Windows.SystemParameters]::WorkArea.Width * 0.9)
    $dlg.Height = [Math]::Min(860, [Windows.SystemParameters]::WorkArea.Height * 0.9)
    $dlg.Title = "Aperçu   ·   $($bmp.PixelWidth) × $($bmp.PixelHeight) px"
    $dlg.FindName('Apercu').Source = $bmp
    foreach ($n in 'Zoom','Copier','Joindre','Sauver') {
        $bt = $dlg.FindName($n); $bt.Style = $script:Chat.Vue.FindResource('Btn'); $bt.Margin = '6,8,2,8'; $bt.Tag = $dlg
    }
    $dlg.FindName('Zoom').Add_Click({
        param($s)
        $zone = $s.Tag.FindName('Zone'); $pic = $s.Tag.FindName('Apercu')
        if ($s.Content -eq '100 %') {
            $s.Content = 'Adapter'; $zone.HorizontalScrollBarVisibility = 'Auto'; $zone.VerticalScrollBarVisibility = 'Auto'
            $pic.Width = $pic.Source.PixelWidth; $pic.Height = $pic.Source.PixelHeight
        } else {
            $s.Content = '100 %'; $zone.HorizontalScrollBarVisibility = 'Disabled'; $zone.VerticalScrollBarVisibility = 'Disabled'
            $pic.Width = [double]::NaN; $pic.Height = [double]::NaN
        }
    })
    $dlg.FindName('Copier').Add_Click({
        param($s)
        try { [Windows.Clipboard]::SetImage($s.Tag.FindName('Apercu').Source); $s.Content = 'Copiée' }
        catch { $s.Content = 'Réessayer' }
    })
    $dlg.FindName('Joindre').Add_Click({ param($s) Add-ImageChat $s.Tag.FindName('Apercu').Source; $s.Tag.Close() })
    $dlg.FindName('Sauver').Add_Click({
        param($s)
        $fd = New-Object Microsoft.Win32.SaveFileDialog
        $fd.Filter = 'Image PNG|*.png'; $fd.FileName = 'Capture-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.png'
        if ($fd.ShowDialog($s.Tag)) {
            try {
                $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
                $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($s.Tag.FindName('Apercu').Source))
                $file = [IO.File]::Create($fd.FileName)
                try { $enc.Save($file) } finally { $file.Dispose() }
                $s.Content = 'Enregistrée'
            } catch { $s.Content = 'Réessayer' }
        }
    })
    $dlg.Add_KeyDown({ param($s,$e) if ($e.Key -eq 'Escape') { $s.Close() } })
    [void]$dlg.ShowDialog()
}

function New-VisuelChat($im, [int]$largeur = 448) {
    try { $thumb = Read-BitmapChat $im $true } catch {
        $t = New-Object Windows.Controls.TextBlock; $t.Foreground = Get-Brosse '#6FD6BB'; $t.Text = 'Aperçu indisponible'; return $t
    }
    $button = New-Object Windows.Controls.Button
    $button.Style = $script:Chat.Vue.FindResource('Btn')
    $button.HorizontalAlignment = 'Left'; $button.Margin = '0,5,6,5'; $button.Padding = 2
    $button.ToolTip = 'Agrandir, copier ou enregistrer'; $button.Tag = @{ b64 = $im.b64 }
    $i = New-Object Windows.Controls.Image; $i.Source = $thumb; $i.MaxWidth = $largeur; $i.MaxHeight = [int]($largeur * 0.62)
    $button.Content = $i; $button.Add_Click({ param($s) Show-VisuelChat $s.Tag })
    return $button
}

function Add-VisuelsOutil($outil, $images) {
    foreach ($im in @($images)) {
        if ($im) { [void]$outil.el.Child.Children.Add((New-VisuelChat $im)) }
    }
}

function Select-ImagesChat {
    if (-not (Test-ModeleImages)) { return }
    $fd = New-Object Microsoft.Win32.OpenFileDialog
    $fd.Filter = 'Images|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.webp'; $fd.Multiselect = $true
    if ($fd.ShowDialog($script:Win)) {
        foreach ($f in $fd.FileNames) {
            if ($script:Chat.Images.Count -ge 6) { [void](Add-Note '6 images au plus par message.' '#E0B15A'); break }
            try {
                $b = New-Object Windows.Media.Imaging.BitmapImage
                $b.BeginInit(); $b.CacheOption = 'OnLoad'; $b.UriSource = [uri]$f; $b.EndInit()
                Add-ImageChat $b
            } catch { Add-Erreur "Image illisible : $([IO.Path]::GetFileName($f))" }
        }
    }
}
