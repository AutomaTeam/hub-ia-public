# Hub d'essai (qwen-lanceur.ps1 -Test <dossier> [-TestScript <fichier.ps1>]) : tourne a cote du vrai hub, fenetre hors
# ecran, sans icone ni action automatique (ni arret / relance du serveur, ni Labo, ni fichiers d'echange du vrai hub).
# Il lance le script d'essai, enregistre une image PNG de chaque onglet dans le dossier, puis se ferme.
# (charge par qwen-lanceur.ps1, dans son etendue)
$script:EssaiEtape = 0
function Show-HubEssai {
    New-Item -ItemType Directory -Force $Test | Out-Null
    $Tray.Visible = $false
    $Win.Title = 'HUB IA (essai)'
    $Win.WindowStartupLocation = 'Manual'; $Win.Left = -4000; $Win.Top = 40; $Win.ShowActivated = $false; $Win.ShowInTaskbar = $false
    $Win.Show()
}
function Save-ImageElement($el, [string]$fichier) {
    $el.UpdateLayout()
    $w = [int][Math]::Ceiling($el.ActualWidth); $h = [int][Math]::Ceiling($el.ActualHeight)
    if ($w -lt 2 -or $h -lt 2) { return }
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $fond = New-Object Windows.Media.DrawingVisual
    $dc = $fond.RenderOpen(); $dc.DrawRectangle((Get-Brosse '#0F1214'), $null, (New-Object Windows.Rect(0, 0, $w, $h))); $dc.Close()
    $rtb.Render($fond); $rtb.Render($el)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($fichier); $enc.Save($fs); $fs.Close()
}
# images d'une page entiere : le contenu du ScrollViewer, pas seulement la partie visible
function Save-ImagePage([string]$cle, [string]$fichier) {
    Select-PageHub $cle
    $page = $Pages[$cle][1]
    if ($cle -in 'projects','suivi','labo') { $page = $Ui.LabApercu }
    $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle')
    Save-ImageElement $page.Content $fichier
}
function Step-Test {
    $script:EssaiEtape++
    try {
        if ($script:EssaiEtape -eq 3 -and $TestScript) { . $TestScript }
        if ($script:EssaiEtape -eq 6) {
            Set-FonctionsEssai $true
            foreach ($k in @($Pages.Keys)) { Save-ImagePage $k (Join-Path $Test "onglet-$k.png") }
            Save-ImageElement $Win.Content (Join-Path $Test 'fenetre.png')
            $NavRb['claude'].IsChecked = $true
        }
        if ($script:EssaiEtape -ge 7 -and -not ($script:EssaiAttendre -and (& $script:EssaiAttendre))) {
            [IO.File]::WriteAllText((Join-Path $Test 'fini.txt'), (Get-Date -Format s))
            $script:Quitter = $true; Exit-Hub
        }
    } catch {
        Add-Content (Join-Path $Test 'erreurs.txt') "$(Get-Date -Format s) $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        $script:Quitter = $true; Exit-Hub
    }
}
