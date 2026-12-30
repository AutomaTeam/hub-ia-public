# Reglages retenus par projet (interrupteur « Retenir ces reglages pour ce projet », onglet Conversations) :
# permissions, acces web, sons, modele, contexte et reflexion, repris quand on revient sur le projet.
# Fichier : %USERPROFILE%\.claude-qwen\profils-projets.json  { "<dossier>": { modele, contexte, ... } }
# (charge par qwen-lanceur.ps1, dans son etendue)
$ProfilsProjetsFile = Join-Path $QwenConfigDir 'profils-projets.json'
$ClesProfil = @('modele', 'contexte', 'reflexion', 'permissions', 'web', 'sons')
$script:ApplicationProfil = $false
function Read-ProfilsProjets {
    $h = @{}
    if (Test-Path -LiteralPath $ProfilsProjetsFile) {
        try { $o = [IO.File]::ReadAllText($ProfilsProjetsFile) | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } } catch {}
    }
    return $h
}
function Save-ProfilsProjets($h) { [IO.File]::WriteAllText($ProfilsProjetsFile, ([pscustomobject]$h | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false))) }
function Get-CleProjet([string]$d) { return $d.TrimEnd('\').ToLower() }
# appele par Save-Prefs : met a jour le profil du projet actif s'il est retenu
function Save-ProfilProjet {
    if (-not $Ui.CbProfil.IsChecked) { return }
    $h = Read-ProfilsProjets
    $v = [ordered]@{}; foreach ($k in $ClesProfil) { $v[$k] = $script:P[$k] }
    $h[(Get-CleProjet $P.dossiers[0])] = [pscustomobject]$v
    Save-ProfilsProjets $h
}
# appele quand le projet change : applique son profil s'il en a un (boutons a choix et interrupteurs mis a jour)
function Use-ProfilProjet {
    $pr = (Read-ProfilsProjets)[(Get-CleProjet $P.dossiers[0])]
    $Ui.CbProfil.IsChecked = [bool]$pr
    if (-not $pr) { return }
    $script:ApplicationProfil = $true
    try {
        $change = @()
        if ($pr.modele -and $RbModele.ContainsKey([string]$pr.modele) -and $P.modele -ne $pr.modele) { $RbModele[[string]$pr.modele].IsChecked = $true; $change += $Modeles[[string]$pr.modele].nom }
        if ($pr.contexte -and $RbCtx.ContainsKey([string]$pr.contexte) -and $P.contexte -ne [int]$pr.contexte) { $RbCtx[[string]$pr.contexte].IsChecked = $true; $change += $Contextes[[string]$pr.contexte].court }
        if ($null -ne $pr.reflexion -and $RbRef.ContainsKey([string]$pr.reflexion) -and $P.reflexion -ne [int]$pr.reflexion) { $RbRef[[string]$pr.reflexion].IsChecked = $true; $change += "réflexion $($Reflexions[[string]$pr.reflexion].ToLower())" }
        if ($pr.permissions -and $RbPerm.ContainsKey([string]$pr.permissions) -and $P.permissions -ne $pr.permissions) { $RbPerm[[string]$pr.permissions].IsChecked = $true; $change += $Permissions[[string]$pr.permissions].court }
        if ($null -ne $pr.web) { $script:P.web = [bool]$pr.web; $Ui.CbWeb.IsChecked = $P.web }
        if ($null -ne $pr.sons) { $script:P.sons = [bool]$pr.sons; $Ui.CbSons.IsChecked = $P.sons }
        if ($change.Count) { Show-Toast "Réglages du projet repris : $($change -join ', ')." 'Bleu' }
    } finally { $script:ApplicationProfil = $false }
}
$Ui.CbProfil.Add_Click({
    $nom = $Ui.DosNom.Text
    if ($Ui.CbProfil.IsChecked) { Save-ProfilProjet; Show-Toast "Réglages retenus pour « $nom » : ils reviendront avec ce projet." 'Vert' }
    else { $h = Read-ProfilsProjets; $h.Remove((Get-CleProjet $P.dossiers[0])); Save-ProfilsProjets $h; Show-Toast "« $nom » n'a plus de réglages à lui." }
})
$Ui.CbProfil.IsChecked = [bool]((Read-ProfilsProjets)[(Get-CleProjet $P.dossiers[0])])
