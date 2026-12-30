# Ce que le Hub sait de plus sur chaque discussion : son titre, si elle est épinglée, et le message commencé mais pas envoyé.
# Les fichiers de Claude Code ne sont jamais modifiés. Tout reste sur ce PC, dans .claude-qwen :
#   hub-discussions.json   { "<discussion>": { titre (choisi), auto (proposé), epingle, vu (taille lue pour le proposer) } }
#   hub-brouillons.json    { "<discussion> ou nouveau|<dossier>": { texte, fichiers, images, quand } }
#   hub-brouillons\        captures collées dans un brouillon
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$DossierHubPrive = $(if ($ModeTest) { $Test } else { $QwenConfigDir })
$FichierDiscussions = Join-Path $DossierHubPrive 'hub-discussions.json'
$FichierBrouillons = Join-Path $DossierHubPrive 'hub-brouillons.json'
$CapturesBrouillons = Join-Path $DossierHubPrive 'hub-brouillons'
$MaxBrouillons = 40

# écrit à côté puis remplace : une coupure ne laisse jamais un fichier à moitié écrit
function Write-FichierSur([string]$fichier, [string]$texte) {
    $tmp = "$fichier.tmp"
    [IO.File]::WriteAllText($tmp, $texte, (New-Object Text.UTF8Encoding($false)))
    if ([IO.File]::Exists($fichier)) { [IO.File]::Replace($tmp, $fichier, [NullString]::Value) } else { [IO.File]::Move($tmp, $fichier) }
}
# { "<clé>": objet } -> table ; un fichier abîmé est gardé à part, jamais écrasé en silence
function Read-TableJson([string]$fichier) {
    $h = @{}
    if (-not [IO.File]::Exists($fichier)) { return $h }
    try { foreach ($x in ([IO.File]::ReadAllText($fichier) | ConvertFrom-Json).PSObject.Properties) { $h[$x.Name] = $x.Value } }
    catch {
        Add-Content $JournalErreurs "$(Get-Date -Format s) $([IO.Path]::GetFileName($fichier)) illisible, gardé sous .abime : $($_.Exception.Message)"
        try { [IO.File]::Copy($fichier, "$fichier.abime", $true) } catch {}
        $h = @{}
    }
    return $h
}

# ---------- titres et épingles ----------
$script:Discussions = $null
function Get-Discussions { if ($null -eq $script:Discussions) { $script:Discussions = Read-TableJson $FichierDiscussions }; return $script:Discussions }
function Set-Discussion([string]$id, [hashtable]$valeurs) {
    $h = Get-Discussions; $avant = $h[$id]
    $x = [ordered]@{ titre = [string]$avant.titre; auto = [string]$avant.auto; epingle = [bool]$avant.epingle; vu = [long]$avant.vu }
    foreach ($k in $valeurs.Keys) { $x[$k] = $valeurs[$k] }
    if (-not $x.titre -and -not $x.auto -and -not $x.epingle -and -not $x.vu) { $h.Remove($id) } else { $h[$id] = [pscustomobject]$x }
    try { Write-FichierSur $FichierDiscussions ([pscustomobject]$h | ConvertTo-Json -Depth 4) }
    catch { Add-Content $JournalErreurs "$(Get-Date -Format s) titres : $($_.Exception.Message)" }
}
# sans titre : le début de la demande, sur une ligne, coupé entre deux mots
function Get-TitreCourt([string]$t, [int]$max = 70) {
    $t = ($t -replace '\s+', ' ').Trim()
    if ($t.Length -le $max) { return $t }
    $i = $t.LastIndexOf(' ', $max - 1)
    return $t.Substring(0, $(if ($i -gt $max / 2) { $i } else { $max - 1 })).TrimEnd(' ', ',', ';', ':', '.') + '…'
}
function Get-TitreDiscussion([string]$id, [string]$apercu) {
    $x = (Get-Discussions)[$id]
    if ($x.titre) { return [string]$x.titre }
    if ($x.auto) { return [string]$x.auto }
    return $apercu
}
function Test-Epingle([string]$id) { return [bool](Get-Discussions)[$id].epingle }
# deux discussions du même nom dans une liste : la date les distingue
function Get-TitresDistincts($fichiers) {
    $r = @{}; $noms = @{}; $connues = Get-Discussions
    foreach ($f in $fichiers) {
        $x = $connues[$f.BaseName]
        $t = $(if ($x.titre) { [string]$x.titre } elseif ($x.auto) { [string]$x.auto } else { Get-ApercuBrut $f })
        $r[$f.BaseName] = $t; $noms[$t] = 1 + [int]$noms[$t]
    }
    foreach ($f in $fichiers) { if ($noms[$r[$f.BaseName]] -gt 1) { $r[$f.BaseName] = "$($f.LastWriteTime.ToString('dd/MM HH:mm'))  ·  $($r[$f.BaseName])" } }
    return $r
}
function Update-TitreChat {
    $c = $script:Chat
    if (-not $c -or -not $c.SessionId) { return }
    $t = Get-TitreDiscussion $c.SessionId ''
    if ($t -and $c.Ui.CTitre.Text -ne $t) { $c.Ui.CTitre.Text = $t; Update-ChatSous; Update-RailChat }
}
function Set-TitreDiscussion([string]$id, [string]$titre) {
    Set-Discussion $id @{ titre = (Get-TitreCourt $titre 90) }
    if ($script:Chat.SessionId -eq $id) {
        if (-not (Get-TitreDiscussion $id '') -and $script:Chat.DernierMessage) { $script:Chat.Ui.CTitre.Text = Get-TitreCourt $script:Chat.DernierMessage }
        Update-TitreChat
    }
    Update-Conversations -Force
}
function Switch-Epingle([string]$id) { Set-Discussion $id @{ epingle = -not (Test-Epingle $id) }; Update-Conversations -Force }

