# Garde des fichiers du Hub (chargee par garde-boucle.ps1, hook PreToolUse de Claude Code) : Qwen ne modifie ni le
# programme qui le surveille, ni ses reglages (autorisations, hooks), ni les fichiers .claude\settings*.json d'un projet
# (ils pourraient couper les hooks). Lire reste permis. « Mode développeur » (Reglages du Hub) ouvre le programme seul.
# Pour Bash, c'est un filet contre les accidents : les ecritures courantes sont reconnues, pas toutes les ruses.

function Resolve-CheminGarde([string]$t, [string]$cwd) {
    $t = $t.Trim('"', "'").Replace('\ ', ' ')
    $t = $t -replace '^(~|\$HOME|\$\{HOME\}|\$env:USERPROFILE|%USERPROFILE%)(?=[\\/]|$)', $env:USERPROFILE.Replace('$', '$$')
    $t = $t -replace '^/(?:cygdrive/|mnt/)?([a-zA-Z])(?=/|$)', '$1:' -replace '^\\\\\?\\', ''
    if ($t -match '^[a-zA-Z]:$') { $t += '\' }
    $t = $t -replace '(?<=^.{2,}):.*$', ''   # flux NTFS (fichier.ps1:autre)
    if (-not $t) { return '' }
    try {
        if (-not [IO.Path]::IsPathRooted($t)) { $t = Join-Path $cwd $t }
        return [IO.Path]::GetFullPath($t).TrimEnd('\')
    } catch { return '' }
}
# '' : libre ; 'programme', 'reglages' ou 'projet' : garde
function Get-ZoneGarde([string]$chemin, [string]$racine, [string]$config) {
    if (-not $chemin) { return '' }
    $c = $chemin.ToLowerInvariant() + '\'
    if ($c -match '\\\.claude\\settings(\.local)?\.json\\$') { return 'projet' }
    $g = $config.TrimEnd('\').ToLowerInvariant() + '\'
    if ($c.StartsWith($g)) { return $(if ($c.Substring($g.Length) -match '^(plans\\|projects\\[^\\]+\\memory\\)') { '' } else { 'reglages' }) }
    $r = $racine.TrimEnd('\').ToLowerInvariant() + '\'
    if ($c.StartsWith($r)) {
        $reste = $c.Substring($r.Length)
        if ($reste -match '^données\\labollm\\') { return 'reglages' }
        if ($reste -match '^données\\' -and $reste -notmatch '^données\\(godotlocalai|godotmcp|git)\\') { return '' }
        return 'programme'
    }
    return ''
}
# Decoupe une commande en morceaux (&&, ||, ;, |, retour a la ligne), chacun en mots ; les redirections sont des mots a part
function Split-CommandeGarde([string]$cmd) {
    $morceaux = New-Object Collections.Generic.List[object]; $mots = New-Object Collections.Generic.List[string]
    foreach ($m in [regex]::Matches($cmd, '(?<sep>&&|\|\||[;|\r\n]|(?<![>&\d])&(?![>&]))|(?<red>\d?&?>>?(?!&))|(?<mot>(?:"(?:[^"\\]|\\.)*"|''[^'']*''|\\[^\r\n]|[^\s;|&>"''])+)|(?<autre>[&>"''])')) {
        if ($m.Groups['sep'].Success) { if ($mots.Count) { $morceaux.Add($mots.ToArray()); $mots.Clear() } }
        elseif ($m.Groups['red'].Success) { $mots.Add('>') }
        elseif ($m.Groups['mot'].Success) { $mots.Add($m.Value) }
    }
    if ($mots.Count) { $morceaux.Add($mots.ToArray()) }
    return , $morceaux
}
$GardeEcrit = '\b(write_text|write_bytes|writefile(sync)?|appendfile(sync)?|unlink|rmtree|os\.(remove|rename|replace)|shutil\.(copy\w*|move)|renamesync|rmsync|set-content|add-content|out-file|writealltext|writeallbytes|writealllines|remove-item|move-item|copy-item|rename-item|new-item)\b|open\([^)]*,\s*(mode\s*=\s*)?["''](r\+|[wax])'
function Get-ZoneCommande([string]$cmd, [string]$cwd, [string]$racine, [string]$config) {
    $ici = Resolve-CheminGarde $cwd $cwd
    # rien qui ressemble a une zone gardee : pas d'analyse (cas de presque toutes les commandes)
    $bas = $cmd.ToLowerInvariant().Replace('\ ', ' ')
    $noms = @([IO.Path]::GetFileName($racine.TrimEnd('\')).ToLowerInvariant(), [IO.Path]::GetFileName($config.TrimEnd('\')).ToLowerInvariant(), '.claude', '~1')
    if (-not (Get-ZoneGarde $ici $racine $config) -and -not @($noms | Where-Object { $bas.Contains($_) }).Count) { return '' }
    $zone = { param($t) Get-ZoneGarde (Resolve-CheminGarde $t $ici) $racine $config }
    foreach ($mots in (Split-CommandeGarde $cmd)) {
        $mots = @($mots); $cibles = @()
        for ($i = 0; $i -lt $mots.Count - 1; $i++) { if ($mots[$i] -eq '>') { $cibles += $mots[$i + 1] } }
        # variables posees devant, sudo, env : la vraie commande vient apres
        $k = 0; while ($k -lt $mots.Count -and $mots[$k] -match '^(\w+=.*|sudo|env|command|time|nohup|\(|\{|then|do|else)$') { $k++ }
        if ($k -ge $mots.Count) { continue }
        $verbe = [IO.Path]::GetFileName($mots[$k].Trim('"', "'", '(', '{')).ToLowerInvariant() -replace '\.exe$', ''
        $args2 = @($mots | Select-Object -Skip ($k + 1))
        $fin = [Array]::IndexOf($args2, '>'); if ($fin -ge 0) { $args2 = @($args2 | Select-Object -First $fin) }
        $noms2 = @($args2 | Where-Object { $_ -notmatch '^-' })
        switch -Regex ($verbe) {
            '^(cd|pushd|set-location|sl)$' { if ($noms2.Count) { $n = Resolve-CheminGarde $noms2[0] $ici; if ($n) { $ici = $n } }; break }
            '^(cp|copy|copy-item|cpi|install|ln|rsync|xcopy|robocopy)$' {
                if ($verbe -eq 'robocopy' -and $noms2.Count -gt 1) { $cibles += $noms2[1] } elseif ($noms2.Count) { $cibles += $noms2[-1] }; break }
            '^(rm|rmdir|del|erase|rd|remove-item|ri|mv|move|move-item|mi|ren|rename-item|rni|touch|tee|mkdir|md|new-item|ni|truncate|chmod|chown|icacls|attrib|set-content|sc|add-content|ac|out-file|patch|unzip|dd)$' {
                $cibles += @($noms2 | ForEach-Object { $_ -replace '^of=', '' }); if ($verbe -eq 'patch') { $cibles += '.' }; break }
            '^(sed|perl)$' { if (@($args2 | Where-Object { $_ -match '^-\w*i|^--in-place' }).Count) { $cibles += $noms2 }; break }
            '^git$' {
                $ou = $ici; $sous = ''
                for ($i = 0; $i -lt $args2.Count; $i++) {
                    if ($args2[$i] -ceq '-C' -and $i + 1 -lt $args2.Count) { $i++; $ou = Resolve-CheminGarde $args2[$i] $ici } elseif ($args2[$i] -ceq '-c') { $i++ } elseif ($args2[$i] -notmatch '^-') { $sous = $args2[$i]; break }
                }
                if ($sous -in 'add', 'checkout', 'switch', 'restore', 'reset', 'clean', 'apply', 'am', 'stash', 'merge', 'rebase', 'pull', 'rm', 'mv', 'commit', 'cherry-pick', 'revert', 'config') { $cibles += $ou }
                break }
            '^(python[\d.]*|py|node|powershell|pwsh|cmd|ruby|php|bash|sh)$' { break }
        }
        foreach ($t in $cibles) { if ($t -match '^(/dev/null|\$null|nul)$') { continue }; $z = & $zone $t; if ($z) { return $z } }
    }
    # un petit programme en ligne (python -c, <<EOF, powershell -Command) qui ecrit et nomme un chemin garde, ou lance depuis le programme
    if ($bas -match '\b(python[\d.]*|py|node|powershell|pwsh|perl|ruby|php)(\.exe)?\b' -and $bas -match $GardeEcrit) {
        foreach ($m in [regex]::Matches($cmd.Replace('\\', '\'), '(?:[a-zA-Z]:|/[a-zA-Z](?=/)|~|\$HOME|\$env:USERPROFILE)[\\/][^"''`\r\n;|<>*?]+')) {
            $z = & $zone $m.Value.Replace('\ ', ' ').Trim(); if ($z) { return $z }
        }
        if ($ici -ne (Resolve-CheminGarde $cwd $cwd) -or (Get-ZoneGarde $ici $racine $config)) { return (Get-ZoneGarde $ici $racine $config) }
    }
    return ''
}
# $null : permis ; sinon le texte du refus
function Test-GardeFichiers([string]$outil, $entree, [string]$cwd, [string]$racine, [string]$config, [bool]$developpeur = $false) {
    if (-not $cwd) { $cwd = (Get-Location).ProviderPath }
    $z = if ($outil -eq 'Bash') { Get-ZoneCommande ([string]$entree.command) $cwd $racine $config }
         else { Get-ZoneGarde (Resolve-CheminGarde ([string]$(if ($entree.file_path) { $entree.file_path } else { $entree.notebook_path })) $cwd) $racine $config }
    if (-not $z -or ($z -eq 'programme' -and $developpeur)) { return $null }
    $quoi = @{ programme = 'le programme du Hub IA, celui qui te lance et te surveille'; reglages = 'les reglages du Hub IA (autorisations, consignes, telephone)'
               projet = 'les reglages de Claude Code de ce projet (autorisations et surveillance)' }[$z]
    $suite = if ($z -eq 'programme') { ' Si l''utilisateur le veut vraiment, il active « Mode développeur » dans les Reglages du Hub.' } else { ' Seul l''utilisateur les change, dans le Hub.' }
    return "[garde-fichiers] Modification refusee : cela touche $quoi. N'essaie pas un autre moyen : dis a l'utilisateur ce que tu voulais changer et pourquoi, puis continue le reste du travail.$suite"
}
