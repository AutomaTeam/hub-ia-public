if (-not $ModeTest) { throw 'Test requis' }
# Ctrl+K : discussions, pages, commandes et question au même endroit ; classement, aperçu, clavier, actions immédiates.
function Test-Pal([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Palette : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Touche($el, [string]$k) {
    $e = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($el), 0, [Windows.Input.Key]$k)
    $e.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent; $el.RaiseEvent($e); Wait-Rendu
}
function Start-PreparationChat([string]$id) { }
function Send-VersClaude($o) { return $true }
$garde = [ordered]@{}; foreach ($k in $P.Keys) { $garde[$k] = $P[$k] }
$config = $QwenConfigDir; $rapide = $HP.rapide; $d = $null
try {
    $A = Join-Path $Test 'Boutique'; $QwenConfigDir = Join-Path $Test 'config-palette'
    $dc = Join-Path $QwenConfigDir ('projects\' + ($A -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $dc, $A | Out-Null
    function New-Fausse($id, $demande, $reponse, $minutes) {
        $f = Join-Path $dc "$id.jsonl"
        [IO.File]::WriteAllText($f, (@(@{ type = 'user'; cwd = $A; message = @{ role = 'user'; content = $demande } }, @{ type = 'assistant'; cwd = $A; message = @{ role = 'assistant'; content = @(@{ type = 'text'; text = $reponse }) } } | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 6 }) -join "`n") + "`n")
        [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$minutes))
    }
    New-Fausse 'p1' 'Ajoute un panier à la boutique' 'Le panier garde les articles.' 5
    New-Fausse 'p2' 'Corrige les horaires' 'Le zèbre mauve est corrigé.' 30
    1..8 | ForEach-Object { New-Fausse "v$_" "Vieille demande $_" 'Fait.' (100 + $_) }
    function New-RechercheDiscussions([string]$texte, [int]$max) { [QwenUi.Natif+RechercheDiscussions]::new((Join-Path $QwenConfigDir 'projects'), $texte, '', $max) }
    $script:P.dossiers = @($A); Close-FilChat; Update-Projet; Select-PageHub 'claude'; $script:Chat.Timer.Stop(); Update-Conversations -Force

    $t = [Diagnostics.Stopwatch]::StartNew(); $d = New-RechercheHub; $ouverture = $t.ElapsedMilliseconds
    $d.Owner = $null; $d.WindowStartupLocation = 'Manual'; $d.Left = -4000; $d.Top = 40; $d.ShowActivated = $false; $d.Show(); Wait-Rendu
    $l = $d.FindName('Choix'); $champ = $d.FindName('Recherche')
    function Attendre { $fin = (Get-Date).AddSeconds(8); do { Start-Sleep -Milliseconds 20; Wait-Rendu } while (($d.Tag.titres -or $d.Tag.chercherA -or $d.Tag.cherche) -and (Get-Date) -lt $fin) }
    function Groupes { @($l.Items | Where-Object Tete -eq 'Visible' | ForEach-Object Groupe) }
    # vide : récentes, quelques commandes, toutes les pages
    Test-Pal (((Groupes) -join '|') -eq 'Discussions récentes|Commandes|Pages et réglages' -and @($l.Items | Where-Object Groupe -eq 'Discussions récentes').Count -eq 6) "vide : $((Groupes) -join '|')"
    Test-Pal ($l.SelectedIndex -eq 0 -and $d.FindName('VTitre').Text -eq 'Ajoute un panier à la boutique' -and $d.FindName('VTexte').Text -match 'Qwen\nLe panier garde') "aperçu : $($d.FindName('VTexte').Text)"
    Save-ImageElement $d.Content (Join-Path $Test 'palette-vide.png')
    Attendre
    # titre d'une vieille discussion, puis mot du texte seulement (accents et ordre des mots libres dans les titres)
    $champ.Text = 'demande vieille 8'; Attendre
    Test-Pal ($l.Items[0].Valeur.Id -eq 'v8' -and $l.Items[0].Groupe -eq 'Discussions') "titre : $($l.Items[0].Titre)"
    $champ.Text = 'zèbre'; Attendre
    $x = @($l.Items | Where-Object Groupe -eq 'Dans le texte des discussions'); Test-Pal ($x.Count -eq 1 -and $x[0].Valeur.Id -eq 'p2') 'texte'
    $l.SelectedItem = $x[0]; Test-Pal ($d.FindName('VTexte').Text -match '1 passage' -and $d.FindName('VTexte').Text -match 'mauve') 'extrait du passage'
    Save-ImageElement $d.Content (Join-Path $Test 'palette-texte.png')
    # commandes et pages : le début du titre gagne ; « Demander à Qwen » reste proposé, à la fin
    foreach ($cas in @('rapi', 'Rapide'), @('mod', 'Modèle'), @('plan', 'Autorisations : Plan'), @('telephone', 'Accès depuis le téléphone')) {
        $script:HP.rapide = $false; $d.Tag.acces = @(Get-AccesHub); $champ.Text = $cas[0]; Wait-Rendu
        Test-Pal ($l.Items[0].Titre -like "$($cas[1])*" -and $l.Items[$l.Items.Count - 1].Titre -eq "Demander à Qwen : $($cas[0])") "$($cas[0]) : $($l.Items[0].Titre)"
    }
    $champ.Text = 'comment marche le panier ?'; Wait-Rendu; Test-Pal ($l.Items[0].Titre -like 'Demander à Qwen*') "question : $($l.Items[0].Titre)"
    $champ.Text = 'xq'; Attendre; Test-Pal ($l.Items.Count -eq 0 -and $d.FindName('Vide').IsVisible) 'aucun résultat'
    # clavier
    $champ.Text = ''; Wait-Rendu; Touche $champ 'Up'; Test-Pal ($l.SelectedIndex -eq $l.Items.Count - 1) 'flèche haut'; Touche $champ 'Down'; Test-Pal ($l.SelectedIndex -eq 0) 'flèche bas'
    # la ligne choisie ne bouge pas quand des passages arrivent
    $champ.Text = 'pan'; Wait-Rendu; $l.SelectedIndex = 1; $choisi = $l.SelectedItem; Attendre; Test-Pal ($l.SelectedItem.Titre -eq $choisi.Titre) "choix déplacé : $($choisi.Titre) -> $($l.SelectedItem.Titre)"
    # vitesse de la frappe
    $m = 1..5 | ForEach-Object { $t.Restart(); $champ.Text = "p$_"; $champ.Text = 'pa'; $t.ElapsedMilliseconds / 2 } | Sort-Object
    [IO.File]::WriteAllText((Join-Path $Test 'palette.txt'), "ouverture $ouverture ms ; une lettre $($m[2]) ms")
    Test-Pal ($m[2] -lt 120) "une lettre : $($m[2]) ms"
    $d.Close(); Test-Pal (-not $d.Tag.pas.IsEnabled) 'minuterie arrêtée'

    # ---------- agir ----------
    function Agir([string]$titre) { $a = @(Get-AccesHub | Where-Object Titre -like $titre)[0]; if (-not $a) { throw "Palette : absent : $titre" }; Open-AccesHub $a; Wait-Rendu }
    $script:HP.rapide = $false; Agir 'Rapide'; Test-Pal ($HP.rapide -and $script:Chat.Ui.CRapide.Content -match 'Rapide') 'Rapide'
    Agir 'Normal'; Test-Pal (-not $HP.rapide) 'Normal'
    $autre = @($Contextes.Keys | Where-Object { [int]$_ -ne $P.contexte })[0]; Agir $Contextes[$autre].court; Test-Pal ($P.contexte -eq [int]$autre) 'contexte'
    $script:P.permissions = 'manual'; Agir 'Autorisations : Plan'; Test-Pal ($P.permissions -eq 'plan') 'autorisations'
    Open-AccesHub (New-AccesDiscussion ([pscustomobject]@{ Id = 'p2'; Dossier = $A; Titre = 'x'; Date = Get-Date; Extrait = '' }) 'x'); Test-Pal ($script:Chat.SessionId -eq 'p2') 'ouvrir une discussion'
    # question : nouvelle discussion, message parti (la préparation l'attend) ; un brouillon déjà là n'est ni perdu ni envoyé
    Send-QuestionPalette 'Quelle heure ?'; $c = $script:Chat; Test-Pal (-not $c.Commence -and $c.EnAttente -and $c.Ui.CSaisie.Text -eq 'Quelle heure ?') 'question envoyée'
    Set-AttenteChat $false; $c.Ui.CSaisie.Text = 'Mon brouillon'; Send-QuestionPalette 'Et demain ?'
    Test-Pal (-not $c.EnAttente -and $c.Ui.CSaisie.Text -match '^Et demain \?\s+Mon brouillon$') "question et brouillon : $($c.Ui.CSaisie.Text)"
} finally {
    if ($d -and $d.IsVisible) { $d.Close() }
    $QwenConfigDir = $config; $script:HP.rapide = $rapide; $script:Brouillons = $null; Remove-Item -LiteralPath $FichierBrouillons -Force -ErrorAction SilentlyContinue
    if ($script:Chat) { Close-FilChat }
    foreach ($k in $garde.Keys) { $script:P[$k] = $garde[$k] }
    $RbCtx[[string]$P.contexte].IsChecked = $true; $RbPerm[[string]$P.permissions].IsChecked = $true
    Update-Projet
}
