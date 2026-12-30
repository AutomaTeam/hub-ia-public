if (-not $ModeTest) { throw 'Test requis' }
# Budgets de vitesse : médiane de trois essais, limite = environ trois fois la mesure du 30/12/2026 sur ce PC. lancer.py le fait
# tourner seul, après tous les autres : les mesures ne dépendent pas de ce qui tourne à côté.
# Un dépassement dit qu'un changement a ralenti le Hub : chercher lequel avant de toucher à une limite.
$mesures = [ordered]@{}
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ContextIdle') }
function Get-Mediane($v) { $s = @($v | Sort-Object); return [double]$s[[int][Math]::Floor(($s.Count - 1) / 2)] }
function Add-Mesure([string]$nom, $v, [double]$limite, [string]$unite = 'ms') { $mesures[$nom] = @{ v = (Get-Mediane $v); limite = $limite; unite = $unite; tous = (@($v | ForEach-Object { '{0:N0}' -f $_ }) -join ' ') } }
$u8 = [Text.UTF8Encoding]::new($false)

# ---------- ouverture : ce hub et deux autres, l'un après l'autre ----------
$visible = @($script:VisibleMs); $pret = @($script:PretMs)
foreach ($i in 1, 2) {
    $d = Join-Path $Test "ouverture-$i"; [void][IO.Directory]::CreateDirectory($d); $s = Join-Path $d 'suite.ps1'
    [IO.File]::WriteAllText($s, '[IO.File]::WriteAllText((Join-Path $Test ''temps.txt''), "$([int]$script:VisibleMs) $([int]$script:PretMs)")', $u8)
    $p1 = Start-Process powershell.exe "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $Ici 'qwen-lanceur.ps1')`" -Test `"$d`" -TestScript `"$s`"" -WindowStyle Hidden -PassThru
    if (-not $p1.WaitForExit(40000)) { Stop-Process -Id $p1.Id -Force; throw 'Budgets : hub d''essai bloqué' }
    $x = [IO.File]::ReadAllText((Join-Path $d 'temps.txt')) -split ' '; $visible += [double]$x[0]; $pret += [double]$x[1]
}
Add-Mesure 'fenêtre visible' $visible 2500
Add-Mesure 'Hub prêt' $pret 9000

$configAvant = $QwenConfigDir; $dossiersAvant = $P.dossiers; $Timer.Stop()
$QwenConfigDir = Join-Path $Test 'config-budgets'; $projet = Join-Path $Test 'Projet Budgets'; [void][IO.Directory]::CreateDirectory($projet)
try {
    $P.dossiers = @($projet); if (-not $script:Chat) { New-FilChat }; $c = $script:Chat; $c.Timer.Stop(); Select-PageHub 'claude'; Reset-Chat 'new' ''; $c.Ui.CStarter.Visibility = 'Collapsed'; Wait-Rendu
    $t = New-Object Diagnostics.Stopwatch

    # ---------- réponse en direct : ajouter un bout à un long tableau, à un long code ----------
    function Test-Direct([string]$nom, [string]$texte, [int]$de, [double]$limite) {
        $m = foreach ($essai in 1..3) {
            $b = New-BlocTexte; $c.Blocs = @{ 0 = $b }; [void]$b.texte.Append($texte.Substring(0, $de)); $b.sale = $true; Update-BlocsChat -Flux; Wait-Rendu; $pos = $de
            $un = foreach ($k in 1..9) { [void]$b.texte.Append($texte.Substring($pos, 24)); $pos += 24; $b.sale = $true; $b.RenduSuivant = $null; $t.Restart(); Update-BlocsChat -Flux; Wait-Rendu; $t.Elapsed.TotalMilliseconds }
            $c.Blocs = @{}; $c.Ui.CFil.Children.Clear(); Wait-Rendu; Get-Mediane $un
        }
        Add-Mesure $nom $m $limite
    }
    $tab = "| n | nom | valeur |`n|---|---|--:|`n" + ((1..230 | ForEach-Object { "| $_ | élément **$_** de la liste | $($_ * 3) € |" }) -join "`n")
    Test-Direct 'tableau de 200 lignes, un passage' $tab $tab.IndexOf('| 200 |') 80
    $code = "``````html`n" + ((1..900 | ForEach-Object { "  <div class=""carte-$_""><span>élément $_</span><button onclick=""ouvrir($_)"">Voir</button></div>" }) -join "`n")
    Test-Direct 'code de 60 000 caractères, un passage' $code 60000 40

    # ---------- discussion de 5 Mo : premiers messages, puis plus grand morceau ajouté au-dessus ----------
    $dc = Join-Path $QwenConfigDir ('projects\' + ($projet -replace '[^A-Za-z0-9]', '-')); [void][IO.Directory]::CreateDirectory($dc)
    $gros = 'ligne de résultat assez longue, comme un journal de compilation. ' * 600
    $l = foreach ($i in 1..120) {
        @{ type = 'user'; cwd = $projet; message = @{ role = 'user'; content = "Demande $i sur le module $($i % 7)." } } | ConvertTo-Json -Compress -Depth 5
        @{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = "Je regarde le point **$i**.`n`n- premier`n- second" }, @{ type = 'tool_use'; id = "b$i"; name = 'Read'; input = @{ file_path = "C:\a$i.txt" } }) } } | ConvertTo-Json -Compress -Depth 7
        @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = "b$i"; content = $gros }) } } | ConvertTo-Json -Compress -Depth 7
    }
    [IO.File]::WriteAllText((Join-Path $dc 'budget-1.jsonl'), (($l -join "`n") + "`n"), $u8)
    $pas = @(); $m = foreach ($essai in 1..3) {
        $t.Restart(); Reset-Chat 'id' 'budget-1'; $Win.UpdateLayout(); $t.Elapsed.TotalMilliseconds
        $max = 0; while ($script:HistoriquesEnCours.Count) { $t.Restart(); Step-Historique; $Win.UpdateLayout(); $max = [Math]::Max($max, $t.Elapsed.TotalMilliseconds) }; $pas += $max
    }
    Add-Mesure 'longue discussion, premiers messages' $m 900
    Add-Mesure 'longue discussion, plus long morceau suivant' $pas 400

    # ---------- recherche dans tout l'historique : temps total, et fenêtre jamais prise ----------
    foreach ($i in 2..25) { Copy-Item (Join-Path $dc 'budget-1.jsonl') (Join-Path $dc "budget-$i.jsonl") }
    $m = foreach ($essai in 1..3) {
        foreach ($f in [IO.Directory]::GetFiles($dc)) { [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$essai)) }   # jamais lus par le Hub
        $t.Restart(); $r = [QwenUi.Natif+RechercheDiscussions]::new((Join-Path $QwenConfigDir 'projects'), "module $essai.", '', 50); $prise = $t.Elapsed.TotalMilliseconds
        $vues = 0; while (-not $r.Finie -and $t.ElapsedMilliseconds -lt 15000) { $vues += @($r.Prendre(12)).Count; Start-Sleep -Milliseconds 5 }; $t.Elapsed.TotalMilliseconds
        if ($vues -ne 25) { throw "Budgets : $vues discussions trouvées au lieu de 25" }
        if ($prise -gt 100) { throw "Budgets : la recherche prend la fenêtre $prise ms" }
    }
    Add-Mesure 'recherche dans 120 Mo de discussions' $m 1500

    # ---------- changer de page ----------
    foreach ($k in 'serveur', 'agents', 'suivi', 'outils', 'claude') { Select-PageHub $k; Wait-Rendu }
    $m = foreach ($essai in 1..3) { $pire = 0; foreach ($k in 'serveur', 'agents', 'suivi', 'outils', 'claude') { $t.Restart(); Select-PageHub $k; Wait-Rendu; $pire = [Math]::Max($pire, $t.Elapsed.TotalMilliseconds) }; $pire }
    Add-Mesure 'page la plus lente à s''afficher' $m 500

    # ---------- mémoire : rouvrir la même discussion n'en garde pas une copie ----------
    function Get-Mo { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect(); return [GC]::GetTotalMemory($true) / 1MB }
    function Open-Dix { foreach ($i in 1..4) { Reset-Chat 'id' 'budget-1'; while ($script:HistoriquesEnCours.Count) { Step-Historique }; Wait-Rendu }; Reset-Chat 'new' ''; Wait-Rendu }
    Open-Dix; $avant = Get-Mo; $m = foreach ($essai in 1..3) { Open-Dix; $apres = Get-Mo; $apres - $avant; $avant = $apres }
    Add-Mesure 'mémoire gardée après quatre ouvertures' $m 25 'Mo'
} finally {
    $QwenConfigDir = $configAvant; $P.dossiers = $dossiersAvant; $Timer.Start(); Close-FilChat
    $texte = @(foreach ($k in $mesures.Keys) { $x = $mesures[$k]; '{0} : {1:N0} {2} (limite {3:N0} ; {4})' -f $k, $x.v, $x.unite, $x.limite, $x.tous })
    [IO.File]::WriteAllLines((Join-Path $Test 'budgets.txt'), [string[]]$texte, $u8)
}
$trop = @(foreach ($k in $mesures.Keys) { if ($mesures[$k].v -gt $mesures[$k].limite) { $k } })
if ($trop.Count) { throw "Budgets dépassés : $($trop -join ', ')`n$($texte -join "`n")" }
