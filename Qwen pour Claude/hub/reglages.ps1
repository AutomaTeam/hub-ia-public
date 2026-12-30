# Reglages : boutons a choix (modele, contexte, reflexion, permissions, arret auto)
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- reglages : boutons a choix ----------
$Seg = $Win.FindResource('Seg'); $StyleLigne = $Win.FindResource('Ligne')
# l'action est branchee apres le choix initial (Checked partirait avant que Update-Reglages existe)
$script:AttenteChoix = @()
function New-Choix($panneau, $groupe, $cle, $texte, $action) {
    $rb = New-Object Windows.Controls.RadioButton
    $rb.Style = $Seg; $rb.GroupName = $groupe; $rb.Content = $texte; $rb.Tag = $cle
    $script:AttenteChoix += , @($rb, $action)
    [void]$panneau.Children.Add($rb)
    return $rb
}
$P = Read-Prefs
$RbModele = @{}; $RbCtx = @{}; $RbRef = @{}; $RbPerm = @{}
$ActionModele = { param($s) $script:P.modele = [string]$s.Tag; Save-Prefs; Update-Reglages }
foreach ($k in $Modeles.Keys) { $RbModele[$k] = New-Choix $Ui.PanModele 'modele' $k $Modeles[$k].nom $ActionModele }
function Add-ChoixModeles {
    foreach ($k in @(Update-ListeModeles)) {
        $rb = New-Object Windows.Controls.RadioButton
        $rb.Style = $Seg; $rb.GroupName = 'modele'; $rb.Content = $Modeles[$k].nom; $rb.Tag = $k
        $rb.Add_Checked($ActionModele)
        [void]$Ui.PanModele.Children.Add($rb)
        $script:RbModele[$k] = $rb
    }
}
# « Utiliser pour Claude Code » dans le Labo LLM : il a ecrit lanceur.json et ce fichier ; on suit pour ne pas l'ecraser
function Watch-DemandeModele {
    if (-not (Test-Path -LiteralPath $DemandeModeleFile)) { return }
    $k = ''
    try { $k = ([IO.File]::ReadAllText($DemandeModeleFile)).Trim() } catch { return }
    Remove-Item -LiteralPath $DemandeModeleFile -Force -ErrorAction SilentlyContinue
    if (-not $RbModele.ContainsKey($k)) { Add-ChoixModeles }
    if (-not $RbModele.ContainsKey($k)) { return }
    $RbModele[$k].IsChecked = $true
    $script:P.modele = $k; Save-Prefs; Update-Reglages; Update-Modeles
    if ($script:TxtSansModele) { $Ui.PanModele.Children.Remove($script:TxtSansModele); $script:TxtSansModele = $null }
    Show-Toast "Modèle choisi : $($Modeles[$k].nom). Il sera chargé au prochain démarrage du serveur." 'Vert'
}
foreach ($k in $Contextes.Keys) { $RbCtx[$k] = New-Choix $Ui.PanContexte 'ctx' $k $Contextes[$k].court { param($s) $script:P.contexte = [int]$s.Tag; Save-Prefs; Update-Reglages } }
foreach ($k in $Reflexions.Keys) { $RbRef[$k] = New-Choix $Ui.PanReflexion 'ref' $k $Reflexions[$k] { param($s) $script:P.reflexion = [int]$s.Tag; Save-Prefs; Update-Reglages } }
foreach ($k in $Permissions.Keys) { $RbPerm[$k] = New-Choix $Ui.PanPerm 'perm' $k $Permissions[$k].court { param($s) $script:P.permissions = [string]$s.Tag; Save-Prefs; Update-Reglages } }
$RbArret = @{}
foreach ($k in @(0, 30, 60, 120)) {
    $RbArret[$k] = New-Choix $Ui.PanArret 'arret' $k $(@{ 0 = 'Jamais'; 30 = '30 min'; 60 = '1 h'; 120 = '2 h' }[$k]) { param($s) $script:HP.arretAuto = [int]$s.Tag; Save-HubPrefs; $script:InactifDepuis = $null }
}
if (-not $RbArret.ContainsKey($HP.arretAuto)) { $HP.arretAuto = 0 }
$RbArret[$HP.arretAuto].IsChecked = $true
if ($RbModele.ContainsKey([string]$P.modele)) { $RbModele[[string]$P.modele].IsChecked = $true }
else {
    $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse $Couleurs.Jaune; $t.Margin = '0,4,0,0'
    $t.Text = 'Aucun modèle installé : Réglages, « Ajouter… ».'
    $script:TxtSansModele = $t
    [void]$Ui.PanModele.Children.Add($t)
}
$RbCtx[[string]$P.contexte].IsChecked = $true
$RbRef[[string]$P.reflexion].IsChecked = $true
$RbPerm[[string]$P.permissions].IsChecked = $true
foreach ($a in $script:AttenteChoix) { $a[0].Add_Checked($a[1]) }
$Ui.CbWeb.IsChecked = $P.web; $Ui.CbSons.IsChecked = $P.sons
$Ui.CbWeb.Add_Click({ $script:P.web = [bool]$Ui.CbWeb.IsChecked; Save-Prefs; Update-ChoixChat })
$Ui.CbSons.Add_Click({ $script:P.sons = [bool]$Ui.CbSons.IsChecked; Save-Prefs })

