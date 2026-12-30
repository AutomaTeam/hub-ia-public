# File de missions : « quand tu as fini ici, fais ceci dans l'autre projet ». Une à la fois, chacune dans sa propre discussion,
# avec les autorisations de son projet ; Git automatique en garde une version, donc tout reste réversible.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
# États : attente, encours, finie, echec (Qwen s'est arrêté sur une erreur), arretee (par l'utilisateur, ou Hub fermé).
$FichierMissions = Join-Path $QwenConfigDir 'hub-missions.json'
$MissionsMax = 40; $MissionReposSec = 20     # sans clavier ni souris, ou fenêtre du Hub derrière : la discussion peut changer
$script:Missions = $null; $script:MissionVue = [datetime]::MinValue; $script:MissionSeule = $null

function Get-Missions {
    if ($null -eq $script:Missions) {
        $script:Missions = New-Object Collections.Generic.List[object]
        try {
            foreach ($m in @([IO.File]::ReadAllText($FichierMissions) | ConvertFrom-Json | ForEach-Object { $_ })) {
                $h = @{}; foreach ($k in 'id', 'dossier', 'texte', 'etat', 'ajout', 'fin', 'session', 'bilan') { $h[$k] = [string]$m.$k }
                $h.vu = [bool]$m.vu
                if ($h.etat -eq 'encours') { $h.etat = 'arretee'; $h.bilan = 'Interrompue : le Hub a été fermé pendant ce travail.' }
                if ($h.id -and $h.texte) { $script:Missions.Add($h) }
            }
        } catch { }
    }
    return , $script:Missions
}
function Save-Missions {
    $l = Get-Missions
    while ($l.Count -gt $MissionsMax) { $v = @($l | Where-Object { $_.etat -notin 'attente', 'encours' })[0]; if (-not $v) { break }; [void]$l.Remove($v) }
    try {
        $tmp = "$FichierMissions.tmp"
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json $l.ToArray() -Depth 3), (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($FichierMissions)) { [IO.File]::Replace($tmp, $FichierMissions, [NullString]::Value) } else { [IO.File]::Move($tmp, $FichierMissions) }
    } catch { Show-Toast 'La file de missions n''a pas pu être enregistrée.' 'Rouge' }
    Update-MissionsAccueil
}
function Get-MissionEnCours { return @((Get-Missions) | Where-Object { $_.etat -eq 'encours' })[0] }
function Get-MissionsEnAttente { return , @((Get-Missions) | Where-Object { $_.etat -eq 'attente' }) }
function Get-TexteCourtMission([string]$t, [int]$n = 90) { $t = ($t -replace '\s+', ' ').Trim(); return $(if ($t.Length -gt $n) { $t.Substring(0, $n - 1) + '…' } else { $t }) }

