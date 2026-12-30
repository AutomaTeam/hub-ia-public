# Niveau d'autorisation de chaque projet (lanceur.json, « niveaux » : { "<dossier>": "<niveau>" }). Le niveau choisi dans un
# projet n'ouvre pas les autres : un dossier jamais vu commence au plus a « Auto », le reste est demande.
# (charge par qwen-claude.ps1 et hub\donnees.ps1)
$OrdreNiveaux = @('plan', 'manual', 'acceptEdits', 'autoLocal', 'bypassPermissions')
$NiveauNouveau = 'autoLocal'
$NiveauDistant = 'acceptEdits'   # depuis le telephone : chaque commande est demandee
function Limit-Niveau([string]$niveau, [string]$max) {
    $i = [Array]::IndexOf($OrdreNiveaux, $niveau)
    if ($i -lt 0) { return 'manual' }
    return $OrdreNiveaux[[Math]::Min($i, [Array]::IndexOf($OrdreNiveaux, $max))]
}
function Get-CleNiveau([string]$dossier) { return $dossier.TrimEnd('\').ToLowerInvariant() }
function ConvertTo-Niveaux($o) {
    if ($null -eq $o -or $o -is [hashtable]) { return $o }
    $h = @{}; foreach ($x in $o.PSObject.Properties) { if ($OrdreNiveaux -contains [string]$x.Value) { $h[$x.Name] = [string]$x.Value } }
    return $h
}
function Get-NiveauProjet($prefs, [string]$dossier) {
    if ($null -eq $prefs.niveaux) { return [string]$prefs.permissions }   # reglages d'avant les niveaux : inchanges
    $n = $prefs.niveaux[(Get-CleNiveau $dossier)]
    if ($n) { return $n }
    return Limit-Niveau ([string]$prefs.permissions) $NiveauNouveau
}
