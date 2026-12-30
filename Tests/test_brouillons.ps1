if (-not $ModeTest) { throw 'Test requis' }
# Brouillons gardés par discussion (et après un redémarrage), titres choisis ou proposés, épingles. Discussions inventées.
function Test-Br([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Brouillons : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
function Touche($el, [string]$k) {
    $e = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($el), 0, [Windows.Input.Key]$k)
    $e.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent; $el.RaiseEvent($e); Wait-Rendu
}
$script:Preps = 0; $script:Envois = 0
function Start-PreparationChat([string]$id) { $script:Preps++ }
function Send-VersClaude($o) { $script:Envois++; return $true }
function Get-CapacitesChat { return @{ vision = $true; tools = $true; fichiers = $true } }
$garde = [ordered]@{}; foreach ($k in $P.Keys) { $garde[$k] = $P[$k] }
$config = $QwenConfigDir
try {
    Test-Br ($FichierBrouillons -like "$Test*" -and $FichierDiscussions -like "$Test*") 'essai hors de son dossier'
    $A = Join-Path $Test 'Projet Alpha'; $B = Join-Path $Test 'Projet Beta'; $QwenConfigDir = Join-Path $Test 'config'
    function New-Fausse($dossier, $id, $texte, $minutes) {
        $d = Join-Path $QwenConfigDir ('projects\' + ($dossier -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $d, $dossier | Out-Null
        $f = Join-Path $d "$id.jsonl"
        [IO.File]::WriteAllText($f, (@{ type = 'user'; cwd = $dossier; message = @{ role = 'user'; content = @(@{ type = 'text'; text = $texte }, @{ type = 'text'; text = '<hub-project>secret</hub-project>' }) } } | ConvertTo-Json -Compress -Depth 6) + "`n")
        [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$minutes))
    }
    1..3 | ForEach-Object { New-Fausse $A "a$_" "Demande alpha $_" ($_ * 10) }
    New-Fausse $B 'b1' 'Même demande' 50; New-Fausse $B 'b2' 'Même demande' 60
    $script:P.dossiers = @($A, $B); $script:PreparationEssai = $true
    Close-FilChat; Update-Projet; Select-PageHub 'claude'; $c = $script:Chat; $c.Timer.Stop(); $s = $c.Ui.CSaisie

    # ---------- un brouillon par discussion ----------
    $s.Text = "Texte d'une nouvelle discussion"; Test-Br ($script:Preps -eq 1) 'écrire prépare Qwen'
    Test-Br (Save-BrouillonChat) 'enregistrement'
    $avantNote = [IO.File]::GetLastWriteTimeUtc($FichierBrouillons); [void](Save-BrouillonChat); Test-Br ([IO.File]::GetLastWriteTimeUtc($FichierBrouillons) -eq $avantNote) 'réécrit sans changement'
    function Confirm-Interdit { throw 'question posée pour un brouillon' }
    Open-Discussion $A 'a1'; Test-Br (-not $s.Text) 'brouillon montré dans une autre discussion'
    $s.Text = 'Suite pour a1'; $piece = Join-Path $Test 'note.txt'; [IO.File]::WriteAllText($piece, 'x'); Add-FichierChat $piece
    $bmp = [Windows.Media.Imaging.BitmapSource]::Create(4, 4, 96, 96, [Windows.Media.PixelFormats]::Bgr24, $null, (New-Object byte[] 48), 12); Add-ImageChat $bmp ''
    Open-Discussion $A 'a2'; Test-Br (-not $s.Text -and -not $c.Fichiers.Count -and -not $c.Images.Count) 'pièces jointes restées affichées'
    $script:Preps = 0
    Open-Discussion $A 'a1'
    Test-Br ($s.Text -eq 'Suite pour a1' -and @($c.Fichiers)[0].nom -eq 'note.txt' -and @($c.Images).Count -eq 1 -and -not @($c.Images)[0].chemin) "retour : $($s.Text), $(@($c.Fichiers).Count) fichier, $(@($c.Images).Count) image"
    Test-Br ($script:Preps -eq 0) 'retrouver un brouillon a lancé Qwen'
    $marque = @($Ui.ConvListe.Children | Where-Object { $_ -ne $Ui.RailChat -and $_.Content -is [Windows.Controls.DockPanel] -and @($_.Content.Children | Where-Object { $_.Text -eq 'brouillon' }).Count })
    Test-Br ($marque.Count -eq 1 -and $marque[0].Tag -eq $A) "marque dans la liste : $($marque.Count)"
    Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'brouillon.png')

    # ---------- après un redémarrage : relu depuis le disque ----------
    Close-FilChat; $script:Brouillons = $null; $script:Discussions = $null
    Select-PageHub 'claude'; $c = $script:Chat; $c.Timer.Stop(); $s = $c.Ui.CSaisie
    Test-Br ($s.Text -eq "Texte d'une nouvelle discussion") "après redémarrage : $($s.Text)"
    # changer de projet emporte le brouillon ; celui qui attendait là-bas est gardé en dessous
    (Get-Brouillons)[(Get-CleNouveau $B)] = [pscustomobject]@{ texte = 'Ancien beta'; fichiers = @(); images = @(); quand = '2026-01-01' }
    Set-ProjetChat $B
    Test-Br ($s.Text -match "^Texte d'une nouvelle discussion\s+Ancien beta$" -and -not (Test-Brouillon (Get-CleNouveau $A))) "projet changé : $($s.Text)"
    # envoyé : il disparaît, sous l'ancien nom comme sous le nouveau
    $c.Proc = @{ HasExited = $false; Id = 0 }; $c.FinSortie = $true; $c.FinErr = $true; $c.Reglages = Get-SignatureReglages
    Send-MessageChat; Test-Br (-not $s.Text -and -not (Test-Brouillon (Get-CleNouveau $B)) -and $script:Envois) 'message envoyé, brouillon resté'
    Set-ChatOccupe $false; $c.Proc = $null; $c.SessionId = 'neuve'; $s.Text = 'Suite'; [void](Save-BrouillonChat)
    Test-Br ((Test-Brouillon 'neuve') -and -not (Test-Brouillon (Get-CleNouveau $B))) 'nom de la discussion'
    $s.Clear(); [void](Save-BrouillonChat); Test-Br (-not (Test-Brouillon 'neuve')) 'brouillon effacé à la main'
    # capture d'un brouillon retiré : elle part du disque
    Open-Discussion $A 'a1'; Clear-ImagesChat; $c.Ui.CSaisie.Clear(); [void](Save-BrouillonChat)
    Test-Br (-not @([IO.Directory]::GetFiles($CapturesBrouillons)).Count) 'capture oubliée sur le disque'
    # fichier abîmé : gardé à part, le Hub continue
    [IO.File]::WriteAllText($FichierBrouillons, '{ "a": '); $script:Brouillons = $null
    Test-Br ((Get-Brouillons).Count -eq 0 -and [IO.File]::Exists("$FichierBrouillons.abime")) 'fichier abîmé'

    # ---------- titres ----------
    Test-Br ((Get-Apercu (Get-Item (Join-Path $QwenConfigDir "projects\$($A -replace '[^A-Za-z0-9]', '-')\a1.jsonl"))) -eq 'Demande alpha 1') 'bloc du Hub dans le titre'
    Test-Br ((Get-TitreCourt ('mot ' * 40)).Length -le 71 -and (Get-TitreCourt ('mot ' * 40)) -match 'mot…$' -and (Get-TitreCourt "  a`n b ") -eq 'a b') 'titre court'
    function Titres { @($Ui.ConvListe.Children | Where-Object { $_.Tag -is [array] } | ForEach-Object { $_.Tag[2] }) }
    Update-Conversations -Force
    Test-Br (@(Titres | Where-Object { $_ -match '^\d\d/\d\d \d\d:\d\d  ·  Même demande$' }).Count -eq 2) "titres identiques : $((Titres) -join '|')"
    Set-Discussion 'a2' @{ auto = 'Titre proposé' }; Update-Conversations -Force; Test-Br ((Titres) -contains 'Titre proposé') 'titre proposé'
    Set-TitreDiscussion 'a2' '  Mon   titre  '; Test-Br ((Titres) -contains 'Mon titre') 'titre choisi'
    Set-TitreDiscussion 'a1' 'La discussion ouverte'; Test-Br ($c.Ui.CTitre.Text -eq 'La discussion ouverte' -and $Ui.RailChatTitle.Text -eq 'La discussion ouverte') 'titre de la discussion ouverte'
    Set-TitreDiscussion 'a2' ''; Test-Br ((Titres) -contains 'Titre proposé') 'titre effacé : retour au titre proposé'
    $script:Discussions = $null; Test-Br ((Get-TitreDiscussion 'a1' '') -eq 'La discussion ouverte') 'titre relu du disque'

    # ---------- épingles et menu ----------
    Switch-Epingle 'b2'
    $r = @($Ui.ConvListe.Children); Test-Br ($r[0].Text -eq 'Épinglées' -and $r[1].Tag[1] -eq 'b2' -and @($r | Where-Object { $_.Tag -is [array] -and $_.Tag[1] -eq 'b2' }).Count -eq 1) 'épinglée une seule fois, en haut'
    Switch-Epingle 'a1'; Test-Br ($Ui.RailChat.Parent -eq $Ui.ConvListe -and $Ui.ConvListe.Children.IndexOf($Ui.RailChat) -in 1, 2) 'discussion ouverte épinglée'
    $x = @($Ui.ConvListe.Children | Where-Object { $_.Tag -is [array] -and $_.Tag[1] -eq 'a3' })[0]
    Touche $x 'Apps'; Test-Br ($script:MenuRail.IsOpen -and $script:MenuRail.Child.Child.Children.Count -eq 3) 'menu au clavier'
    Invoke-Clic $script:MenuRail.Child.Child.Children[2]; Test-Br ((Test-Epingle 'a3') -and -not $script:MenuRail.IsOpen) 'épingler depuis le menu'
    Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'epingles.png')
    $f = New-FenetreTitre 'Ancien titre'; Test-Br ($f.FindName('Titre').Text -eq 'Ancien titre') 'fenêtre du titre'; $f.Close()

    # ---------- titre proposé : une discussion à la fois, jamais deux essais pour rien ----------
    New-Fausse $A 'longue' ('Peux-tu regarder pourquoi la page des horaires affiche toujours lundi ? ' * 2) 1; Update-Conversations -Force
    Test-Br ((Get-DiscussionSansTitre).BaseName -eq 'longue') "à titrer : $((Get-DiscussionSansTitre).BaseName)"
    Set-Discussion 'longue' @{ vu = 100000 }; Test-Br (-not (Get-DiscussionSansTitre)) 'deuxième essai pour rien'
} finally {
    $script:PreparationEssai = $false; $QwenConfigDir = $config; $script:Brouillons = $null; $script:Discussions = $null
    Remove-Item -LiteralPath $FichierBrouillons, $FichierDiscussions -Force -ErrorAction SilentlyContinue
    if ($script:Chat) { Close-FilChat }
    foreach ($k in $garde.Keys) { $script:P[$k] = $garde[$k] }
    Update-Projet
}