# petite fenêtre : le titre à changer ; vide = revenir au titre proposé
function New-FenetreTitre([string]$titre) {
    $d = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Renommer la discussion" Width="460" SizeToContent="Height" WindowStartupLocation="CenterOwner" WindowStyle="None" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#Carte" Foreground="#Texte" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14">
  <Window.Resources>$StylesXaml</Window.Resources>
  <Border x:Name="Bord" BorderBrush="#Bord" BorderThickness="1" Padding="20,18,20,16">
    <StackPanel>
      <TextBlock Text="Renommer la discussion" FontSize="16" FontWeight="SemiBold"/>
      <TextBox x:Name="Titre" Style="{StaticResource HubField}" MaxLength="90" Margin="0,14,0,6" AutomationProperties.Name="Titre de la discussion"/>
      <TextBlock Text="Vide : le Hub propose un titre." Style="{StaticResource Aide}"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
        <Button Content="Annuler" IsCancel="True" Style="{StaticResource Btn}"/>
        <Button x:Name="Ok" Content="Renommer" IsDefault="True" Style="{StaticResource BtnAccent}" Margin="0"/>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
"@))
    if ($Win.IsVisible) { $d.Owner = $Win }
    Set-CoinsFenetre $d
    $d.FindName('Titre').Text = $titre
    $d.Add_ContentRendered({ param($s) [void]$s.FindName('Titre').Focus(); $s.FindName('Titre').SelectAll() })
    $d.FindName('Ok').Add_Click({ param($s) [Windows.Window]::GetWindow($s).DialogResult = $true })
    return $d
}
function Show-RenommerDiscussion([string]$id, [string]$titre) {
    $d = New-FenetreTitre $titre
    if ($d.ShowDialog()) { Set-TitreDiscussion $id $d.FindName('Titre').Text }
}
# Windows 11 : coins arrondis et filet dessinés par Windows, sans fenêtre transparente (elle coûterait à la carte graphique)
function Set-CoinsFenetre($fenetre) {
    if ([Environment]::OSVersion.Version.Build -lt 22000) { return }
    $fenetre.FindName('Bord').BorderThickness = 0
    $fenetre.Add_SourceInitialized({ param($s)
        $h = (New-Object Windows.Interop.WindowInteropHelper $s).Handle
        $v = 2; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)
        $f = [QwenUi.Natif]::Couleur('#Bord'); $b = [Convert]::ToInt32($f.Substring(5, 2) + $f.Substring(3, 2) + $f.Substring(1, 2), 16)
        [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 34, [ref]$b, 4)
    })
}

