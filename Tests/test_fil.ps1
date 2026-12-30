if (-not $ModeTest) { throw 'Test requis' }
# Longues discussions et changement de largeur (fil.cs) : la fenêtre ne fige plus, ce qu'on lit ne bouge pas, et le résultat est exact
function Verif($vrai, [string]$quoi) { if (-not $vrai) { throw "Fil : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
$config = $QwenConfigDir; $dossiers = $P.dossiers; $l0 = $Win.Width; $pageAvant = $ElementsParPage
$QwenConfigDir = Join-Path $Test 'cfg-fil'; $proj = Join-Path $Test 'Projet Fil'; [void][IO.Directory]::CreateDirectory($proj); $P.dossiers = @($proj) + @($dossiers)
try {
    $d = Join-Path $QwenConfigDir ('projects\' + ($proj -replace '[^A-Za-z0-9]', '-')); [void][IO.Directory]::CreateDirectory($d)
    $texte = 'Voici le résultat de ce point, expliqué en quelques phrases pour occuper plusieurs lignes. ' * 7
    $l = foreach ($i in 1..100) {
        @{ type = 'user'; message = @{ role = 'user'; content = "Demande $i." } }
        @{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = "Réponse $i. $texte`n`n- un **point**`n- un autre" }) } }
    }
    [IO.File]::WriteAllText((Join-Path $d 'fil-1.jsonl'), ((@($l | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 9 }) -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
    Select-PageHub 'claude'; $Win.Width = 1374; $ElementsParPage = 1000; Reset-Chat 'id' 'fil-1'; $c = $script:Chat; Complete-HistoriqueChat $c; Wait-Rendu
    $fil = $c.Ui.CFil; $defil = $c.Ui.CDefil
    Verif ($fil.GetType().Name -eq 'FilDiscussion' -and $fil.Children.Count -ge 200) "fil : $($fil.GetType().Name), $($fil.Children.Count)"

    # au milieu du fil : le message lu garde sa place, tout de suite puis pendant que le reste suit
    $repere = @($fil.Children | Where-Object { $_.Tag -is [hashtable] -and [string]$_.Tag.Recherche -match '^Demande 50\.' })[0]
    function Get-Y { return $repere.TranslatePoint([Windows.Point]::new(0, 0), $defil).Y }
    $defil.ScrollToVerticalOffset($defil.VerticalOffset + (Get-Y) - 40); Wait-Rendu; Verif ([Math]::Abs((Get-Y) - 40) -lt 1.5 -and -not $c.ABas) "départ à $(Get-Y)"
    $t = [Diagnostics.Stopwatch]::StartNew(); $Win.Width = 900; $Win.UpdateLayout(); $figee = $t.ElapsedMilliseconds; $retard = $fil.EnRetard
    Verif ($retard -gt 120) "seulement $retard messages attendent"
    $y = Get-Y; Wait-Rendu; $total = $t.ElapsedMilliseconds
    Verif ($fil.EnRetard -eq 0) 'le reste a suivi'; Verif ([Math]::Abs((Get-Y) - $y) -lt 2) "la lecture bouge de $((Get-Y) - $y)"
    # même hauteurs que si tout avait été remis en page d'un coup
    $h = $fil.ActualHeight; $lg = $fil.ActualWidth; $somme = 0.0
    foreach ($e in $fil.Children) { $e.InvalidateMeasure(); $e.Measure([Windows.Size]::new($lg, [double]::PositiveInfinity)); $somme += $e.DesiredSize.Height }
    Verif ([Math]::Abs($h - $somme) -lt 1) "hauteur $h au lieu de $somme"

    # tout en bas : la fin reste visible, et un message ajouté pendant ce temps se place bien
    $c.ABas = $true; $defil.ScrollToEnd(); Wait-Rendu; $Win.Width = 1374; $Win.UpdateLayout(); Add-BulleUtilisateur 'Pendant ce temps'; Wait-Rendu
    Verif ($fil.EnRetard -eq 0 -and $c.ABas -and $defil.VerticalOffset -ge $defil.ScrollableHeight - 2) "bas du fil : $($defil.VerticalOffset) sur $($defil.ScrollableHeight)"
    # la recherche mène au bon message, même si la largeur vient de changer
    $Win.Width = 900; $Win.UpdateLayout(); Set-RechercheFil $true; $c.Ui.CFindInput.Text = 'Demande 7.'; Find-DansFil 1; Wait-Rendu
    $repere = $c.Repere; Verif ($repere -and (Get-Y) -ge -2 -and (Get-Y) -lt 60) "recherche : message à $(Get-Y)"
    Set-RechercheFil $false
    # vider le fil pendant que le reste suit
    $Win.Width = 1374; $Win.UpdateLayout(); Reset-Chat 'new' ''; Wait-Rendu; Verif ($fil.Children.Count -eq 0 -and $fil.EnRetard -eq 0) 'fil vidé'
    "fil : ok, fenêtre reprise en $figee ms, tout en page en $total ms"
    Verif ($figee -lt 0.5 * $total) "fenêtre figée $figee ms sur $total"
} finally { $QwenConfigDir = $config; $P.dossiers = $dossiers; $Win.Width = $l0; $ElementsParPage = $pageAvant }
