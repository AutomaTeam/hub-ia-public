# Coque : la fenetre du Hub, affichee des le depart avec sa barre et son logo, pendant que le reste se charge
# (charge par qwen-lanceur.ps1, dans son etendue). Le fil d'affichage est occupe jusqu'a Complete-CoqueHub : rien ne bouge ici.
# styles communs au hub et a la fenetre de conversation (hub\conversation.ps1)
$StylesXaml = [IO.File]::ReadAllText((Join-Path $HubDir 'styles.xaml'), [Text.Encoding]::UTF8)
$StylesXaml = [QwenUi.Natif]::EnCouleurs($StylesXaml)
$XamlHub = [IO.File]::ReadAllText((Join-Path $HubDir 'fenetre.xaml'), [Text.Encoding]::UTF8)
# fenetre.xaml = <Window attributs> <Window.Resources> contenu </Window> ; ici seulement la balise <Window>
$RacineXaml = [QwenUi.Natif]::EnCouleurs([regex]::Match($XamlHub, '<Window\b[^>]*>').Value)
$EspacesXaml = ([regex]::Matches($RacineXaml, 'xmlns(:\w+)?="[^"]*"') | ForEach-Object Value) -join ' '
$CorpsXaml = [QwenUi.Natif]::EnCouleurs(($XamlHub -split '</Window.Resources>', 2)[1].Replace('</Window>', '').
    Replace('<!--AGENTS-->', [IO.File]::ReadAllText((Join-Path $HubDir 'agents.xaml'))).Replace('<!--FREEFALL-->', [IO.File]::ReadAllText((Join-Path $HubDir 'freefall.xaml'))))
$script:HubPret = $false
$zone = [Windows.SystemParameters]::WorkArea
$Win = [Windows.Markup.XamlReader]::Parse([QwenUi.Natif]::EnCouleurs(@"
$RacineXaml
  <Grid Background="#Fond">
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Border Background="#Rail" Width="$(if ($zone.Width -lt 1120) { 70 } else { 264 })">
      <StackPanel Orientation="Horizontal" Margin="20,16,0,0" Height="28" VerticalAlignment="Top">
        <Path Data="M2 4 L9 11 L2 18 M12 18 H21" Stroke="#Menthe" StrokeThickness="2.4" StrokeLineJoin="Round" StrokeEndLineCap="Round" StrokeStartLineCap="Round" VerticalAlignment="Center"/>
        <TextBlock Text="Hub IA" FontSize="18" FontWeight="SemiBold" FontFamily="Segoe UI Variable Display, Segoe UI" Margin="12,0,0,0" VerticalAlignment="Center"/>
      </StackPanel>
    </Border>
    <TextBlock Grid.Column="1" Text="Ouverture…" Foreground="#Gris" FontSize="14" HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Grid>
</Window>
"@))
$Win.Width = [Math]::Min($Win.Width, $zone.Width)
$Win.Height = [Math]::Min($Win.Height, $zone.Height)
# barre de titre sombre (Windows 11) de la couleur du fond
$Win.Add_SourceInitialized({
    $h = (New-Object Windows.Interop.WindowInteropHelper $Win).Handle
    $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
    $f = [QwenUi.Natif]::Couleur('#Fond'); $c = [Convert]::ToInt32($f.Substring(5, 2) + $f.Substring(3, 2) + $f.Substring(1, 2), 16)   # Windows attend bleu, vert, rouge
    [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 35, [ref]$c, 4)
})
$Win.Add_Closing({ param($s, $ev) if (-not $script:HubPret) { $ev.Cancel = $true } })
if ($ModeTest) {
    $Win.Title = 'HUB IA (essai)'
    $Win.WindowStartupLocation = 'Manual'; $Win.Left = -4000; $Win.Top = 40; $Win.ShowActivated = $false; $Win.ShowInTaskbar = $false
}
if (-not $Reduit) {
    $Win.Show()
    $Win.Dispatcher.Invoke([Action]{}, 'Loaded')   # dessinee avant la suite
    if ($ModeTest) { $script:VisibleMs = ((Get-Date) - [Diagnostics.Process]::GetCurrentProcess().StartTime).TotalMilliseconds }   # test_budgets.ps1
}
# Ce que l'accueil ne montre pas (raccourcis, icone pres de l'horloge...) attend que la fenetre soit utilisable, un bloc a la fois.
# Une autre page, la croix ou un hub d'essai finissent d'abord ce qui reste. Un bloc garde ses variables pour lui, sauf $script:.
$script:Apres = New-Object Collections.Generic.Queue[scriptblock]
function Add-Apres([scriptblock]$bloc) { $script:Apres.Enqueue($bloc) }
function Step-Apres {
    if (-not $script:Apres.Count) { return }
    $bloc = $script:Apres.Dequeue()
    try { & $bloc } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
}
function Complete-Apres { while ($script:Apres.Count) { Step-Apres } }
function Start-Apres {
    if ($script:Apres.Count) { [void]$Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action]{ Step-Apres; Start-Apres }) }
}
function Complete-CoqueHub {
    $script:HubPret = $true
    if ($Win.IsVisible) { Update-FormatHub }       # remplit aussi la liste des discussions
    else { Update-Conversations }                  # format : a la premiere apparition (SizeChanged)
    $Win.Content = $ContenuHub
    if ($ModeTest) { $script:PretMs = ((Get-Date) - [Diagnostics.Process]::GetCurrentProcess().StartTime).TotalMilliseconds }
    Start-Apres
}