# ---------- menu d'une discussion, dans la barre de gauche (clic droit, touche Menu) ----------
$script:MenuRail = $null
function Open-MenuDiscussion($bouton, [string]$dossier, [string]$id, [string]$titre) {
    if (-not $id) { return }
    if (-not $script:MenuRail) {
        $script:MenuRail = New-Object Windows.Controls.Primitives.Popup
        $script:MenuRail.StaysOpen = $false; $script:MenuRail.AllowsTransparency = $true
        $b = New-Object Windows.Controls.Border; $b.Style = $Win.FindResource('MenuBox'); $b.Child = New-Object Windows.Controls.StackPanel
        $script:MenuRail.Child = $b
        $b.Add_PreviewKeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { $ev.Handled = $true; $script:MenuRail.IsOpen = $false; [void]$script:MenuRail.PlacementTarget.Focus() } })
    }
    $pile = $script:MenuRail.Child.Child; $pile.Children.Clear()
    $x = @{ dossier = $dossier; id = $id; titre = $titre }
    foreach ($l in @('Ouvrir', { param($d) Open-Discussion $d.dossier $d.id }), @('Renommer…', { param($d) Show-RenommerDiscussion $d.id $d.titre }),
                   @($(if (Test-Epingle $id) { 'Ne plus épingler' } else { 'Épingler en haut' }), { param($d) Switch-Epingle $d.id })) {
        $m = New-Object Windows.Controls.Button; $m.Style = $Win.FindResource('BtnMenu'); $m.Content = $l[0]; $m.Tag = @($x, $l[1])
        $m.Add_Click({ param($s) $script:MenuRail.IsOpen = $false; & $s.Tag[1] $s.Tag[0] })
        [void]$pile.Children.Add($m)
    }
    $script:MenuRail.PlacementTarget = $bouton
    $script:MenuRail.Placement = $(if ($bouton.IsMouseOver) { 'MousePoint' } else { 'Bottom' })
    $script:MenuRail.IsOpen = $true
    [QwenUi.Natif]::Glisser($script:MenuRail.Child, 0, -6, 120)
    [void]$pile.Children[0].Focus()
}
# la discussion d'une ligne : @(bouton, dossier, discussion, titre) ; rien pour les autres boutons (« Afficher plus »...)
function Get-LigneDiscussion($source) {
    $b = $source
    while ($b -and $b -isnot [Windows.Controls.Button]) { $b = $(if ($b -is [Windows.Media.Visual]) { [Windows.Media.VisualTreeHelper]::GetParent($b) } else { $b.Parent }) }
    $c = $script:Chat
    if ($b -eq $Ui.RailChat) { if ($c.SessionId) { return , @($b, $c.Dossier, $c.SessionId, $c.Ui.CTitre.Text) } }
    elseif ($b.Tag -is [array] -and $b.Tag.Count -eq 3) { return , (@($b) + $b.Tag) }
}
# une seule écoute pour toute la liste : les lignes se construisent plus vite
function Register-MenuDiscussion($zone) {
    $zone.Add_MouseRightButtonUp({ param($s, $ev) $l = Get-LigneDiscussion $ev.OriginalSource; if ($l) { $ev.Handled = $true; Open-MenuDiscussion $l[0] $l[1] $l[2] $l[3] } })
    $zone.Add_PreviewKeyDown({ param($s, $ev)
        $menu = $ev.Key -eq 'Apps' -or ($ev.Key -eq 'System' -and $ev.SystemKey -eq 'F10' -and [Windows.Input.Keyboard]::Modifiers -eq 'Shift')
        if (-not $menu -and $ev.Key -ne 'F2') { return }
        $l = Get-LigneDiscussion $ev.OriginalSource
        if (-not $l) { return }
        $ev.Handled = $true
        if ($menu) { Open-MenuDiscussion $l[0] $l[1] $l[2] $l[3] } else { Show-RenommerDiscussion $l[2] $l[3] }
    })
}
Add-Apres { Register-MenuDiscussion $Ui.ConvListe; Register-MenuDiscussion $Ui.RailChat }

