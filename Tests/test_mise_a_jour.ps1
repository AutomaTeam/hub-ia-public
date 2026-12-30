# Mise à jour du Hub : retour arrière, copie Git, paquet de construire.ps1. Dossiers temporaires, aucun réseau.
$ErrorActionPreference='Stop'
$depotHub=Split-Path $PSScriptRoot -Parent
$T=Join-Path ([IO.Path]::GetTempPath()) ('test-maj-'+[guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory("$T\tmp")
$tempAvant=$env:TEMP,$env:TMP
$env:TEMP="$T\tmp";$env:TMP="$T\tmp"
. (Join-Path $depotHub 'Qwen pour Claude\maj-hub.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Assert-Vrai($cond,[string]$quoi){if(!$cond){throw "ECHEC : $quoi"}}
function Set-Texte([string]$f,[string]$t){[void][IO.Directory]::CreateDirectory((Split-Path $f -Parent));[IO.File]::WriteAllText($f,$t,[Text.UTF8Encoding]::new($false))}
function Get-Texte([string]$f){return [IO.File]::ReadAllText($f)}
function Get-Refus([scriptblock]$bloc){try{& $bloc | Out-Null}catch{return $_.Exception.Message};return ''}
function Get-Etat([string]$d){(Get-ChildItem -LiteralPath $d -Recurse -File | Where-Object {$_.FullName -notmatch '\\(\.git|Données)\\'} | Sort-Object FullName | ForEach-Object {$_.FullName+' '+(Get-EmpreinteHub $_.FullName)}) -join "`n"}
function Get-Journaux([string]$d){@(Get-ChildItem -LiteralPath $d -Recurse -Filter '*.journal.json')}
function Invoke-GitTest([string]$d){
    $a=$ErrorActionPreference;$ErrorActionPreference='Continue'
    $r=& git.exe -C $d -c user.name=test -c user.email=test@localhost -c core.autocrlf=false @args 2>$null
    $ErrorActionPreference=$a
    if($LASTEXITCODE){throw "git $args"}
    return $r
}
$lignes=(1..9 | ForEach-Object {"# ligne $_"}) -join "`n"
$base=@{}
foreach($f in 'Qwen pour Claude/qwen-lanceur.ps1','Qwen pour Claude/maj-hub.ps1','Qwen pour Claude/hub/mise-a-jour.ps1','Labo LLM/labo.py','Installateur/install.ps1','Installateur/travail.ps1','Qwen pour Claude/f.ps1','Qwen pour Claude/g.ps1'){$base[$f]="$lignes`n"}
function New-Fichiers([string]$d,$fichiers,[string]$version){
    foreach($f in $fichiers.Keys){Set-Texte (Join-Path $d $f) $fichiers[$f]}
    Set-Texte (Join-Path $d 'version.txt') $version
}
$publiees=@{}
function New-Release($fichiers,[string]$version){
    $d="$T\releases\$version"
    New-Fichiers $d $fichiers $version
    $m=@(Get-ChildItem -LiteralPath $d -Recurse -File | ForEach-Object {[pscustomobject]@{chemin=$_.FullName.Substring($d.Length+1);sha256=(Get-EmpreinteHub $_.FullName)}})
    Set-Texte "$d\manifest-sha256.json" (ConvertTo-Json -InputObject $m -Compress)
    [IO.Compression.ZipFile]::CreateFromDirectory($d,"$d.zip")
    $publiees[$version]=@{version=$version;url="$d.zip";hash=(Get-EmpreinteHub "$d.zip");taille=(Get-Item "$d.zip").Length}
    return $d
}
function Get-Variante($changes){$h=$base.Clone();foreach($k in $changes.Keys){$h[$k]=$changes[$k]};return $h}
# faux GitHub
$appels=[Collections.Generic.List[string]]::new()
$derniere='2026.02.01'
function Get-ReleaseHub([string]$Tag=''){
    $v=$derniere;if($Tag){$v=$Tag.Substring(1)}
    if(!$publiees.ContainsKey($v)){throw '404'}
    return $publiees[$v]
}
function Save-ArchiveHub([string]$Url,[string]$Zip){$appels.Add($Url);[IO.File]::Copy($Url,$Zip)}

try {
    $v1=New-Release $base '2026.01.01'
    $neufs=Get-Variante @{'Qwen pour Claude/f.ps1'="$lignes`n# neuf`n";'Qwen pour Claude/g.ps1'="# g neuf`n$lignes`n"}
    $v2=New-Release $neufs '2026.02.01'
    $f='Qwen pour Claude/f.ps1'

    # 1. mise à jour normale
    $h="$T\normal";New-Fichiers $h $base '2026.01.01'
    $r=Install-PaquetHub $h $v2 '2026.02.01'
    Assert-Vrai ($r -like 'Hub 2026.02.01 installé. 2 fichiers*') "message : $r"
    Assert-Vrai ((Get-Texte "$h\$f") -eq $neufs[$f] -and (Get-Texte "$h\version.txt") -eq '2026.02.01') 'mise à jour normale'
    Assert-Vrai (!(Get-Journaux $h)) 'journal resté après succès'

    # 2. échec au milieu : le 2e fichier ne se remplace pas
    $liste=@('Qwen pour Claude/f.ps1','Qwen pour Claude/g.ps1')
    $h="$T\milieu";New-Fichiers $h $base '2026.01.01';$avant=Get-Etat $h
    $verrou=[IO.File]::Open("$h\Qwen pour Claude\g.ps1",'Open','Read','Read')
    $e=Get-Refus {Install-FichiersHub $h $v2 $liste "$h\Données\s\a" '2026.02.01' "$h\version.txt"}
    $verrou.Dispose()
    Assert-Vrai ($e -like 'Mise à jour annulée.*' -and $e -notlike '*incomplet*') "échec au milieu : $e"
    Assert-Vrai ((Get-Etat $h) -eq $avant -and !(Get-Journaux $h)) 'retour arrière après échec'

    # 3. annulation dont un fichier est verrouillé : les autres sont remis quand même
    $vrai=${function:Set-FichierHub}
    $h="$T\verrou";New-Fichiers $h $base '2026.01.01';$avant=Get-Etat $h
    function Set-FichierHub($s,$c,$tmp,$sha){
        if($tmp -like '*.part' -and $c -like '*version.txt'){$script:pris=[IO.File]::Open("$h\Qwen pour Claude\g.ps1",'Open','Read','Read');throw 'panne'}
        & $vrai $s $c $tmp $sha
    }
    $e=Get-Refus {Install-FichiersHub $h $v2 $liste "$h\Données\Sauvegardes-Hub\a" '2026.02.01' "$h\version.txt"}
    Assert-Vrai ($e -like '*incomplet*g.ps1*' -and $e -notlike '*f.ps1*') "fichier verrouillé non listé : $e"
    Assert-Vrai ((Get-Texte "$h\$f") -eq $base[$f]) 'les autres fichiers devaient être remis'
    Assert-Vrai (@(Get-Journaux $h).Count -eq 1) 'journal à garder'
    Assert-Vrai ((Get-Refus {Resume-MajHub $h}) -like '*g.ps1*') 'reprise encore verrouillée'
    $pris.Dispose();Resume-MajHub $h
    Assert-Vrai ((Get-Etat $h) -eq $avant -and !(Get-Journaux $h)) 'reprise après déverrouillage'

    # 4. coupure de courant : le lancement suivant (Verifier) finit le retour arrière
    $h="$T\coupure";New-Fichiers $h $base '2026.01.01';$avant=Get-Etat $h
    $vraiRetour=${function:Restore-JournalHub}
    function Set-FichierHub($s,$c,$tmp,$sha){if($c -like '*g.ps1'){Set-Texte $tmp 'à moitié';throw 'coupure'};& $vrai $s $c $tmp $sha}
    function Restore-JournalHub($b,$j){throw 'courant coupé'}
    [void](Get-Refus {Install-FichiersHub $h $v2 $liste "$h\Données\Sauvegardes-Hub\a" '2026.02.01' "$h\version.txt"})
    ${function:Set-FichierHub}=$vrai;${function:Restore-JournalHub}=$vraiRetour
    Assert-Vrai ((Get-Etat $h) -ne $avant -and @(Get-Journaux $h).Count -eq 1) 'simulation de coupure'
    $racine=$h
    Assert-Vrai ((Invoke-MajHub 'Verifier' '') -eq '2026.02.01') 'Verifier après coupure'
    Assert-Vrai ((Get-Etat $h) -eq $avant -and !(Get-Journaux $h)) 'coupure : ancien état non retrouvé'

    # copie Git : fichier local en CRLF avec BOM, une ligne changée et enregistrée
    function New-Depot([string]$nom){
        $d="$T\$nom";New-Fichiers $d $base '2026.01.01'
        $mien=[char]0xFEFF+$base[$f].Replace('# ligne 2','# à moi').Replace("`n","`r`n")
        Set-Texte "$d\$f" $mien
        Set-Texte "$d\Qwen pour Claude\qwen-terminal-settings.json" '{}'
        Set-Texte "$d\.gitignore" "Données/`n"
        Invoke-GitTest $d init -q
        Invoke-GitTest $d config core.autocrlf false
        Invoke-GitTest $d add -A
        Invoke-GitTest $d commit -q -m depart
        return $d
    }
    # 5. fusion sans conflit, sans commit
    $h=New-Depot 'fusion';$racine=$h;$appels.Clear()
    Set-Texte "$h\Qwen pour Claude\qwen-terminal-settings.json" '{"pc":1}'
    $r=Invoke-MajHub 'Installer' ''
    Assert-Vrai ($r -like 'Hub 2026.02.01 installé.*1 fichier(s) fusionné(s)*') "fusion : $r"
    $octets=[IO.File]::ReadAllBytes("$h\$f");$txt=[Text.Encoding]::UTF8.GetString($octets)
    Assert-Vrai ($octets[0] -eq 0xEF -and $txt.Contains("# à moi`r`n") -and $txt.Contains("# neuf`r`n") -and $txt -notmatch "(?<!`r)`n") 'fusion : contenu, BOM ou fins de ligne'
    Assert-Vrai ((Get-Texte "$h\Qwen pour Claude\g.ps1") -eq $neufs['Qwen pour Claude/g.ps1']) 'fichier non modifié ici : version neuve'
    Assert-Vrai (@(Invoke-GitTest $h log --oneline).Count -eq 1) 'aucun commit attendu'

    # 6. conflit : rien ne change
    $derniere='2026.03.01'
    [void](New-Release (Get-Variante @{$f=$base[$f].Replace('# ligne 2','# à eux');'Qwen pour Claude/g.ps1'="# autre`n"}) '2026.03.01')
    $h=New-Depot 'conflit';$racine=$h;$avant=Get-Etat $h
    $e=Get-Refus {Invoke-MajHub 'Installer' ''}
    Assert-Vrai ($e -like "*rien n'a été modifié*$f*" -and $e -notlike '*g.ps1*') "conflit : $e"
    Assert-Vrai ((Get-Etat $h) -eq $avant -and !(Test-Path "$h\Données")) 'conflit : le Hub a changé'
    # version installée introuvable : un fichier différent des deux côtés est un conflit
    $derniere='2026.02.01';$gardee=$publiees['2026.01.01'];$publiees.Remove('2026.01.01')
    $e=Get-Refus {Invoke-MajHub 'Installer' ''}
    Assert-Vrai ($e -like '*introuvable*f.ps1*' -and (Get-Etat $h) -eq $avant) "sans base : $e"
    $publiees['2026.01.01']=$gardee

    # 7. changements non enregistrés : refus avant tout téléchargement
    Set-Texte "$h\Labo LLM\labo.py" 'en cours';$avant=Get-Etat $h;$appels.Clear()
    $e=Get-Refus {Invoke-MajHub 'Installer' ''}
    Assert-Vrai ($e -like '*non enregistré*labo.py*') "non enregistré : $e"
    Assert-Vrai (!$appels.Count -and (Get-Etat $h) -eq $avant) '.git : téléchargement ou modification avant le refus'

    # 8. paquet de construire.ps1 -SansExe, depuis un petit dépôt, accepté par la mise à jour
    $d="$T\source";New-Fichiers $d $base '2099.01.01.2'
    [void][IO.Directory]::CreateDirectory("$d\Installateur")
    Copy-Item -LiteralPath "$depotHub\Installateur\construire.ps1" -Destination "$d\Installateur"
    Set-Texte "$d\Installateur\lisez-moi-public.txt" 'lisez'
    Invoke-GitTest $d init -q
    Invoke-GitTest $d add -A
    $sortie=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$d\Installateur\construire.ps1" -SansExe -Sortie "$T\paquet" -Llama b1
    $zip="$T\paquet\Hub-IA-update.zip"
    Assert-Vrai ($LASTEXITCODE -eq 0 -and (Test-Path $zip) -and !(Test-Path "$T\paquet\*.exe")) "construire : $sortie"
    $rel=@{version='2099.01.01.2';hash=(Get-EmpreinteHub $zip);taille=(Get-Item $zip).Length}
    Expand-ReleaseHub $rel $zip "$T\ouvert"
    $m=@([IO.File]::ReadAllText("$T\ouvert\manifest-sha256.json") | ConvertFrom-Json | ForEach-Object {$_})
    Assert-Vrai ($m.Count -eq @(Get-ChildItem "$T\ouvert" -Recurse -File).Count-1) 'manifeste incomplet'
    $h="$T\cible";New-Fichiers $h $base '2026.01.01'
    $r=Install-PaquetHub $h "$T\ouvert" '2099.01.01.2'
    Assert-Vrai ($r -like 'Hub 2099.01.01.2 installé.*') "paquet refusé : $r"
    'OK : mise à jour, retour arrière, reprise, copie Git et paquet'
} finally {
    $env:TEMP,$env:TMP=$tempAvant
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
