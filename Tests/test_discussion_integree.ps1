# Aucun envoi à Qwen. Un processus local remplace le producteur de flux JSON.
if (!$ModeTest -or !(Test-FilVierge)) {throw 'Hub de test isolé requis'}
$script:PreparationEssai = $true   # la fausse préparation ci-dessous peut partir à la première lettre
& {
    function Start-PreparationChat([string]$id) {
        $c=$script:Chat
        $c.FicPrep=Join-Path $Test 'session-fixture.json'
        $c.LogPrep=Join-Path $Test 'session-fixture.log'
        $producer=Join-Path $Test 'session-fixture.py'
        [IO.File]::WriteAllText($producer,@"
import json,sys
def event(kind, **fields):
    print(json.dumps(dict(type=kind,**fields)),flush=True)
def stream(kind, **fields):
    event('stream_event',event=dict(type=kind,index=0,**fields))
event('system',subtype='init',session_id='test-stream')
for step in sys.stdin:
    if step.strip()=='start':
        stream('content_block_start',content_block={'type':'text'})
        stream('content_block_delta',delta={'type':'text_delta','text':'Première partie.'})
    if step.strip()=='end':
        stream('content_block_delta',delta={'type':'text_delta','text':' Suite en arrière-plan.'})
        stream('content_block_stop')
        event('result',subtype='success',result='Terminé',duration_ms=2300)
"@,[Text.UTF8Encoding]::new($false))
        $cfg=@{exe=(Join-Path (Split-Path (Get-Pythonw)) 'python.exe');args=@('-B','-I','-S',$producer)
            dossier=$Test;modele='Test';permissions=$P.permissions;vision=$true;env=@{}}
        [IO.File]::WriteAllText($c.FicPrep,($cfg|ConvertTo-Json -Depth 4))
        Start-ClaudeChat
    }
    function Wait-ChatFixture([scriptblock]$condition) {
        $wait=[Diagnostics.Stopwatch]::StartNew()
        while (!(& $condition)) {
            if ($wait.ElapsedMilliseconds -gt 5000) {throw "Aucun événement pour $condition"}
            Start-Sleep -Milliseconds 25
            $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
        }
    }
    Open-ChatQwen 'new'
    $ct=$script:Chat
    if ($ct.Proc -or $ct.Prep -or $Ui.RailChat.Visibility -ne 'Collapsed') {throw 'Session lancée sans rien écrire'}
    $ct.Ui.CSaisie.Text='M'
    $proc=$ct.Proc
    if (!$proc) {throw 'Session non lancée à la première lettre'}
    try {
        Wait-ChatFixture { $ct.SessionId -eq 'test-stream' }
        $ct.Ui.CSaisie.Text='Message en cours de rédaction'
        $thumb=[Windows.Media.Imaging.BitmapSource]::Create(2,2,96,96,[Windows.Media.PixelFormats]::Bgra32,$null,[byte[]]::new(16),8)
        Add-ImageChat $thumb
        if (!$ct.Images.Count) {throw 'Image non jointe'}
        $im=$ct.Images[0].b64
        Set-ChatOccupe $true
        Select-PageHub 'agents'
        $ct.Entree.WriteLine('start')
        Wait-ChatFixture { $ct.Blocs[0] -and $ct.Blocs[0].texte.Length -gt 0 }
        if (!(Test-ChatActif) -or !$ct.Occupe -or $Ui.RailChatState.Text -notmatch 'écrit') {throw 'Flux non actif'}
        Open-ChatQwen 'id' 'test-stream'
        $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
        if (!$ct.Vue.IsVisible -or $ct.Proc.Id -ne $proc.Id -or $ct.Blocs[0].sale) {throw 'Reprise en cours de génération'}
        Select-PageHub 'suivi'
        $ct.Entree.WriteLine('end')
        Wait-ChatFixture { $ct.NonLu }
        if ($ct.Occupe -or $Ui.RailChatState.Text -ne 'Nouvelle réponse' -or $script:PageCourante -ne 'suivi') {throw 'Réponse non signalée'}
        $Ui.RailChat.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent,$Ui.RailChat))
        $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
        if (!$ct.Vue.IsVisible -or $ct.NonLu -or $ct.Proc.Id -ne $proc.Id -or $proc.HasExited) {throw 'Processus remplacé'}
        if ($ct.Blocs[0].texte.ToString() -ne 'Première partie. Suite en arrière-plan.') {throw 'Flux incomplet'}
        if ($ct.Ui.CSaisie.Text -ne 'Message en cours de rédaction' -or $ct.Images[0].b64 -ne $im -or $ct.Ui.CImages.Children.Count -ne 1) {throw 'Brouillon incomplet'}
        # Fermer le Hub depuis un autre onglet, sans dépendre de l'option générale.
        $zoneAvant = $HP.zone
        $notifierAvant = ${function:Send-Notif}
        $script:AvisEssai = @()
        try {
            $HP.zone = $false
            function script:Send-Notif($titre,$texte,$type) { $script:AvisEssai += $titre }
            Set-ChatOccupe $true
            $ct.Entree.WriteLine('start')
            Wait-ChatFixture { $ct.Blocs[0].texte.ToString() -eq 'Première partie.' }
            Select-PageHub 'agents'
            $Win.Close()
            if ($Win.IsVisible -or !$ct.Timer.IsEnabled -or !$ct.Occupe -or $proc.HasExited) {throw 'Fermeture de la discussion'}
            if ($Tray.Text -notmatch 'Discussion en cours') {throw 'Statut de la zone de notification'}
            $ct.Entree.WriteLine('end')
            Wait-ChatFixture { $ct.NonLu }
            if ($Win.IsVisible -or $ct.Occupe -or $Tray.Text -notmatch 'Nouvelle réponse') {throw 'Réponse en arrière-plan'}
            if ($script:AvisEssai.Count -ne 1 -or $script:AvisEssai[0] -ne 'Qwen a répondu') {throw 'Avis de fin absent ou répété'}
            $clic = $Tray.GetType().GetMethod('OnBalloonTipClicked', [Reflection.BindingFlags]'Instance,NonPublic')
            [void]$clic.Invoke($Tray, $null)
            $Win.Dispatcher.Invoke([Action]{},'ApplicationIdle')
            if (!$Win.IsVisible -or !$ct.Vue.IsVisible -or $ct.NonLu -or $ct.Proc.Id -ne $proc.Id -or $proc.HasExited) {throw 'Retour depuis la notification'}
            if ($ct.Ui.CSaisie.Text -ne 'Message en cours de rédaction' -or $ct.Images[0].b64 -ne $im -or $ct.Blocs[0].texte.ToString() -ne 'Première partie. Suite en arrière-plan.') {throw 'Perte de contenu à la fermeture'}
        } finally {
            $HP.zone = $zoneAvant
            Set-Item Function:script:Send-Notif $notifierAvant
            if (!$Win.IsVisible) { Show-Hub }
        }
        $ct.Ui.CSaisie.Clear()
        Clear-ImagesChat
        $ct.Vue.FindName('CFin').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        if (!(Test-FilVierge) -or !$proc.HasExited -or !$Ui.ChatHost.IsVisible -or $Ui.RailChat.Visibility -ne 'Collapsed') {throw 'Fin de session incorrecte'}
        try {
            function script:Send-Notif($titre,$texte,$type) { $script:AvisEssai += $titre }
            $script:AvisEssai = @()
            $HP.zone = $false
            Watch-FilLabo @{etat='pret';occupe=$true;gen=1;fin=0}
            $Win.Close()
            if ($Win.IsVisible) {throw 'Hub encore visible'}
            1..2 | ForEach-Object { Watch-FilLabo @{etat='pret';occupe=$false;gen=1;fin=3} }
            if ($script:AvisEssai.Count -ne 1 -or !$script:NonLuLabo) {throw 'Fin du fil de projet'}
            [void]$clic.Invoke($Tray, $null)
            if (!$Win.IsVisible -or !$Ui.Page4.IsVisible -or $script:PageCourante -ne 'claude') {throw 'Retour vers la discussion du projet'}
            Watch-FilLabo @{etat='pret';occupe=$true;gen=2}
            Watch-FilLabo @{etat='pret';occupe=$false;gen=2}
            if ($script:AvisEssai.Count -ne 2) {throw 'Compatibilité Labo ouvert'}
            Watch-FilLabo @{etat='arrete';occupe=$false;gen=3}
        } finally {
            $HP.zone = $zoneAvant
            Set-Item Function:script:Send-Notif $notifierAvant
            if (!$Win.IsVisible) { Show-Hub }
        }
        [IO.File]::WriteAllText((Join-Path $Test 'session.txt'),'Flux continu, reprise, brouillon et image conservés. Croix, icône Q, notification, retour au fil et arrêt explicite vérifiés.')
    } finally { $script:PreparationEssai = $false; if ($script:Chat) {Close-FilChat} }
}