function Get-CapacitesChoisies {
    $m = $Modeles[[string]$P.modele]
    $chemin = if ($m) { Join-Path $ModelesDir "$($m.dossier)\$($m.fichier)" } else { '' }
    return Get-CapacitesModele $chemin
}

function Update-CapacitesChoisies {
    $cap = Get-CapacitesChoisies
    $script:CapacitesChoisies = $cap
    $m = $Modeles[[string]$P.modele]
    $Ui.CodeModeEtat.Visibility = $(if ($m -and $cap.codeMode -and $cap.tools -and -not $cap.erreur) { 'Visible' } else { 'Collapsed' })
    $Ui.CapacitesChoisies.Text = if (-not $m) { 'Aucun modèle choisi' }
        elseif ($cap.erreur) { 'Préférences illisibles. Vision et outils désactivés.' }
        else { "$($m.nom)  ·  Vision $(if ($cap.vision) { 'active' } else { 'inactive' })  ·  Outils $(if ($cap.tools) { 'actifs' } else { 'inactifs' })" }
    # Ne pas écraser le choix Web du projet quand les outils sont coupés.
    $Ui.CbWeb.IsChecked = $cap.tools -and $P.web
    $Ui.CbWeb.IsEnabled = $cap.tools
    $Ui.CbWeb.Opacity = $(if ($cap.tools) { 1 } else { 0.6 })
    $Ui.CbWeb.ToolTip = $(if (-not $cap.tools) { 'Active les outils du modèle dans le Labo pour utiliser WebFetch.' })
}
function Update-Reglages {
    $Ui.ServerChoice.Text = if ($Modeles[[string]$P.modele]) { $Modeles[[string]$P.modele].nom } else { 'Aucun modèle sélectionné' }
    Update-CapacitesChoisies
    $note = ''
    if ($Modeles[[string]$P.modele].auto) {
        $pr = Get-ProfilServeur ([string]$P.modele) ([int]$P.contexte)
        $note = if ($pr) { " Ce modèle a été réglé par le Labo LLM à ce contexte : écriture ~{0:N0} tok/s." -f [double]$pr.tg }
                else { ' Ce modèle n''a pas de réglage mesuré à ce contexte (répartition automatique, vitesses non garanties) : Labo LLM, « Mes modèles », « Régler pour le serveur ».' }
    }
    $Ui.CtxDesc.Text = $Contextes[[string]$P.contexte].desc + $(if ($P.modele -eq 'q4' -and $P.contexte -gt 131072) { ' Le MTP du modèle Q4 est coupé au-delà de 128k (pas de place sur la carte).' } else { '' }) + $note
    $pe = $Permissions[[string]$P.permissions]
    $Ui.PermDesc.Text = $pe.desc
    $Ui.PermInfo.BorderBrush = Get-Brosse $(if ($pe.rouge) { '#CorailBord' } else { '#Trait' })
    $Ui.PermInfo.Background = Get-Brosse $(if ($pe.rouge) { '#CorailFond' } else { '#Relief' })
    $Ui.PermDesc.Foreground = Get-Brosse $(if ($pe.rouge) { '#Corail' } else { '#Doux' })
    Update-Avis
    Update-ChoixChat
}