# le message commencé devient une mission pour ce projet
function Add-Mission([string]$dossier) {
    $c = $script:Chat; $t = $c.Ui.CSaisie.Text.Trim()
    if (-not $t) { Show-Toast 'Écris d''abord ta demande, puis choisis le projet où Qwen la fera ensuite.' 'Jaune'; return }
    if ($c.Images.Count -or $c.Fichiers.Count) { Show-Toast 'Les pièces jointes ne peuvent pas attendre dans la file : retire-les, ou envoie ce message maintenant.' 'Jaune'; return }
    (Get-Missions).Add(@{ id = [guid]::NewGuid().ToString('N'); dossier = $dossier; texte = $t; etat = 'attente'; ajout = (Get-Date).ToString('s'); fin = ''; session = ''; bilan = ''; vu = $false })
    $c.Ui.CSaisie.Clear(); [void](Save-BrouillonChat)
    Save-Missions
    Show-Toast "Mission ajoutée pour $(Get-NomProjet $dossier). Qwen la commencera $(if (Test-ChatOccupe) { 'quand il aura fini ici' } else { 'dès que tu lui laisses la main' })." 'Vert'
}
function Get-LignesMission {
    @{ titre = 'Quand Qwen aura fini, faire ce message dans…' }
    foreach ($d in $script:P.dossiers) { @{ texte = (Get-NomProjet $d); detail = $d; valeur = $d; action = { param($v) Add-Mission $v } } }
    @{ texte = 'Choisir un autre dossier…'; action = { $d = Select-DossierProjet; if ($d) { Add-Mission $d } } }
}
# menu depuis un autre menu : le premier doit d'abord finir de se fermer
function Show-MenuPlusTard([scriptblock]$lignes) {
    $script:MenuSuivant = $lignes
    [void]$Win.Dispatcher.BeginInvoke([Action]{ $script:MenusFermes['CMenuChoix'] = $null; Open-MenuChoix $script:Chat.Ui.CAjouter @(& $script:MenuSuivant) }, 'Input')
}
$NomsMission = @{ attente = @('En attente', '#Gris'); encours = @('En cours', '#Glace'); finie = @('Terminée', '#Menthe'); echec = @('En panne', '#Corail'); arretee = @('Interrompue', '#Ambre') }
function Get-LignesMissions {
    $l = Get-Missions
    @{ titre = 'Missions' }
    if (-not $l.Count) { @{ texte = 'Aucune mission'; detail = 'Écris une demande, puis « + » et « Faire ensuite, dans un projet… ».'; inactif = $true } }
    foreach ($m in @($l | Sort-Object { @{ encours = 0; attente = 1 }[$_.etat] + 2 * [int]($_.etat -notin 'encours', 'attente') } | Select-Object -First 12)) {
        @{ texte = "$(Get-NomProjet $m.dossier) · $(Get-TexteCourtMission $m.texte 48)"; valeur = $m
           detail = $NomsMission[$m.etat][0] + $(if ($m.etat -eq 'attente') { '. Clique pour la retirer et la remettre dans ton message.' } elseif ($m.bilan) { ' : ' + (Get-TexteCourtMission $m.bilan 150) } else { '' })
           action = { param($v) Open-Mission $v } }
    }
    if (@($l | Where-Object { $_.etat -notin 'attente', 'encours' }).Count) {
        @{ trait = $true }
        @{ texte = 'Effacer les missions terminées'; detail = 'Les discussions restent dans la liste.'; action = { [void](Get-Missions).RemoveAll([Predicate[object]]{ param($m) $m.etat -notin 'attente', 'encours' }); Save-Missions } }
    }
}
function Open-Mission($m) {
    if ($m.etat -eq 'attente') {
        [void](Get-Missions).Remove($m); Save-Missions
        $s = $script:Chat.Ui.CSaisie; $s.Text = ($s.Text.TrimEnd() + "`r`n`r`n" + $m.texte).Trim(); $s.CaretIndex = $s.Text.Length; return
    }
    $m.vu = $true; Save-Missions
    if ($m.session) { Open-Discussion $m.dossier $m.session } else { Show-Toast 'Cette mission s''est arrêtée avant d''avoir une discussion.' 'Jaune' }
}

