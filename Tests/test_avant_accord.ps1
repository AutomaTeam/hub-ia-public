if (-not $ModeTest) { throw 'Test requis' }
# Pendant une réponse : avancement de la lecture (« Lit 62 %, reste environ 20 s »), et changements en vert et rouge avant l'accord.
function Send-VersClaude($o) { $script:Envoi = $o; return $true }
function Start-PreparationChat([string]$id) { }
function Test-Avant([bool]$ok, [string]$quoi) { if (-not $ok) { throw "Avant l'accord : $quoi" } }
function Wait-Rendu { $Win.Dispatcher.Invoke([Action]{}, 'ApplicationIdle') }
function Invoke-Clic($b) { $b.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b)); Wait-Rendu }
$prop = { param($t) $x = [regex]::Replace($t, '\s+', ' '); $x }

# ---------- journal du moteur (vraies lignes, chiffres compris) ----------
$j = @'
423.00.261.264 I slot   operator(): id  0 | task 133601 | new prompt, n_ctx_slot = 131072, n_keep = 0, task.n_tokens = 15644
423.00.261.318 I slot   operator(): id  0 | task 133601 | erased invalidated context checkpoint (pos_min = 56408, pos_max = 56408, n_tokens = 56409, n_swa = 0)
423.00.261.350 I slot   operator(): id  0 | task 133601 | cached n_tokens = 0, memory_seq_rm [0, end)
423.03.065.482 I slot   operator(): id  0 | task 133601 | cached n_tokens = 4096, memory_seq_rm [4096, end)
423.05.379.585 I slot print_timing: id  0 | task 133601 | prompt processing, n_tokens =   6608, progress = 0.42, t =   5.12 s / 1291.07 tokens per second
'@
function Lire-Moteur([string]$t) { return , [QwenUi.Natif]::LectureMoteur($t) }
$m = Lire-Moteur $j
Test-Avant ($m[0] -eq 133601 -and $m[3] -eq 15644 -and $m[4] -eq 15644 -and $m[5] -eq 6608 -and $m[6] -eq 0 -and [Math]::Abs($m[2] - $m[1] - 5.118) -lt 0.01) "journal : $($m -join ' ')"
$m = Lire-Moteur ($j + "`n423.12.000.000 I slot init_sampler: id  0 | task 133601 | init sampler, took 1.0 ms"); Test-Avant ($m[6] -eq 1) 'fin de lecture'
# 10 000 jetons déjà en mémoire : seul le reste compte
$m = Lire-Moteur ("x`r`n" + $j.Replace('cached n_tokens = 0, memory_seq_rm [0', 'cached n_tokens = 10000, memory_seq_rm [10000').Replace('cached n_tokens = 4096', 'cached n_tokens = 14096').Replace('6608', '4900').Replace("`r`n", "`n").Replace("`n", "`r`n")); Test-Avant ($m[4] -eq 5644 -and $m[5] -eq 4900) "avec mémoire : $($m -join ' ')"
$m = Lire-Moteur ($j + "`n423.13.000.000 I slot   operator(): id  1 | task 7 | new prompt, n_ctx_slot = 1, n_keep = 0, task.n_tokens = 20"); Test-Avant ($m[0] -eq 7 -and $m[4] -eq -1 -and $m[5] -eq 0) 'demande suivante'
Test-Avant ($null -eq [QwenUi.Natif]::LectureMoteur('rien') -and $null -eq [QwenUi.Natif]::LectureMoteur('')) 'journal vide'

# sans journal détaillé, le moteur n'écrit pas combien il a à lire : le lanceur doit le demander
Test-Avant ((@('qwen-claude.ps1', 'serveur.ps1') | ForEach-Object { $f = Join-Path (Split-Path $HubDir) $_; if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } }) -join '' -match '\$env:LLAMA_ARG_LOG_VERBOSITY = ''4''') 'journal détaillé non demandé au moteur'

