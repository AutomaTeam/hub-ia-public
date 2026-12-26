# Bande-annonce, etape 2 : les scenes (chargees par filmer.ps1). Tout est invente : dossiers, fichiers, montants.
$bas = $my * 2 - 215
$Papiers = Join-Path $Test 'Mes papiers'; $Photos = Join-Path $Test 'Photos de vacances'
Remove-Item -LiteralPath (Join-Path $QwenConfigDir 'projects') -Recurse -Force
New-Fausse $Papiers 'p1' 'Renommer les scans' 60
New-Fausse $Papiers 'p2' 'Retrouver une garantie' 200
New-Fausse $Photos 'v1' 'Classer les photos par lieu' 500
New-Fausse $Budget 'b1' 'Additionner les dépenses par mois' 900
$script:P.dossiers = @($Papiers, $Photos, $Budget)
Set-ProjetChat $Papiers; Update-Conversations -Force; $c.Timer.Stop(); Wait-Rendu

Start-Scene 'accroche' 0.35
Add-Image 0; Add-Camera 0 $mx $my 1

# ---------- demander ----------
Start-Scene 'ecrire' 0.75
$demande = 'Range mes papiers par mois et fais le total des dépenses'
Add-Image 0; Add-Camera 0 700 $bas 1.9; Add-Camera 0.45 624 $bas 2.6; Add-Souris 0 $u.CSaisie -dx 240
$n = 28; for ($i = 1; $i -le $n; $i++) { $u.CSaisie.Text = $demande.Substring(0, [Math]::Ceiling($demande.Length * $i / $n)); $c.Prep = $null; $c.Proc = @{ HasExited = $false }; $c.FinSortie = $true; $c.FinErr = $true; Set-ChatPret; $u.CSaisie.CaretIndex = 999; $tf = 0.45 + ($V - 0.35) * $i / $n; Add-Image $tf; [void]$script:Scene.frappes.Add($tf) }
$envoi = $V + 0.32; Add-Touche ($envoi - 0.2) 'Entrée'
$c.Reglages = Get-SignatureReglages; $c.EnAttente = $false; Send-MessageChat; $c.Commence = $true; $Ui.PillText.Text = 'Qwen · prêt'; $Ui.PillDot.Fill = Get-Brosse $Couleurs.Vert; $c.Timer.Stop(); Update-RailChat; Add-Image $envoi
Add-Camera $envoi 624 $bas 2.6; Add-Camera ($envoi + 0.3) 985 190 2.2

# ---------- il lit, il comprend, il calcule ----------
Start-Scene 'travail' 0.3
Send-Evenement @{ type = 'system'; subtype = 'status'; status = 'requesting' }; Add-Image 0
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't1'; name = 'Glob'; input = @{ pattern = '*.pdf  *.jpg  *.docx' } }) } }; Add-Image 0.06
$y1 = (Get-Place $c.Outils['t1'].el).cy; Add-Camera 0 985 190 2.2; Add-Camera (Get-T 0) 592 ($y1 + 40) 3
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't1'; content = '24' }) } }; Add-Image ((Get-T 0) + 0.12)
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't2'; name = 'Read'; input = @{ file_path = "$Papiers\depenses.csv" } }) } }; Add-Image ((Get-T 0) + 0.3)
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't2'; content = 'date;montant' }) } }; Add-Image ((Get-T 1) - 0.12)
$y2 = (Get-Place $c.Outils['t2'].el).cy
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'text' } } }
Add-Camera (Get-T 1) 592 ($y2 + 40) 3
Send-Texte '**24 papiers**, sur trois mois. ' (Get-T 1) ((Get-T 2) - 0.25) 1
Add-Camera (Get-T 2) 575 ($y2 + 95) 3.2
Send-Texte "`n`n- Janvier : **812,40 €**`n- Février : **745,10 €**`n- Mars : **903,75 €**" (Get-T 2) ((Get-T 2) + 0.5) 3
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_stop'; index = 0 } }; Update-BlocsChat; Add-Image ((Get-T 2) + 0.55)

# ---------- ton accord ----------
Start-Scene 'autoriser' 0.35
$ordre = @{ command = 'python ranger.py'; description = 'Ranger 24 papiers dans 3 dossiers' }
Send-Evenement @{ type = 'assistant'; message = @{ content = @(@{ type = 'tool_use'; id = 't3'; name = 'Bash'; input = $ordre }) } }
Send-Evenement @{ type = 'control_request'; request_id = 'q1'; request = @{ subtype = 'can_use_tool'; tool_name = 'Bash'; input = $ordre; permission_suggestions = @(@{ type = 'setMode' }) } }
Add-Image 0; $carte = $c.Attente[0]; $pc = Get-Place $carte.el; $boutons = @($carte.panneau.Children)
Add-Camera 0 ($pc.x + 235) $pc.cy 2.6; Add-Camera ($V - 0.45) ($pc.x + 235) $pc.cy 2.6; Add-Camera ($V - 0.1) ($pc.x + 185) ($pc.cy + 12) 3.3
Add-Cadre 0.1 ($V + 0.1) $carte.el
Add-Souris 0 $boutons[0] -dx 420 -dy 90; Add-Souris ($V - 0.15) $boutons[0]; Add-Souris ($V + 0.12) $boutons[0] -Clic
Send-ReponsePermission $carte 'oui'; Add-Image ($V + 0.18)

# ---------- tout est range (dessine au montage) ----------
Start-Scene 'rangement' 0.45
Add-Image 0; Add-Camera 0 $mx $my 1

# ---------- le total ----------
Start-Scene 'resultat' 0.5
Send-Evenement @{ type = 'user'; message = @{ content = @(@{ type = 'tool_result'; tool_use_id = 't3'; content = 'ok' }) } }
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'message_start'; message = @{} } }
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_start'; index = 0; content_block = @{ type = 'text' } } }; Add-Image 0
Send-Texte ("C'est rangé : **24 papiers** dans 3 dossiers.`n`n## Total : 2 461,25 €") 0.05 0.55 2
Send-Evenement @{ type = 'stream_event'; event = @{ type = 'content_block_stop'; index = 0 } }
Send-Evenement @{ type = 'result'; subtype = 'success'; is_error = $false; duration_ms = 21000; num_turns = 4 }; Add-Image 0.62
$yr = (Get-Place $carte.el).cy + 95; Add-Camera 0 640 $yr 2.2; Add-Camera 0.6 640 $yr 2.2; Add-Camera 0.9 565 ($yr + 8) 3.7

Start-Scene 'prive' 0.35
Add-Image 0; Add-Camera 0 $mx $my 1
Start-Scene 'fin' 1.5
Add-Image 0; Add-Camera 0 $mx $my 1
