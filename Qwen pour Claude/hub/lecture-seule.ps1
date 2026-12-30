# Lire une ancienne discussion pendant que Qwen travaille dans une autre.
# La discussion lue a sa propre page. Pour la discussion active, c'est comme aller sur une autre page du Hub :
# son processus, ses demandes d'accord, sa file et son brouillon ne sont pas touchés, et rien ne peut être écrit dans celle qu'on lit.
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)
$script:Lecture = $null
$LectureXaml = @'
  <Grid Background="#Fond">
  <Grid Margin="7,8,7,6">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <DockPanel Margin="6,2,0,10">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
        <Button x:Name="CDown" Style="{StaticResource BtnNu}" Visibility="Collapsed" Content="↓" ToolTip="Dernier message" AutomationProperties.Name="Dernier message"/>
        <Button x:Name="CFind" Style="{StaticResource BtnNu}" Padding="10,9" ToolTip="Rechercher dans cette discussion (Ctrl+F)" AutomationProperties.Name="Rechercher dans la discussion">
          <Path Data="M11 5.5 A5.5 5.5 0 1 1 0 5.5 A5.5 5.5 0 1 1 11 5.5 M9 9 L15 15" Stroke="#Gris" StrokeThickness="1.5"/>
        </Button>
        <Button x:Name="LContinuer" Style="{StaticResource BtnNu}" Content="Continuer cette discussion" FontSize="13" Margin="4,0,0,0"/>
      </StackPanel>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="CTitre" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" FontFamily="Segoe UI Variable Display, Segoe UI"/>
        <TextBlock x:Name="LSous" FontSize="12" Foreground="#Gris" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
      </StackPanel>
    </DockPanel>
    <DockPanel Grid.Row="1" x:Name="CFindBox" Visibility="Collapsed" Margin="12,0,12,8">
      <Button DockPanel.Dock="Right" x:Name="CFindClose" Content="Fermer" Style="{StaticResource Btn}" Margin="6,0,0,0" Padding="10,6" ToolTip="Échap"/>
      <Button DockPanel.Dock="Right" x:Name="CFindNext" Content="↓" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message suivant (Entrée)"/>
      <Button DockPanel.Dock="Right" x:Name="CFindPrev" Content="↑" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message précédent (Maj+Entrée)"/>
      <TextBlock DockPanel.Dock="Right" x:Name="CFindCount" Text="Entrée" Style="{StaticResource ConsoleTag}" Margin="12,0,6,0" VerticalAlignment="Center"/>
      <TextBox x:Name="CFindInput" Style="{StaticResource HubField}" MaxLength="240" AutomationProperties.Name="Mot à rechercher dans les messages"/>
    </DockPanel>
    <ScrollViewer Grid.Row="2" x:Name="CDefil" Focusable="True" FocusVisualStyle="{x:Null}" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="20,14,14,14">
      <StackPanel MaxWidth="900"><StackPanel x:Name="CFil"/></StackPanel>
    </ScrollViewer>
    <Border Grid.Row="3" x:Name="LBandeau" MaxWidth="900" Margin="20,8,14,8" Padding="16,11,11,11" CornerRadius="14" Background="#Carte" BorderBrush="#Bord" BorderThickness="1">
      <DockPanel>
        <Button x:Name="LRevenir" DockPanel.Dock="Right" Style="{StaticResource BtnAccent}" Padding="13,8" Margin="12,0,0,0" ToolTip="Ctrl+0"/>
        <Ellipse x:Name="LPoint" Width="9" Height="9" Margin="0,0,12,0" VerticalAlignment="Center"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="LEtat" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="LOu" FontSize="12" Foreground="#Gris" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
        </StackPanel>
      </DockPanel>
    </Border>
  </Grid></Grid>
</UserControl>
'@

# ---------- quelle discussion ? ----------
# celle qui est à l'écran
function Get-ChatVu { return $(if ($script:Lecture -and $script:Ui.LectureHost.Visibility -eq 'Visible') { $script:Lecture } else { $script:Chat }) }
# celle qui contient cet élément
function Get-ChatDe($el) { return $(if ($script:Lecture -and $script:Lecture.Vue.IsAncestorOf($el)) { $script:Lecture } else { $script:Chat }) }
# en changer interromprait quelque chose
function Test-ChatTravaille {
    $c = $script:Chat
    return [bool]($c -and ($c.Occupe -or $c.EnAttente -or $c.Attente.Count -or $c.EnFile -gt 0 -or $c.Fond -gt 0 -or $c.Relecture))
}

