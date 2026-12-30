# « Copier un diagnostic » : l'état du Hub et du PC en une page, à coller à quelqu'un qui aide.
# Jamais dedans : discussions, noms de projets ou de fichiers personnels, nom d'utilisateur, nom du PC, adresses, jetons.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
function Hide-DonneesPrivees([string]$t) {
    $t = [regex]::Replace($t, '(?i)\b(sk-|hf_|ghp_|gho_|github_pat_|xox[a-z]-|tskey-)[\w-]{6,}|\b(bearer|token|password|passe|secret|api[_-]?key)\b["'']?\s*[:= ]\s*["'']?[^\s"'';,]{4,}', '[secret]')
    $t = [regex]::Replace($t, '[\w.+-]+@[\w-]+(\.[\w-]+)+', '[adresse]')
    # d'un chemin, seul le nom d'un fichier du programme reste
    $t = [regex]::Replace($t, '(?i)(\b[a-z]:|\\\\[^\\\s]+)[\\/][^"''<>|*?\r\n:;]*', { param($m) $n = ($m.Value -split '[\\/]')[-1].TrimEnd()
        if ($n -match '^([\w.-]+\.(ps1|cs|py|xaml|exe|dll))\b' -and ([IO.File]::Exists((Join-Path $HubDir $Matches[1])) -or [IO.File]::Exists((Join-Path $Ici $Matches[1])))) { $n } else { '[chemin]' } })
    $t = [regex]::Replace($t, '\b(?!127\.0\.0\.1\b)\d{1,3}(\.\d{1,3}){3}\b|\b[\w-]+(\.[\w-]+)*\.ts\.net\b', '[réseau]')
    foreach ($n in $env:USERNAME, $env:COMPUTERNAME) { if ($n -and $n.Length -ge 3) { $t = [regex]::Replace($t, '(?i)(?<!\w)' + [regex]::Escape($n) + '(?!\w)', '[nom]') } }
    return $t
}
# les dernières erreurs du journal : une ligne chacune, les répétitions comptées ; sans le code qui les suit
function Get-ErreursRecentes([string]$fichier, [int]$n = 12) {
    if (-not [IO.File]::Exists($fichier)) { return @() }
    $fs = New-Object IO.FileStream $fichier, 'Open', 'Read', 'ReadWrite, Delete'
    try {
        [void]$fs.Seek([Math]::Max(0, $fs.Length - 200KB), 'Begin'); $b = New-Object byte[] ([int]($fs.Length - $fs.Position)); $lu = $fs.Read($b, 0, $b.Length)
    } finally { $fs.Dispose() }
    $vu = [ordered]@{}
    foreach ($l in [Text.Encoding]::Default.GetString($b, 0, $lu) -split "`r?`n") {
        if ($l -notmatch '^(\d{4}-\d\d-\d\dT\d\d:\d\d):\d\d\s+(.+)$') { continue }
        $quand = $Matches[1]; $m = (Hide-DonneesPrivees $Matches[2]) -replace '\s+', ' '; if ($m.Length -gt 170) { $m = $m.Substring(0, 169) + '…' }
        $k = 1; if ($vu.Contains($m)) { $k += $vu[$m].n; $vu.Remove($m) }; $vu[$m] = @{ n = $k; quand = $quand }
    }
    return @(@($vu.Keys) | Select-Object -Last $n | ForEach-Object { "$($vu[$_].quand -replace 'T', ' ')  $_$(if ($vu[$_].n -gt 1) { "  ($($vu[$_].n) fois)" })" })
}
function Get-Diagnostic {
    $e = $Sync.Etat; $go = { param($v) '{0:N0} Go' -f ($v / 1GB) }
    $l = New-Object Collections.Generic.List[string]
    $l.Add("Diagnostic du Hub IA, $((Get-Date).ToString('dd/MM/yyyy HH:mm'))")
    $v = Join-Path $HubRoot 'version.txt'; $l.Add("Hub : version $(if (Test-Path -LiteralPath $v) { ([IO.File]::ReadAllText($v)).Trim() } else { 'inconnue' })")
    $w = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $l.Add("Windows : $($w.DisplayVersion), build $($w.CurrentBuildNumber).$($w.UBR) ; PowerShell $($PSVersionTable.PSVersion)")
    $l.Add("PC : $($Machine.processeur), $($Machine.coeurs) cœurs, $($Machine.ram) Go de mémoire")
    $l.Add("Carte graphique : $($Machine.gpu.nom), $($Machine.gpu.vram) Go, pilote $($Machine.gpu.pilote), moteur $($Machine.backend)")
    $l.Add("Affichage : fenêtre $([int]$Win.ActualWidth) x $([int]$Win.ActualHeight), mise à l'échelle $([int](100 * [Windows.PresentationSource]::FromVisual($Win).CompositionTarget.TransformToDevice.M11)) %")
    $l.Add("Modèle choisi : $(if ($P.modele -and $Modeles[$P.modele]) { $Modeles[$P.modele].nom } else { 'aucun' }), contexte $($P.contexte), réflexion $($P.reflexion)")
    $l.Add('Serveur Qwen : ' + $(if ($e.Props) { "en marche, $($e.ModelFile), contexte $($e.NCtx), $(if ($e.Busy) { 'occupé' } else { 'libre' })" } elseif ($e.Starting) { 'en train de démarrer' } elseif ($e.Owner) { "port occupé par $($e.OwnerName)" } else { 'arrêté' }))
    if ($e.StartFail) { $l.Add("Dernier démarrage raté : $(Hide-DonneesPrivees ([string]$e.StartFail))") }
    $l.Add('Labo : ' + $(if ($e.Labo) { 'en marche' } else { 'arrêté ou pas de réponse' }) + ' ; téléphone : ' + $(if ($e.Tel.Etat -eq 'Running') { 'relié' } else { 'non relié' }))
    if ($e.Disque) { $l.Add("Disque : $(& $go $e.Disque.Libre) libres sur $(& $go $e.Disque.Total)") }
    $c = $script:Chat
    if ($c) { $l.Add("Discussion ouverte : $($c.Ui.CFil.Children.Count) éléments, $(if ($c.Occupe) { 'Qwen travaille' } else { 'au repos' })") }
    $l.Add(''); $j = @(Get-ErreursRecentes $JournalErreurs)
    $l.Add($(if ($j.Count) { 'Dernières erreurs notées :' } else { 'Aucune erreur notée.' })); foreach ($x in $j) { $l.Add("  $x") }
    return Hide-DonneesPrivees ($l -join "`r`n")
}
$Ui.BtnDiagnostic.Add_Click({
    try { $t = Get-Diagnostic; [Windows.Clipboard]::SetText($t); Show-Texte 'Diagnostic copié : voici ce qu''il contient' $t; Show-Toast 'Diagnostic copié. Colle-le où tu veux avec Ctrl+V.' 'Vert' }
    catch { Show-Toast "Diagnostic impossible : $($_.Exception.Message)" 'Rouge' }
})
# un journal ne grossit pas sans fin : au-delà de 1 Mo il devient « .ancien », qui remplace le précédent
function Limit-Journal([string]$fichier, [double]$max = 1MB) {
    try { $f = New-Object IO.FileInfo $fichier; if (-not $f.Exists -or $f.Length -le $max) { return $false }
        $a = "$fichier.ancien"; if ([IO.File]::Exists($a)) { [IO.File]::Delete($a) }; [IO.File]::Move($fichier, $a); return $true } catch { return $false }
}
