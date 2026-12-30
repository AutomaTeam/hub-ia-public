# Zone de notification : icone >_, menu, notifications, croix de la fenetre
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
    $teinte = { param($nom) [Drawing.ColorTranslator]::FromHtml([QwenUi.Natif]::Couleur($nom)) }
    $g.FillPath((New-Object Drawing.SolidBrush(& $teinte '#Fond')), $ch)
    $g.DrawPath((New-Object Drawing.Pen((& $teinte '#Bord'), 1)), $ch)
    # le signe >_ de la fenetre, dans la couleur de l'etat ; trait epais : Windows le reduit souvent a 16 points
    $trait = New-Object Drawing.Pen((& $teinte $hex), 4)
    $trait.StartCap = $trait.EndCap = $trait.LineJoin = 'Round'
    $g.DrawLines($trait, [Drawing.PointF[]]@((New-Object Drawing.PointF 7, 9), (New-Object Drawing.PointF 14, 16), (New-Object Drawing.PointF 7, 23)))
    $g.DrawLine($trait, 17, 23, 25, 23)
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
    if ($c.Attente.Count) { $texte = 'Qwen attend ton accord'; $hex = '#Ambre' }
    elseif (($c.NonLu -and !$c.Occupe) -or $script:NonLuLabo) { $texte = 'Nouvelle réponse de Qwen'; $hex = '#Menthe' }
    elseif ($c.Occupe -or $c.Prep -or $script:FilLabo.occupe) { $texte = 'Discussion en cours'; $hex = '#Glace' }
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
Add-Apres {
    $script:Tray = New-Object Windows.Forms.NotifyIcon
    $Tray.Icon = Get-IconeEtat $Couleurs.Gris; $Tray.Text = 'HUB IA'
    $script:Menu = New-Object Windows.Forms.ContextMenuStrip
    $Menu.ShowImageMargin = $false
    function Add-Entree([string]$texte, [scriptblock]$action) { $it = $Menu.Items.Add($texte); $it.Add_Click($action); return $it }
    $script:MiOuvrir = Add-Entree 'Ouvrir le hub' { Show-Hub }
    $MiOuvrir.Font = New-Object Drawing.Font($MiOuvrir.Font, [Drawing.FontStyle]::Bold)
    [void]$Menu.Items.Add('-')
    $script:MiNouvelle = Add-Entree 'Nouvelle discussion' { Start-Session 'new' }
    $script:MiReprendre = Add-Entree 'Reprendre la dernière conversation' { Start-Session 'continue' }
    $script:MiConv = Add-Entree 'Conversation ouverte' { Show-FilChat }
    $script:MiFreefall = Add-Entree 'Freefall · voix et texte' { Show-Hub; Select-PageHub 'freefall' }
    $MiFreefall.Visible = $HP.essai
    $script:MiChat = Add-Entree 'Chat dans le navigateur' { Open-Chat }
    $script:MiLabo = Add-Entree 'Labo LLM' { Start-Labo }
    [void]$Menu.Items.Add('-')
    $script:MiServeur = Add-Entree 'Démarrer le serveur' {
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
    $Tray.Visible = -not $ModeTest
    Update-IconeHub
}

# la croix : garde le hub dans la zone de notification (sauf "Quitter")
$Win.Add_Closing({ param($s, $ev)
    Complete-Apres
    $discussion = !(Test-FilVierge) -or $script:FilLabo.etat -in 'pret','preparation' -or $script:VueLabo.Source.Fragment -eq '#/conv'
    if ($script:Quitter -or (!$HP.zone -and !$discussion)) {
        if ($script:Chat) {
            if (!(Confirm-FinChat 'Quitter le Hub et terminer la discussion')) {
                $script:Quitter = $false; $ev.Cancel = $true; return
            }
            Close-FilChat -Attendre
        }
        return
    }
    $ev.Cancel = $true
    $Win.Hide()
    $Sync.LaboVisible = $false
    if (!$ModeTest -and $HP.notifs -and !$HP.bulleVue -and !$discussion) {
        $script:HP.bulleVue = $true; Save-HubPrefs
        $Tray.ShowBalloonTip(7000, 'Le hub reste ici', "Clique sur l'icône >_ pour rouvrir le Hub. Pour le fermer, fais un clic droit dessus et choisis « Quitter le hub ».", 'Info')
    }
})
