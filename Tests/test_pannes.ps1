if (-not $ModeTest) { throw 'Test requis' }
# Pannes : la cause en clair, les bons boutons, le texte technique replié. Diagnostic : complet, sans rien de privé.
function Test-Pannes([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Pannes : $quoi" } }
function Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
$script:Envois = New-Object Collections.Generic.List[object]
function Send-VersClaude($objet) { $script:Envois.Add($objet); return $true }
function Attendre-Image([int]$ms = 700) { $f = New-Object Windows.Threading.DispatcherFrame; $m = New-Object Windows.Threading.DispatcherTimer; $m.Interval = [TimeSpan]::FromMilliseconds($ms); $m.Add_Tick({ param($s) $s.Stop(); $f.Continue = $false }.GetNewClosure()); $m.Start(); [Windows.Threading.Dispatcher]::PushFrame($f) }
function Lire($o) { Read-EvenementChat ($o | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }

# ---------- chaque panne connue ----------
foreach ($x in @(
    @('API Error: Connection error. connect ECONNREFUSED 127.0.0.1:8080', 'ne répond plus', 'demarrer'),
    @('ggml_vulkan: Device memory allocation failed: ErrorOutOfDeviceMemory', 'plus assez de place', 'liberer'),
    @('API Error: 400 {"error":{"type":"exceed_context_size_error","message":"the request exceeds the available context size"}}', 'trop longue', 'nouvelle'),
    @('API Error: 503 {"error":{"message":"Loading model"}}', 'encore en train de démarrer', 'reessayer'),
    @("Qwen n'a pas pu se préparer.`nModele introuvable : D:\x\q.gguf", 'fichier du modèle', 'modeles'),
    @('Claude Code introuvable. Installez-le', 'pas installé', 'ajouter'),
    @("Le port 8080 est occupe par 'node' (PID 12), pas par llama-server.", 'autre programme', 'serveur'),
    @('ENOSPC: no space left on device, write', 'disque est plein', 'disque'),
    @('API Error: 500 image input is not supported - hint: provide the mmproj', 'lire les images', 'reglages'),
    @('error_max_turns', 'grand nombre', 'continuer'),
    @('API Error: Request timed out.', 'trop de temps', 'reessayer'),
    @('Le serveur Qwen n''a pas demarre. Journal complet : x', 'pas pu démarrer', 'demarrer'),
    @('API Error: 500 Internal server error', 'renvoyé une erreur', 'reessayer'))) {
    $panne = Get-Panne $x[0]; Test-Pannes ($panne.connue -and $panne.titre -match $x[1] -and $panne.actions[0] -eq $x[2] -and $panne.aide -and $panne.details -eq $x[0]) "« $($x[0]) » : $($panne.titre) / $($panne.actions -join ',')"
}
foreach ($panne in $Pannes) { foreach ($k in $panne.actions) { Test-Pannes ($ActionsPanne.ContainsKey($k)) "action inconnue $k" } }
$panne = Get-Panne "Chose jamais vue.`nligne 2"; Test-Pannes (-not $panne.connue -and $panne.titre -eq 'Chose jamais vue.' -and $panne.details -match 'ligne 2') 'panne inconnue'

# ---------- dans la discussion ----------
New-FilChat; Reset-Chat 'new' ''; Show-FilChat
$c = $script:Chat; $c.Timer.Stop(); $faux = Start-Process cmd.exe '/c pause' -WindowStyle Hidden -PassThru
try {
    $c.Proc = $faux; function Test-ReglagesPerimes { return $false }
    $c.Ui.CSaisie.Text = 'Range mes photos'; Send-MessageChat
    Test-Pannes ($script:Envois.Count -eq 1 -and -not $c.Ui.CSaisie.Text) 'premier envoi'
    Lire @{ type = 'result'; subtype = 'success'; is_error = $true; duration_ms = 10; num_turns = 1; result = 'API Error: Connection error. connect ECONNREFUSED 127.0.0.1:8080' }
    $carte = @($c.Ui.CFil.Children | Where-Object { $_.Tag.Panne })[-1]
    Test-Pannes ($null -ne $carte) 'pas de carte'
    $textes = @($carte.Child.Children | Where-Object { $_ -is [Windows.Controls.TextBox] }); $b = @(@($carte.Child.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] })[0].Children)
    Test-Pannes ($textes[0].Text -match 'ne répond plus' -and $textes[-1].Visibility -eq 'Collapsed' -and ($b.Content -join '|') -eq 'Démarrer Qwen|Réessayer|Détails') "carte : $($b.Content -join '|')"
    Test-Pannes ([Windows.Automation.AutomationProperties]::GetLiveSetting($carte) -eq 'Assertive') 'pas annoncée'
    Clic $b[2]; Test-Pannes ($textes[-1].Visibility -eq 'Visible' -and $textes[-1].Text -match 'ECONNREFUSED') 'détails'
    Attendre-Image; Save-ImageElement $Win.Content (Join-Path $Test 'panne.png'); Clic $b[2]
    # un brouillon commencé n'est jamais remplacé ; sinon le même message repart
    Test-Pannes (-not $c.Occupe) 'encore occupée'
    Clic $b[1]; Test-Pannes ($script:Envois.Count -eq 2 -and ($script:Envois[1].message.content | ConvertTo-Json -Depth 5) -match 'Range mes photos') 'réessayer'
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 10; num_turns = 1; result = 'ok' }
    $c.Ui.CSaisie.Text = 'autre idée'; Clic $b[1]
    Test-Pannes ($script:Envois.Count -eq 3 -and ($script:Envois[2].message.content | ConvertTo-Json -Depth 5) -match 'autre idée') 'brouillon remplacé'
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 10; num_turns = 1; result = 'ok' }
    # avec une image : elle revient aussi
    function Test-ModeleImages { return $true }
    Add-ImageChat ([Windows.Media.Imaging.BitmapSource]::Create(4, 4, 96, 96, [Windows.Media.PixelFormats]::Bgr24, $null, (New-Object byte[] 48), 12)) ''; $c.Ui.CSaisie.Text = 'Regarde'; Send-MessageChat; $avant = $script:Envois.Count
    Lire @{ type = 'result'; subtype = 'success'; is_error = $true; duration_ms = 10; num_turns = 1; result = 'API Error: Request timed out.' }
    Restart-EnvoiChat; Test-Pannes ($script:Envois.Count -eq $avant + 1 -and @($script:Envois[-1].message.content | Where-Object { $_.type -eq 'image' }).Count -eq 1) 'image perdue'
    Lire @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 10; num_turns = 1; result = 'ok' }
    $c.Proc = $null; Reset-Chat 'new' ''; Test-Pannes ($null -eq $c.DernierEnvoi) 'message gardé d''une discussion à l''autre'
} finally { $c.Proc = $null; $c.Occupe = $false; Stop-Process -Id $faux.Id -Force -ErrorAction SilentlyContinue; $c.Timer.Start(); Close-FilChat }

