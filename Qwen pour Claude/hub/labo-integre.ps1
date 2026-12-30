# Vue WebView2 hébergée dans le Hub. Un seul serveur et une seule vue pour tous les raccourcis.
$script:VueLabo = $null
$script:LabPage = ''
$script:LabDemande = $false
$script:LabDebut = [datetime]::MinValue
$script:LabEchec = $false

function Set-VueLabo([bool]$visible) {
    $Ui.EspaceAttente.Visibility = 'Collapsed'
    $Ui.LabWeb.Visibility = $(if ($visible) { 'Visible' } else { 'Collapsed' })
    $Ui.LabApercu.Visibility = $(if ($visible) { 'Collapsed' } else { 'Visible' })
    $Ui.LabResume.Content = $(if ($visible) { 'Vue rapide' } else { 'Labo complet' })
    $Ui.LabRetour.IsEnabled = [bool]($visible -and $script:VueLabo -and $script:VueLabo.CanGoBack)
}
function Stop-VueLabo {
    $script:LabDemande = $false
    $v = $script:VueLabo
    $script:VueLabo = $null
    $Ui.LabWeb.Child = $null
    if ($v) { $v.Dispose() }
    Set-VueLabo $false
    $Ui.LabEtatWeb.Text = ''
}
function Show-ErreurVueLabo([string]$raison) {
    $script:LabEchec = $true
    $script:LabDemande = $false
    Set-VueLabo $false
    $Ui.LabToolbar.Visibility = 'Visible'
    $Ui.LabEtatWeb.Text = 'Affichage intégré indisponible'
    $Ui.LabEtatWeb.ToolTip = $raison
    Show-Toast "Labo : $raison · Réessayer avec Actualiser ou utiliser Fenêtre séparée." 'Jaune'
}
function New-VueLabo {
    $sdk = Join-Path $HubDir 'WebView2'
    [void][Reflection.Assembly]::LoadFrom((Join-Path $sdk 'Microsoft.Web.WebView2.Core.dll'))
    [void][Reflection.Assembly]::LoadFrom((Join-Path $sdk 'Microsoft.Web.WebView2.Wpf.dll'))
    if (-not $script:LabChargeur) {
        $arch = if (-not [Environment]::Is64BitProcess) { 'x86' } elseif ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
        [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath((Join-Path $sdk $arch))
        $script:LabChargeur = $true
    }
    $v = New-Object Microsoft.Web.WebView2.Wpf.WebView2
    $script:VueLabo = $v
    $opt = New-Object Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
    $opt.UserDataFolder = Join-Path $LaboDonnees 'vue-hub'
    $v.CreationProperties = $opt
    $v.DefaultBackgroundColor = [Drawing.ColorTranslator]::FromHtml([QwenUi.Natif]::Couleur('#Fond'))
    $v.Add_CoreWebView2InitializationCompleted({ param($sender, $ev)
        if ($sender -ne $script:VueLabo) { return }
        if (-not $ev.IsSuccess) { Show-ErreurVueLabo $ev.InitializationException.Message; return }
        try {
            $core = $sender.CoreWebView2
            $core.Settings.AreHostObjectsAllowed = $false
            # Le pont ne permet que la navigation dans le Hub.
            $core.Add_WebMessageReceived({ param($src, $evt)
                if (-not $evt.Source.StartsWith("$LaboUrl/?hub=1")) { return }
                try { $message = $evt.TryGetWebMessageAsString() } catch { return }
                if ($message -match '^section:(projects|suivi|labo|discussions|fichiers|serveur)$' -and $Ui.Page4.IsVisible) {
                    Select-PageHub $Matches[1] -DepuisWeb
                }
                if ($message -match '^nav:(next|previous)$' -and $Ui.Page4.IsVisible) {
                    Step-PageHub ($Matches[1] -eq 'previous')
                }
                if ($message -eq 'nav:0' -and $Ui.Page4.IsVisible) {
                    Show-FilChat
                }
                if ($message -match '^nav:([1-9])$' -and $Ui.Page4.IsVisible) {
                    $cle = @($Pages.Keys)[[int]$Matches[1] - 1]
                    Select-PageHub $cle
                }
            })
            $core.Settings.IsStatusBarEnabled = $false
            $core.Add_NavigationStarting({ param($src, $evt)
                if (-not $evt.Uri.StartsWith("$LaboUrl/")) { $evt.Cancel = $true }
            })
            $core.Add_NewWindowRequested({ param($src, $evt)
                $evt.Handled = $true
                if ($evt.IsUserInitiated -and $evt.Uri -match '^https://huggingface\.co/') {
                    [void][Diagnostics.Process]::Start($evt.Uri)
                }
            })
            $core.Add_HistoryChanged({ param($src, $evt)
                $Ui.LabRetour.IsEnabled = $src.CanGoBack -and $Ui.LabWeb.IsVisible
            })
        } catch { Show-ErreurVueLabo $_.Exception.Message }
    })
    $v.Add_NavigationCompleted({ param($sender, $ev)
        if ($sender -ne $script:VueLabo) { return }
        if ($ev.IsSuccess -and -not $sender.IsVisible) { $sender.CoreWebView2.PostWebMessageAsString('hidden') }
        if (-not $ev.IsSuccess -and $ev.WebErrorStatus -ne 'OperationCanceled') {
            Show-ErreurVueLabo "Connexion locale impossible ($($ev.WebErrorStatus))"
        }
    })
    $v.Add_IsVisibleChanged({ param($sender, $ev)
        if ($sender -eq $script:VueLabo -and $sender.CoreWebView2) {
            $sender.CoreWebView2.PostWebMessageAsString($(if ($sender.IsVisible) { 'visible' } else { 'hidden' }))
        }
    })
    $Ui.LabWeb.Child = $v
}
function Show-LaboInterne([string]$page = '') {
    if ($script:LabEchec) { Stop-VueLabo; $script:LabEchec = $false }
    if ($page) { $script:LabPage = $page }
    if ($page -and $Ui.LabWeb.Visibility -ne 'Visible') {
        $Ui.LabApercu.Visibility = 'Collapsed'
        $Ui.EspaceAttente.Visibility = 'Visible'
    }
    $script:LabDebut = Get-Date
    $script:LabDemande = $true
    $Ui.LabEtatWeb.ToolTip = $null
    Start-LaboFond
    Step-VueLabo
}
function Step-VueLabo {
    if (-not $script:LabDemande) { return }
    $l = $Sync.Etat.Labo
    if (-not $l -or $l.app -ne 'labo-llm') {
        $Ui.LabEtatWeb.Text = 'Connexion au Labo…'
        if (((Get-Date) - $script:LabDebut).TotalSeconds -gt 30) {
            Show-ErreurVueLabo 'Service local inaccessible'
        } else { Start-LaboFond }
        return
    }
    $script:LabDebut = Get-Date
    try {
        if (-not $script:VueLabo) { New-VueLabo }
        $v = $script:VueLabo
        Set-VueLabo $true
        if ($script:LabPage -or -not $v.Source) {
            $target = [Uri]("$LaboUrl/?hub=1#/" + $script:LabPage)
            if ($v.CoreWebView2 -and $v.Source.AbsoluteUri -eq $target.AbsoluteUri -and $script:LabPage -match '^(projects|suivi)(/|$)') {
                $v.CoreWebView2.PostWebMessageAsString('refresh-projects')
            } else { $v.Source = $target }
            $script:LabPage = ''
        }
        $Ui.LabEtatWeb.Text = if ($l.current) { "Tests · $($l.current.model) · $($l.current.done)/$($l.current.total)" }
            elseif ($l.queue) { "$($l.queue) en attente" }
            else { "$($l.local_models) modèles  ·  $($l.runs) campagnes" }
    } catch { Show-ErreurVueLabo $_.Exception.Message }
}
$Ui.LabRetour.Add_Click({ if ($script:VueLabo.CanGoBack) { $script:VueLabo.GoBack() } })
$Ui.LabResume.Add_Click({
    if ($Ui.LabWeb.IsVisible) {
        $script:LabDemande = $false
        Set-VueLabo $false
        $Ui.LabEtatWeb.Text = 'Vue rapide'
    } else { Show-LaboInterne }
})
$Ui.LabRecharge.Add_Click({
    if ($Ui.LabWeb.IsVisible -and $script:VueLabo.CoreWebView2) { $script:VueLabo.Reload() }
    else { Show-LaboInterne }
})
$Ui.LabMobile.Add_Click({ $NavRb['outils'].IsChecked = $true; Open-Plis $Ui.CbLaboTel; $Ui.CbLaboTel.BringIntoView() })
$Ui.LabDetach.Add_Click({
    $page = $script:LabPage
    if ($script:VueLabo.Source) { $page = $script:VueLabo.Source.Fragment -replace '^#/','' }
    if ($page -notmatch '^[\w%.\-/:]*$') { $page = '' }
    Start-Labo $page -Externe
})

# Accès direct depuis le serveur et suivi des travaux du Labo sans changer d'onglet.
$Ui.BtnCapacites.Add_Click({ Start-Labo 'local' })
$Ui.BtnCapacitesModeles.Add_Click({ Start-Labo 'local' })
$Ui.TestQwenLabo.Add_Click({ Start-Labo 'tests/hub' })
$Ui.ResultatsLabo.Add_Click({ Start-Labo 'results' })
$Ui.LabActivite.Add_Click({ Start-Labo ([string]$Ui.LabActivite.Tag) })
function Update-ActiviteLabo($e) {
    $l = $e.Labo
    $Ui.TestQwenLabo.IsEnabled = [bool]($e.Props -and -not $e.Starting)
    $info = ''
    $page = 'queue'
    if ($l -and $Ui.Page4.Visibility -ne 'Visible') {
        $c = $l.current
        $tu = $l.tuner
        $dl = @($l.downloads | Where-Object { $_ -and $_.status -in 'en cours','vérification','en attente' })
        if ($c) {
            $info = "Tests · $($c.model) · $($c.phase)"
            if ($c.total) { $info += " · $($c.done)/$($c.total)" }
            if ($c.eta) { $info += " · reste environ $(Format-Duree $c.eta)" }
        } elseif ($tu.status -eq 'en cours') {
            $info = "Réglage · $($tu.model) · $($tu.done)/$($tu.total) essais"
            $page = 'local'
        } elseif ($dl.Count) {
            $info = "Téléchargement · $($dl[0].name)"
            if ($dl[0].total) { $info += ' · {0:P0}' -f ($dl[0].done / $dl[0].total) }
            if ($dl.Count -gt 1) { $info += " · +$($dl.Count - 1)" }
            $page = 'downloads'
        } elseif ($l.queue) {
            $info = "Tests en attente · $($l.queue)"
        }
    }
    $Ui.LabActivite.Visibility = $(if ($info) { 'Visible' } else { 'Collapsed' })
    if ($info) {
        if ($info.Length -gt 96) { $info = $info.Substring(0,93) + '…' }
        $Ui.LabActivite.Content = "Labo  ·  $info"
        $Ui.LabActivite.Tag = $page
    }
}
