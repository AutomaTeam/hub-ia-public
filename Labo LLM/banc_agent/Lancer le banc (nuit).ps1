# Lance le banc agent complet (10 taches x 3 passages, reglages actuels du hub) et garde un journal.
# Double-clic (ou clic droit > Executer avec PowerShell). Duree : de 8 a 20 h selon Qwen. Le serveur Qwen (8080) est occupe
# pendant tout ce temps : ne pas utiliser le hub en parallele (les mesures seraient faussees).
# Options : -Modele q4 (Qwen4 officiel ; sinon celui du hub), -Passages 1 (essai rapide, ne permet pas de comparer), -Taches "py-budget,pf-episodes", -Config sans-garde, -Relecteur
param([int]$Passages = 3, [string]$Taches = '', [string]$Modele = '', [ValidateSet('hub', 'sans-garde')][string]$Config = 'hub', [switch]$Relecteur)
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$journal = Join-Path $ici ("resultats\banc-{0:yyyy-MM-dd_HHmm}.log" -f (Get-Date))
New-Item -ItemType Directory -Force (Join-Path $ici 'resultats') | Out-Null
$a = @('-u', (Join-Path $ici 'banc.py'), 'lancer', '--passages', $Passages, '--config', $Config)
if ($Taches) { $a += @('--taches', $Taches) }
if ($Modele) { $a += @('--modele', $Modele) }
if ($Relecteur) { $a += '--relecteur' }
$env:PYTHONIOENCODING = 'utf-8'
Write-Host "Banc agent en cours... journal : $journal"
& python @a 2>&1 | Tee-Object -FilePath $journal
Write-Host "`nTermine. Rapport : dossier resultats\ (rapport.md dans le dossier le plus recent)."
Read-Host 'Entree pour fermer'
