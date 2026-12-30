# Discussion : la page (XAML)
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
$ChatXamlTexte = @'
<UserControl xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Background="#Fond" Foreground="#Texte" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14"
        HorizontalContentAlignment="Stretch" VerticalContentAlignment="Stretch" UseLayoutRounding="True" SnapsToDevicePixels="True" AllowDrop="True">
  <UserControl.Resources>
__STYLES__
    <Style x:Key="Lien" TargetType="Button">
      <Setter Property="FocusVisualStyle" Value="{StaticResource AnneauClavier}"/>
      <Setter Property="Foreground" Value="#Gris"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" Padding="0,2"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#Doux"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- une étape du fil d'exécution (etapes.ps1) -->
    <Style x:Key="Etape" TargetType="ToggleButton">
      <Setter Property="FocusVisualStyle" Value="{StaticResource AnneauClavier}"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="8,5,10,5"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="KeyboardNavigation.AcceptsReturn" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Grid Background="Transparent">
              <Border x:Name="hov" Background="White" Opacity="0" CornerRadius="7" Margin="26,0,0,0"/>
              <Border x:Name="b" BorderBrush="Transparent" BorderThickness="1" CornerRadius="7"/>
              <ContentPresenter Margin="{TemplateBinding Padding}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hov" Property="Opacity" Value="0.05"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#Menthe"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </UserControl.Resources>
  <Grid Background="#Fond">
  <Grid Margin="7,8,7,6">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <DockPanel x:Name="CEntete" Margin="6,2,0,10">
      <StackPanel x:Name="CActions" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
        <Ellipse x:Name="CDot" Width="8" Height="8" Fill="#Gris" VerticalAlignment="Center"/>
        <TextBlock x:Name="CEtat" MaxWidth="190" TextTrimming="CharacterEllipsis" Text="Préparation…" Margin="8,0,14,0" Foreground="#Doux" VerticalAlignment="Center"/>
        <Button x:Name="CDown" Style="{StaticResource BtnNu}" Visibility="Collapsed" Content="↓" ToolTip="Dernier message" AutomationProperties.Name="Dernier message"/>
        <Button x:Name="CModifs" Style="{StaticResource BtnNu}" Content="Modifications" FontSize="13" Visibility="Collapsed" ToolTip="Voir les fichiers que Qwen a changés dans cette discussion"/>
        <Button x:Name="CFind" Style="{StaticResource BtnNu}" Padding="10,9" ToolTip="Rechercher dans cette discussion (Ctrl+F)" AutomationProperties.Name="Rechercher dans la discussion">
          <Path Data="M11 5.5 A5.5 5.5 0 1 1 0 5.5 A5.5 5.5 0 1 1 11 5.5 M9 9 L15 15" Stroke="#Gris" StrokeThickness="1.5"/>
        </Button>
        <Button x:Name="CPlus" Style="{StaticResource BtnNu}" Content="•••" FontSize="11" Padding="10,9" Margin="4,0,0,0" ToolTip="Plus d’actions" AutomationProperties.Name="Plus d’actions"/>
        <Popup x:Name="CMenu" PlacementTarget="{Binding ElementName=CPlus}" Placement="Bottom" StaysOpen="False" AllowsTransparency="True">
          <Border Style="{StaticResource MenuBox}"><StackPanel>
            <Button x:Name="CRenommer" Style="{StaticResource BtnMenu}" Content="Renommer…" ToolTip="Changer le titre de cette discussion (F2 dans la liste)"/>
            <Button x:Name="CEpingler" Style="{StaticResource BtnMenu}" Content="Épingler en haut" ToolTip="Garder cette discussion en haut de la liste"/>
            <Border Height="1" Background="#Bord" Margin="8,5"/>
            <Button x:Name="CApercu" Style="{StaticResource BtnMenu}" Content="Aperçu d’une page" ToolTip="Voir, analyser et corriger une page locale"/>
            <Button x:Name="CVersions" Style="{StaticResource BtnMenu}" Content="Versions du projet" ToolTip="Comparer, revenir en arrière ou repartir d’une version gardée"/>
            <Button x:Name="CMemoireProjet" Style="{StaticResource BtnMenu}" Content="Mémoire du projet" ToolTip="Gérer les repères du projet"/>
            <Button x:Name="CMiniAgents" Style="{StaticResource BtnMenu}" Content="Agents" ToolTip="Mini-agents, calculs en cours et délégation"/>
            <Button x:Name="CTache" Style="{StaticResource BtnMenu}" Content="Créer une tâche" ToolTip="Ajouter au Suivi une tâche liée à cette discussion"/>
            <Border Height="1" Background="#Bord" Margin="8,5"/>
            <Button x:Name="CRelire" Style="{StaticResource BtnMenu}" Content="Relire les changements"
                    ToolTip="Faire relire les changements Git ou, hors dépôt, ceux de la dernière réponse suivie par le Hub, par une 2e session Qwen à contexte neuf, en lecture seule. Ses remarques sont ensuite envoyées à Qwen pour correction."/>
            <Button x:Name="CRelireClaude" Style="{StaticResource BtnMenu}" Content="Faire relire par Claude"
                    ToolTip="Même relecture, faite par Claude avec ton compte Anthropic : plus sûre, surtout pour la sécurité. Les changements lui sont envoyés et cela compte dans ton forfait."/>
            <CheckBox x:Name="CRelireAuto" Style="{StaticResource Switch}" Content="Relecture auto" Margin="12,7"
                      ToolTip="Après chaque réponse où Qwen a modifié des fichiers, lancer la relecture automatiquement (une fois par demande)."/>
            <Button x:Name="CRevenir" Style="{StaticResource BtnMenu}" Content="Restaurer les fichiers" IsEnabled="False"
                    ToolTip="Remettre les fichiers du dossier comme sur la photo (git) prise au début de la conversation. L'état actuel est d'abord gardé dans une autre photo, pour pouvoir annuler."/>
            <Button x:Name="CExporter" Style="{StaticResource BtnMenu}" Content="Exporter" ToolTip="Enregistrer toute la conversation dans un fichier Markdown (.md)"/>
            <Border Height="1" Background="#Bord" Margin="8,5"/>
            <Button x:Name="CFin" Style="{StaticResource BtnMenu}" Content="Fermer la discussion" Foreground="#Corail"
                    ToolTip="Arrête Qwen dans cette discussion. Elle reste dans la liste de gauche."/>
          </StackPanel></Border>
        </Popup>
      </StackPanel>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="CTitre" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" FontFamily="Segoe UI Variable Display, Segoe UI"/>
        <TextBlock x:Name="CSous" Visibility="Collapsed"/>
      </StackPanel>
    </DockPanel>
    <Grid Grid.Row="1">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition x:Name="CAtelierCol" Width="Auto"/></Grid.ColumnDefinitions>
    <Border x:Name="CAtelier" Grid.Column="1" Margin="10,0,0,0" Background="#Creux" Visibility="Collapsed"/>
    <Border>
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <DockPanel x:Name="CFindBox" Visibility="Collapsed" Margin="12,10,12,4">
          <Button DockPanel.Dock="Right" x:Name="CFindClose" Content="Fermer" Style="{StaticResource Btn}" Margin="6,0,0,0" Padding="10,6" ToolTip="Échap"/>
          <Button DockPanel.Dock="Right" x:Name="CFindNext" Content="↓" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message suivant (Entrée)"/>
          <Button DockPanel.Dock="Right" x:Name="CFindPrev" Content="↑" Style="{StaticResource Btn}" Margin="5,0,0,0" Padding="11,6" ToolTip="Message précédent (Maj+Entrée)"/>
          <TextBlock DockPanel.Dock="Right" x:Name="CFindCount" Text="Entrée" Style="{StaticResource ConsoleTag}" Margin="12,0,6,0" VerticalAlignment="Center"/>
          <TextBox x:Name="CFindInput" Style="{StaticResource HubField}" MaxLength="240" AutomationProperties.Name="Mot à rechercher dans les messages" ToolTip="Entrée pour rechercher dans les messages chargés"/>
        </DockPanel>
        <ScrollViewer Grid.Row="1" x:Name="CDefil" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="20,14,14,14">
          <StackPanel MaxWidth="900">
            <StackPanel x:Name="CFil"/>
          </StackPanel>
        </ScrollViewer>
            <Border Grid.Row="1" x:Name="CStarter" Visibility="Collapsed" MaxWidth="640" Margin="20" HorizontalAlignment="Center" VerticalAlignment="Center">
              <StackPanel>
                <TextBlock x:Name="CWelcome" FontSize="24" FontWeight="SemiBold" FontFamily="Segoe UI Variable Display, Segoe UI" TextAlignment="Center" TextWrapping="Wrap"/>
                <TextBlock x:Name="CWelcomeNote" Foreground="#Gris" FontSize="13" TextAlignment="Center" TextWrapping="Wrap" Margin="0,8,0,0"/>
                <WrapPanel Margin="0,20,0,0" HorizontalAlignment="Center" ToolTip="Mettre cette demande dans le message, sans l’envoyer">
                  <Button x:Name="CPlan" Content="Préparer un plan" Tag="Propose un plan en étapes, sans modifier les fichiers, pour " Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                  <Button x:Name="CInspect" Content="Relire le code" Tag="Relis le code sans le modifier. Indique les problèmes les plus importants, avec les fichiers et les lignes concernés." Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                  <Button x:Name="CExplain" Content="Explorer le projet" Tag="Explique la structure de ce projet, ses points d’entrée et les liens entre ses principaux modules." Style="{StaticResource Btn}" Margin="0,0,8,4"/>
                </WrapPanel>
                <Button x:Name="CCarte" Style="{StaticResource BtnNu}" Content="Libérer la carte graphique…" HorizontalAlignment="Center" Margin="0,4,0,0" Visibility="Collapsed"/>
                <Border x:Name="CMissions" Style="{StaticResource Card}" Margin="0,24,0,0" Padding="6" Visibility="Collapsed">
                  <StackPanel><TextBlock Text="Missions" Style="{StaticResource Aide}" Margin="12,8,12,4"/><StackPanel x:Name="CMissionsListe"/></StackPanel>
                </Border>
                <Border x:Name="CTableau" Style="{StaticResource Card}" Margin="0,24,0,0" Padding="0" Visibility="Collapsed">
                  <StackPanel>
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <StackPanel Margin="18,14,14,14">
                        <TextBlock Text="Modèle" Style="{StaticResource Aide}"/>
                        <TextBlock x:Name="CTabModele" FontSize="15" FontWeight="SemiBold" Height="22" TextTrimming="CharacterEllipsis" Margin="0,5,0,4"/>
                        <StackPanel Orientation="Horizontal"><Ellipse x:Name="CTabPoint" Width="7" Height="7" Fill="#Gris" VerticalAlignment="Center" Margin="0,1,7,0"/><TextBlock x:Name="CTabEtat" Style="{StaticResource Aide}"/></StackPanel>
                      </StackPanel>
                      <Border Grid.Column="1" BorderBrush="#Trait" BorderThickness="1,0" Margin="0,14" Padding="18,0,14,0">
                        <StackPanel>
                          <TextBlock x:Name="CTabMemoireNom" Text="Mémoire graphique" Style="{StaticResource Aide}"/>
                          <TextBlock x:Name="CTabMemoire" Style="{StaticResource Chiffre}" Height="22" Text="—" Margin="0,5,0,4"/>
                          <ProgressBar x:Name="CTabJauge" Style="{StaticResource Bar}" Margin="0,6,0,0" AutomationProperties.Name="Mémoire utilisée"/>
                        </StackPanel>
                      </Border>
                      <StackPanel Grid.Column="2" Margin="18,14,14,14">
                        <TextBlock Text="Vitesse d’écriture" Style="{StaticResource Aide}"/>
                        <TextBlock x:Name="CTabVitesse" Style="{StaticResource Chiffre}" Height="22" Text="—" Margin="0,5,0,4"/>
                        <TextBlock x:Name="CTabVitesseNote" Style="{StaticResource Aide}"/>
                      </StackPanel>
                    </Grid>
                    <Button x:Name="CReprise" Style="{StaticResource Ligne}" Margin="5,0,5,5" Visibility="Collapsed" ToolTip="Reprendre cette discussion">
                      <DockPanel>
                        <TextBlock DockPanel.Dock="Right" Text="Reprendre  ›" Foreground="#Menthe" FontWeight="SemiBold" VerticalAlignment="Center" Margin="18,0,2,0"/>
                        <StackPanel>
                          <TextBlock x:Name="CRepTitre" TextTrimming="CharacterEllipsis"/>
                          <TextBlock x:Name="CRepSous" Style="{StaticResource Aide}" Margin="0,3,0,0"/>
                          <Border x:Name="CRepTrace" Margin="0,8,0,0"/>
                        </StackPanel>
                      </DockPanel>
                    </Button>
                  </StackPanel>
                </Border>
                <StackPanel x:Name="CTuto" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0" Visibility="Collapsed">
                  <Button x:Name="CTutoVoir" Style="{StaticResource BtnAccent}" Content="▶  Voir le tuto vidéo" Margin="0" ToolTip="Moins de deux minutes. À revoir quand tu veux depuis les Réglages."/>
                  <Button x:Name="CTutoNon" Style="{StaticResource BtnNu}" Content="Masquer" Margin="6,0,0,0"/>
                </StackPanel>
              </StackPanel>
            </Border>
      </Grid>
    </Border>
    </Grid>
    <Border Grid.Row="2" MaxWidth="900" Margin="0,10,0,0" Background="#Carte" BorderThickness="1" CornerRadius="14" Padding="10,8,10,8">
      <Border.Style>
        <Style TargetType="Border">
          <Setter Property="BorderBrush" Value="#Trait"/>
          <Style.Triggers>
            <Trigger Property="IsKeyboardFocusWithin" Value="True">
              <Setter Property="BorderBrush" Value="#Bord"/>
            </Trigger>
          </Style.Triggers>
        </Style>
      </Border.Style>
      <StackPanel>
        <DockPanel>
          <TextBlock x:Name="CLecture" DockPanel.Dock="Right" Style="{StaticResource Mesure}" Foreground="#Glace" Margin="12,0,8,0" Visibility="Collapsed"/>
          <Border x:Name="CTrace" Visibility="Collapsed" Margin="6,0,6,2"/>
        </DockPanel>
        <WrapPanel x:Name="CImages" Visibility="Collapsed" Margin="4,4,0,2"/>
        <Grid>
          <TextBox x:Name="CSaisie" AutomationProperties.Name="Message à envoyer" AcceptsReturn="True" TextWrapping="Wrap" MinHeight="46" MaxHeight="210" VerticalScrollBarVisibility="Auto"
                   Background="Transparent" BorderThickness="0" Foreground="#Texte" CaretBrush="White" FontSize="14" Padding="4,8,2,4"/>
          <TextBlock x:Name="CBrouillonVide" Text="Écris à Qwen…" Foreground="#Gris" Margin="8,9,0,0" IsHitTestVisible="False">
            <TextBlock.Style>
              <Style TargetType="TextBlock">
                <Setter Property="Visibility" Value="Collapsed"/>
                <Style.Triggers>
                  <DataTrigger Binding="{Binding Text, ElementName=CSaisie}" Value="">
                    <Setter Property="Visibility" Value="Visible"/>
                  </DataTrigger>
                </Style.Triggers>
              </Style>
            </TextBlock.Style>
          </TextBlock>
        </Grid>
        <TextBlock x:Name="CAide" Text="" FontSize="12" Foreground="#Ambre" TextWrapping="Wrap" Margin="8,0,0,6">
          <TextBlock.Style>
            <Style TargetType="TextBlock">
              <Style.Triggers><Trigger Property="Text" Value=""><Setter Property="Visibility" Value="Collapsed"/></Trigger></Style.Triggers>
            </Style>
          </TextBlock.Style>
        </TextBlock>
        <!-- Les choix qui comptent, sous le message : dossier, autorisations, modèle, vitesse. -->
        <DockPanel LastChildFill="False">
          <StackPanel x:Name="CWriteButtons" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <StackPanel x:Name="CMesure" Orientation="Horizontal" Visibility="Collapsed" Background="Transparent" Margin="0,0,8,0" VerticalAlignment="Center">
              <ProgressBar x:Name="CJaugeContexte" Style="{StaticResource Bar}" Width="40" Margin="0,1,7,0" VerticalAlignment="Center" AutomationProperties.Name="Mémoire de la discussion utilisée"/>
              <TextBlock x:Name="CContexte" Style="{StaticResource Mesure}"/>
            </StackPanel>
            <Button x:Name="CFile" Style="{StaticResource BtnNu}" Foreground="#Glace" FontSize="13" Padding="8,6" Margin="0,0,2,0" Visibility="Collapsed" ToolTip="Ce que Qwen fera ensuite" AutomationProperties.Name="Missions en attente"/>
            <Button x:Name="CModele" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0,0,2,0" AutomationProperties.Name="Modèle">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="CModeleNom" MaxWidth="170" TextTrimming="CharacterEllipsis" FontSize="13"/>
                <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#Gris" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Button>
            <Button x:Name="CRapide" Style="{StaticResource BtnNu}" Content="Normal" FontSize="13" Padding="8,6" Margin="0" AutomationProperties.Name="Vitesse de réflexion"/>
            <Button x:Name="CStop" Style="{StaticResource BtnDanger}" Content="Arrêter" Padding="13,8" Margin="8,0,0,0" Visibility="Collapsed" ToolTip="Arrêter la réponse (Échap)"/>
            <Button x:Name="CEnvoyer" Style="{StaticResource BtnAccent}" Content="Envoyer" Padding="13,8" Margin="8,0,0,0" ToolTip="Entrée pour envoyer. Maj+Entrée pour une nouvelle ligne."/>
          </StackPanel>
          <Button x:Name="CAjouter" Style="{StaticResource BtnNu}" Padding="9,8" Margin="0,0,2,0" ToolTip="Ajouter une image, une capture, l’accès web" AutomationProperties.Name="Ajouter">
            <Path Data="M6.5 0 V13 M0 6.5 H13" Stroke="#Doux" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          </Button>
          <Button x:Name="CProjet" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0,0,2,0" AutomationProperties.Name="Projet">
            <StackPanel Orientation="Horizontal">
              <Path Data="M0.7 2.2 Q0.7 1 1.9 1 H5 L6.7 2.8 H11.6 Q12.8 2.8 12.8 4 V9.8 Q12.8 11 11.6 11 H1.9 Q0.7 11 0.7 9.8 Z" Stroke="#Gris" StrokeThickness="1.3" StrokeLineJoin="Round" VerticalAlignment="Center"/>
              <TextBlock x:Name="CProjetNom" MaxWidth="170" TextTrimming="CharacterEllipsis" FontSize="13" Margin="7,0,0,0"/>
              <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#Gris" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button x:Name="CPerm" Style="{StaticResource BtnNu}" Padding="8,6" Margin="0" AutomationProperties.Name="Autorisations">
            <StackPanel Orientation="Horizontal">
              <TextBlock x:Name="CPermNom" FontSize="13"/>
              <Path Data="M0 0 L3.5 3.5 L7 0" Stroke="#Gris" StrokeThickness="1.3" Margin="7,1,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </DockPanel>
        <Popup x:Name="CMenuChoix" Placement="Top" StaysOpen="False" AllowsTransparency="True">
          <Border Style="{StaticResource MenuBox}" Width="340" Margin="0,0,0,6">
            <ScrollViewer MaxHeight="600" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel x:Name="CChoix" KeyboardNavigation.DirectionalNavigation="Cycle"/>
            </ScrollViewer>
          </Border>
        </Popup>
      </StackPanel>
    </Border>
  </Grid>
  </Grid>
</UserControl>
'@
