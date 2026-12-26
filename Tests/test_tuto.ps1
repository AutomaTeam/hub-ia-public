if (-not $ModeTest) { throw 'Test requis' }
# Tuto vidéo : proposé une seule fois, lisible par Windows (sans le son), chapitres cliquables, accès depuis Réglages et Ctrl+K
function Assert-Vrai($ok, [string]$quoi) { if (-not $ok) { throw "ECHEC : $quoi" } }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)) }
function Wait-Tuto([scriptblock]$quand, [double]$sec = 15) {   # laisse vivre l'interface en attendant
    $fin = (Get-Date).AddSeconds($sec)
    while (-not (& $quand) -and (Get-Date) -lt $fin) { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle'); Start-Sleep -Milliseconds 30 }
    return [bool](& $quand)
}
$gardeVu = $HP.tutoVu
try {
    $infos = Read-Tuto; $titres = @($infos.chapitres | ForEach-Object titre)
    Assert-Vrai ((Test-Path $TutoVideo) -and $titres.Count -ge 8 -and $infos.chapitres[0].t -eq 0) 'fichiers du tuto'
    $prec = -1; foreach ($c0 in $infos.chapitres) { Assert-Vrai ($c0.t -gt $prec -and $c0.t -lt $infos.duree) 'ordre des chapitres'; $prec = $c0.t }

    # accueil : proposé, masquable
    Select-PageHub 'claude'; $u = $script:Chat.Ui
    $script:HP.tutoVu = $false; Update-AccueilChat
    Assert-Vrai ($u.CTuto.Visibility -eq 'Visible') 'proposé sur l''accueil'
    Invoke-Clic $u.CTutoNon
    Assert-Vrai ($HP.tutoVu -and $u.CTuto.Visibility -eq 'Collapsed') 'masqué'
    $script:HP.tutoVu = $false; Update-AccueilChat
    Assert-Vrai (@(Get-AccesHub | Where-Object Cible -eq 'tuto').Count -eq 1 -and $Ui.CarteTuto.Visibility -eq 'Visible' -and $Ui.TutoAide.Text -match '\d:\d\d') 'Réglages et Ctrl+K'

    # lecture réelle
    Invoke-Clic $u.CTutoVoir
    $t = $script:Tuto
    Assert-Vrai ($t -and $t.Video.IsMuted -and $HP.tutoVu -and $u.CTuto.Visibility -eq 'Collapsed') 'ouvert, plus proposé'
    Assert-Vrai ($t.Boutons.Count -eq $titres.Count) 'chapitres'
    if (-not (Wait-Tuto { $t.Pret -or $t.Echec.IsVisible })) { throw 'ECHEC : la vidéo ne répond pas' }
    Assert-Vrai ($t.Pret -and $t.Video.NaturalVideoWidth -eq 1920 -and $t.Video.HasAudio) 'vidéo et son lisibles'
    Assert-Vrai ([Math]::Abs($t.Duree - $infos.duree) -lt 0.6) "durée : $($t.Duree) au lieu de $($infos.duree)"
    Assert-Vrai (Wait-Tuto { $t.Video.Position.TotalSeconds -gt 0.3 }) 'la lecture avance'
    Invoke-Clic $t.Boutons[5]; Assert-Vrai ($t.Chapitre -eq 5) "chapitre surligné : $($t.Chapitre)"
    Assert-Vrai (Wait-Tuto { [Math]::Abs($t.Video.Position.TotalSeconds - $infos.chapitres[5].t) -lt 1.5 } 3) "chapitre atteint : $($t.Video.Position)"
    Update-Tuto; Assert-Vrai ($t.Chapitre -eq 5) 'chapitre gardé'
    Invoke-Clic $t.Pause; Assert-Vrai (-not $t.Joue -and $t.Pause.Content -eq 'Lecture') 'pause'
    Move-Tuto 99999; Assert-Vrai ($t.Video.Position.TotalSeconds -le $t.Duree) 'pas au-delà de la fin'
    Set-LectureTuto $true; Assert-Vrai (Wait-Tuto { $t.Fini }) 'fin'
    Assert-Vrai ($t.Pause.Content -eq 'Revoir') 'revoir'
    Invoke-Clic $t.Pause; Assert-Vrai ($t.Joue -and (Wait-Tuto { $t.Video.Position.TotalSeconds -lt 2 } 3)) 'relancé du début'
    Show-Tuto; Assert-Vrai ([object]::ReferenceEquals($t, $script:Tuto)) 'une seule fenêtre'
    Show-EchecTuto; Assert-Vrai ($t.Echec.Visibility -eq 'Visible' -and -not $t.Pause.IsEnabled) 'PC sans lecteur : autre logiciel proposé'
    $t.Win.Close(); Assert-Vrai (-not $script:Tuto -and -not $t.Horloge.IsEnabled) 'fermé'
} finally { if ($script:Tuto) { $script:Tuto.Win.Close() }; $script:HP.tutoVu = $gardeVu; Update-AccueilChat }