# ---------- calcul ----------
$t0 = [datetime]::UtcNow; $l = @{ Id = '5'; Total = 60000; ALire = 40000; Lus = 24000; Fini = $false; Vitesse = 1000; Vu = $t0 }
$x = Get-ProgressionLecture $l $t0.AddSeconds(2); Test-Avant ([Math]::Abs($x.Part - 0.65) -lt 0.001 -and [Math]::Abs($x.Reste - 14) -lt 0.01) "entre deux morceaux : $($x.Part), $($x.Reste)"
$x = Get-ProgressionLecture $l $t0.AddMinutes(5); Test-Avant ($x.Part -le 0.99) 'jamais 100 % avant la fin'
Test-Avant (-not (Get-ProgressionLecture @{ ALire = 10; Vitesse = 0; Vu = $t0 } $t0) -and -not (Get-ProgressionLecture $null $t0)) 'sans vitesse'
Test-Avant ((Format-ResteLecture 2) -eq 'presque fini' -and (Format-ResteLecture 21.4) -eq 'reste environ 20 s' -and (Format-ResteLecture 130) -eq 'reste environ 2 min' -and (Format-ResteLecture 7) -eq 'reste environ 7 s') 'phrases'

$etat = $Sync.Etat; $dossiers = $P.dossiers; $d = Join-Path $Test 'Site du café'; New-Item -ItemType Directory -Force $d | Out-Null
try {
    $P.dossiers = @($d); Update-Projet
    New-FilChat; Reset-Chat 'new' ''; Select-PageHub 'claude';  $c = $script:Chat; $u = $c.Ui; $c.Timer.Stop(); $c.Dossier = $d; Add-BulleUtilisateur 'Mets les nouveaux horaires sur la page'
    # ---------- affichage ----------
    $Sync.Etat = @{ Props = 1; Lecture = @{ Id = '4'; Total = 9; ALire = 90000; Lus = 10; Fini = $false; Vitesse = 1000; Vu = [datetime]::UtcNow } }
    Set-ChatOccupe $true; Set-ChatEtat 'Qwen lit…' 'Bleu' $true; $c.LectureAvant = '4'
    Step-LectureChat; Test-Avant ($u.CEtat.Text -eq 'Qwen lit…' -and $u.CLecture.Visibility -eq 'Collapsed') 'lecture d''avant ce message'
    $l.Vu = [datetime]::UtcNow; $Sync.Etat.Lecture = $l; Step-LectureChat; Wait-Rendu
    Test-Avant ($u.CEtat.Text -eq 'Lit 60 %' -and $u.CLecture.Text -eq 'Lit 60 %, reste environ 15 s' -and $u.CLecture.Visibility -eq 'Visible') "affichage : $($u.CEtat.Text) / $($u.CLecture.Text)"
    Test-Avant ((& $prop $u.CLecture.ToolTip) -like '*40 000 jetons*20 000*') "détail : $($u.CLecture.ToolTip)"
    foreach ($i in 1..30) { $c.Trace.Ajouter(0, 0, 0.5) }; $Win.Width = 1300; $Win.Height = 820; Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'lecture.png')
    $l.Vitesse = 100; $l.Lus = 20000; $l.Vu = [datetime]::UtcNow; Step-LectureChat; Test-Avant ($u.CEtat.Text -eq 'Lit 60 %') "en arrière : $($u.CEtat.Text)"
    Set-ChatEtat 'Qwen réfléchit…' 'Bleu' $true; Step-LectureChat; Test-Avant ($u.CLecture.Visibility -eq 'Collapsed' -and $u.CEtat.Text -eq 'Qwen réfléchit…') 'lecture finie : phrase encore là'
    # petite lecture : rien de plus
    $Sync.Etat.Lecture = @{ Id = '6'; Total = 900; ALire = 900; Lus = 1; Fini = $false; Vitesse = 1000; Vu = [datetime]::UtcNow }; Set-ChatEtat 'Qwen lit…' 'Bleu' $true; Step-LectureChat; Test-Avant ($u.CEtat.Text -eq 'Qwen lit…') 'petite lecture annoncée'

    # ---------- accord : petite modification, tout est montré ----------
    $f = Join-Path $d 'horaires.html'; $contenu = "<h1>Café des Tilleuls</h1>`n<p>Ouvert de 8 h à 18 h</p>`n<p>Thé : 2,50 €</p>`n"; [IO.File]::WriteAllText($f, $contenu)
    function Demander([string]$outil, $entree) { Read-EvenementChat (@{ type = 'control_request'; request_id = [guid]::NewGuid().ToString(); request = @{ subtype = 'can_use_tool'; tool_name = $outil; input = $entree } } | ConvertTo-Json -Depth 8 | ConvertFrom-Json); Wait-Rendu; return $c.Attente[-1] }
    $k = Demander 'Edit' @{ file_path = $f; old_string = 'de 8 h à 18 h'; new_string = 'de 7 h 30 à 19 h' }; $a = $k.apercu
    Test-Avant ($a.P.Plus -eq 1 -and $a.P.Moins -eq 1 -and $a.Cadre.Visibility -eq 'Visible' -and @($a.Cadre.Child.ItemsSource).Count -eq 4 -and $a.Bouton.Visibility -eq 'Collapsed') "petite modification : +$($a.P.Plus) −$($a.P.Moins), $(@($a.Cadre.Child.ItemsSource).Count) lignes"
    $u.CDefil.ScrollToEnd(); Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'accord.png')
    Test-Avant ([IO.File]::ReadAllText($f) -eq $contenu) 'fichier modifié avant l''accord'
    Send-ReponsePermission $k 'oui'; Test-Avant ($a.Cadre.Visibility -eq 'Collapsed' -and $a.Bouton.Content -eq 'Revoir les changements' -and $script:Envoi.response.response.behavior -eq 'allow' -and $script:Envoi.response.response.updatedInput.new_string -eq 'de 7 h 30 à 19 h') 'après la réponse'
    Invoke-Clic $a.Bouton; Test-Avant ($a.Cadre.Visibility -eq 'Visible' -and $a.Bouton.Content -eq 'Masquer') 'revoir'; Invoke-Clic $a.Bouton; Test-Avant ($a.Mode -eq 'replie') 'masquer'

    # ---------- gros fichier : un extrait, et c'est dit ; tout sur demande ----------
    $k = Demander 'Write' @{ file_path = (Join-Path $Test 'neuf.txt'); content = ((1..200 | ForEach-Object { "ligne $_" }) -join "`n") }; $a = $k.apercu
    Test-Avant ($a.P.Nouveau -and @($a.Cadre.Child.ItemsSource).Count -eq 24 -and $a.Bouton.Content -eq 'Afficher les 200 lignes' -and $a.Compte.Children[0].Text -eq 'Nouveau fichier' -and $a.Compte.Children[1].Text -eq '+200') "extrait : $($a.Bouton.Content)"
    $u.CDefil.ScrollToEnd(); Wait-Rendu; Save-ImageElement $Win.Content (Join-Path $Test 'accord-long.png')
    Invoke-Clic $a.Bouton; Test-Avant ($a.Cadre.Child -is [Windows.Controls.ListBox] -and $a.Cadre.Child.Items.Count -eq 200 -and $a.Cadre.ActualHeight -lt 480 -and $a.Bouton.Content -eq 'Réduire') "tout : $($a.Cadre.ActualHeight)"
    Invoke-Clic $a.Bouton; Test-Avant (@($a.Cadre.Child.ItemsSource).Count -eq 24) 'réduire'
    Send-ReponsePermission $k 'non'; Test-Avant ($a.Mode -eq 'replie' -and $script:Envoi.response.response.behavior -eq 'deny') 'refus'

    # ---------- une seule ligne ; plusieurs passages ; commande : pas d'aperçu, mais rien de caché sans le dire ----------
    $k = Demander 'Write' @{ file_path = (Join-Path $Test 'un.txt'); content = 'seule' }; Test-Avant (@($k.apercu.Cadre.Child.ItemsSource).Count -eq 1 -and $k.apercu.Cadre.Child.Items.Count -eq 1) 'une seule ligne'; Send-ReponsePermission $k 'non'
    $k = Demander 'MultiEdit' @{ file_path = $f; edits = @(@{ old_string = 'Thé'; new_string = 'Café' }, @{ old_string = 'Ouvert'; new_string = 'Fermé' }) }; Test-Avant ($k.apercu.P.Plus -eq 2 -and $k.apercu.P.Moins -eq 2) 'plusieurs passages'; Send-ReponsePermission $k 'toujours'
    $k = Demander 'Bash' @{ command = ('x' * 4100) }; Test-Avant (-not $k.apercu -and $k.el.Child.Children[1].Text -like '*encore 100 caractères*') 'commande longue coupée sans le dire'; Send-ReponsePermission $k 'non'
    Test-Avant (-not $c.Attente.Count) 'demandes restantes'
} finally { $Sync.Etat = $etat; $P.dossiers = $dossiers; $script:Chat.Occupe = $false; Close-FilChat }
Test-Avant (-not (Test-Path $JournalErreurs)) "erreurs notées : $(Get-Content $JournalErreurs -ErrorAction SilentlyContinue)"
