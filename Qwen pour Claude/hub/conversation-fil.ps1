# Discussion : ce qui s'affiche dans le fil (messages, notes, erreurs, demandes d'accord)
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
# ---------- petites briques ----------
$NomsOutils = @{ Bash = 'Commande'; Read = 'Lecture'; Write = 'Écriture'; Edit = 'Modification'; MultiEdit = 'Modifications'
                 mcp__fichiers__lire = 'Lecture de fichier'; mcp__codemode__mini_agents = 'Mini-agents CPU'; mcp__codemode__agent_fond = 'Agent de fond'
                 mcp__codemode__audit = 'Contrôle visuel'; mcp__codemode__capture = 'Capture de page'; mcp__codemode__search = 'Code Mode · Recherche'; mcp__codemode__execute = 'Code Mode · JavaScript'
                 Glob = 'Fichiers'; Grep = 'Recherche'; WebFetch = 'Page web'; WebSearch = 'Recherche web'; TodoWrite = 'Tâches'
                 Task = 'Sous-agent'; Agent = 'Sous-agent'; NotebookEdit = 'Notebook' }
function Get-ResumeOutil([string]$nom, $in) {
    if (-not $in) { return '…' }
    $x = switch -Regex ($nom) {
        '^mcp__fichiers__lire$'          { [string]$in.path + $(if ($in.inside) { "  ›  $($in.inside)" }) + $(if ($in.start_line -gt 1) { "  ·  suite" }) }
        '^mcp__codemode__mini_agents$'   { ($in.roles -join ' + ') + ' · ' + [string]$in.mission }
        '^mcp__codemode__agent_fond$'    { if ($in.mission) { [string]$in.mission } else { 'Lecture des résultats' } }
        '^mcp__codemode__(capture|audit)$'      { [string]$in.url }
        '^mcp__codemode__search$'       { [string]$in.query }
        '^mcp__codemode__execute$'      { [string]$in.code }
        '^Bash$'                       { if ($in.description) { "$($in.command)" } else { [string]$in.command } }
        '^(Read|Write|Edit|MultiEdit)$' { [string]$in.file_path }
        '^NotebookEdit$'               { [string]$in.notebook_path }
        '^(Glob|Grep)$'                { [string]$in.pattern + $(if ($in.path) { "   dans $($in.path)" } else { '' }) }
        '^WebFetch$'                   { [string]$in.url }
        '^WebSearch$'                  { [string]$in.query }
        '^(Task|Agent)$'               { [string]$in.description }
        '^TodoWrite$'                  { "$(@($in.todos).Count) tâches" }
        default                        { ($in | ConvertTo-Json -Compress -Depth 4) }
    }
    $x = (([string]$x) -split "`n")[0].Trim()
    $dos = [string]$script:Chat.Dossier
    if ($dos) {
        $motif = [regex]::Escape($dos.TrimEnd('\')) -replace '\\\\', '[\\/]'
        $x = ($x -ireplace ($motif + '[\\/]'), '') -ireplace $motif, '.'
    }
    if ($x.Length -gt 140) { $x = $x.Substring(0, 137) + '…' }
    return $x
}
function Get-TexteResultat($contenu) {
    if ($null -eq $contenu) { return '' }
    if ($contenu -is [string]) { return $contenu }
    return (@($contenu | ForEach-Object { if ($_.type -eq 'text') { $_.text } elseif ($_.type) { "[$($_.type)]" } else { [string]$_ } }) -join "`n")
}
# la molette au-dessus d'un texte selectionnable fait defiler la conversation (sinon le texte la garde)
function Set-MoletteFil($el) {
    $el.Add_PreviewMouseWheel({ param($s, $ev) $ev.Handled = $true; $d = (Get-ChatDe $s).Ui.CDefil; $d.ScrollToVerticalOffset($d.VerticalOffset - $ev.Delta) })
}
function New-TexteSelectionnable([string]$t, [string]$couleur = '#Texte', [double]$taille = 14, [string]$police = '') {
    $tb = New-Object Windows.Controls.TextBox
    $tb.Text = $t; $tb.IsReadOnly = $true; $tb.TextWrapping = 'Wrap'; $tb.BorderThickness = 0; $tb.Background = [Windows.Media.Brushes]::Transparent
    $tb.Foreground = Get-Brosse $couleur; $tb.FontSize = $taille; $tb.Padding = '0'; $tb.CaretBrush = [Windows.Media.Brushes]::Transparent
    $tb.SelectionBrush = Get-Brosse '#Menthe'
    if ($police) { $tb.FontFamily = $police }
    Set-MoletteFil $tb
    return $tb
}

# ---------- markdown -> document (hub\document.cs) ----------
function ConvertTo-Document([string]$md) { return , [QwenUi.Natif]::Markdown($md) }
# pendant une reponse : seules les lignes nouvelles sont ajoutees au document affiche
function Update-DocumentFlux($b) {
    if (-not $b.flux) { $b.flux = [QwenUi.Natif]::NouveauDocument(); $b.rtb.Document = $b.flux.Document }
    [QwenUi.Natif]::Completer($b.flux, $b.texte)
}

# ---------- elements de la conversation ----------
# le fil de la page (un simple StackPanel dans le XAML) devient celui qui ne fige pas la fenêtre quand la largeur change (fil.cs)
function Use-FilDiscussion($ui) {
    $x = New-Object 'QwenUi.Natif+FilDiscussion'; $pere = $ui.CFil.Parent; $i = $pere.Children.IndexOf($ui.CFil)
    $pere.Children.RemoveAt($i); $pere.Children.Insert($i, $x); $ui.CFil = $x
}
function Add-AuFil($el) { Close-GroupeEtapes; [void]$script:Chat.Ui.CFil.Children.Add($el) }
# Discussion ouverte mais vide : rien d'écrit, rien de lancé. Le hub en montre toujours une au moins.
function Test-FilVierge {
    $c = $script:Chat
    return [bool](-not $c -or (-not $c.Commence -and -not $c.Occupe -and -not $c.Prep -and -not $c.Proc -and -not @($c.Images).Count -and -not @($c.Fichiers).Count -and -not ($c.Ui -and $c.Ui.CSaisie.Text.Length)))
}
function Add-BulleUtilisateur([string]$t, $images = @(), [int]$nbImages = 0, [string[]]$fichiers = @()) {
    $script:Chat.DernierMessage = $t
    $b = New-Object Windows.Controls.Border
    $b.HorizontalAlignment = 'Right'; $b.MaxWidth = 660; $b.Margin = '70,10,0,10'; $b.Padding = '15,10'; $b.CornerRadius = 14
    $b.Background = Get-Brosse '#Relief'
    $sp = New-Object Windows.Controls.StackPanel
    if (@($images).Count) {
        $wp = New-Object Windows.Controls.WrapPanel; $wp.Margin = '0,0,0,6'
        foreach ($im in @($images)) { [void]$wp.Children.Add((New-VisuelChat $im 280)) }
        [void]$sp.Children.Add($wp)
    } elseif ($nbImages) {
        $n = New-Object Windows.Controls.TextBlock; $n.Text = "🖼  $nbImages image$(if ($nbImages -gt 1) { 's' }) jointe$(if ($nbImages -gt 1) { 's' })"; $n.Foreground = Get-Brosse '#Menthe'; $n.Margin = '0,0,0,4'; [void]$sp.Children.Add($n)
    }
    foreach ($n in @($fichiers | Where-Object { $_ })) {
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = "📎  $n"; $tb.Foreground = Get-Brosse '#Menthe'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.Margin = '0,0,0,4'; [void]$sp.Children.Add($tb)
    }
    if ($t) { [void]$sp.Children.Add((New-TexteSelectionnable $t '#FFFFFF')) }
    $b.Child = $sp
    $b.Tag = @{ Recherche=((@($t) + @($fichiers | Where-Object { $_ })) -join "`n") }
    $script:Chat.Ui.CStarter.Visibility='Collapsed'
    $script:Chat.Commence = $true
    Add-AuFil $b
}
function New-BlocTexte([string]$texte = '') {
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '0,6,30,6'
    $rtb = New-Object Windows.Controls.RichTextBox
    $rtb.IsReadOnly = $true; $rtb.BorderThickness = 0; $rtb.Background = [Windows.Media.Brushes]::Transparent; $rtb.Padding = '0'
    $rtb.Foreground = Get-Brosse '#Texte'; $rtb.CaretBrush = [Windows.Media.Brushes]::Transparent; $rtb.SelectionBrush = Get-Brosse '#MentheFonce'
    $rtb.IsDocumentEnabled = $true
    Set-MoletteFil $rtb
    [void]$sp.Children.Add($rtb)
    $copie = New-Object Windows.Controls.Button; $copie.Style = $script:Chat.Vue.FindResource('Lien'); $copie.Content = 'Copier'; $copie.Margin = '0,2,0,0'
    $copie.HorizontalAlignment = 'Left'; $copie.Visibility = 'Collapsed'
    $actions = New-Object Windows.Controls.StackPanel
    $actions.Orientation = 'Horizontal'
    $memo = New-Object Windows.Controls.Button; $memo.Style = $script:Chat.Vue.FindResource('Lien')
    $memo.Content = 'Mémoriser'; $memo.Margin = '14,2,0,0'; $memo.Tag = $copie
    [void]$memo.SetBinding([Windows.UIElement]::VisibilityProperty, [Windows.Data.Binding]@{Source=$copie;Path='Visibility'})
    $memo.Add_Click({param($s) Show-AtelierChat 'memory' $s.Tag.Tag.texte.ToString()})
    [void]$actions.Children.Add($copie); if (-not $script:Chat.Lecture) { [void]$actions.Children.Add($memo) }; [void]$sp.Children.Add($actions)
    $bloc = @{ type = 'text'; texte = New-Object Text.StringBuilder; el = $sp; rtb = $rtb; copie = $copie; sale = $true }
    [void]$bloc.texte.Append($texte)
    $copie.Tag = $bloc
    $copie.Add_Click({ param($s) [Windows.Clipboard]::SetText($s.Tag.texte.ToString()); $s.Content = 'Copié'; })
    $box = New-Object Windows.Controls.Border
    $box.Margin = '0,5,4,14'
    $box.Child = $sp; $box.Tag = @{ Recherche=$bloc.texte }
    Add-AuFil $box
    Add-RepereTrace 'texte' 'Qwen écrit' $box $bloc
    return $bloc
}
function Add-Note([string]$t, [string]$couleur = '#Gris') {
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $t; $tb.Foreground = Get-Brosse $couleur; $tb.FontSize = 12; $tb.Margin = '0,4,0,10'; $tb.TextWrapping = 'Wrap'
    Add-AuFil $tb
    return $tb
}
function Add-Erreur([string]$t) {
    $script:Chat.Ui.CStarter.Visibility = 'Collapsed'
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#CorailFond'; $b.BorderBrush = Get-Brosse '#CorailBord'; $b.BorderThickness = 1
    $b.CornerRadius = 10; $b.Padding = '13,9'; $b.Margin = '0,6,30,8'
    $b.Child = New-TexteSelectionnable $t '#Corail' 13
    Add-AuFil $b
}
function Add-CartePermission($req) {
    $c = $script:Chat
    $b = New-Object Windows.Controls.Border; $b.Background = Get-Brosse '#AmbreFond'; $b.BorderBrush = Get-Brosse '#AmbreBord'; $b.BorderThickness = 1
    $b.CornerRadius = 12; $b.Padding = '14,11'; $b.Margin = '0,6,30,8'
    $sp = New-Object Windows.Controls.StackPanel
    $nom = [string]$req.request.tool_name
    $t = New-Object Windows.Controls.TextBlock; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#Ambre'; $t.FontWeight = 'SemiBold'
    $t.Text = "Qwen demande l'autorisation : $(if ($NomsOutils.ContainsKey($nom)) { $NomsOutils[$nom] } else { $nom })"
    [void]$sp.Children.Add($t)
    $det = if ($nom -eq 'Bash') { [string]$req.request.input.command } elseif ($req.request.input.file_path) { [string]$req.request.input.file_path } else { $req.request.input | ConvertTo-Json -Compress -Depth 4 }
    if ($det.Length -gt 4000) { $det = $det.Substring(0, 4000) + "…`n(encore $($det.Length - 4000) caractères, non affichés)" }
    $propose = try { Get-Proposition $nom $req.request.input } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) apercu : $($_.Exception.Message)" }
    $d = New-TexteSelectionnable $det '#Texte' 12.5 'Cascadia Mono, Consolas'; $d.Margin = $(if ($propose) { '0,6,0,4' } else { '0,6,0,10' })
    [void]$sp.Children.Add($d)
    $wp = New-Object Windows.Controls.WrapPanel
    $choix = @(, @('Autoriser', 'oui', 'BtnAccent'))
    if (@($req.request.permission_suggestions).Count) { $choix += , @("Toujours (jusqu'à la fin)", 'toujours', 'Btn') }
    $choix += , @('Refuser', 'non', 'BtnDanger')
    $carte = @{ req = $req; panneau = $wp; el = $b }
    if ($propose) { [void]$sp.Children.Add((New-ApercuAccord $carte $propose)) }
    foreach ($x in $choix) {
        $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource($x[2]); $bt.Content = $x[0]; $bt.Padding = '13,6'
        $bt.Tag = @{ carte = $carte; rep = $x[1] }
        $bt.Add_Click({ param($s) Send-ReponsePermission $s.Tag.carte $s.Tag.rep })
        [void]$wp.Children.Add($bt)
    }
    [void]$sp.Children.Add($wp)
    $b.Child = $sp
    Add-AuFil $b
    $c.Attente += , $carte
    Add-RepereTrace 'accord' "Accord demandé : $($det.Substring(0, [Math]::Min(70, $det.Length)) -replace '\s+', ' ')" $b
    $carte.outil = Get-OutilDemande $req; Set-AccordEtape $carte.outil 'attend'
    Set-ChatEtat 'Attend ta réponse' 'Jaune' $true
    if (!$ModeTest -and !(Test-FilVisible)) { Send-Notif 'Qwen attend ta permission' "$nom : $(if ($det.Length -gt 90) { $det.Substring(0, 90) + '…' } else { $det })" }
}
function Send-ReponsePermission($carte, [string]$rep) {
    $c = $script:Chat
    $r = $carte.req
    $reponse = if ($rep -eq 'non') { @{ behavior = 'deny'; message = "L'utilisateur a refusé cette action." } }
               else { $x = @{ behavior = 'allow'; updatedInput = $r.request.input }; if ($rep -eq 'toujours') { $x.updatedPermissions = @($r.request.permission_suggestions) }; $x }
    if (-not (Send-VersClaude @{ type = 'control_response'; response = @{ subtype = 'success'; request_id = $r.request_id; response = $reponse } })) {
        Add-Erreur "Réponse non transmise. Vérifie la connexion avant de réessayer."
        return
    }
    Set-AccordEtape $carte.outil $rep
    $carte.panneau.Children.Clear()
    $t = New-Object Windows.Controls.TextBlock; $t.Text = @{ oui = 'Autorisé'; toujours = 'Autorisé pour le reste de la conversation'; non = 'Refusé' }[$rep]
    $t.Foreground = Get-Brosse $(if ($rep -eq 'non') { $Couleurs.Rouge } else { $Couleurs.Vert }); [void]$carte.panneau.Children.Add($t)
    $carte.el.BorderBrush = Get-Brosse '#Trait'
    if ($carte.apercu) { $carte.apercu.Repondu = $true; Set-ApercuAccord $carte.apercu 'replie' }
    $c.Attente = @($c.Attente | Where-Object { $_ -ne $carte })
    if ($c.Occupe) { Set-ChatEtat 'Qwen travaille…' 'Bleu' $true }
}
