# Relire une discussion : la fin d'abord, tout de suite ; le reste arrive au-dessus, par petits morceaux, quand le Hub n'a rien
# d'autre à faire. Une discussion de 60 Mo s'ouvre ainsi comme une courte.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$PremiersElements = 20; $ElementsParPas = 5; $ElementsParPage = 120

# ---------- historique d'une conversation reprise (fichier .jsonl de Claude Code) ----------
# une ligne du journal -> elements a afficher (chacun est un tableau : type, puis ses valeurs)
function Get-ElementsHistorique($o) {
    if ($o.type -notin 'user', 'assistant' -or $o.isMeta -or $o.isSidechain -or $o.isCompactSummary) { return }
    $contenu = $o.message.content
    $heure = try { ([datetimeoffset][string]$o.timestamp).UtcDateTime } catch { $null }
    if ($o.type -eq 'user') {
        if ($contenu -is [string]) { if ($contenu -and -not $contenu.TrimStart().StartsWith('<')) { , @('user', $contenu, 0, @{}) }; return }
        $nbIm = @($contenu | Where-Object { $_.type -eq 'image' }).Count
        $txt = @($contenu | Where-Object { $_.type -eq 'text' -and $_.text -and -not ([string]$_.text).TrimStart().StartsWith('<') } | ForEach-Object { [string]$_.text }) -join "`n"
        $fic = @(Get-NomsFichiers $contenu)
        if ($txt -or $nbIm -or $fic.Count) { , @('user', $txt, $nbIm, @{ images = @(Get-SourcesChat $contenu); fichiers = $fic }) }
        foreach ($x in @($contenu)) {
            if ($x.type -eq 'tool_result') { , @('result', [string]$x.tool_use_id, (Get-TexteResultat $x.content), [bool]$x.is_error, @{ images = @(Get-SourcesChat $x.content) }, $heure) }
        }
    } else {
        foreach ($x in @($contenu)) {
            if ($x.type -eq 'text' -and ([string]$x.text).Trim()) { , @('text', [string]$x.text) }
            elseif ($x.type -eq 'image') { , @('image', @{ images = @(Get-SourcesChat $x) }) }
            elseif ($x.type -eq 'tool_use') { , @('tool', [string]$x.name, [string]$x.id, $x.input, $heure) }
        }
    }
}