# ---------- déroulement ----------
# Rien ne démarre par-dessus un travail, une relecture, une question sans réponse ou un message commencé.
function Test-MissionPossible {
    $c = $script:Chat
    if (-not $c -or -not $c.Vue -or $c.Lecture -or $script:Lecture) { return $false }
    if ($c.Occupe -or $c.EnAttente -or $c.Prep -or $c.Relecture -or $c.Fond -gt 0 -or $c.Restaure -or @($c.Attente).Count -or $c.EchecPrep) { return $false }
    if ($c.Ui.CSaisie.Text.Trim() -or $c.Images.Count -or $c.Fichiers.Count) { return $false }
    if ($script:FilLabo.occupe -or $Sync.Etat.Busy) { return $false }
    return $true
}
function Step-Missions {
    if (([datetime]::UtcNow - $script:MissionVue).TotalSeconds -lt 2) { return }
    $script:MissionVue = [datetime]::UtcNow
    if (Get-MissionEnCours) {
        # Claude Code fermé ou jamais parti : sans réponse à attendre, la file ne reste pas bloquée
        if (Test-ChatTravaille) { $script:MissionSeule = $null }
        elseif (-not $script:MissionSeule) { $script:MissionSeule = [datetime]::UtcNow }
        elseif (([datetime]::UtcNow - $script:MissionSeule).TotalSeconds -ge 20) { $script:MissionSeule = $null; Complete-Mission 'echec' 'Qwen s''est arrêté avant la fin.' }
        return
    }
    $m = (Get-MissionsEnAttente)[0]
    if (-not $m -or -not (Test-MissionPossible)) { return }
    if ($Win.IsActive -and [QwenUi.Natif]::Repos() -lt $MissionReposSec) { return }
    Start-Mission $m
}
function Start-Mission($m) {
    if (-not (Test-Path -LiteralPath $m.dossier -PathType Container)) { $m.etat = 'echec'; $m.bilan = "Dossier introuvable : $($m.dossier)"; $m.fin = (Get-Date).ToString('s'); Save-Missions; return }
    Open-Discussion $m.dossier ''
    $c = $script:Chat
    if (-not $c -or $c.Commence -or $c.Dossier -ne $m.dossier) { return }
    if ($c.Ui.CSaisie.Text.Trim()) { return }       # un brouillon attendait dans ce projet : il passe avant
    $m.etat = 'encours'; $c.Mission = $m; $c.FinMission = $false
    [void](Add-Note '▸ Mission de ta file' '#Glace')
    $c.Ui.CSaisie.Text = $m.texte
    Save-Missions
    Send-MessageChat
}
# fin d'une réponse (Read-EvenementChat). La mission suivante attend encore la relecture automatique, s'il y en a une.
function Complete-Mission([string]$etat, [string]$bilan) {
    $c = $script:Chat; $m = $c.Mission
    if (-not $m) { return }
    $c.Mission = $null; $c.FinMission = $true
    $m.etat = $etat; $m.bilan = $bilan; $m.fin = (Get-Date).ToString('s'); $m.session = [string]$c.SessionId
    $m.vu = [bool](Test-FilVisible)
    Save-Missions
    $reste = (Get-MissionsEnAttente).Count
    if (-not $m.vu -and -not $reste) {
        $f = @((Get-Missions) | Where-Object { -not $_.vu -and $_.etat -notin 'attente', 'encours' })
        Send-Notif $(if ($f.Count -gt 1) { "$($f.Count) missions terminées" } else { 'Mission terminée' }) 'Le bilan t''attend dans le Hub.'
    }
}
# dernier texte écrit par Qwen dans ce tour
function Get-DernierTexteChat {
    $b = @($script:Chat.Blocs.Values | Where-Object { $_.type -eq 'text' -and $_.texte.Length })[-1]
    return $(if ($b) { [string]$b.texte } else { '' })
}

# ---------- accueil et rappel sous le message ----------
function Update-MissionsAccueil {
    $c = $script:Chat
    if (-not $c -or -not $c.Ui.CMissions) { return }
    $l = Get-Missions; $attente = @($l | Where-Object { $_.etat -in 'attente', 'encours' }).Count
    $c.Ui.CFile.Visibility = $(if ($attente) { 'Visible' } else { 'Collapsed' })
    $c.Ui.CFile.Content = $(if ($attente -gt 1) { "$attente missions" } else { '1 mission' })
    $voir = @($l | Where-Object { -not $_.vu -or $_.etat -in 'attente', 'encours' } | Select-Object -Last 4)
    $c.Ui.CMissions.Visibility = $(if ($voir.Count) { 'Visible' } else { 'Collapsed' })
    $c.Ui.CMissionsListe.Children.Clear()
    foreach ($m in $voir) {
        $n = $NomsMission[$m.etat]
        $b = New-Object Windows.Controls.Button; $b.Style = $c.Vue.FindResource('BtnMenu'); $b.Padding = '12,8'; $b.Tag = $m
        $s = New-Object Windows.Controls.StackPanel
        $t = New-Object Windows.Controls.TextBlock; $t.Text = "$(Get-NomProjet $m.dossier)  ·  $(Get-TexteCourtMission $m.texte)"; $t.FontSize = 13; $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = Get-Brosse '#Texte'; [void]$s.Children.Add($t)
        $t = New-Object Windows.Controls.TextBlock; $t.FontSize = 12; $t.TextWrapping = 'Wrap'; $t.Foreground = Get-Brosse '#Gris'; $t.Margin = '0,3,0,0'
        $r = New-Object Windows.Documents.Run $n[0]; $r.Foreground = Get-Brosse $n[1]; $t.Inlines.Add($r)
        if ($m.bilan) { $t.Inlines.Add((New-Object Windows.Documents.Run ('  ·  ' + (Get-TexteCourtMission $m.bilan 180)))) }
        [void]$s.Children.Add($t); $b.Content = $s
        [Windows.Automation.AutomationProperties]::SetName($b, "$($n[0]) : $(Get-NomProjet $m.dossier), $(Get-TexteCourtMission $m.texte)")
        $b.Add_Click({ param($src) Open-Mission $src.Tag })
        [void]$c.Ui.CMissionsListe.Children.Add($b)
    }
}