# ---------- titre proposé par le petit modèle (processeur, environ 5 s, une fois par discussion) ----------
# Seulement quand Qwen et le Labo ne font rien : la conversation passe avant. Une demande déjà courte garde ses mots.
$TitreAssezCourt = 45
$script:TitreEnCours = $null
function Get-DiscussionSansTitre {
    foreach ($g in $script:GroupesReprise) {
        foreach ($f in @($g.Fichiers | Select-Object -First 5)) {
            $x = (Get-Discussions)[$f.BaseName]
            if ($x.titre -or $x.auto -or ($x.vu -and $f.Length -lt 2 * $x.vu)) { continue }
            $t = Get-ApercuBrut $f
            if ($t.Length -gt $TitreAssezCourt -or $t.Length -lt 12) { return $f }
        }
    }
}
function Step-TitreAuto {
    $t = $script:TitreEnCours
    if ($t) {
        if (-not $t.proc.HasExited) { if (((Get-Date) - $t.debut).TotalSeconds -gt 90) { try { $t.proc.Kill() } catch {} }; return }
        $script:TitreEnCours = $null
        $titre = ''
        try { $titre = [string]([IO.File]::ReadAllText($t.sortie) | ConvertFrom-Json).titre } catch {}
        Remove-Item -LiteralPath $t.sortie -Force -ErrorAction SilentlyContinue
        Set-Discussion $t.id @{ auto = $titre; vu = [long]$t.taille }
        if ($titre) { if ($script:Chat.SessionId -eq $t.id) { Update-TitreChat }; Update-Conversations -Force }
        return
    }
    $e = $Sync.Etat
    if (-not $e -or $e.Busy -or $e.Starting -or (Test-ChatOccupe) -or $e.Labo.current -or -not $MoteurTitres) { return }
    $f = Get-DiscussionSansTitre
    if ($f) { Start-TitreAuto $f }
}
$MoteurTitres = -not $ModeTest -and (Test-Path -LiteralPath (Join-Path $ModelesDir 'godot-qwen2.5-coder-3b-q4_k_m\qwen2.5-coder-3b-instruct.Q4_K_M.gguf'))
function Start-TitreAuto($f) {
    $py = Get-Pythonw
    if (-not $py) { return }
    $sortie = Join-Path $env:TEMP ("hub-titre-{0}.json" -f [guid]::NewGuid().ToString('N'))
    try { $script:TitreEnCours = @{ id = $f.BaseName; taille = $f.Length; sortie = $sortie; debut = Get-Date
            proc = Start-Process -FilePath $py -ArgumentList "-I -S -B `"$(Join-Path $Ici 'code-mode\titres.py')`" `"$($f.FullName)`" `"$sortie`"" -WindowStyle Hidden -PassThru } }
    catch { Set-Discussion $f.BaseName @{ vu = [long]$f.Length } }
}

