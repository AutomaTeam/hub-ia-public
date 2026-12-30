if (-not $ModeTest) { throw 'Test requis' }
# Git et relecture dans la discussion : annonces, version en fin de réponse, correction, ignorer, ouvrir un passage. Sans Qwen.
$c = $script:Chat; $u8 = New-Object Text.UTF8Encoding($false)
$gardeConfig = $QwenConfigDir; $gardeDossier = $c.Dossier; $gardeId = $c.SessionId
$base = Join-Path $Test 'git-discussion'; $projet = Join-Path $base 'projet été'
foreach ($d in "$base\config\git-projet", "$projet\src", "$projet\.git") { [void][IO.Directory]::CreateDirectory($d) }
function Verif([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Git et relecture : $quoi" } }
function Get-Fil { @($c.Ui.CFil.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -or $_.Text } | ForEach-Object { [string]$_.Text }) -join "`n" }
function Set-Etat($e) { [IO.File]::WriteAllText("$base\config\git-projet\$($c.SessionId).json", ($e | ConvertTo-Json -Depth 5), $u8) }
$envoyes = New-Object Collections.ArrayList; $textes = New-Object Collections.ArrayList
$gardeEnvoi = ${function:Send-MessageChat}; $gardeTexte = ${function:Show-Texte}
try {
    $script:QwenConfigDir = "$base\config"; $c.Dossier = $projet
    function script:Send-MessageChat { [void]$envoyes.Add([string]$script:Chat.Ui.CSaisie.Text); $script:Chat.Ui.CSaisie.Clear() }
    function script:Show-Texte([string]$titre, [string]$texte) { [void]$textes.Add("$titre`n$texte") }

    # annonce : une seule fois par discussion, avec les fichiers laissés de côté
    $c.SessionId = 'gitt-0001'; $c.GitAnnonce = ''
    Show-DebutGitChat   # pas d'état : rien
    Set-Etat @{ etat = 'cree'; nouveau = $true; raison = ''; ecartes = @(@{ chemin = '.env'; raison = 'fichier de secrets (.env)' }); version = $null; heure = 'h1' }
    $n = $c.Ui.CFil.Children.Count; Show-DebutGitChat; Show-DebutGitChat
    Verif ($c.Ui.CFil.Children.Count -eq $n + 2) "annonce répétée ou absente ($($c.Ui.CFil.Children.Count - $n))"
    Verif ((Get-Fil) -match 'Git est maintenant actif' -and (Get-Fil) -match '\.env') 'texte de l''annonce'
    $c.SessionId = 'gitt-0002'; Set-Etat @{ etat = 'refuse'; nouveau = $true; raison = 'Racine d''un disque.'; ecartes = @(); version = $null; heure = 'h2' }
    Show-DebutGitChat; Verif ((Get-Fil) -match 'Pas de versions Git ici\. Racine') 'refus expliqué'

    # fin de réponse : la version est dite une fois, une erreur aussi, rien sinon
    Set-Etat @{ etat = 'existant'; ecartes = @(); version = @{ etat = 'enregistre'; fichiers = 3 }; heure = 'h3' }
    Verif ((Get-NoteVersionGit) -match 'version Git enregistrée \(3 fichiers\)') 'note de version'
    Verif ((Get-NoteVersionGit) -eq '') 'note répétée'
    # secret apparu dans une réponse : signalé une fois, pas à chaque réponse
    $n = $c.Ui.CFil.Children.Count
    foreach ($h in 'h3b', 'h3c') { Set-Etat @{ etat = 'existant'; ecartes = @(); version = @{ etat = 'enregistre'; fichiers = 1; ecartes = @(@{ chemin = 'cle.txt'; raison = 'contient un jeton' }) }; heure = $h }; [void](Get-NoteVersionGit) }
    Verif ($c.Ui.CFil.Children.Count -eq $n + 1 -and (Get-Fil) -match 'cle\.txt') 'fichier écarté pendant la réponse'
    Set-Etat @{ etat = 'existant'; ecartes = @(); version = @{ etat = 'erreur'; raison = 'dépôt occupé' }; heure = 'h4' }
    Verif ((Get-NoteVersionGit) -match 'non enregistrée : dépôt occupé') 'erreur de version'
    [IO.File]::WriteAllText("$base\config\git-projet\$($c.SessionId).json", '{abime'); Verif ((Get-NoteVersionGit) -eq '') 'état abîmé'

    # relecture terminée : carte, puis correction automatique si la relecture l'était, sans écraser un brouillon
    $k = @{ id = 'abcdef0123456789'; titre = 'Total faux'; gravite = 'bloquant'; fichier = 'src/a.py'; ligne = 2; probleme = 'p'; correction = 'c'; sur = $true; origine = 'modele' }
    $doute = @{ id = '0123456789abcdef'; titre = 'Peut-être'; gravite = 'mineur'; fichier = 'src/a.py'; ligne = 1; probleme = 'p'; correction = 'c'; sur = $false; origine = 'modele' }
    [IO.File]::WriteAllText("$projet\src\a.py", "un`ndeux`ntrois`n", $u8)
    foreach ($cas in @(@($true, '', 1), @($false, '', 0), @($true, 'brouillon', 0))) {
        $envoyes.Clear(); $c.RelectureAuto = $cas[0]; $c.Ui.CSaisie.Text = $cas[1]; $c.SuiteRelecture = $false
        $c.FicRelecture = "$base\rapport.md"; $c.LogRelecture = "$base\rapport.log"; $c.RelectureDebut = (Get-Date).AddSeconds(-100); $c.RelecteurClaude = $false
        [IO.File]::WriteAllText($c.FicRelecture, 'rapport', $u8)
        [IO.File]::WriteAllText("$($c.FicRelecture).json", (@{ version = 1; source = 'qwen'; niveau = 'legere'; duree = 100; quoi = 'x'; constats = @($k, $doute); ecartes = @{ generes = 0; non_relus = @() }; ignores = 0 } | ConvertTo-Json -Depth 6), $u8)
        $n = $c.Ui.CFil.Children.Count; Complete-RelectureChat
        Verif ($c.Ui.CFil.Children.Count -gt $n) 'carte absente'
        Verif ($envoyes.Count -eq $cas[2]) "correction automatique ($($cas -join ', ')) : $($envoyes.Count)"
        Verif (-not (Test-Path "$($c.FicRelecture).json") -and -not (Test-Path $c.FicRelecture)) 'fichiers de relecture laissés'
        if ($cas[2]) { Verif ($envoyes[0] -match 'Total faux' -and $envoyes[0] -notmatch 'Peut-être' -and $c.SuiteRelecture) 'message de correction' }
        Verif ($c.Ui.CSaisie.Text -eq $(if ($cas[2]) { '' } else { $cas[1] })) 'brouillon'
    }
    $c.Ui.CSaisie.Clear()

    # ignorer puis annuler
    $o = [pscustomobject]$k
    Set-ConstatIgnoreChat $o $true
    $m = @(Get-ChildItem "$base\config\relectures\memoire" -Filter *.json)[0].FullName
    Verif ([IO.File]::ReadAllText($m) -match $k.id) 'constat ignoré'
    Set-ConstatIgnoreChat $o $false; Verif ([IO.File]::ReadAllText($m) -notmatch $k.id) 'constat rétabli'

    # ouvrir : passage en lecture seule, jamais hors du projet, aussi depuis un sous-dossier du dépôt
    Open-ConstatChat $o; Verif ($textes.Count -eq 1 -and $textes[0] -match '(?m)^>\s+2\s+deux') 'passage montré'
    $c.Dossier = "$projet\src"; Open-ConstatChat $o; Verif ($textes.Count -eq 2) 'depuis un sous-dossier'
    [IO.File]::WriteAllText("$base\secret.txt", 'x'); $o.fichier = '../secret.txt'; Open-ConstatChat $o; Verif ($textes.Count -eq 2) 'fichier hors du projet'
} finally {
    ${function:script:Send-MessageChat} = $gardeEnvoi; ${function:script:Show-Texte} = $gardeTexte
    $script:QwenConfigDir = $gardeConfig; $c.Dossier = $gardeDossier; $c.SessionId = $gardeId; $c.SuiteRelecture = $false
}
'Git et relecture dans la discussion : ok'
