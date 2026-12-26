# Zone de notification : icone Q, menu, notifications, croix de la fenetre
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- zone de notification ----------
$script:IconesEtat = @{}
function Get-IconeEtat([string]$hex) {
    if ($script:IconesEtat.ContainsKey($hex)) { return $script:IconesEtat[$hex] }
    $bmp = New-Object Drawing.Bitmap 32, 32
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $ch = New-Object Drawing.Drawing2D.GraphicsPath; $r = 9
    $ch.AddArc(0, 0, $r * 2, $r * 2, 180, 90); $ch.AddArc(31 - $r * 2, 0, $r * 2, $r * 2, 270, 90)
    $ch.AddArc(31 - $r * 2, 31 - $r * 2, $r * 2, $r * 2, 0, 90); $ch.AddArc(0, 31 - $r * 2, $r * 2, $r * 2, 90, 90); $ch.CloseFigure()
    $deg = New-Object Drawing.Drawing2D.LinearGradientBrush((New-Object Drawing.Point 0, 0), (New-Object Drawing.Point 32, 32), [Drawing.ColorTranslator]::FromHtml('#4ACBB2'), [Drawing.ColorTranslator]::FromHtml('#3F8CFF'))
    $g.FillPath($deg, $ch)
    $police = New-Object Drawing.Font('Segoe UI', 19, [Drawing.FontStyle]::Bold, [Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString('Q', $police, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF(-1, -1, 32, 32)), $sf)
    $g.FillEllipse((New-Object Drawing.SolidBrush([Drawing.ColorTranslator]::FromHtml('#091119'))), 17, 17, 15, 15)
    $g.FillEllipse((New-Object Drawing.SolidBrush([Drawing.ColorTranslator]::FromHtml($hex))), 19, 19, 11, 11)
    $g.Dispose()
    $hIcon = $bmp.GetHicon()
    $ico = ([Drawing.Icon]::FromHandle($hIcon)).Clone()
    [void][QwenUi.Natif]::DestroyIcon($hIcon); $bmp.Dispose()
    $script:IconesEtat[$hex] = $ico
    return $ico
}
function Show-Hub([switch]$Reprendre) {
    $fil = $Reprendre -and $script:Chat -and ($script:Chat.NonLu -or $script:Chat.Attente.Count -or $script:Chat.Occupe -or $script:Chat.Prep)
    $Win.Show()
    if ($Win.WindowState -eq 'Minimized') { $Win.WindowState = 'Normal' }
    if (!$ModeTest) { [void]$Win.Activate(); $Win.Topmost = $true; $Win.Topmost = $false }
    if ($Reprendre -and ($script:NonLuLabo -or ($script:FilLabo.occupe -and !$fil)) -and !$script:Chat.NonLu) {
        Select-PageHub 'discussions' -DepuisWeb
        if (!$ModeTest -and (!$Ui.LabWeb.IsVisible -or $script:VueLabo.Source.Fragment -ne '#/conv')) { Show-LaboInterne 'conv' }
    } elseif ($fil) { Show-FilChat }
}
function Update-IconeHub {
    if (!$script:Tray) { return }
    $c = $script:Chat
    $texte = $Ui.PillText.Text
    $hex = $script:CouleurServeur
    if ($c.Attente.Count) { $texte = 'Qwen attend ton accord'; $hex = '#FFCA81' }
    elseif (($c.NonLu -and !$c.Occupe) -or $script:NonLuLabo) { $texte = 'Nouvelle réponse de Qwen'; $hex = '#6CF0CB' }
    elseif ($c.Occupe -or $c.Prep -or $script:FilLabo.occupe) { $texte = 'Discussion en cours'; $hex = '#69C7FF' }
    if (!$hex) { $hex = $Couleurs.Gris }
    $signature = "$hex|$texte"
    if ($script:EtatIcone -eq $signature) { return }
    $script:Tray.Icon = Get-IconeEtat $hex
    $script:Tray.Text = "HUB IA · $texte"
    $script:EtatIcone = $signature
}
function Exit-Hub {
    $script:Quitter = $true
    $Win.Close()
}
function Send-Notif([string]$titre, [string]$texte, [string]$type = 'Info') {
    if (-not $HP.notifs) { return }
    if ($Win.IsVisible -and $Win.IsActive) { Show-Toast $texte $(if ($type -eq 'Warning') { 'Jaune' } else { 'Vert' }); return }
    if (!$ModeTest) {
        try { $script:Tray.ShowBalloonTip(6000, $titre, $texte, $type) }
        catch { Add-Content $JournalErreurs "$(Get-Date -Format s) Notification Windows indisponible" -ErrorAction SilentlyContinue }
    }
}
$script:Tray = New-Object Windows.Forms.NotifyIcon
$Tray.Icon = Get-IconeEtat $Couleurs.Gris; $Tray.Text = 'HUB IA'
$Menu = New-Object Windows.Forms.ContextMenuStrip
$Menu.ShowImageMargin = $false
function Add-Entree([string]$texte, [scriptblock]$action) { $it = $Menu.Items.Add($texte); $it.Add_Click($action); return $it }
$MiOuvrir = Add-Entree 'Ouvrir le hub' { Show-Hub }
$MiOuvrir.Font = New-Object Drawing.Font($MiOuvrir.Font, [Drawing.FontStyle]::Bold)
[void]$Menu.Items.Add('-')
$MiNouvelle = Add-Entree 'Nouvelle discussion' { Start-Session 'new' }
$MiReprendre = Add-Entree 'Reprendre la dernière conversation' { Start-Session 'continue' }
$MiConv = Add-Entree 'Conversation ouverte' { Show-FilChat }
$MiFreefall = Add-Entree 'Freefall · voix et texte' { Show-Hub; Select-PageHub 'freefall' }
$MiFreefall.Visible = $HP.essai
$MiChat = Add-Entree 'Chat dans le navigateur' { Open-Chat }
$MiLabo = Add-Entree 'Labo LLM' { Start-Labo }
[void]$Menu.Items.Add('-')
$MiServeur = Add-Entree 'Démarrer le serveur' {
    $e = $Sync.Etat
    if ($e.Owner -and $e.OwnerName -eq 'llama-server' -or $e.Starting) { Stop-Serveur } else { Start-Serveur }
}
[void]$Menu.Items.Add('-')
[void](Add-Entree 'Quitter le hub' { Exit-Hub })
$Menu.Add_Opening({
    $e = $Sync.Etat
    $marche = [bool]($e -and (($e.Owner -and $e.OwnerName -eq 'llama-server') -or $e.Starting))
    $MiServeur.Text = $(if ($marche) { 'Arrêter le serveur' } else { 'Démarrer le serveur' })
    $MiServeur.Enabled = $marche -or -not ($e -and $e.Owner)
    $MiChat.Enabled = [bool]($e -and $e.Props)
    $MiReprendre.Enabled = $script:NbConv -gt 0
    $MiConv.Visible = -not (Test-FilVierge)
    $MiConv.Text = 'Discussion ouverte' + $(if ($Ui.RailChatState.Text) { ' · ' + $Ui.RailChatState.Text })
    $MiNouvelle.Text = "Nouvelle discussion ($($Ui.DosNom.Text))"
    $lab = if ($e) { $e.Labo } else { $null }
    $MiLabo.Text = $(if ($lab -and $lab.current) { "Labo LLM (test en cours : $($lab.current.done)/$($lab.current.total))" } else { 'Labo LLM' })
    $MiLabo.Enabled = Test-Path $LaboScript
})
$Tray.ContextMenuStrip = $Menu
$Tray.Add_MouseClick({ param($s, $ev) if ($ev.Button -eq 'Left') { Show-Hub -Reprendre } })
$Tray.Add_BalloonTipClicked({ Show-Hub -Reprendre })
$Tray.Visible = $true

# la croix : garde le hub dans la zone de notification (sauf "Quitter")
$Win.Add_Closing({ param($s, $ev)
    $discussion = !(Test-FilVierge) -or $script:FilLabo.etat -in 'pret','preparation' -or $script:VueLabo.Source.Fragment -eq '#/conv'
    if ($script:Quitter -or (!$HP.zone -and !$discussion)) {
        if ($script:Chat) {
            if (!(Confirm-FinChat 'Quitter le Hub et terminer la discussion')) {
                $script:Quitter = $false; $ev.Cancel = $true; return
            }
            Close-FilChat
        }
        return
    }
    $ev.Cancel = $true
    $Win.Hide()
    $Sync.LaboVisible = $false
    if (!$ModeTest -and $HP.notifs -and !$HP.bulleVue -and !$discussion) {
        $script:HP.bulleVue = $true; Save-HubPrefs
        $Tray.ShowBalloonTip(7000, 'Le hub reste ici', "Clique sur Q pour rouvrir le Hub. Pour le fermer, fais un clic droit sur Q et choisis « Quitter le hub ».", 'Info')
    }
})