# ---------- brouillons ----------
$script:Brouillons = $null
function Get-Brouillons { if ($null -eq $script:Brouillons) { $script:Brouillons = Read-TableJson $FichierBrouillons }; return $script:Brouillons }
function Get-CleNouveau([string]$dossier) { return 'nouveau|' + $dossier.TrimEnd('\').ToLowerInvariant() }
function Get-CleBrouillon($c) { return $(if ($c.SessionId) { [string]$c.SessionId } else { Get-CleNouveau ([string]$c.Dossier) }) }
function Test-Brouillon([string]$cle) { return (Get-Brouillons).ContainsKey($cle) }
function Write-Brouillons {
    $h = Get-Brouillons
    foreach ($k in @($h.Keys | Sort-Object { [string]$h[$_].quand } -Descending | Select-Object -Skip $MaxBrouillons)) { $h.Remove($k) }
    try { Write-FichierSur $FichierBrouillons ([pscustomobject]$h | ConvertTo-Json -Depth 5) } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) brouillon : $($_.Exception.Message)"; return $false }
    # captures qui ne servent plus à aucun brouillon
    if ([IO.Directory]::Exists($CapturesBrouillons)) {
        $gardees = @($h.Values | ForEach-Object { $_.images } | Where-Object { $_.colle } | ForEach-Object { [IO.Path]::GetFileName([string]$_.chemin) })
        foreach ($f in [IO.Directory]::GetFiles($CapturesBrouillons, '*.png')) { if ($gardees -notcontains [IO.Path]::GetFileName($f)) { try { [IO.File]::Delete($f) } catch {} } }
    }
    return $true
}
function Remove-Brouillon([string]$cle) { if (Test-Brouillon $cle) { (Get-Brouillons).Remove($cle); [void](Write-Brouillons) } }
# Appelé une fois par seconde (Step-Chat) et avant tout ce qui vide la saisie : n'écrit que si quelque chose a changé.
function Save-BrouillonChat {
    $c = $script:Chat
    if (-not $c -or $c.Lecture -or -not $c.Dossier -or $c.PoseBrouillon) { return $true }
    $texte = $c.Ui.CSaisie.Text; $cle = Get-CleBrouillon $c
    $sig = "$cle|$(@($c.Images).Count)|$((@($c.Fichiers) | ForEach-Object { $_.chemin }) -join '|')|$(@($c.Images | ForEach-Object { $_.b64.Length }) -join ',')|$texte"
    if ($c.SigBrouillon -ceq $sig) { return $true }
    $h = Get-Brouillons
    if ($c.CleBrouillon -and $c.CleBrouillon -ne $cle) { $h.Remove($c.CleBrouillon) }   # première réponse : la discussion a maintenant un nom
    $c.CleBrouillon = $cle; $avant = $h.ContainsKey($cle)
    if (-not $texte.Trim() -and -not @($c.Images).Count -and -not @($c.Fichiers).Count) {
        if (-not $avant -and -not $c.SigBrouillon) { $c.SigBrouillon = $sig; return $true }
        $h.Remove($cle)
    } else {
        $images = @(foreach ($i in $c.Images) {
            if ($i.chemin) { @{ chemin = $i.chemin; colle = $false } }
            else {
                if (-not $i.garde) {
                    try {
                        [void][IO.Directory]::CreateDirectory($CapturesBrouillons)
                        $i.garde = Join-Path $CapturesBrouillons ([guid]::NewGuid().ToString('N') + '.png')
                        [IO.File]::WriteAllBytes($i.garde, [Convert]::FromBase64String($i.b64))
                    } catch { $i.garde = $null; continue }
                }
                @{ chemin = $i.garde; colle = $true }
            }
        })
        $h[$cle] = [pscustomobject]@{ texte = $texte; fichiers = @($c.Fichiers | ForEach-Object { $_.chemin }); images = $images; quand = (Get-Date -Format s) }
    }
    if (-not (Write-Brouillons)) { return $false }
    $c.SigBrouillon = $sig
    if ($avant -ne $h.ContainsKey($cle)) { $script:SigConv = '' }   # la marque « brouillon » de la liste
    return $true
}
# remet le message commencé dans la saisie ; rien n'est lancé tant que l'utilisateur n'écrit pas
function Restore-BrouillonChat([string]$enPlus = '') {
    $c = $script:Chat; $cle = Get-CleBrouillon $c
    $b = (Get-Brouillons)[$cle]
    $c.CleBrouillon = $cle; $c.SigBrouillon = ''
    if (-not $b) { return }
    $c.PoseBrouillon = $true
    try {
        $c.Ui.CSaisie.Text = $(if ($enPlus) { $enPlus.TrimEnd() + "`r`n`r`n" + [string]$b.texte } else { [string]$b.texte })
        $c.Ui.CSaisie.CaretIndex = $c.Ui.CSaisie.Text.Length
        $voit = (Get-CapacitesChat).vision
        foreach ($i in @($b.images | Where-Object { $_ -and [IO.File]::Exists([string]$_.chemin) })) {
            try {
                if (-not $voit) { Add-FichierChat ([string]$i.chemin); continue }
                $bmp = New-Object Windows.Media.Imaging.BitmapImage
                $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.StreamSource = New-Object IO.MemoryStream(, [IO.File]::ReadAllBytes([string]$i.chemin)); $bmp.EndInit()
                Add-ImageChat $bmp $(if ($i.colle) { '' } else { [string]$i.chemin })
                if ($i.colle -and @($c.Images).Count) { @($c.Images)[-1].garde = [string]$i.chemin }
            } catch {}
        }
        foreach ($f in @($b.fichiers | Where-Object { $_ -and [IO.File]::Exists([string]$_) })) { Add-FichierChat ([string]$f) }
    } finally { $c.PoseBrouillon = $false }
    [void](Save-BrouillonChat)
}
