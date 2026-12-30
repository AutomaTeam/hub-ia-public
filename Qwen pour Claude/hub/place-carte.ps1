# Place sur la carte graphique : prévenir avant de démarrer Qwen, et lui rendre sa mémoire rapide quand la place revient
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
# Au démarrage, une carte occupée oblige Qwen à prendre moins de mémoire rapide, et il la gardait ainsi jusqu'à son arrêt, même
# longtemps après la fermeture du logiciel en cause. Mesuré le 30/12/2026 : 768 Mo au lieu de 1 536, 36 tokens/s au lieu de 41.
$CarteGeneMo = 1100          # pris par les autres logiciels, Qwen arrêté : au-delà, il démarrerait réduit (Windows seul : 400 à 900)
$RechargeReposMin = 5; $RechargePauseH = 6
$script:RechargeDepuis = $null; $script:RechargeVu = [datetime]::MinValue

# fichier d'état du serveur -> ce qu'il a voulu, ce qu'il a eu, et la place libre avant et après
function Read-CacheMoteur($lignes) {
    $t = @($lignes) -join "`n"
    if ($t -notmatch '\bcache=(\d+) part=') { return $null }
    $r = @{ Voulu = [int]$Matches[1]; Reel = -1; Avant = 0; Apres = 0; Occupee = $false }
    if ($t -match '(?m)^cache-reel=(\d+)') { $r.Reel = [int]$Matches[1] } else { return $null }
    if ($t -match '(?m)^libre-avant=(\d+)') { $r.Avant = [int]$Matches[1] }
    if ($t -match '(?m)^libre-apres=(\d+)') { $r.Apres = [int]$Matches[1] }
    $r.Occupee = $t -match '(?m)^occupee=1'
    return $r
}
# taille que Qwen pourrait reprendre maintenant ; 0 si un redémarrage n'apporterait rien
function Get-CacheRepris($cache, [double]$libre, $essais, [string]$modele, [int]$ctx) {
    if (-not $cache -or $cache.Reel -ge $cache.Voulu -or -not $cache.Avant -or $cache.Avant -le $cache.Apres) { return 0 }
    $sansQwen = $libre + $cache.Avant - $cache.Apres
    if (-not $cache.Occupee -and $sansQwen -lt $cache.Avant + 300) { return 0 }
    foreach ($t in @($cache.Voulu, 1536, 1024, 768, 512 | Where-Object { $_ -le $cache.Voulu -and $_ -gt $cache.Reel } | Select-Object -Unique)) {
        if (-not @($essais | Where-Object { $_.cle -like "$modele|$ctx|*" -and [int]$_.taille -eq $t -and [int]$_.libre -ge $sansQwen }).Count) { return $t }
    }
    return 0
}
function Read-EssaisCarte {
    try { return @([IO.File]::ReadAllText($EssaisCarte) | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { [string]$_.jour -ge (Get-Date).AddDays(-7).ToString('yyyy-MM-dd') }) } catch { return @() }
}
$EssaisCarte = $LogFile -replace '\.log$', '.essais-vram.json'
# personne n'attend rien de Qwen
function Test-QwenAuRepos($e) {
    $c = $script:Chat; $lab = $e.Labo
    return [bool]($e.Props -and -not $e.Starting -and $e.AnotreScript -and -not $e.Busy -and -not $e.FilLabo.occupe -and -not $e.Sessions -and -not $e.Menus -and -not $e.Desktop -and
        -not ($c -and ($c.Occupe -or $c.Prep -or $c.EnAttente -or $c.Relecture -or $c.Fond -gt 0)) -and
        -not ($lab -and ($lab.current -or $lab.engine.running -or ($lab.tuner -and $lab.tuner.status -eq 'en cours'))) -and [double]$e.GpuUtil -lt 15)
}
function Step-RechargeCarte($e, [datetime]$maintenant) {
    if (-not $HP.recharge -or ($maintenant - $script:RechargeVu).TotalHours -lt $RechargePauseH -or -not (Test-QwenAuRepos $e)) { $script:RechargeDepuis = $null; return }
    $libre = if ($null -ne $e.VramFree) { [double]$e.VramFree } else { [double]$e.VramTotal - [double]$e.VramUsed }
    if (-not (Get-CacheRepris $e.Cache $libre (Read-EssaisCarte) $e.ModelFile $e.NCtx)) { $script:RechargeDepuis = $null; return }
    if (-not $script:RechargeDepuis) { $script:RechargeDepuis = $maintenant; return }
    if (($maintenant - $script:RechargeDepuis).TotalMinutes -lt $RechargeReposMin) { return }
    $script:RechargeDepuis = $null; $script:RechargeVu = $maintenant
    Start-ServeurHub -Redemarrer
    Show-Toast 'La carte graphique s''est libérée : Qwen redémarre pour retrouver toute sa vitesse. La discussion est gardée.' 'Bleu'
}
# Accueil, Qwen arrêté : la carte est déjà bien remplie
function Get-NoteCarte($e) {
    if (-not $e -or $e.Props -or $e.Starting -or $e.Owner -or -not $e.VramTotal -or [double]$e.VramUsed -lt $CarteGeneMo) { return '' }
    return "D'autres logiciels occupent $(Format-MoCarte $e.VramUsed) de la carte graphique : Qwen écrira moins vite."
}
