if (-not $ModeTest) { throw 'Test requis' }
# Fenêtre « Libérer la carte graphique » : aucun logiciel fermé, liberer-vram.ps1 n'est pas lancé
$gardeCache = ${function:Start-Cache}; $gardeForcer = ${function:Confirm-ForcerCarte}
$appels = New-Object Collections.ArrayList
function Start-Cache([string]$psArgs, [scriptblock]$fin, [string]$annonce = '') { [void]$appels.Add(@{ a = $psArgs; fin = $fin }) }
function Repond($json) { & $appels[-1].fin $json 0 }
$questions = New-Object Collections.ArrayList; $reponse = @{ v = $false }
function Confirm-ForcerCarte([string]$noms) { [void]$questions.Add($noms); return $reponse.v }
$liste = '{"utilise_mo":7600,"programmes":[{"nom":"blender","titre":"Blender","fenetre":"decor.blend","mo":2150,"fermable":true},{"nom":"msedge","titre":"Microsoft Edge","fenetre":"","mo":420,"fermable":true},{"nom":"dwm","titre":"dwm","fenetre":"","mo":250,"fermable":false},{"nom":"copilotapp","titre":"Copilot","fenetre":"","mo":60,"fermable":true}]}'
try {
    $acces = Get-AccesHub | Where-Object Cible -eq 'liberer-carte'
    if (-not $acces -and $Machine.backend -ne 'cpu') { throw 'Recherche : entrée absente' }
    Show-FenetreCarte
    if ($appels[-1].a -notmatch '-Liste$' -or $script:Carte.Fermer.IsEnabled) { throw 'Ouverture : lecture seule' }
    Show-FenetreCarte
    if ($appels.Count -ne 1) { throw 'Une seule fenêtre à la fois' }
    Repond $liste
    $w = $script:Carte
    if ((@($w.Coches | ForEach-Object { $_.Tag.nom }) -join ',') -ne 'blender,msedge,copilotapp') { throw 'Logiciels proposés' }
    if ((@(Get-ChoixCarte | ForEach-Object nom) -join ',') -ne 'blender,msedge') { throw 'Coches : seulement les gros' }
    if ($w.Restent.Text -notmatch 'affichage de Windows' -or $w.Fermer.Content -ne 'Fermer ces 2 logiciels') { throw 'Textes' }
    if ($env:HUB_CAPTURE_CARTE) {
        $v = $w.Win.Content; $w.Win.Content = $null; $h = New-Object Windows.Controls.Border; $h.Resources = $w.Win.Resources; $h.Background = $w.Win.Background; $h.Child = $v
        [Windows.Documents.TextElement]::SetForeground($h, $w.Win.Foreground); [Windows.Documents.TextElement]::SetFontFamily($h, $w.Win.FontFamily); [Windows.Documents.TextElement]::SetFontSize($h, 14)
        $h.Measure((New-Object Windows.Size 560, 640)); $h.Arrange((New-Object Windows.Rect 0, 0, 560, $h.DesiredSize.Height)); $h.UpdateLayout()
        $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap 1120, ([int]($h.DesiredSize.Height * 2)), 192, 192, ([Windows.Media.PixelFormats]::Pbgra32); $rt.Render($h)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rt)); $fs = [IO.File]::Create($env:HUB_CAPTURE_CARTE); $enc.Save($fs); $fs.Close()
    }
    $w.Coches[1].IsChecked = $false; Update-BoutonCarte
    if ($w.Fermer.Content -ne 'Fermer ce logiciel') { throw 'Bouton : un logiciel' }

    # 1er clic : fermeture douce, jamais forcée
    Close-LogicielsCarte
    if ($appels[-1].a -notmatch '-Fermer "blender" ' -or $appels[-1].a -match 'Forcer') { throw "Fermeture douce : $($appels[-1].a)" }
    if ($questions.Count -or $w.Fermer.IsEnabled) { throw 'Pendant la fermeture' }
    $n = $appels.Count; Close-LogicielsCarte
    if ($appels.Count -ne $n) { throw 'Double clic' }
    Repond '{"avant_mo":7600,"apres_mo":7600,"liberes_mo":0,"fermes":[],"restent":[{"nom":"blender","titre":"Blender"}],"refuses":[]}'
    if (-not $script:Carte -or $w.Fermer.Content -notmatch 'Forcer' -or $w.Info.Text -notmatch 'enregistrer') { throw 'Logiciel encore ouvert' }

    # 2e clic : question à part ; « Non » ne lance rien
    $n = $appels.Count; Close-LogicielsCarte
    if ($questions.Count -ne 1 -or $questions[0] -ne 'Blender' -or $appels.Count -ne $n) { throw 'Refus de forcer' }
    $reponse.v = $true; Close-LogicielsCarte
    if ($appels[-1].a -notmatch '-Fermer "blender" .*-Forcer$') { throw 'Arrêt forcé' }
    Repond '{"avant_mo":7600,"apres_mo":5450,"liberes_mo":2150,"fermes":["Blender"],"restent":[],"refuses":[]}'
    if ($script:Carte) { throw 'La fenêtre doit se fermer' }
    if ($Ui.Toast.Text -notmatch 'Blender.*2[.,]1 Go') { throw "Bilan : $($Ui.Toast.Text)" }

    # fenêtre fermée avant la réponse, sortie illisible, aucun logiciel
    Show-FenetreCarte; $script:Carte.Win.Close(); Repond $liste
    if ($script:Carte) { throw 'Fermeture pendant la lecture' }
    Show-FenetreCarte; Repond 'erreur'
    if (-not $script:Carte.Relire.IsEnabled -or $script:Carte.Fermer.IsEnabled) { throw 'Sortie illisible' }
    Read-Carte; Repond '{"utilise_mo":400,"programmes":[{"nom":"dwm","titre":"dwm","fenetre":"","mo":250,"fermable":false}]}'
    if ($script:Carte.Info.Text -notmatch 'Aucun logiciel' -or $script:Carte.Fermer.IsEnabled) { throw 'Rien à fermer' }
    $script:Carte.Win.Close()
} finally {
    if ($script:Carte) { $script:Carte.Win.Close() }
    ${function:Start-Cache} = $gardeCache; ${function:Confirm-ForcerCarte} = $gardeForcer
}