# lit le journal en remontant, jusqu'à avoir $n éléments en réserve (ou le début, ou le dernier compactage)
function Read-HistoriqueAvant($h, [int]$n) {
    while ($h.Reserve.Count -lt $n -and -not $h.Compacte) {
        if ($h.Reste -lt 0) {
            if ($h.Journal.Termine) { return }
            $h.Lignes = $h.Journal.Precedent(512KB); $h.Reste = $h.Lignes.Count - 1
            continue
        }
        $l = $h.Lignes[$h.Reste--]
        try { $o = $l | ConvertFrom-Json } catch { continue }
        if ($o.subtype -eq 'compact_boundary') { $h.Compacte = $true; $h.Reste = -1; return }
        $morceau = @(Get-ElementsHistorique $o)
        if ($morceau.Count) { $h.Reserve.InsertRange(0, [object[]]$morceau) }
    }
}
function Test-HistoriqueFini($h) { return -not $h.Reserve.Count -and ($h.Compacte -or ($h.Reste -lt 0 -and $h.Journal.Termine)) }
# les $n derniers de la réserve ; un peu plus pour ne pas couper une suite d'étapes en deux
function Select-LotHistorique($h, [int]$n) {
    Read-HistoriqueAvant $h ($n + 1)
    $i = [Math]::Max(0, $h.Reserve.Count - $n); $plus = 30
    while ($i -gt 0 -and $plus-- -gt 0 -and $h.Reserve[$i][0] -in 'tool', 'result' -and $h.Reserve[$i - 1][0] -in 'tool', 'result') {
        $i--
        if ($i -eq 0) { $avant = $h.Reserve.Count; Read-HistoriqueAvant $h ($avant + 1); $i = $h.Reserve.Count - $avant }
    }
    $lot = $h.Reserve.GetRange($i, $h.Reserve.Count - $i)
    $h.Reserve.RemoveRange($i, $h.Reserve.Count - $i); $h.Montres += $lot.Count
    return , $lot
}
# ajoute ces éléments à la fin du fil courant
function Add-ElementsHistorique($h, $lot) {
    $c = $script:Chat; $c.Relit = $true
    foreach ($x in $lot) {
        switch ($x[0]) {
            'user'   { Add-BulleUtilisateur $x[1] @($x[3].images | Where-Object { $_ }) ([int]$x[2]) @($x[3].fichiers | Where-Object { $_ }) }
            'image'  { foreach ($im in $x[1].images) { Add-AuFil (New-VisuelChat $im) } }
            'text'   { $b = New-BlocTexte $x[1]; $b.rtb.Document = ConvertTo-Document $x[1]; $b.copie.Visibility = 'Visible'; $b.sale = $false }
            'tool'   { $b = New-BlocOutil $x[1] $x[2] $x[3] $x[4]; $b.ligne.duree.ToolTip = 'Durée lue dans le journal, attente de ton accord comprise'
                       if ($h.Orphelins.ContainsKey($x[2])) { Set-ResultatHistorique $h.Orphelins[$x[2]]; $h.Orphelins.Remove($x[2]) } }
            'result' { if ($c.Outils.ContainsKey($x[1])) { Set-ResultatHistorique $x } else { $h.Orphelins[$x[1]] = $x } }   # l'outil est plus haut, pas encore affiché
        }
    }
    Stop-EtapesChat; $c.Relit = $false
}
function Set-ResultatHistorique($x) { $o = $script:Chat.Outils[$x[1]]; Set-ResultatOutil $o $x[2] $x[3] $x[5]; Add-VisuelsOutil $o $x[4].images }

