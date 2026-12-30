# Discussion : boutons et resultat de la relecture
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
# ---------- relecteur : 2e session Qwen a contexte neuf, lecture seule (qwen-claude.ps1 -Action Relire) ----------
# Essai du 17/12/2026 (VIDEOTHEQUE) : l'auteur avait laisse 7 bugs qu'un regard neuf sur le diff trouve. La relecture
# auto part a la fin d'une reponse ou Qwen a modifie des fichiers ; la reponse qui corrige ensuite n'en relance pas
# (pas de boucle). Le rapport est affiche puis envoye a Qwen, qui verifie chaque point avant de corriger.
# -Claude : la meme relecture par Claude (compte Anthropic), seulement a la demande : elle sort du PC et compte dans le forfait.
function Set-BoutonsRelecture([bool]$actifs) { foreach ($n in 'CRelire', 'CRelireClaude') { $script:Chat.Ui[$n].IsEnabled = $actifs } }
function Start-RelectureChat([switch]$Auto, [switch]$Claude, [string]$HeureTour = '') {
    $c = $script:Chat
    if ($c.Relecture -and -not $c.Relecture.HasExited) { [void](Add-Note 'Une relecture est déjà en cours.' '#Ambre'); return }
    if ($c.Occupe) { [void](Add-Note 'Qwen travaille encore : relance la relecture quand il a fini.' '#Ambre'); return }
    if ($Claude -and -not $HP.claudeOk) {
        if (-not (Confirm-Action "Claude va relire les changements de « $([IO.Path]::GetFileName($c.Dossier)) ».`n`nCes changements, et les fichiers qu'il ouvrira pour vérifier, seront envoyés à Anthropic avec ton compte. Cela compte dans ton forfait.`n`nContinuer ? (question posée une seule fois)")) { return }
        $script:HP.claudeOk = $true; Save-HubPrefs
    }
    $c.RelecteurClaude = [bool]$Claude; $c.RelectureAuto = [bool]$Auto
    $c.FicRelecture = Join-Path $ChatPrepDir ("relecture-{0}.md" -f [guid]::NewGuid().ToString('N'))
    $c.LogRelecture = $c.FicRelecture -replace '\.md$', '.log'
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Action $(if ($Claude) { 'RelireClaude' } else { 'Relire' }) -Dossier `"$($c.Dossier)`" -Sortie `"$($c.FicRelecture)`""
    if (-not $Claude) {
        if ($c.SessionId -match '^[A-Za-z0-9-]{4,80}$') { $a += " -SessionId $($c.SessionId)" }
        if ($Auto -and $HeureTour) { $a += " -TourRelecture $HeureTour" }
    }
    try { $c.Relecture = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $c.LogRelecture -RedirectStandardError ($c.LogRelecture + '.err') }
    catch { Add-Erreur "Impossible de lancer la relecture. $($_.Exception.Message)"; return }
    $c.RelectureDebut = Get-Date
    Set-BoutonsRelecture $false
    [void](Add-Note "🔎 Relecture$(if ($Auto) { ' automatique' }) lancée : $(if ($Claude) { 'Claude' } else { 'une 2e session Qwen' }), à contexte neuf et en lecture seule, relit ce qui a changé depuis la dernière relecture." '#Menthe')
    Set-ChatEtat 'Relecture…' 'Jaune' $true
}
function Stop-RelectureChat {
    $c = $script:Chat
    if ($c -and $c.Relecture -and -not $c.Relecture.HasExited) { & taskkill.exe /PID $c.Relecture.Id /T /F 2>$null | Out-Null }
    if ($c) { $c.Relecture = $null; Set-BoutonsRelecture $true }
}
function Connect-ClaudeRelecture([string]$exe) {
    [void](Add-Note 'Claude Code n''est pas connecté à ton compte Anthropic sur ce PC. Connecte-toi, puis relance « Faire relire par Claude ».' '#Ambre')
    if (Confirm-Action "Claude Code n'est pas connecté à ton compte sur ce PC.`n`nOuvrir la fenêtre de connexion ? (elle ouvre ton navigateur ; à faire une seule fois)") {
        Start-Process -FilePath $exe -ArgumentList 'auth login'
    }
}
function Complete-RelectureChat {
    $c = $script:Chat
    $c.Relecture = $null; Set-BoutonsRelecture $true
    $s = [int]((Get-Date) - $c.RelectureDebut).TotalSeconds
    $duree = if ($s -ge 60) { '{0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { "$s s" }
    if (-not (Test-Path -LiteralPath $c.FicRelecture)) {
        $log = @($c.LogRelecture, ($c.LogRelecture + '.err')) | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Content -LiteralPath $_ } | Where-Object { $_.Trim() } | Select-Object -Last 6
        if (($log -join "`n") -match 'CLAUDE_NON_CONNECTE\|(.+?)\|') {
            if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
            Connect-ClaudeRelecture $Matches[1]
            return
        }
        if (($log -join "`n") -match 'HUB_RIEN_A_RELIRE\|') {
            if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
            [void](Add-Note 'Rien de nouveau à relire : tous les changements de ce dossier ont déjà été relus.' '#Gris')
            return
        }
        Add-Erreur ("La relecture a échoué.`n" + ($log -join "`n"))
        if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
        return
    }
    # resultat structure : une carte par probleme (constats.ps1) ; sinon, l'ancien rapport en texte
    $resultat = Read-ResultatRelecture "$($c.FicRelecture).json"
    if ($resultat) {
        Remove-Item -LiteralPath $c.FicRelecture, "$($c.FicRelecture).json", $c.LogRelecture, ($c.LogRelecture + '.err') -Force -ErrorAction SilentlyContinue
        if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
        Show-ConstatsChat $resultat $duree
        $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
        # relecture automatique : les problemes confirmes partent en correction, comme avant ; demandee a la main : l'utilisateur choisit
        $surs = @($resultat.constats | Where-Object { $_.sur })
        if ($c.RelectureAuto -and $surs.Count -and -not $c.Ui.CSaisie.Text.Trim() -and -not $c.EnAttente) { Invoke-CorrectionConstats $surs }
        return
    }
    $rapport = ((Get-Content -LiteralPath $c.FicRelecture -Raw -Encoding UTF8) -replace '(?s)^<!--.*?-->\s*', '').Trim()
    Remove-Item -LiteralPath $c.FicRelecture, $c.LogRelecture, ($c.LogRelecture + '.err') -Force -ErrorAction SilentlyContinue
    if (-not $c.Occupe) { Set-ChatEtat 'Prêt' 'Vert' }
    if ($rapport -match 'AUCUN PROBL[EÈ]ME CONFIRM[EÉ]') { [void](Add-Note "🔎 Relecture terminée en $duree : aucun problème confirmé." '#Menthe'); return }
    [void](Add-Note "🔎 Rapport $(if ($c.RelecteurClaude) { 'de Claude' } else { 'du relecteur' }) ($duree) :" '#Menthe')
    $b = New-BlocTexte $rapport
    $b.rtb.Document = ConvertTo-Document $rapport; $b.copie.Visibility = 'Visible'; $b.sale = $false
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
    if ($c.Ui.CSaisie.Text.Trim() -or $c.EnAttente) {
        [void](Add-Note 'Ton brouillon n''a pas été remplacé : copie le rapport (lien Copier) pour le donner à Qwen.' '#Ambre'); return
    }
    $c.Ui.CSaisie.Text = "Un relecteur indépendant ($(if ($c.RelecteurClaude) { 'Claude, plus fort que toi en relecture' } else { 'une autre session, à contexte neuf' })) a relu tes changements. Son rapport :`n`n$rapport`n`n" +
        "Pour chaque point : vérifie-le d'abord dans le code. S'il est confirmé, corrige-le et ajoute ou corrige un test qui l'aurait détecté. " +
        "S'il est faux, dis pourquoi en une ligne, sans rien modifier. Relance ensuite TOUS les tests du projet, puis résume : corrigé / rejeté / non vérifié."
    $c.SuiteRelecture = $true
    Send-MessageChat
}
