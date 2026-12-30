# Discussion : avancement de la lecture, reflexion longue, ralentissement
# (charge par conversation.ps1, dans l'etendue du hub : memes variables et fonctions)
# ---------- lecture de la demande : avancement ----------
# Le moteur écrit où il en est à chaque morceau lu (surveillance.ps1, LectureMoteur dans mesures.cs). Entre deux morceaux, on
# avance à la vitesse mesurée. Une petite lecture reste « Qwen lit… » : elle finit avant d'être utile à annoncer.
$LectureMinSec = 4
function Get-ProgressionLecture($l, [datetime]$maintenant) {
    if (-not $l -or $l.Fini -or $l.ALire -lt 1 -or $l.Vitesse -le 0) { return }
    $ecoule = [Math]::Max(0, [Math]::Min(20, ($maintenant - $l.Vu).TotalSeconds))   # plus de nouvelles depuis 20 s : on n'invente pas la suite
    $lus = [Math]::Min($l.ALire * 0.99, $l.Lus + $l.Vitesse * $ecoule)
    return @{ Part = $lus / $l.ALire; Reste = ($l.ALire - $lus) / $l.Vitesse; Duree = $l.ALire / $l.Vitesse }
}
function Format-ResteLecture([double]$s) {
    if ($s -lt 4) { return 'presque fini' }
    if ($s -lt 12) { return 'reste environ {0:N0} s' -f $s }
    if ($s -lt 90) { return 'reste environ {0:N0} s' -f ([Math]::Round($s / 5) * 5) }
    return 'reste environ {0:N0} min' -f ($s / 60)
}
function Step-LectureChat {
    $c = $script:Chat; $l = $Sync.Etat.Lecture
    if (-not $c.Occupe -or $c.Ui.CEtat.Text -notmatch '^(Qwen lit|Lit )') { return }
    if (-not $l -or $l.Id -eq $c.LectureAvant) { return }   # encore la lecture d'avant ce message
    $p = Get-ProgressionLecture $l ([datetime]::UtcNow)
    if (-not $p -or $p.Duree -lt $LectureMinSec) { return }
    # jamais en arrière, même si la vitesse baisse
    $part = if ($c.LectureVue.Id -eq $l.Id) { [Math]::Max($p.Part, $c.LectureVue.Part) } else { $p.Part }
    $c.LectureVue = @{ Id = $l.Id; Part = $part }
    $court = 'Lit {0:N0} %' -f [Math]::Floor(100 * $part)
    if ($c.Ui.CEtat.Text -ne $court) { Set-ChatEtat $court 'Bleu' $true }
    $c.Ui.CLecture.Text = "$court, $(Format-ResteLecture $p.Reste)"
    $c.Ui.CLecture.ToolTip = "Qwen lit ta demande et ce qu'il n'a plus en mémoire : $(Get-NbFr $l.ALire 0) jetons, à environ $(Get-NbFr $l.Vitesse 0) par seconde.$(if ($l.Total -gt $l.ALire) { "`nDéjà en mémoire : $(Get-NbFr ($l.Total - $l.ALire) 0) jetons." })"
    $c.Ui.CLecture.Visibility = 'Visible'
}

# ---------- reflexion longue ----------
# Qwen reflechit sans rien ecrire : l'etat affiche depuis combien de temps (au lieu d'un ecran fige), passe en jaune
# apres $ReflexionAlerteSec et une note l'explique une fois. Plafond 4096 jetons a ~37 tok/s (128k) = ~2 min au plus.
$ReflexionAlerteSec = 150
function Get-TexteReflexion {
    $c = $script:Chat
    $t = 'Qwen réfléchit…'
    if ($c.ReflexionDebut) {
        $s = [int]((Get-Date) - $c.ReflexionDebut).TotalSeconds
        $t += $(if ($s -ge 60) { ' depuis {0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { " depuis $s s" })
    }
    if ($c.JetonsReflexion) { $t += "  ·  ~$($c.JetonsReflexion) jetons" }
    return $t
}
function Test-ReflexionLongue {
    $c = $script:Chat
    if (-not ($c.Occupe -and $c.ReflexionDebut)) { return }
    $s = ((Get-Date) - $c.ReflexionDebut).TotalSeconds
    if ($s -ge $ReflexionAlerteSec -and -not $c.ReflexionAlerte) {
        $c.ReflexionAlerte = $true
        [void](Add-Note ("⏳ Qwen réfléchit depuis plus de {0} min sans rien écrire. C'est souvent le signe qu'il hésite : tu peux l'arrêter et préciser la demande, ou baisser le plafond de réflexion (menu du lanceur, touche T)." -f [Math]::Round($ReflexionAlerteSec / 60, 1)) '#Ambre')
    }
    if ($c.Ui.CEtat.Text -like 'Qwen réfléchit*') { Set-ChatEtat (Get-TexteReflexion) $(if ($c.ReflexionAlerte) { 'Jaune' } else { 'Bleu' }) $true }
}

# ---------- ralentissement : la carte graphique deborde ----------
# La carte n'a que 8 Go : un autre logiciel 3D fait deborder la memoire du modele et Qwen ecrit deux fois moins vite, sans rien
# dire. Mesure sur les vraies discussions : 28 tok/s d'habitude, 14 a 17 pendant Blender (22/12/2026). Une note nomme le logiciel.
$VitessesNormales = @{ '65536' = 45; '131072' = 40; '262144' = 26 }   # 512k : trop variable avec la longueur, pas d'alerte
$RalentiPart = 0.75; $RalentiMinJetons = 150; $RalentiPauseMin = 15
function Get-VitesseNormale {
    $ctx = [string][int]$Sync.Etat.NCtx
    $k = @($Modeles.Keys | Where-Object { $Modeles[$_].fichier -eq $Sync.Etat.ModelFile })[0]
    if (-not $k) { return 0 }
    if ($Modeles[$k].auto) { $pr = Get-ProfilServeur $k ([int]$ctx); return $(if ($pr) { [double]$pr.tg } else { 0 }) }
    return [double]$VitessesNormales[$ctx]
}
# vitesse moyenne des 2 dernieres reponses assez longues ; 0 s'il n'y en a pas 2 depuis la derniere alerte
function Get-VitesseRecente($reqs, $dejaVues) {
    $r = @($reqs | Where-Object { $_.gn -ge $RalentiMinJetons -and $_.gms -gt 0 -and $dejaVues -notcontains $_.id } | Select-Object -Last 2)
    if ($r.Count -lt 2) { return 0 }
    return ($r[0].gn + $r[1].gn) / ($r[0].gms + $r[1].gms) * 1000
}
function Get-TexteRalenti([double]$v, [double]$normale, $progs, $cache = $null) {
    $t = "🐢 Qwen écrit à {0:N0} tok/s au lieu de ~{1:N0} : " -f $v, $normale
    $p = @($progs | Where-Object { $_.Mo -ge 300 } | Sort-Object Mo -Descending | Select-Object -First 2)
    if ($p.Count) {
        $noms = @($p | ForEach-Object { '{0} ({1:N1} Go)' -f $_.Nom, ($_.Mo / 1024) }) -join ' et '
        return $t + "la carte graphique est partagée avec $noms. Ferme ce dont tu n'as pas besoin, ou redémarre le serveur Qwen (Ctrl+D) : il s'adaptera à la place qui reste."
    }
    if ($cache -and $cache.Reel -lt $cache.Voulu) {
        return $t + "il a démarré quand la carte graphique était occupée, avec $(Get-NbFr $cache.Reel 0) Mo de mémoire rapide au lieu de $(Get-NbFr $cache.Voulu 0). Redémarre-le (Ctrl+D) pour la lui rendre$(if ($HP.recharge) { ' ; sinon il le fera seul, au repos' })."
    }
    return $t + "aucun autre logiciel n'occupe beaucoup la carte graphique. Redémarrer le serveur Qwen (Ctrl+D) lui rend en général sa vitesse."
}
# ce serveur a ecrit au ralenti : « Démarrer » (Ctrl+D) devient « Redémarrer », meme si ses reglages sont a jour
$script:ServeurRalenti = 0
function Test-ServeurRalenti($e) { return [bool]($script:ServeurRalenti -and $e -and [int]$e.Owner -eq $script:ServeurRalenti) }
function Test-Ralentissement {
    $c = $script:Chat; $e = $Sync.Etat
    if (-not $e -or -not $e.Props) { return }
    if ($c.Ralenti) {
        # programmes releves par la surveillance (compteurs lents : jamais dans la fenetre)
        if ($null -eq $Sync.VramProgs) { return }
        [void](Add-Note (Get-TexteRalenti $c.Ralenti.v $c.Ralenti.n $Sync.VramProgs $e.Cache) '#Ambre')
        if (@($Sync.VramProgs | Where-Object { $_.Mo -ge 300 -and $_.Nom -ne "l'affichage de Windows" }).Count) {
            $bt = New-Object Windows.Controls.Button; $bt.Style = $c.Vue.FindResource('Btn'); $bt.Content = 'Libérer la carte graphique…'
            $bt.HorizontalAlignment = 'Left'; $bt.Padding = '13,6'; $bt.Margin = '0,0,0,10'
            $bt.Add_Click({ Show-FenetreCarte })
            Add-AuFil $bt
        }
        $c.Ralenti = $null; return
    }
    if ($c.RalentiVu -and ((Get-Date) - $c.RalentiVu).TotalMinutes -lt $RalentiPauseMin) { return }
    $v = Get-VitesseRecente $e.Reqs $c.RalentiReqs
    $n = Get-VitesseNormale
    if ($v -le 0 -or $n -le 0 -or $v -ge $n * $RalentiPart) { return }
    $c.RalentiVu = Get-Date; $c.RalentiReqs = @($e.Reqs | ForEach-Object { $_.id }); $c.Ralenti = @{ v = $v; n = $n }
    $script:ServeurRalenti = [int]$e.Owner
    $Sync.VramProgs = $null; $Sync.DemandeVram = $true
}
