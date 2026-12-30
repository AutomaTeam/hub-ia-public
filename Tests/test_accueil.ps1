if (-not $ModeTest) { throw 'Test requis' }
# Accueil et repères : tableau (modèle, mémoire, vitesse), dernière discussion et sa Trace, un seul élément actif, chiffres
# qui ne sautent pas, signe >_ près de l'horloge, journal d'essai à part. Discussions inventées, rien de vrai n'est modifié.
function Test-Accueil([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Accueil : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
function Start-PreparationChat([string]$id) { }
function Send-VersClaude($o) { return $true }
Test-Accueil ($JournalErreurs -eq (Join-Path $Test 'journal.log') -and $FichierTrace -eq (Join-Path $Test 'derniere-trace.json')) "essai hors de son dossier : $JournalErreurs"

# ---------- chiffres : même largeur pour tous, donc rien ne saute ----------
function Get-LargeurTexte($modele, [string]$t) { $x = New-Object Windows.Controls.TextBlock; $x.Text = $t; $x.FontFamily = $modele.FontFamily; $x.FontSize = $modele.FontSize; $x.FontWeight = $modele.FontWeight; $x.Measure([Windows.Size]::new(9999, 99)); return $x.DesiredSize.Width }
foreach ($n in 'ConvPct', 'VramTxt', 'RamTxt', 'GpuInfo', 'VitInfo', 'DisqueTxt', 'UsageInfo', 'ConvTxt') {
    Test-Accueil ([string]$Ui[$n].FontFamily -like 'Cascadia Mono*') "$n en $($Ui[$n].FontFamily)"
    Test-Accueil ([Math]::Abs((Get-LargeurTexte $Ui[$n] '111,1 Go') - (Get-LargeurTexte $Ui[$n] '888,8 Go')) -lt 0.02) "$n : largeur variable"
}

$garde = [ordered]@{}; foreach ($k in $P.Keys) { $garde[$k] = $P[$k] }
$config = $QwenConfigDir; $modeles = $Modeles; $largeur = $Win.Width; $hauteur = $Win.Height; $etat = $Sync.Etat
try {
    $A = Join-Path $Test 'Projet Alpha'; $QwenConfigDir = Join-Path $Test 'config'
    $dc = Join-Path $QwenConfigDir ('projects\' + ($A -replace '[^A-Za-z0-9]', '-')); New-Item -ItemType Directory -Force $dc, $A | Out-Null
    function New-Fausse($id, $texte, $minutes) {
        $f = Join-Path $dc "$id.jsonl"
        [IO.File]::WriteAllText($f, (@{ type = 'user'; cwd = $A; message = @{ role = 'user'; content = $texte } } | ConvertTo-Json -Compress -Depth 5) + "`n"); [IO.File]::SetLastWriteTime($f, (Get-Date).AddMinutes(-$minutes))
    }
    $P.dossiers = @($A); Close-FilChat; Update-Projet
    New-FilChat; Reset-Chat 'new' ''; Select-PageHub 'claude'; $c = $script:Chat; $u = $c.Ui; $c.Timer.Stop()

    # ---------- aucun modèle : pas de tableau. Aucune discussion : pas de reprise ----------
    $Modeles = [ordered]@{}; Update-TableauAccueil $null; Test-Accueil ($u.CTableau.Visibility -eq 'Collapsed') 'tableau sans modèle'
    $script:P.modele = 'essai'; $Modeles = [ordered]@{ essai = @{ nom = 'Qwen3.6 35B A3B' } }
    Update-Conversations -Force; Test-Accueil ($u.CReprise.Visibility -eq 'Collapsed') 'reprise sans discussion'

    # ---------- les quatre informations ----------
    $prete = @{ Owner = 1; Props = @{ x = 1 }; Busy = $false; VramTotal = 24576; VramUsed = 19558; Ram = @{ Total = 64GB; Libre = 40GB }; Reqs = @(@{ gn = 900; gms = 10000 }, @{ gn = 5; gms = 1000 }) }
    Update-TableauAccueil $prete
    Test-Accueil ($u.CTableau.Visibility -eq 'Visible' -and $u.CTabModele.Text -eq 'Qwen3.6 35B A3B' -and $u.CTabEtat.Text -eq 'Prêt' -and $u.CTabPoint.Fill -eq (Get-Brosse '#Menthe')) "modèle : $($u.CTabModele.Text), $($u.CTabEtat.Text)"
    Test-Accueil ($u.CTabMemoire.Text -eq '19,1 / 24 Go' -and $u.CTabMemoireNom.Text -eq 'Mémoire graphique' -and [Math]::Abs($u.CTabJauge.Value - 79.6) -lt 1) "mémoire : $($u.CTabMemoire.Text), $($u.CTabJauge.Value)"
    Test-Accueil ($u.CTabVitesse.Text -eq '90 jetons/s') "vitesse (réponse trop courte ignorée) : $($u.CTabVitesse.Text)"
    foreach ($x in @(@{ Owner = 1 }, 'Démarre…'), @(@{ Owner = 1; Props = 1; Busy = $true }, 'Occupé'), @(@{ }, 'Arrêté'), @($null, 'Lecture…')) { Update-TableauAccueil $x[0]; Test-Accueil ($u.CTabEtat.Text -eq $x[1]) "état $($x[1]) : $($u.CTabEtat.Text)" }
    Update-TableauAccueil @{ Owner = 1; Props = 1; Ram = @{ Total = 16GB; Libre = 6GB } }
    Test-Accueil ($u.CTabMemoire.Text -eq '10,0 / 16 Go' -and $u.CTabMemoireNom.Text -eq 'Mémoire du PC' -and $u.CTabVitesse.Text -eq '—') "sans carte : $($u.CTabMemoireNom.Text) $($u.CTabMemoire.Text) $($u.CTabVitesse.Text)"

    # ---------- une réponse finit : sa Trace est gardée ; l'accueil la montre et la reprend ----------
    New-Fausse 'ancienne' 'Vieille demande' 300; New-Fausse 's1' 'Ajoute une page des horaires au site du café' 0
    $c.SessionId = 's1'; $c.Dossier = $A; $c.Commence = $true; $c.Vitesse = 61.4
    Set-ChatOccupe $true; $t = $c.Trace; foreach ($i in 1..6) { $t.Ajouter(0, 0, 1) }; foreach ($i in 1..30) { $t.Ajouter(1, 45 + 15 * [Math]::Sin($i / 2), 1) }; foreach ($i in 1..4) { $t.Ajouter(2, 0, 1) }; foreach ($i in 1..12) { $t.Ajouter(1, 60, 1) }
    Complete-TraceChat; Set-ChatOccupe $false; $somme = $t.Total
    Test-Accueil ([IO.File]::Exists($FichierTrace)) 'Trace non gardée'
    $script:DerniereTrace = $null; $lu = [QwenUi.Natif+Trace]::DepuisTexte((Get-DerniereTrace).trace)
    Test-Accueil ([Math]::Abs($lu.Total - $somme) -lt 0.3 -and [Math]::Abs($lu.DureeEtat(2) - $t.DureeEtat(2)) -lt 0.05 -and $lu.Finie) "Trace relue : $($lu.Total) s au lieu de $somme"
    foreach ($x in '', 'abc', '1:2', '9:x:1') { Test-Accueil ($null -eq [QwenUi.Natif+Trace]::DepuisTexte($x)) "Trace abîmée acceptée : $x" }
    Close-FilChat; New-FilChat; Reset-Chat 'new' ''; Select-PageHub 'claude'; $c = $script:Chat; $u = $c.Ui; $c.Timer.Stop(); Update-Conversations -Force; Update-TableauAccueil @{ Owner = 1; Props = 1; VramTotal = 24576; VramUsed = 19558 }
    Test-Accueil ($u.CReprise.Visibility -eq 'Visible' -and $u.CRepTitre.Text -like 'Ajoute une page*' -and $u.CRepSous.Text -eq "Projet Alpha  ·  à l'instant" -and $u.CRepTrace.Child -and $u.CRepTrace.Visibility -eq 'Visible') "reprise : $($u.CRepTitre.Text) / $($u.CRepSous.Text)"
    Test-Accueil ($u.CTabVitesse.Text -eq '61 jetons/s') "vitesse gardée : $($u.CTabVitesse.Text)"
    foreach ($m in @(1500, 900, 'accueil'), @(930, 650, 'accueil-petit')) { $Win.Width = $m[0]; $Win.Height = $m[1]; Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test "$($m[2]).png")
        $bas = $u.CTableau.TransformToAncestor($Win.Content).Transform([Windows.Point]::new(0, $u.CTableau.ActualHeight)).Y
        Test-Accueil ($bas -lt $u.CSaisie.TransformToAncestor($Win.Content).Transform([Windows.Point]::new(0, 0)).Y) "$($m[2]) : tableau caché derrière la saisie ($bas)" }
    # Trace d'une autre discussion : pas montrée
    New-Fausse 's2' 'Question posée depuis le téléphone' -1; Update-Conversations -Force
    Test-Accueil ($u.CRepTitre.Text -like 'Question posée*' -and -not $u.CRepTrace.Child -and $u.CRepTrace.Visibility -eq 'Collapsed') 'Trace d''une autre discussion'
    $script:Ouverte = ''; $vraie = ${function:Open-Discussion}; function Open-Discussion([string]$d, [string]$id) { $script:Ouverte = "$d|$id" }
    Invoke-Clic $u.CReprise; Test-Accueil ($script:Ouverte -eq "$A|s2") "clic : $($script:Ouverte)"
    Set-Item function:Open-Discussion $vraie

    # ---------- un seul élément actif à gauche ----------
    function Get-Actifs {
        $r = @(); foreach ($n in 'BtnNouvelle', 'RailChat') { if ($Ui[$n].Visibility -eq 'Visible' -and $Ui[$n].BorderBrush -eq (Get-Brosse '#Menthe')) { $r += $n } }
        foreach ($k in @($NavRb.Keys)) { if ($k -ne 'claude' -and $NavRb[$k].IsChecked) { $r += $k } }; return , $r
    }
    Update-RailChat; Test-Accueil ((Get-Actifs) -join ',' -eq 'BtnNouvelle') "accueil : $((Get-Actifs) -join ',')"
    $c.SessionId = 's1'; $c.Dossier = $A; $c.Commence = $true; Add-BulleUtilisateur 'Bonjour'; Update-RailChat
    Test-Accueil ((Get-Actifs) -join ',' -eq 'RailChat') "discussion : $((Get-Actifs) -join ',')"
    Save-ImageElement $Win.Content (Join-Path $Test 'discussion.png')
    $k = @($NavRb.Keys | Where-Object { $_ -ne 'claude' })[0]; Select-PageHub $k; Wait-Rendu; Update-RailChat
    Test-Accueil ((Get-Actifs).Count -eq 1 -and (Get-Actifs)[0] -eq $k) "page $k : $((Get-Actifs) -join ',')"
    Select-PageHub 'claude'; Wait-Rendu; Update-RailChat; Test-Accueil ((Get-Actifs) -join ',' -eq 'RailChat') 'retour'
} finally {
    $Sync.Etat = $etat; $Modeles = $modeles; $QwenConfigDir = $config; $Win.Width = $largeur; $Win.Height = $hauteur
    foreach ($k in @($garde.Keys)) { $P[$k] = $garde[$k] }
    Close-FilChat
}
Test-Accueil (-not (Test-Path $JournalErreurs)) "erreurs notées : $(Get-Content $JournalErreurs -ErrorAction SilentlyContinue)"