# ---------- diagnostic ----------
$prive = Hide-DonneesPrivees "'C:\Users\$env:USERNAME\Desktop\Mon projet secret\plan.txt' jean.dupont+a@exemple.fr hf_abcdEFGH1234567890 Bearer eyJhbGciOi.abc password=azerty123 192.168.1.24 pc.tail1234$('.')ts.net $env:COMPUTERNAME reste 127.0.0.1:8080"
foreach ($m in 'projet', 'plan.txt', 'dupont', 'hf_', 'eyJ', 'azerty', '192.168', 'tail1234', $env:USERNAME, $env:COMPUTERNAME) { Test-Pannes ($prive -notmatch [regex]::Escape($m)) "« $m » encore là : $prive" }
Test-Pannes ($prive -match '127\.0\.0\.1' -and $prive -match '\[secret\]' -and $prive -match '\[chemin\]') "trop caché : $prive"
Test-Pannes ((Hide-DonneesPrivees "Au caractère C:\x y\hub\conversation.ps1:12") -match 'conversation\.ps1:12') 'fichier du programme caché'
$j = Join-Path $Test 'essai.log'; $l = @(foreach ($i in 1..5) { "2026-12-29T10:0$($i):00 chat : raté C:\Users\moi\Projet\a.txt"; '+ du code'; '~~~~' }) + '2026-12-29T11:00:00 autre : fin'
[IO.File]::WriteAllLines($j, [string[]]$l, [Text.Encoding]::Default)
$r = @(Get-ErreursRecentes $j); Test-Pannes ($r.Count -eq 2 -and $r[0] -match '\(5 fois\)' -and $r[0] -match '2026-12-29 10:05' -and $r[1] -match 'fin$') ($r -join ' / ')
$d = Get-Diagnostic
foreach ($m in 'Hub : version', 'Windows', 'Carte graphique', 'Modèle choisi', 'Serveur Qwen', 'Labo', 'erreur') { Test-Pannes ($d -match $m) "il manque « $m »" }
foreach ($m in $env:USERNAME, $env:COMPUTERNAME, 'Range mes photos', 'autre idée') { Test-Pannes ($d -notmatch [regex]::Escape($m)) "« $m » dans le diagnostic" }
[IO.File]::WriteAllText((Join-Path $Test 'diagnostic.txt'), $d)
Test-Pannes (-not (Limit-Journal $j) -and (Limit-Journal $j 10) -and -not [IO.File]::Exists($j) -and [IO.File]::Exists("$j.ancien")) 'journal pas limité'
[IO.File]::WriteAllText($j, 'x' * 50); Test-Pannes ((Limit-Journal $j 10) -and [IO.File]::ReadAllText("$j.ancien").Length -eq 50) 'ancien journal pas remplacé'
