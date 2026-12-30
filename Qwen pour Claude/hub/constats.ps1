# Constats de relecture : une carte dans le fil, un constat par ligne, avec « Corriger » et « Ignorer ».
# Les textes viennent du modèle : toujours affichés en texte brut (propriété Text), jamais lus comme du XAML.
# Les actions (Invoke-CorrectionConstats, Set-ConstatIgnoreChat, Open-ConstatChat) sont fournies par l'intégration.
# (charge par qwen-lanceur.ps1, dans son etendue)
$script:GravitesConstat = [ordered]@{
    bloquant = @('Bloquant', '#Corail', '#CorailFond')
    important = @('Important', '#Ambre', '#AmbreFond')
    mineur = @('Mineur', '#Doux', '#Relief')
}

# $null si le résultat est absent ou abîmé : l'appelant retombe alors sur le rapport Markdown
function Read-ResultatRelecture([string]$fichier) {
    if ($fichier -notlike '*.json') { $fichier += '.json' }
    if (-not (Test-Path -LiteralPath $fichier -PathType Leaf)) { return $null }
    try {
        $r = [IO.File]::ReadAllText($fichier, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($r.version -ne 1 -or $null -eq $r.PSObject.Properties['constats']) { return $null }
        $constats = @(foreach ($k in @($r.constats)) {
            if ($null -eq $k) { continue }
            if (-not ([string]$k.titre).Trim()) { return $null }
            $g = ([string]$k.gravite).ToLowerInvariant(); if (-not $script:GravitesConstat.Contains($g)) { $g = 'important' }
            [pscustomobject]@{ id = [string]$k.id; titre = [string]$k.titre; gravite = $g; fichier = [string]$k.fichier; ligne = [int]$k.ligne
                probleme = [string]$k.probleme; correction = [string]$k.correction; sur = [bool]$k.sur; origine = [string]$k.origine }
        })
        return [pscustomobject]@{ version = 1; source = [string]$r.source; niveau = [string]$r.niveau; duree = [int]$r.duree; quoi = [string]$r.quoi; constats = $constats
            ecartes = [pscustomobject]@{ generes = [int]$r.ecartes.generes; non_relus = @($r.ecartes.non_relus | Where-Object { $_ }) }; ignores = [int]$r.ignores }
    } catch { return $null }
}

function Get-LieuConstat($k) {
    if (-not $k.fichier) { return '' }
    if ([int]$k.ligne -gt 0) { return "$($k.fichier):$($k.ligne)" }
    return [string]$k.fichier
}
function Limit-TexteConstat([string]$t, [int]$max) {
    $t = $t.Trim()
    if ($t.Length -gt $max) { return $t.Substring(0, $max) + '…' }
    return $t
}
# ce qui a échappé à la relecture : à dire, sinon « aucun problème » promet trop
function Get-NonReluConstats($r) {
    $p = @()
    $n = @($r.ecartes.non_relus | Where-Object { $_ })
    if ($n.Count) {
        $t = 'Non relu : ' + (@($n | Select-Object -First 4) -join ', ')
        if ($n.Count -gt 4) { $t += " et $($n.Count - 4) autre$(if ($n.Count -gt 5) { 's' })" }
        $p += $t
    }
    $g = [int]$r.ecartes.generes
    if ($g) { $p += "$g fichier$(if ($g -gt 1) { 's générés non relus' } else { ' généré non relu' })" }
    $i = [int]$r.ignores
    if ($i) { $p += "$i constat$(if ($i -gt 1) { 's déjà ignorés, non réaffichés' } else { ' déjà ignoré, non réaffiché' })" }
    return $p -join '  ·  '
}

function New-TexteConstat([string]$t, [string]$couleur = '#Texte', [double]$taille = 13) {
    $x = New-Object Windows.Controls.TextBlock; $x.Text = $t; $x.Foreground = Get-Brosse $couleur; $x.FontSize = $taille; $x.TextWrapping = 'Wrap'
    return $x
}
function New-PastilleConstat([string]$mot, [string]$encre, [string]$fond) {
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse $fond; $b.BorderBrush = Get-Brosse '#Bord'; $b.BorderThickness = 1
    $b.CornerRadius = 6; $b.Padding = '8,1,8,2'; $b.Margin = '0,0,8,4'; $b.VerticalAlignment = 'Top'
    $x = New-TexteConstat $mot $encre 12; $x.FontWeight = 'SemiBold'; $b.Child = $x
    return $b
}
function New-BoutonConstat([string]$style, $contenu, [string]$nom, $tag) {
    $b = New-Object Windows.Controls.Button; $b.Style = $script:Chat.Vue.FindResource($style); $b.Content = $contenu; $b.Tag = $tag
    $b.HorizontalAlignment = 'Left'; [Windows.Automation.AutomationProperties]::SetName($b, $nom)
    return $b
}

function New-LigneConstat($carte, $k, [bool]$replie) {
    $titre = Limit-TexteConstat $k.titre 240
    $ligne = @{ constat = $k; ignore = $false; carte = $carte }
    $boite = New-Object Windows.Controls.Border; $boite.BorderBrush = Get-Brosse '#Trait'; $boite.BorderThickness = '0,1,0,0'; $boite.Padding = '0,10,0,8'
    $sp = New-Object Windows.Controls.StackPanel; $boite.Child = $sp
    $corps = New-Object Windows.Controls.StackPanel; [void]$sp.Children.Add($corps); $ligne.corps = $corps

    $tete = New-Object Windows.Controls.DockPanel
    $g = $script:GravitesConstat[[string]$k.gravite]
    $p = New-PastilleConstat $g[0] $g[1] $g[2]; [Windows.Controls.DockPanel]::SetDock($p, 'Left'); [void]$tete.Children.Add($p)
    if (-not $k.sur) { $p = New-PastilleConstat 'À vérifier' '#Gris' '#Carte'; [Windows.Controls.DockPanel]::SetDock($p, 'Left'); [void]$tete.Children.Add($p) }
    $x = New-TexteConstat $titre '#Texte' 13.5; $x.FontWeight = 'SemiBold'; $x.Margin = '0,1,0,0'; [void]$tete.Children.Add($x)
    [void]$corps.Children.Add($tete)

    $lieu = Get-LieuConstat $k
    if ($lieu) {
        $x = New-TexteConstat $lieu '#Menthe' 12; $x.FontFamily = 'Cascadia Mono, Consolas'
        $b = New-BoutonConstat 'BtnNu' $x "Ouvrir $($k.fichier)$(if ([int]$k.ligne -gt 0) { " ligne $($k.ligne)" })" $ligne
        $b.Padding = '4,2'; $b.Margin = '-5,0,0,0'; $b.Add_Click({ param($s) Open-ConstatChat $s.Tag.constat }); [void]$corps.Children.Add($b); $ligne.lien = $b
    }

    $detail = New-Object Windows.Controls.StackPanel; $ligne.detail = $detail
    foreach ($couple in @(@('Problème', [string]$k.probleme), @('Correction', [string]$k.correction))) {
        if (-not $couple[1].Trim()) { continue }
        $x = New-TexteConstat $couple[0] '#Gris' 12; $x.Margin = '0,4,0,1'; [void]$detail.Children.Add($x)
        $x = New-TexteSelectionnable (Limit-TexteConstat $couple[1] 1200) '#Doux' 13; $x.IsTabStop = $false; $x.Margin = '-2,0,0,0'
        [Windows.Automation.AutomationProperties]::SetName($x, $couple[0]); [void]$detail.Children.Add($x)
    }
    [void]$corps.Children.Add($detail)

    $actions = New-Object Windows.Controls.WrapPanel; $actions.Margin = '0,8,0,0'
    $b = New-BoutonConstat 'Btn' 'Corriger' "Corriger : $titre" $ligne; $b.Padding = '13,5'; $b.Margin = '0,0,8,0'
    $b.Add_Click({ param($s) if (-not $script:Chat.Occupe -and -not $s.Tag.ignore) { Invoke-CorrectionConstats @($s.Tag.constat) } })
    [void]$actions.Children.Add($b); $ligne.corriger = $b
    $b = New-BoutonConstat 'BtnNu' 'Ignorer' "Ignorer : $titre" $ligne; $b.Padding = '10,5'
    $b.Add_Click({ param($s) Switch-ConstatIgnore $s.Tag })
    [void]$actions.Children.Add($b); $ligne.ignorer = $b
    if ($replie -and $detail.Children.Count) {
        $detail.Visibility = 'Collapsed'
        $b = New-BoutonConstat 'BtnNu' 'Voir le détail' "Voir le détail : $titre" $ligne; $b.Padding = '10,5'
        $b.Add_Click({ param($s)
            $l = $s.Tag; $ouvrir = $l.detail.Visibility -ne 'Visible'
            $l.detail.Visibility = $(if ($ouvrir) { 'Visible' } else { 'Collapsed' })
            $s.Content = $(if ($ouvrir) { 'Masquer le détail' } else { 'Voir le détail' })
            [Windows.Automation.AutomationProperties]::SetName($s, "$($s.Content) : $(Limit-TexteConstat $l.constat.titre 240)") })
        [void]$actions.Children.Add($b); $ligne.plier = $b
    }
    [void]$sp.Children.Add($actions)
    $ligne.el = $boite
    return $ligne
}

function Switch-ConstatIgnore($ligne) {
    if ($script:Chat.Occupe) { return }
    $ignore = -not $ligne.ignore
    Set-ConstatIgnoreChat $ligne.constat $ignore
    $ligne.ignore = $ignore
    $ligne.corps.Opacity = $(if ($ignore) { 0.45 } else { 1 })
    $titre = Limit-TexteConstat $ligne.constat.titre 240
    $ligne.ignorer.Content = $(if ($ignore) { 'Annuler' } else { 'Ignorer' })
    [Windows.Automation.AutomationProperties]::SetName($ligne.ignorer, $(if ($ignore) { "Annuler, ne plus ignorer : $titre" } else { "Ignorer : $titre" }))
    $ligne.corriger.Visibility = $(if ($ignore) { 'Collapsed' } else { 'Visible' })
    Update-CarteConstats $ligne.carte
}

function Get-ConstatsACorriger($carte) { return @($carte.lignes | Where-Object { $_.constat.sur -and -not $_.ignore } | ForEach-Object { $_.constat }) }

function Update-CarteConstats($carte) {
    $libre = -not $script:Chat.Occupe
    foreach ($l in $carte.lignes) { $l.corriger.IsEnabled = $libre; $l.ignorer.IsEnabled = $libre }
    $n = @(Get-ConstatsACorriger $carte).Count
    $b = $carte.tout
    $b.Visibility = $(if ($n) { 'Visible' } else { 'Collapsed' })
    $b.IsEnabled = $libre
    $b.Content = $(if ($n -gt 1) { "Corriger les $n problèmes" } else { 'Corriger le problème' })
    [Windows.Automation.AutomationProperties]::SetName($b, [string]$b.Content)
}

# à appeler quand Qwen commence ou finit de travailler
function Update-ConstatsChat {
    if (-not $script:Chat) { return }
    foreach ($el in @($script:Chat.Ui.CFil.Children)) {
        if ($el.Tag -is [hashtable] -and $el.Tag.Constats) { Update-CarteConstats $el.Tag.Constats }
    }
}

function Show-ConstatsChat($resultat, [string]$duree) {
    $constats = @($resultat.constats | Where-Object { $_ })
    $nom = if ($resultat.source -eq 'claude') { 'Relecture de Claude terminée' } elseif ($resultat.source -eq 'fond') { 'L''agent de fond a relu la dernière version' } else { 'Relecture terminée' }
    if ($duree) { $nom += " en $duree" }
    $reste = Get-NonReluConstats $resultat
    if (-not $constats.Count) {
        [void](Add-Note "🔎 $nom : aucun problème confirmé.$(if ($reste) { '  ·  ' + $reste })" '#Menthe')
        return
    }
    $surs = @($constats | Where-Object { $_.sur }).Count
    $comptes = @()
    if ($surs) { $comptes += "$surs problème$(if ($surs -gt 1) { 's' })" }
    if ($constats.Count - $surs) { $comptes += "$($constats.Count - $surs) à vérifier" }

    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#Carte'; $b.BorderBrush = Get-Brosse '#Bord'; $b.BorderThickness = 1
    $b.CornerRadius = 12; $b.Padding = '14,11,14,12'; $b.Margin = '0,8,30,8'
    $sp = New-Object Windows.Controls.StackPanel; $b.Child = $sp
    $x = New-TexteConstat "🔎 $nom : $($comptes -join ', ')" '#Texte' 14; $x.FontWeight = 'SemiBold'; $x.Margin = '0,0,0,6'; [void]$sp.Children.Add($x)
    if ($reste) {
        $x = New-TexteConstat $reste '#Ambre' 12; $x.Margin = '0,0,0,8'
        $n = @($resultat.ecartes.non_relus | Where-Object { $_ })
        if ($n.Count -gt 4) { $x.ToolTip = (@($n | Select-Object -First 40) -join "`n") }
        [void]$sp.Children.Add($x)
    }
    $carte = @{ lignes = @() }
    # les plus graves d'abord, les soupçons après les problèmes sûrs ; l'ordre du relecteur est gardé à égalité
    $tries = @(foreach ($s in $true, $false) { foreach ($g in $script:GravitesConstat.Keys) { $constats | Where-Object { [bool]$_.sur -eq $s -and $_.gravite -eq $g } } })
    for ($i = 0; $i -lt $tries.Count; $i++) {
        $l = New-LigneConstat $carte $tries[$i] ($i -ge 3)
        $carte.lignes += , $l; [void]$sp.Children.Add($l.el)
    }
    $tout = New-BoutonConstat 'BtnAccent' '' '' $carte; $tout.Margin = '0,6,0,0'
    $tout.Add_Click({ param($s) $l = @(Get-ConstatsACorriger $s.Tag); if ($l.Count -and -not $script:Chat.Occupe) { Invoke-CorrectionConstats $l } })
    [void]$sp.Children.Add($tout); $carte.tout = $tout
    $b.Tag = @{ Constats = $carte; Recherche = (@($tries | ForEach-Object { "$($_.titre)`n$(Get-LieuConstat $_)`n$($_.probleme)`n$($_.correction)" }) -join "`n") }
    Update-CarteConstats $carte
    $script:Chat.Ui.CStarter.Visibility = 'Collapsed'
    Add-AuFil $b
}

# le message envoyé à Qwen : même demande que le rapport Markdown, avec une liste numérotée
function Get-MessageCorrection([object[]]$constats, [string]$source) {
    $qui = if ($source -eq 'claude') { 'Claude, plus fort que toi en relecture' } else { 'une autre session, à contexte neuf' }
    $i = 0
    $liste = foreach ($k in $constats) {
        $i++
        $t = "$i. [$($k.gravite)$(if (-not $k.sur) { ', soupçon à vérifier' })] $($k.titre)"
        $lieu = Get-LieuConstat $k; if ($lieu) { $t += "`n   Où : $lieu" }
        if ($k.probleme) { $t += "`n   Problème : $($k.probleme)" }
        if ($k.correction) { $t += "`n   Correction proposée : $($k.correction)" }
        $t
    }
    return "Un relecteur indépendant ($qui) a relu tes changements. Points à traiter :`n`n$(@($liste) -join "`n`n")`n`n" +
        "Pour chaque point : vérifie-le d'abord dans le code. S'il est confirmé, corrige-le et ajoute ou corrige un test qui l'aurait détecté. " +
        "S'il est faux, dis pourquoi en une ligne, sans rien modifier. Relance ensuite TOUS les tests du projet, puis résume : corrigé / rejeté / non vérifié."
}