# ---------- page ----------
function New-VueLecture {
    $fin = '</UserControl.Resources>'
    $tete = $ChatXamlTexte.Substring(0, $ChatXamlTexte.IndexOf($fin) + $fin.Length)   # mêmes styles que la discussion
    $w = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(($tete + $LectureXaml).Replace('__STYLES__', $StylesXaml)))
    $w.AllowDrop = $false
    $ui = @{ CStarter = New-Object Windows.Controls.Border }   # l'accueil n'existe pas ici
    foreach ($n in 'CTitre', 'CDown', 'CDefil', 'CFil', 'LSous', 'LContinuer', 'LRevenir', 'LPoint', 'LEtat', 'LOu', 'LBandeau') { $ui[$n] = $w.FindName($n) }
    Use-FilDiscussion $ui
    Initialize-RechercheFil $w $ui
    $ui.CDefil.Add_ScrollChanged({ param($s, $ev)
        $l = $script:Lecture; if (-not $l) { return }
        if ($ev.ExtentHeightChange -eq 0) { $l.ABas = ($s.VerticalOffset -ge $s.ScrollableHeight - 40) }
        elseif ($l.ABas -and -not $s.AreAnyTouchesOver) { $s.ScrollToVerticalOffset($s.ExtentHeight) }
        $l.Ui.CDown.Visibility = $(if (-not $l.ABas -and $s.ScrollableHeight -gt 40) { 'Visible' } else { 'Collapsed' })
    })
    $ui.CDown.Add_Click({ $script:Lecture.ABas = $true; $script:Lecture.Ui.CDefil.ScrollToEnd() })
    $ui.LRevenir.Add_Click({ Show-FilChat })
    $ui.LContinuer.Add_Click({ $l = $script:Lecture; Open-Discussion $l.Dossier $l.SessionId -Ecrire })
    $w.Add_PreviewKeyDown({ param($s, $ev)
        $l = $script:Lecture; if (-not $l) { return }
        # Échap ferme la recherche et rien d'autre : dans la discussion active, il arrêterait la réponse
        if ($ev.Key -eq 'Escape') { $ev.Handled = $true; if ($l.Ui.CFindBox.Visibility -eq 'Visible') { Set-RechercheFil $false $l } }
        elseif ($ev.Key -eq 'End' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control' -and -not $l.Ui.CFindInput.IsKeyboardFocusWithin) { $ev.Handled = $true; $l.ABas = $true; $l.Ui.CDefil.ScrollToEnd() }
    })
    return @{ Vue = $w; Ui = $ui; Outils = @{}; Blocs = @{}; Attente = @(); EtapesEnCours = @(); Images = @(); Fichiers = @(); ABas = $true; Lecture = $true }
}
function Show-LectureSeule([string]$dossier, [string]$id) {
    $fic = Get-Item -LiteralPath (Join-Path $QwenConfigDir ("projects\{0}\{1}.jsonl" -f ($dossier -replace '[^A-Za-z0-9]', '-'), $id)) -ErrorAction SilentlyContinue
    if (-not $fic) { Show-Toast 'Cette discussion n''est plus sur le disque.' 'Rouge'; return }
    $cle = "$($fic.FullName)|$($fic.LastWriteTimeUtc.Ticks)"
    if ($script:Lecture.Cle -ne $cle) {
        $l = New-VueLecture; $l.Dossier = $dossier; $l.SessionId = $id; $l.Cle = $cle
        # Le fil est construit par les mêmes fonctions que la discussion active : elles écrivent dans $script:Chat.
        # L'échange dure le temps de cette construction, sans rendre la main : aucun événement de Qwen ne peut passer.
        $actif = $script:Chat; $rate = $null
        $script:Chat = $l
        try { Show-HistoriqueChat $id } catch { $rate = $_ } finally { $script:Chat = $actif }
        if ($rate) {
            Add-Content $JournalErreurs "$(Get-Date -Format s) lecture : $($rate.Exception.Message) $($rate.InvocationInfo.PositionMessage)"
            Show-Toast 'Impossible de lire cette discussion.' 'Rouge'; return
        }
        $l.Ui.CTitre.Text = Get-ApercuCache $fic
        $l.Ui.LSous.Text = "Lecture seule  ·  $(Get-NomProjet $dossier)  ·  $($fic.LastWriteTime.ToString('dd/MM à HH:mm'))"
        $l.Ui.LContinuer.ToolTip = 'Écrire dans cette discussion. Le Hub demande d''abord s''il faut interrompre Qwen.'
        $script:Lecture = $l; $script:Ui.LectureHost.Content = $l.Vue
    }
    Select-PageHub 'claude' -Lecture
    Update-RailLecture; Update-BandeauLecture
    [void]$script:Lecture.Ui.CDefil.Focus()
}
# appelé par Select-PageHub dès qu'une autre page s'affiche
function Close-LectureSeule {
    $script:Lecture = $null
    $script:Ui.LectureHost.Visibility = 'Collapsed'; $script:Ui.LectureHost.Content = $null
    Update-RailLecture
}

# ---------- où en est Qwen, pendant la lecture ----------
function Update-BandeauLecture {
    $c = $script:Chat; $u = $script:Lecture.Ui
    if (-not $c -or -not $u) { return }
    $etat = $c.Ui.CEtat.Text; $encre = $c.Ui.CDot.Fill; $bouton = 'Revenir à la discussion'
    if ($c.Attente.Count) { $etat = 'Qwen attend ton accord'; $encre = Get-Brosse '#Ambre'; $bouton = 'Voir la demande' }
    elseif ($c.NonLu -and -not $c.Occupe) { $etat = 'La réponse de Qwen est prête'; $encre = Get-Brosse '#Menthe'; $bouton = 'Voir la réponse' }
    elseif (-not $etat) { $etat = $(if ($c.Occupe) { 'Qwen travaille…' } else { 'Qwen a fini' }) }
    $u.LEtat.Text = $etat; $u.LPoint.Fill = $encre; $u.LRevenir.Content = $bouton
    $u.LOu.Text = "dans « $($c.Ui.CTitre.Text) »"
    $u.LBandeau.BorderBrush = Get-Brosse $(if ($c.Attente.Count) { '#AmbreBord' } else { '#Bord' })
}
# la discussion lue est marquée dans la liste de gauche
function Update-RailLecture {
    $l = $script:Lecture
    foreach ($b in $script:Ui.ConvListe.Children) {
        if ($b.Tag -is [array]) { Set-RailActif $b ([bool]($l -and $b.Tag[0] -eq $l.Dossier -and $b.Tag[1] -eq $l.SessionId)) }
    }
}
