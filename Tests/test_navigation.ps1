if (-not $ModeTest) { throw 'Test requis' }
# Navigation par discussions : ouverture, liste par projet, choix sous le message, réglages changés en route.
# Aucun serveur, aucun Claude Code, aucun vrai réglage modifié.
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
$script:Preps = New-Object Collections.ArrayList; $script:Arrets = 0
function Start-PreparationChat([string]$id) { $script:Chat.Reglages = Get-SignatureReglages; $script:Chat.EchecPrep = $false; $script:Chat.Prep = @{ HasExited = $false }; [void]$script:Preps.Add($id) }
function Stop-ClaudeChat { $script:Chat.Prep = $null; $script:Chat.Proc = $null; $script:Arrets++ }
function Send-VersClaude($o) { return $true }
$garde = [ordered]@{}; foreach ($k in $P.Keys) { $garde[$k] = $P[$k] }
$vraies = Join-Path $QwenConfigDir 'lanceur.json'
$prefsAvant = if (Test-Path $vraies) { [IO.File]::ReadAllText($vraies) } else { '' }
$configAvant = $QwenConfigDir
try {
    # deux projets d'essai, avec de fausses discussions
    $A = Join-Path $Test 'Projet Alpha'; $B = Join-Path $Test 'Projet Beta'
    $QwenConfigDir = Join-Path $Test 'config'
    function New-Fausse($dossier, $id, $texte, $minutes) {
        $d = Join-Path $QwenConfigDir ('projects\' + ($dossier -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $d, $dossier | Out-Null
        $f = Join-Path $d "$id.jsonl"
        [IO.File]::WriteAllText($f, (@{ type = 'user'; cwd = $dossier; message = @{ role = 'user'; content = $texte } } | ConvertTo-Json -Compress -Depth 5) + "`n")
        [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$minutes))
    }
    1..7 | ForEach-Object { New-Fausse $A "a$_" "Demande alpha $_" ($_ * 10) }
    1..2 | ForEach-Object { New-Fausse $B "b$_" "Demande beta $_" ($_ * 100) }
    $script:P.dossiers = @($A, $B); $script:P.permissions = 'manual'; $script:P.web = $false
    Close-FilChat; Update-Projet

    # Coque : remplacée par le contenu, liste remplie, fermeture de nouveau possible
    Assert-Vrai ($script:HubPret -and $Win.Content -eq $ContenuHub -and $Ui.HubRail.ActualWidth -eq 264 -and $Ui.ConvListe.Children.Count -gt 0) 'contenu pose dans la coque'
    Assert-Vrai (-not @($Ui.GetEnumerator() | Where-Object { $_.Key -cin 'HubRail','ChatHost','Page1','Page7','ACpu','FFText','ToastBox' -and -not $_.Value })) 'elements nommes'

    # Ouverture : la discussion vide, prête à écrire, sans rien lancer
    $script:PreparationEssai = $true
    Select-PageHub 'claude'; Wait-Rendu
    $c = $script:Chat
    Assert-Vrai ($Ui.ChatHost.IsVisible -and $c.Ui.CStarter.IsVisible -and $c.Ui.CWelcome.Text -match 'Projet Alpha') 'accueil'
    Assert-Vrai ((Test-FilVierge) -and $script:Preps.Count -eq 0 -and $Ui.RailChat.Visibility -eq 'Collapsed') 'rien de lance a l''ouverture'

    # Liste : par projet, 5 au plus, « Afficher plus »
    function Get-Rail { @($Ui.ConvListe.Children | ForEach-Object { if ($_ -eq $Ui.RailChat) { '>' + $Ui.RailChatTitle.Text } elseif ($_.Content -is [Windows.Controls.TextBlock]) { $_.Content.Text } else { '#' + $_.Content.Children[1].Text } }) }
    $r = Get-Rail
    Assert-Vrai (($r -join '|') -eq '#Projet Alpha|Demande alpha 1|Demande alpha 2|Demande alpha 3|Demande alpha 4|Demande alpha 5|Afficher plus (2)|#Projet Beta|Demande beta 1|Demande beta 2') "liste : $($r -join '|')"
    Invoke-Clic @($Ui.ConvListe.Children)[6]
    Assert-Vrai ((Get-Rail) -contains 'Demande alpha 7' -and (Get-Rail) -contains 'Afficher moins') 'afficher plus'
    Invoke-Clic (@($Ui.ConvListe.Children) | Where-Object { $_.Content.Text -eq 'Afficher moins' })

    # Lire une ancienne discussion d'un autre projet : le projet suit, elle est à sa place, rien n'est lancé
    Invoke-Clic (@($Ui.ConvListe.Children) | Where-Object { $_.Content.Text -eq 'Demande beta 2' })
    $r = Get-Rail
    Assert-Vrai ($script:Chat.SessionId -eq 'b2' -and $script:Chat.Dossier -eq $B -and $P.dossiers[0] -eq $B -and $c.Ui.CProjetNom.Text -eq 'Projet Beta') 'ouvrir une discussion'
    Assert-Vrai ($r[-1] -eq '>Demande beta 2' -and $r[-2] -eq 'Demande beta 1' -and $Ui.RailChat.IsVisible) "discussion ouverte a sa place : $($r -join '|')"
    Assert-Vrai ($script:Preps.Count -eq 0 -and -not $c.Ui.CStarter.IsVisible) 'lire ne lance rien'
    # première lettre : la session se prépare, une seule fois, dans la même discussion
    $c.Ui.CSaisie.Text = 'E'; $c.Ui.CSaisie.Text = 'Et'
    Assert-Vrai ($script:Preps.Count -eq 1 -and $script:Preps[0] -eq 'b2') 'preparation a la premiere lettre'

    # Réglage changé avant l'envoi : annoncé, puis la session repart dans la même discussion
    $c.Prep = $null; $c.Proc = @{ HasExited = $false }; $c.FinSortie = $true; $c.FinErr = $true; $script:Arrets = 0
    $c.Ui.CPerm.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $c.Ui.CPerm))
    $menu = @($c.Ui.CChoix.Children)
    Assert-Vrai ($menu.Count -eq $Permissions.Count -and $c.Ui.CMenuChoix.IsOpen) 'menu des autorisations'
    Invoke-Clic ($menu | Where-Object { $_.Tag.valeur -eq 'plan' })
    Assert-Vrai ($P.permissions -eq 'plan' -and $c.Ui.CPermNom.Text -eq 'Plan' -and -not $c.Ui.CMenuChoix.IsOpen) 'choix d''une autorisation'
    Assert-Vrai ($c.Ui.CAide.Text -match 'prochain message' -and $c.Ui.CAide.Text -notmatch 'redémarre') "annonce : $($c.Ui.CAide.Text)"
    Send-MessageChat
    Assert-Vrai ($script:Arrets -eq 1 -and $script:Preps.Count -eq 2 -and $script:Preps[1] -eq 'b2' -and $c.EnAttente -and $c.Ui.CSaisie.Text -eq 'Et') 'relance avec les nouveaux reglages'
    $c.Prep = $null; $c.Proc = @{ HasExited = $false }; $c.FinSortie = $true; $c.FinErr = $true; Set-AttenteChat $false; Send-MessageChat -ApresPreparation
    Assert-Vrai ($script:Arrets -eq 1 -and -not $c.Ui.CSaisie.Text -and $c.Occupe -and -not $c.Ui.CAide.Text) 'message envoye'
    # pas de coupure tant que Qwen travaille, ni quand rien n'a changé
    $RbPerm['manual'].IsChecked = $true; $c.Ui.CSaisie.Text = 'Suite'; Send-MessageChat
    Assert-Vrai ($script:Arrets -eq 1 -and $c.EnFile -eq 1) 'pas de coupure pendant une reponse'
    Set-ChatOccupe $false; $RbPerm['plan'].IsChecked = $true; $c.Ui.CSaisie.Text = 'Encore'; Send-MessageChat
    Assert-Vrai ($script:Arrets -eq 1) 'reglage revenu : pas de relance'
    Set-ChatOccupe $false

    # Nouvelle discussion depuis le « + » d'un projet, puis changement de projet : le brouillon suit
    Stop-ClaudeChat
    Invoke-Clic (@($Ui.ConvListe.Children) | Where-Object { $_.Tag -is [string] -and $_.Tag -eq $A } | Select-Object -First 1)
    Assert-Vrai ((Test-FilVierge) -and $script:Chat.Dossier -eq $A -and $Ui.RailChat.Visibility -eq 'Collapsed') 'nouvelle discussion dans un projet'
    $c.Ui.CSaisie.Text = 'Brouillon'; $n = $script:Preps.Count
    Assert-Vrai ($Ui.RailChat.IsVisible -and (Get-Rail)[1] -eq '>Nouvelle discussion') "brouillon dans la liste : $((Get-Rail) -join '|')"
    Set-ProjetChat $B
    Assert-Vrai ($script:Chat.Dossier -eq $B -and $c.Ui.CSaisie.Text -eq 'Brouillon' -and $c.Ui.CWelcome.Text -match 'Beta' -and $script:Preps.Count -eq $n + 1 -and $script:Preps[-1] -eq '') 'le brouillon suit le projet'

    # Préparation en échec : pas de nouvel essai à chaque lettre
    $c.Prep = $null; Set-EchecPreparationChat 'Essai'; $n = $script:Preps.Count
    $c.Ui.CSaisie.Text = 'Brouillon !'; Assert-Vrai ($script:Preps.Count -eq $n) 'echec : pas de boucle'
    $c.Ui.CSaisie.Clear(); Stop-ClaudeChat

    # Écriture refusée : ce n'est pas une modification (pas de relecture automatique) ; écriture faite : si
    foreach ($cas in @('refus', $true), @('fait', $false)) {
        $c.Modifie = $false
        Read-EvenementChat ([pscustomobject]@{ type = 'assistant'; message = [pscustomobject]@{ content = @([pscustomobject]@{ type = 'tool_use'; id = $cas[0]; name = 'Write'; input = [pscustomobject]@{ file_path = 'x.txt' } }) } })
        Read-EvenementChat ([pscustomobject]@{ type = 'user'; message = [pscustomobject]@{ content = @([pscustomobject]@{ type = 'tool_result'; tool_use_id = $cas[0]; is_error = $cas[1]; content = 'x' }) } })
        Assert-Vrai ([bool]$c.Modifie -ne $cas[1]) "ecriture $($cas[0])"
    }
    $c.Modifie = $false
    # Du code dans du gras
    $runs = @((ConvertTo-Document 'C''est dans **`joueur.gd`, ligne 3** du jeu').Blocks.FirstBlock.Inlines)
    Assert-Vrai ((($runs | ForEach-Object Text) -join '|') -eq "C'est dans |joueur.gd|, ligne 3| du jeu" -and [string]$runs[2].FontWeight -eq 'SemiBold' -and [string]$runs[1].FontFamily -match 'Mono|Consolas') "code dans du gras : $(($runs | ForEach-Object Text) -join '|')"

    # Une variable locale $p de l'appelant ne doit pas masquer les réglages ($P et $p sont la même pour PowerShell)
    function Test-Masque { $p = 'masque'; Set-ChatOccupe $false; Update-ChoixChat; Update-Conversations -Force; Sync-ProjetChat; [void](Test-ReglagesPerimes) }
    $c.Proc = @{ HasExited = $false }; $c.FinSortie = $true; $c.FinErr = $true; $c.Reglages = Get-SignatureReglages; Test-Masque
    Assert-Vrai ($c.Ui.CPermNom.Text -eq 'Plan' -and -not $c.Ui.CAide.Text) 'reglages masques par une variable locale'
    Stop-ClaudeChat

    # Autorisation changée pendant la préparation : la session préparée avec l'ancienne n'est jamais lancée
    $c.Reglages = Get-SignatureReglages; $c.FicPrep = Join-Path $Test 'prep.json'; $c.LogPrep = Join-Path $Test 'prep.log'; $n = $script:Preps.Count
    [IO.File]::WriteAllText($c.FicPrep, '{"exe":"introuvable.exe","permissions":"plan","args":[]}')
    $RbPerm['manual'].IsChecked = $true; Start-ClaudeChat
    Assert-Vrai ($script:Preps.Count -eq $n + 1 -and -not $c.Proc -and $c.Reglages -eq (Get-SignatureReglages)) 'reglage change pendant la preparation'
    Stop-ClaudeChat

    # Options du projet, et retour
    Select-PageHub 'claude' -Options
    Assert-Vrai ($Ui.Page1.IsVisible -and -not $Ui.ChatHost.IsVisible) 'options'
    Invoke-Clic $Ui.BtnRetourFil
    Assert-Vrai ($Ui.ChatHost.IsVisible -and -not $Ui.Page1.IsVisible) 'retour a la discussion'

    # Cinq entrées : chaque page est à un clic de la sienne, une seule entrée et une seule page cochées
    function Get-Cochees($d) { return (@($d.Keys | Where-Object { $d[$_].IsChecked }) -join ',') }
    Assert-Vrai ((@($Ui.NavBas.Children | ForEach-Object { [Windows.Automation.AutomationProperties]::GetName($_) }) -join ',') -eq 'Discussions,Projets,Modèles,Qwen,Réglages') 'cinq entrees'
    foreach ($k in $Pages.Keys) { Assert-Vrai ([bool]$EntreeDe[$k]) "page sans entree : $k" }
    $AgentsPresents = $true   # la copie d'essai n'a pas leurs modèles
    Select-PageHub 'serveur'
    Assert-Vrai ((Get-Cochees $NavEntree) -eq 'serveur' -and (Get-Cochees $NavRb) -eq 'serveur' -and $Ui.SousNav.IsVisible -and (@($Ui.SousNav.Children | ForEach-Object Tag) -join ',') -eq 'serveur,agents') "pages de Qwen : $(Get-Cochees $NavEntree) / $(Get-Cochees $NavRb) / $($Ui.SousNav.IsVisible) / $(@($Ui.SousNav.Children | ForEach-Object Tag) -join ',')"
    $Ui.SousNav.Children[1].IsChecked = $true; Wait-Rendu
    Assert-Vrai ($script:PageCourante -eq 'agents' -and (Get-Cochees $NavEntree) -eq 'serveur' -and (Get-Cochees $NavRb) -eq 'agents') 'page voisine'
    Save-ImageElement $Win.Content (Join-Path $Test 'voisines.png')
    Select-PageHub 'outils'; Assert-Vrai (-not $Ui.SousNav.IsVisible -and (Get-Cochees $NavEntree) -eq 'outils') 'entree sans page voisine'
    Invoke-Clic $NavEntree['serveur']; Assert-Vrai ($script:PageCourante -eq 'agents') 'retour a la derniere page vue'
    Select-PageHub 'claude'; Assert-Vrai (-not (Get-Cochees $NavEntree) -and -not $Ui.SousNav.IsVisible) 'retour a la discussion'

    # Fenêtre étroite : icônes seules, la discussion ouverte garde la sienne
    Open-Discussion $A 'a3'; $Win.Width = 1000; Wait-Rendu
    Assert-Vrai ($Ui.HubRail.ActualWidth -eq 70 -and -not $Ui.ConvListe.IsVisible -and $Ui.RailChat.IsVisible -and $Ui.RailChatIcone.IsVisible -and $Ui.ListeIcone.IsVisible) 'barre etroite'
    $Win.Width = 1390; Wait-Rendu
    Assert-Vrai ($Ui.HubRail.ActualWidth -eq 264 -and (Get-Rail)[3] -eq '>Demande alpha 3') "retour en large : $((Get-Rail) -join '|')"

    # Toutes les discussions : tous les projets, sans les essais du dossier temporaire, sans figer la fenêtre
    $w = Show-ListeConversations -Recherche; $l = $w.Tag
    function Wait-Liste { $fin = (Get-Date).AddSeconds(15); do { Wait-Rendu; Start-Sleep -Milliseconds 15 } while (($l.pas.IsEnabled -or $l.champ.Tag.IsEnabled) -and (Get-Date) -lt $fin) }
    try {
        Wait-Liste
        $temporaire = $Test.StartsWith([IO.Path]::GetTempPath().TrimEnd('\'), 'OrdinalIgnoreCase')
        Assert-Vrai ($l.sp.Children.Count -eq $(if ($temporaire) { 0 } else { 9 })) 'essais temporaires caches'
        # même liste, essais compris : ordre des dates, dossier relu, puis recherche et recherche abandonnée
        function New-RechercheDiscussions([string]$texte, [int]$max) { [QwenUi.Natif+RechercheDiscussions]::new((Join-Path $QwenConfigDir 'projects'), $texte, '', $max) }
        $l.champ.Text = 'x'; Wait-Liste
        Assert-Vrai ($l.sp.Children.Count -eq 9 -and $l.entete.Text -match '^9 discussions' -and $l.sp.Children[0].Tag.id -eq 'a1' -and $l.sp.Children[8].Tag.cwd -eq $B) "liste complete : $($l.entete.Text)"
        $l.champ.Text = 'introuvable'; $l.champ.Text = 'BETA'; Wait-Liste
        Assert-Vrai ($l.sp.Children.Count -eq 2 -and $l.entete.Text -match '2 conversations') "recherche : $($l.entete.Text)"
        $l.champ.Text = 'introuvable'; Wait-Liste
        Assert-Vrai ($l.sp.Children.Count -eq 0 -and $l.entete.Text -match 'aucune') 'recherche sans resultat'
    } finally { $w.Close() }
    Assert-Vrai (-not $l.pas.IsEnabled -and $l.cherche.Finie) 'recherche arretee avec la fenetre'
    Close-FilChat
    $apres = if (Test-Path $vraies) { [IO.File]::ReadAllText($vraies) } else { '' }
    Assert-Vrai ($apres -ceq $prefsAvant -and $PrefsFile -ne $vraies -and $env:HUB_PREFS -eq $PrefsFile) 'vrais reglages intacts'
    Assert-Vrai (([IO.File]::ReadAllText($PrefsFile) | ConvertFrom-Json).permissions -eq $P.permissions) 'la preparation lit le choix affiche'
} finally {
    $script:PreparationEssai = $false; $QwenConfigDir = $configAvant
    if ($script:Chat) { Close-FilChat }
    foreach ($k in $garde.Keys) { $script:P[$k] = $garde[$k] }
    Update-Projet
}
