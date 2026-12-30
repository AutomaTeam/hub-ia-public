param([ValidateSet('Verifier','Installer','Migration')][string]$Action='Verifier',[string]$Destination='')
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$racine=Split-Path $PSScriptRoot -Parent
function Get-EmpreinteHub([string]$Chemin) {
    return (Get-FileHash -LiteralPath $Chemin -Algorithm SHA256 -ErrorAction Stop).Hash
}
function Test-CheminHub([string]$Base,[string]$Relatif) {
    if ($Relatif -notmatch '^((Qwen pour Claude|Labo LLM)/|Installateur/(install|travail)\.ps1$)' -or
        $Relatif -match '(^|/)\.{1,2}(/|$)|[:\\*?"<>|]|//|[. ](/|$)|(^|/)\.git(/|$)') {throw "Chemin non autorisé : $Relatif"}
    $curr=$Base
    foreach($part in $Relatif.Split('/')){
        $curr=Join-Path $curr $part
        if ([IO.File]::Exists($curr) -or [IO.Directory]::Exists($curr)){
            if ([IO.File]::GetAttributes($curr) -band [IO.FileAttributes]::ReparsePoint){throw "Lien non autorisé : $Relatif"}
        }
    }
    return $curr
}
# fichiers propres à chaque PC : jamais remplacés, et leur état dans Git ne bloque rien
function Test-IgnoreHub([string]$Relatif) {
    return $Relatif -match '^Labo LLM/(banc_agent|outils)/|^Qwen pour Claude/(bench-resultats.txt|qwen-terminal-settings.json|llama-version.txt)$|\.lnk$'
}
# écrit jusqu'au disque : une copie encore en mémoire disparaît avec une coupure de courant
function Copy-DurableHub([string]$Source,[string]$Cible) {
    $lu=[IO.File]::OpenRead($Source)
    try {
        $ecrit=[IO.FileStream]::new($Cible,[IO.FileMode]::Create)
        try{$lu.CopyTo($ecrit);$ecrit.Flush($true)}finally{$ecrit.Dispose()}
    } finally {$lu.Dispose()}
}
# remplacement d'un seul fichier, d'un coup : ancien ou nouveau, jamais à moitié
function Set-FichierHub([string]$Source,[string]$Cible,[string]$Tmp,[string]$Empreinte) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Cible -Parent))
    try{
        Copy-DurableHub $Source $Tmp
        if((Get-EmpreinteHub $Tmp) -ne $Empreinte){throw 'Copie incomplète'}
        if([IO.File]::Exists($Cible)){
            [IO.File]::Replace($Tmp,$Cible,($Tmp+'.old'))
            [IO.File]::Delete($Tmp+'.old')
        }else{[IO.File]::Move($Tmp,$Cible)}
    }finally{if([IO.File]::Exists($Tmp)){[IO.File]::Delete($Tmp)}}
}
# remet l'état d'avant à partir du journal ; rend ce qui n'a pas pu l'être (le journal reste alors, pour réessayer)
function Restore-JournalHub([string]$Base,[string]$Journal) {
    $j=[IO.File]::ReadAllText($Journal) | ConvertFrom-Json
    if($j.id -notmatch '^[a-f0-9]{32}$'){throw "Journal de mise à jour illisible : $Journal"}
    $copie=$Journal.Substring(0,$Journal.Length-'.journal.json'.Length)
    $liste=@($j.fichiers)
    [array]::Reverse($liste)
    $rates=@()
    foreach($e in $liste){
        try{
            if($e.f -ceq 'version.txt'){$dst=Join-Path $Base 'version.txt'}else{$dst=Test-CheminHub $Base $e.f}
            foreach($reste in "$dst.$($j.id).part","$dst.$($j.id).part.old","$dst.$($j.id).retour"){
                if([IO.File]::Exists($reste)){[IO.File]::Delete($reste)}
            }
            if($e.avant){
                $actuel=''
                if([IO.File]::Exists($dst)){$actuel=Get-EmpreinteHub $dst}
                if($actuel -eq $e.avant){continue}
                $bak=Join-Path $copie $e.f
                if((Get-EmpreinteHub $bak) -ne $e.avant){throw 'Sauvegarde abîmée'}
                # modifié depuis la coupure : on le garde à côté de la sauvegarde
                if($actuel -and $actuel -ne $e.apres){[IO.File]::Copy($dst,"$bak.avant-reprise",$true)}
                Set-FichierHub $bak $dst "$dst.$($j.id).retour" $e.avant
            }elseif([IO.File]::Exists($dst)){[IO.File]::Delete($dst)}
        }catch{$rates+=$e.f}
    }
    if(!$rates.Count){[IO.File]::Delete($Journal)}
    return $rates
}
# une mise à jour interrompue se termine en retour arrière avant toute autre chose
function Resume-MajHub([string]$Base) {
    $dossier=Join-Path $Base 'Données\Sauvegardes-Hub'
    if(![IO.Directory]::Exists($dossier)){return}
    foreach($journal in @([IO.Directory]::GetFiles($dossier,'*.journal.json') | Sort-Object -Descending)){
        $rates=@(Restore-JournalHub $Base $journal)
        if($rates.Count){throw "Une mise à jour interrompue n'a pas pu être annulée entièrement. Non remis : $($rates -join ', '). Ferme ce qui utilise ces fichiers puis recommence (copies dans $($journal -replace '\.journal\.json$',''))."}
    }
}
function Install-FichiersHub($base,$source,$liste,$copie,$version,$marqueur) {
    $plan=@()
    foreach($f in $liste){
        if(Test-IgnoreHub $f){continue}
        $src=Test-CheminHub $source $f
        $dst=Test-CheminHub $base $f
        if(![IO.File]::Exists($src)){throw "Fichier source absent : $f"}
        $hash=Get-EmpreinteHub $src
        $avant=''
        if ([IO.File]::Exists($dst)){$avant=Get-EmpreinteHub $dst}
        if ($avant -eq $hash){continue}
        if ($src.EndsWith('.ps1')) {
            $erreurs=$null
            [void][Management.Automation.Language.Parser]::ParseFile($src,[ref]$null,[ref]$erreurs)
            if ($erreurs){throw "Erreur PowerShell dans $f"}
        }
        $plan+=@{f=$f;src=$src;dst=$dst;apres=$hash;avant=$avant}
    }
    $n=$plan.Count
    # le numéro de version suit le même chemin que les fichiers : sauvegardé, journalisé, annulable
    [void][IO.Directory]::CreateDirectory($copie)
    $stamp=Join-Path $copie 'version.nouveau'
    [IO.File]::WriteAllText($stamp,$version)
    $avant=''
    if([IO.File]::Exists($marqueur)){$avant=Get-EmpreinteHub $marqueur}
    $plan+=@{f='version.txt';src=$stamp;dst=$marqueur;apres=(Get-EmpreinteHub $stamp);avant=$avant}
    foreach($p in $plan){
        if(!$p.avant){continue}
        $b=Join-Path $copie $p.f
        [void][IO.Directory]::CreateDirectory((Split-Path $b -Parent))
        Copy-DurableHub $p.dst $b
    }
    $id=[guid]::NewGuid().ToString('N')
    $journal="$copie.journal.json"
    $texte=@{version=1;id=$id;fichiers=@($plan | ForEach-Object {@{f=$_.f;avant=$_.avant;apres=$_.apres}})} | ConvertTo-Json -Depth 4 -Compress
    [IO.File]::WriteAllText("$journal.tmp",$texte)
    Copy-DurableHub "$journal.tmp" "$journal.part"
    [IO.File]::Delete("$journal.tmp")
    [IO.File]::Move("$journal.part",$journal)
    try {
        foreach ($p in $plan){Set-FichierHub $p.src $p.dst "$($p.dst).$id.part" $p.apres}
        [IO.File]::Delete($journal)
    } catch {
        $message=$_.Exception.Message
        $rates=@(Restore-JournalHub $base $journal)
        if($rates.Count){throw "Mise à jour annulée, mais retour arrière incomplet. $message Non remis : $($rates -join ', '). Copies dans $copie ; relance la mise à jour pour terminer."}
        throw "Mise à jour annulée. $message"
    }
    return $n
}
function Get-VersionHub([string]$Base) {
    $file=Join-Path $Base 'version.txt'
    if (![IO.File]::Exists($file)) {return [version]'0.0'}
    if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint){throw 'Lien interdit pour version.txt'}
    $v=[IO.File]::ReadAllText($file).Trim()
    if ($v -notmatch '^\d{4}\.\d{2}\.\d{2}(\.\d+)?$'){throw 'Version locale inconnue.'}
    return [version]$v
}
function Get-ReleaseHub([string]$Tag='') {
    $uri='https://api.github.com/repos/AutomaTeam/hub-ia-public/releases/latest'
    if($Tag){$uri="https://api.github.com/repos/AutomaTeam/hub-ia-public/releases/tags/$Tag"}
    $r=Invoke-RestMethod -Uri $uri -UserAgent 'Hub-IA-Windows' -TimeoutSec 25 -Headers @{'Cache-Control'='no-cache'}
    if ($r.draft -or $r.prerelease -or $r.tag_name -cnotmatch '^v\d{4}\.\d{2}\.\d{2}(\.\d+)?$'){throw 'Version publique invalide.'}
    $nom='Hub-IA-update.zip'
    $url="https://github.com/AutomaTeam/hub-ia-public/releases/download/$($r.tag_name)/$nom"
    $a=@($r.assets | Where-Object { $_.name -ceq $nom })
    if ($a.Count -ne 1 -or $a[0].browser_download_url -cne $url -or $a[0].digest -notmatch '^sha256:[a-f0-9]{64}$' -or
        $a[0].size -le 0 -or $a[0].size -gt 128MB){throw 'Paquet de mise à jour absent ou invalide sur GitHub.'}
    return @{version=$r.tag_name.Substring(1);url=$url;hash=$a[0].digest.Substring(7);taille=$a[0].size}
}
function Save-ArchiveHub([string]$Url,[string]$Zip) {
    $client=[Net.WebClient]::new()
    try {
        $client.Headers['User-Agent']='Hub-IA-Windows'
        $client.DownloadFile($Url,$Zip)
    } finally {$client.Dispose()}
}
function Expand-ReleaseHub($release,$zip,$dossier) {
    if ((Get-Item -LiteralPath $zip).Length -ne $release.taille -or (Get-EmpreinteHub $zip) -ne $release.hash){
        throw 'Empreinte SHA-256 incorrecte. Aucun fichier installé.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dossier)
    if ([IO.File]::ReadAllText((Join-Path $dossier 'version.txt')).Trim() -cne $release.version){throw 'Version du paquet incorrecte.'}
}
function New-TempHub {
    $tmp=Join-Path ([IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')) ('HubIA-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($tmp)
    return $tmp
}
function Remove-TempHub([string]$Tmp) {
    $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    $reel=(Resolve-Path -LiteralPath $Tmp).ProviderPath
    if ((Split-Path $reel -Parent) -eq $tempRoot -and (Split-Path $reel -Leaf) -match '^HubIA-[a-f0-9]{32}$' -and
        !([IO.File]::GetAttributes($reel) -band [IO.FileAttributes]::ReparsePoint)){
        Remove-Item -LiteralPath $reel -Recurse -Force -ErrorAction SilentlyContinue
    }
}
# copie de développement : une fusion n'est annulable avec Git que si tout est enregistré avant
function Assert-DepotPropre([string]$Base) {
    if(!(Get-Command git.exe -ErrorAction SilentlyContinue)){throw 'Copie de développement et Git introuvable : mise à jour refusée.'}
    $ErrorActionPreference='Continue'
    $lignes=@(& git.exe -C $Base --no-optional-locks -c core.quotepath=off status --porcelain --untracked-files=no 2>$null)
    if($LASTEXITCODE){throw 'Git ne peut pas lire ce dossier : mise à jour refusée.'}
    $sales=@($lignes | ForEach-Object { $_.Substring(3).Trim('"') } | Where-Object { !(Test-IgnoreHub $_) })
    if($sales.Count){throw "Mise à jour refusée : $($sales.Count) changement(s) non enregistré(s) dans Git (par exemple $($sales[0])). Enregistre-les puis recommence."}
}
# texte = octets un pour un (latin-1) : la fusion ne change aucun encodage
function Get-TexteHub([string]$Chemin) {
    return [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($Chemin))
}
# même contenu que l'empreinte, aux fins de ligne près
function Test-ContenuHub([string]$Texte,[string]$Empreinte) {
    $formes=@($Texte)
    if(!$Texte.Contains([char]0)){$lf=$Texte.Replace("`r`n","`n");$formes+=$lf,$lf.Replace("`n","`r`n")}
    $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($t in $formes){
            if([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::GetEncoding(28591).GetBytes($t))).Replace('-','') -eq $Empreinte){return $true}
        }
    }finally{$sha.Dispose()}
    return $false
}
# donne à $Texte les fins de ligne et le BOM du fichier local
function ConvertTo-StyleHub([string]$Texte,[string]$Modele) {
    if($Texte.Contains([char]0) -or $Modele.Contains([char]0)){return $Texte}
    $bom=-join [char[]](0xEF,0xBB,0xBF)
    $crlf=[regex]::Matches($Modele,"`r`n").Count
    $tout=[regex]::Matches($Modele,"`n").Count
    $t=$Texte.Replace("`r`n","`n")
    if($crlf -and $crlf*2 -ge $tout){$t=$t.Replace("`n","`r`n")}
    if($t.StartsWith($bom,[StringComparison]::Ordinal)){$t=$t.Substring(3)}
    if($Modele.StartsWith($bom,[StringComparison]::Ordinal)){$t=$bom+$t}
    return $t
}
# version installée : empreintes (manifeste) et, si on la retrouve, contenu
function Get-BaseHub([string]$Base,[string]$Tmp) {
    $v=[IO.File]::ReadAllText((Join-Path $Base 'version.txt')).Trim()
    $ref=@{empreintes=@{};contenu=''}
    $manifeste=''
    try{
        $release=Get-ReleaseHub "v$v"
        $zip=Join-Path $Tmp 'base.zip'
        Save-ArchiveHub $release.url $zip
        Expand-ReleaseHub $release $zip (Join-Path $Tmp 'base')
        $ref.contenu=Join-Path $Tmp 'base'
        $manifeste=Join-Path $ref.contenu 'manifest-sha256.json'
    }catch{
        # pas de release pour cette version : le manifeste laissé par l'installateur, s'il est bien le sien
        $local=Join-Path $Base 'manifest-sha256.json'
        if([IO.File]::Exists($local)){$manifeste=$local}
    }
    if($manifeste){
        foreach($item in ([IO.File]::ReadAllText($manifeste) | ConvertFrom-Json)){$ref.empreintes[$item.chemin.Replace('\','/')]=$item.sha256}
        if(!$ref.contenu -and !($ref.empreintes['version.txt'] -and (Test-ContenuHub (Get-TexteHub (Join-Path $Base 'version.txt')) $ref.empreintes['version.txt']))){$ref.empreintes=@{}}
    }
    return $ref
}
# prépare dans $Tmp le contenu à poser, fichier par fichier ; au moindre conflit, rien n'est touché
function Merge-PaquetHub($base,$source,$liste,$ref,$tmp) {
    $latin=[Text.Encoding]::GetEncoding(28591)
    $sortie=Join-Path $tmp 'fusion'
    $essai=Join-Path $tmp 'essai'
    [void][IO.Directory]::CreateDirectory($essai)
    $fichiers=@();$fusionnes=@();$conflits=@()
    foreach($f in $liste){
        if(Test-IgnoreHub $f){continue}
        $dst=Test-CheminHub $base $f
        $neuf=Get-TexteHub (Test-CheminHub $source $f)
        $sha=$ref.empreintes[$f]
        $resultat=$neuf
        if([IO.File]::Exists($dst)){
            $mien=Get-TexteHub $dst
            if([string]::Equals($mien.Replace("`r`n","`n"),$neuf.Replace("`r`n","`n"),[StringComparison]::Ordinal)){continue}
            if($sha -and (Test-ContenuHub $neuf $sha)){continue}
            $resultat=ConvertTo-StyleHub $neuf $mien
            if(!($sha -and (Test-ContenuHub $mien $sha))){
                $ancien=$null
                if($sha -and $ref.contenu){
                    $c=Test-CheminHub $ref.contenu $f
                    if([IO.File]::Exists($c) -and (Get-EmpreinteHub $c) -eq $sha){$ancien=Get-TexteHub $c}
                }
                if($null -eq $ancien -or ($mien+$ancien+$neuf).Contains([char]0)){$conflits+=$f;continue}
                [IO.File]::WriteAllBytes("$essai\mien",$latin.GetBytes($mien))
                [IO.File]::WriteAllBytes("$essai\base",$latin.GetBytes((ConvertTo-StyleHub $ancien $mien)))
                [IO.File]::WriteAllBytes("$essai\neuf",$latin.GetBytes($resultat))
                $avant=$ErrorActionPreference;$ErrorActionPreference='Continue'
                & git.exe -C $essai merge-file -q mien base neuf 2>$null
                $code=$LASTEXITCODE;$ErrorActionPreference=$avant
                if($code){$conflits+=$f;continue}
                $resultat=Get-TexteHub "$essai\mien"
                $fusionnes+=$f
            }
        }elseif($sha){
            # supprimé ici : on le laisse supprimé, sauf si la nouvelle version l'a changé
            if(!(Test-ContenuHub $neuf $sha)){$conflits+=$f}
            continue
        }
        $s=Join-Path $sortie $f
        [void][IO.Directory]::CreateDirectory((Split-Path $s -Parent))
        [IO.File]::WriteAllBytes($s,$latin.GetBytes($resultat))
        $fichiers+=$f
    }
    if($conflits.Count){
        $pourquoi=''
        if(!$ref.empreintes.Count){$pourquoi=" La version installée est introuvable : impossible de savoir ce qui vient de toi."}
        throw "Mise à jour non appliquée, rien n'a été modifié. Conflit dans $($conflits.Count) fichier(s) :$pourquoi`n$(($conflits | Sort-Object) -join "`n")"
    }
    return @{dossier=$sortie;fichiers=$fichiers;fusionnes=$fusionnes}
}
function Install-PaquetHub($base,$source,$version) {
    if (!(Test-Path -LiteralPath (Join-Path $base 'Qwen pour Claude\qwen-lanceur.ps1') -PathType Leaf)){throw 'Dossier du Hub introuvable.'}
    $depot=Test-Path -LiteralPath (Join-Path $base '.git')
    if ($depot){Assert-DepotPropre $base}
    $manifest=[IO.File]::ReadAllText((Join-Path $source 'manifest-sha256.json')) | ConvertFrom-Json
    $liste=@{}
    foreach ($item in $manifest){
        $f=$item.chemin.Replace('\','/')
        if ($f -in 'version.txt','LISEZ-MOI.txt','Installateur/desinstaller.ps1'){continue}
        $src=Test-CheminHub $source $f
        if ($item.sha256 -notmatch '^[a-f0-9]{64}$' -or (Get-EmpreinteHub $src) -ne $item.sha256){throw "Fichier invalide : $f"}
        $liste.Add($f,$true)
    }
    foreach($cle in 'Qwen pour Claude/qwen-lanceur.ps1','Qwen pour Claude/maj-hub.ps1','Qwen pour Claude/hub/mise-a-jour.ps1','Labo LLM/labo.py','Installateur/install.ps1','Installateur/travail.ps1'){
        if (!$liste.ContainsKey($cle)){throw "Paquet incomplet : $cle"}
    }
    $copie=Join-Path $base ('Données\Sauvegardes-Hub\'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $suite=''
    if(!$depot){
        $n=Install-FichiersHub $base $source @($liste.Keys) $copie $version (Join-Path $base 'version.txt')
    }else{
        $tmp=New-TempHub
        try{
            $fusion=Merge-PaquetHub $base $source @($liste.Keys) (Get-BaseHub $base $tmp) $tmp
            $n=Install-FichiersHub $base $fusion.dossier $fusion.fichiers $copie $version (Join-Path $base 'version.txt')
        }finally{Remove-TempHub $tmp}
        $suite=" Copie de développement : $($fusion.fusionnes.Count) fichier(s) fusionné(s) avec tes changements, aucun commit fait. Relis puis enregistre dans Git."
    }
    return "Hub $version installé. $n fichiers modifiés. Les modèles, discussions et réglages sont conservés. Quitte puis relance le Hub pour utiliser la nouvelle version. Sauvegarde des fichiers remplacés dans $copie$suite"
}
function Invoke-MajHub([string]$Action,[string]$Destination) {
    if($Action -eq 'Migration'){
        Resume-MajHub $Destination
        $version=[IO.File]::ReadAllText((Join-Path $racine 'version.txt')).Trim()
        if((Get-VersionHub $Destination) -gt (Get-VersionHub $racine)){throw 'Une version plus récente est déjà installée.'}
        return Install-PaquetHub $Destination $racine $version
    }
    Resume-MajHub $racine
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $release=Get-ReleaseHub
    if ((Get-VersionHub $racine) -ge [version]$release.version){return 'OK'}
    if ($Action -eq 'Verifier'){return $release.version}
    # avant de télécharger : inutile de le faire pour refuser ensuite
    if (Test-Path -LiteralPath (Join-Path $racine '.git')){Assert-DepotPropre $racine}
    $tmp=New-TempHub
    try {
        $zip=Join-Path $tmp 'programme.zip'
        $source=Join-Path $tmp 'contenu'
        Save-ArchiveHub $release.url $zip
        Expand-ReleaseHub $release $zip $source
        return Install-PaquetHub $racine $source $release.version
    } finally {Remove-TempHub $tmp}
}
# chargé par « . maj-hub.ps1 » (tests) : les fonctions seulement
if($MyInvocation.InvocationName -eq '.'){return}
$verrou=[Threading.Mutex]::new($false,'Local\HubIA_MajProgramme')
$acquis=$false
try {
    try{$acquis=$verrou.WaitOne(0)}catch [Threading.AbandonedMutexException]{$acquis=$true}
    if(!$acquis){throw 'Une mise à jour est déjà ouverte.'}
    Write-Output (Invoke-MajHub $Action $Destination)
    exit 0
}catch{Write-Output $_.Exception.Message;exit 1}
finally{if($acquis){$verrou.ReleaseMutex()};$verrou.Dispose()}