function Show-HistoriqueChat([string]$id) {
    $c = $script:Chat; $c.HistoriqueReste = $null
    $fic = Join-Path $QwenConfigDir ("projects\{0}\{1}.jsonl" -f ($c.Dossier -replace '[^A-Za-z0-9]', '-'), $id)
    if (-not (Test-Path -LiteralPath $fic)) { return }
    $h = @{ Journal = (New-Object 'QwenUi.Natif+FinDiscussion' $fic); Lignes = @(); Reste = -1; Reserve = (New-Object Collections.Generic.List[object]); Compacte = $false
            Orphelins = @{}; Montres = 0; Max = $ElementsParPage; Haut = $null }
    Add-ElementsHistorique $h (Select-LotHistorique $h $PremiersElements)
    if (-not $c.Lecture) { [void](Add-Note '— reprise de la conversation —' '#Menthe') }
    $h.Haut = New-Object Windows.Controls.StackPanel; $c.Ui.CFil.Children.Insert(0, $h.Haut)
    $c.HistoriqueReste = $h
    if (-not (Update-HautHistorique $c)) { Start-HistoriqueChat $c }
    $c.ABas = $true; $c.Ui.CDefil.ScrollToEnd()
}
# en haut du fil : ce qui arrive encore, ou pourquoi ça s'arrête là. $true s'il n'y a plus rien à charger pour le moment.
function Update-HautHistorique($c) {
    $h = $c.HistoriqueReste; $h.Haut.Children.Clear()
    $texte = ''; $fini = Test-HistoriqueFini $h
    if ($fini) { $c.HistoriqueReste = $null; if ($h.Compacte) { $texte = '— conversation compactée : Qwen garde un résumé de ce qui précède —' } }
    elseif ($h.Montres -ge $h.Max) {
        $b = New-Object Windows.Controls.Button; $b.Style = $c.Vue.FindResource('BtnNu'); $b.Content = 'Afficher les messages plus anciens'; $b.HorizontalAlignment = 'Center'; $b.Margin = '0,0,0,8'
        $b.Tag = $c
        $b.Add_Click({ param($s) $c = $s.Tag; $c.HistoriqueReste.Max += $ElementsParPage; $c.ABas = $false; [void](Update-HautHistorique $c); Start-HistoriqueChat $c })
        [void]$h.Haut.Children.Add($b)
        return $true
    } else { $texte = 'Lecture des messages plus anciens…' }
    if ($texte) { $t = New-Object Windows.Controls.TextBlock; $t.Text = $texte; $t.FontSize = 12; $t.Foreground = Get-Brosse '#Gris'; $t.Margin = '0,4,0,10'; [void]$h.Haut.Children.Add($t) }
    elseif ($h.Haut.Parent) { $h.Haut.Parent.Children.Remove($h.Haut) }
    return $fini
}
$script:HistoriquesEnCours = New-Object Collections.Generic.List[object]
function Start-HistoriqueChat($c) {
    if ($script:HistoriquesEnCours.Contains($c)) { return }
    $script:HistoriquesEnCours.Add($c)
    if ($script:HistoriquesEnCours.Count -eq 1) { Request-PasHistorique }
}
function Request-PasHistorique { [void]$Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action]{ Step-Historique }) }
function Step-Historique {
    if (-not $script:HistoriquesEnCours.Count) { return }
    $c = $script:HistoriquesEnCours[0]; $encore = $false
    if ($c -eq $script:Chat -or $c -eq $script:Lecture) {
        try { $encore = Add-HistoriqueAvant $c $ElementsParPas }
        catch { $c.HistoriqueReste = $null; Add-Content $JournalErreurs "$(Get-Date -Format s) historique : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
    }
    if (-not $encore) { $script:HistoriquesEnCours.RemoveAt(0) }
    if ($script:HistoriquesEnCours.Count) { Request-PasHistorique }
}
# construit les éléments précédents dans une pile à part, puis les place en haut du fil. $true s'il en reste.
# Les fonctions du fil écrivent dans $script:Chat : l'échange dure le temps de la construction, sans rendre la main.
function Add-HistoriqueAvant($c, [int]$n) {
    $h = $c.HistoriqueReste
    if (-not $h -or $h.Montres -ge $h.Max) { return $false }
    $actif = $script:Chat; $fil = $c.Ui.CFil; $garde = @{ Groupe = $c.Groupe; EtapesEnCours = $c.EtapesEnCours; DernierMessage = $c.DernierMessage; Relit = $c.Relit }
    $pile = New-Object Windows.Controls.StackPanel
    $script:Chat = $c; $c.Ui.CFil = $pile; $c.Groupe = $null; $c.EtapesEnCours = @()
    try { Add-ElementsHistorique $h (Select-LotHistorique $h $n) }
    finally { $c.Ui.CFil = $fil; foreach ($k in $garde.Keys) { $c[$k] = $garde[$k] }; $script:Chat = $actif }
    $defil = $c.Ui.CDefil; $haut = $defil.ExtentHeight; $ou = $defil.VerticalOffset
    $i = $fil.Children.IndexOf($h.Haut) + 1
    foreach ($e in @($pile.Children)) { $pile.Children.Remove($e); $fil.Children.Insert($i++, $e) }
    $fini = Update-HautHistorique $c
    Set-CartesRelues $c                                      # modifications.ps1
    # ce que tu lis ne bouge pas ; tout en bas, la vue suit déjà la fin du fil
    if (-not $c.ABas) { $defil.UpdateLayout(); $defil.ScrollToVerticalOffset($ou + $defil.ExtentHeight - $haut) }
    return -not $fini
}
# tout de suite, pour chercher un mot
function Complete-HistoriqueChat($c) { while ($c.HistoriqueReste -and (Add-HistoriqueAvant $c 40)) { } }
