# Changements proposés avant l'accord (SuiviDossier.Proposer) : justes, sans rien écrire. Dossier inventé, sans le Hub.
$ErrorActionPreference = 'Stop'
$racine = if ($env:HUB_RACINE) { $env:HUB_RACINE } else { Split-Path $PSScriptRoot -Parent }
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, Microsoft.VisualBasic
$code = [IO.File]::ReadAllText((Join-Path $racine 'Qwen pour Claude\hub\suivi.cs')) + @"

// verification au hasard : les lignes retirees et ajoutees redonnent les deux textes, et leur nombre est le plus petit possible
public static string Hasard(int essais) {
    var h = new Random(7); var differ = typeof(SuiviDossier).GetMethod("Differences", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static);
    for (int e = 0; e < essais; e++) {
        string[] a = new string[h.Next(0, 30)], b = new string[h.Next(0, 30)]; int lettres = h.Next(2, 9);
        for (int i = 0; i < a.Length; i++) a[i] = h.Next(lettres).ToString(); for (int i = 0; i < b.Length; i++) b[i] = h.Next(lettres).ToString();
        bool[] m = new bool[a.Length], p = new bool[b.Length]; differ.Invoke(null, new object[] { a, b, m, p });
        var ra = new System.Collections.Generic.List<string>(); var rb = new System.Collections.Generic.List<string>(); int n = 0;
        for (int i = 0; i < a.Length; i++) if (m[i]) n++; else ra.Add(a[i]); for (int i = 0; i < b.Length; i++) if (p[i]) n++; else rb.Add(b[i]);
        var t = new int[a.Length + 1, b.Length + 1];
        for (int i = 1; i <= a.Length; i++) for (int j = 1; j <= b.Length; j++) t[i, j] = a[i - 1] == b[j - 1] ? t[i - 1, j - 1] + 1 : Math.Max(t[i - 1, j], t[i, j - 1]);
        if (string.Join(",", ra) != string.Join(",", rb)) return "faux : " + string.Join(",", a) + " / " + string.Join(",", b);
        if (n != a.Length + b.Length - 2 * t[a.Length, b.Length]) return "pas le plus court : " + string.Join(",", a) + " / " + string.Join(",", b);
    }
    return "";
}
"@
Add-Type -Namespace EssaiAccord -Name Natif -MemberDefinition $code -ReferencedAssemblies Microsoft.VisualBasic -WarningAction SilentlyContinue
$script:n = 0
function Verifier([bool]$ok, [string]$quoi) { $script:n++; if (-not $ok) { throw "ECHEC : $quoi" } }
$d = Join-Path $env:TEMP ('hub-accord-' + [guid]::NewGuid().ToString('N').Substring(0, 8)); [void][IO.Directory]::CreateDirectory($d)
$u8 = New-Object Text.UTF8Encoding($false)
function Ecrire([string]$nom, [string]$t) { $p = Join-Path $d $nom; [IO.File]::WriteAllText($p, $t, $u8); return $p }
function Proposer([string]$f, [bool]$ecrire, [string]$contenu, $edits) {
    $edits = @($edits | Where-Object { $_ })
    $t = [EssaiAccord.Natif+SuiviDossier]::Proposer($f, $ecrire, $contenu, [string[]]@($edits | ForEach-Object { $_[0] }), [string[]]@($edits | ForEach-Object { $_[1] }), [bool[]]@($edits | ForEach-Object { [bool]$_[2] }))
    if (-not $t.Wait(20000)) { throw 'trop long' }; return $t.Result
}
function Vue($p) { return (@($p.Lignes | ForEach-Object { "$($_.Genre)$($_.Debut)$($_.Milieu)$($_.Fin)" }) -join '|') }
try {
    $x = [EssaiAccord.Natif]::Hasard(3000); Verifier ($x -eq '') $x
    # modification dans un fichier Windows (CRLF, accents) : la ligne, son numéro, trois lignes autour
    $f = Ecrire 'horaires.txt' ((1..12 | ForEach-Object { "ligne $_" }) -join "`r`n"); $avant = [IO.File]::ReadAllBytes($f)
    $p = Proposer $f $false '' @(, @("ligne 6`nligne 7", "ligne 6`nligne été 7`nligne 7 bis", $false))
    Verifier ((Vue $p) -eq '@⋯| ligne 4| ligne 5| ligne 6|-ligne 7|+ligne été 7|+ligne 7 bis| ligne 8| ligne 9| ligne 10') "modification : $(Vue $p)"
    Verifier ($p.Plus -eq 2 -and $p.Moins -eq 1 -and -not $p.Nouveau -and -not $p.Message -and $p.Lignes[4].NumAvant -eq '7' -and $p.Lignes[6].NumApres -eq '8') 'compte et numéros'
    # une ligne changée : seul le mot changé est souligné ; deux endroits éloignés : une coupure entre les deux
    $p = Proposer $f $false '' @(@('ligne 1' , 'Ligne 1', $false), @('ligne 12', 'ligne 13', $false))
    Verifier ((Vue $p) -eq '-ligne 1|+Ligne 1| ligne 2| ligne 3| ligne 4|@⋯| ligne 9| ligne 10| ligne 11|-ligne 12|+ligne 13' -and $p.Lignes[1].Milieu -ceq 'L') "deux endroits : $(Vue $p)"
    # partout
    $f2 = Ecrire 'prix.txt' "a=1`nb=1`nc=2`n"
    $p = Proposer $f2 $false '' @(, @('=1', '=5', $true)); Verifier ($p.Plus -eq 2 -and $p.Moins -eq 2) 'partout'
    $p = Proposer $f2 $false '' @(, @('=1', '=5', $false)); Verifier ($p.Plus -eq 1) 'une seule fois'
    # l'une après l'autre : la deuxième porte sur le résultat de la première
    $p = Proposer $f2 $false '' @(@('a=1', 'a=9', $false), @('a=9', 'a=7', $false)); Verifier ((Vue $p) -like '-a=1|+a=7*') "à la suite : $(Vue $p)"
    # passage absent : dit, et la demande est montrée quand même
    $p = Proposer $f2 $false '' @(, @('z=1', 'z=2', $false)); Verifier ($p.Message -like '*introuvable*' -and (Vue $p) -eq '-z=1|+z=2' -and $p.Lignes[0].NumAvant -eq '') "absent : $($p.Message)"
    # nouveau fichier, vide, remplacé, identique, fin de fichier
    $p = Proposer (Join-Path $d 'neuf.txt') $true "un`ndeux`n" $null; Verifier ($p.Nouveau -and (Vue $p) -eq '+un|+deux' -and $p.Moins -eq 0) 'nouveau'
    Verifier (-not [IO.File]::Exists((Join-Path $d 'neuf.txt'))) 'rien ne doit être écrit'
    $p = Proposer (Join-Path $d 'neuf.txt') $true '' $null; Verifier ($p.Message -eq 'Fichier vide.' -and -not $p.Lignes.Count) 'vide'
    $p = Proposer (Join-Path $d 'neuf.txt') $false '' @(, @('', "un`n", $false)); Verifier ($p.Nouveau -and (Vue $p) -eq '+un') 'créé par une modification'
    $p = Proposer $f2 $true "a=1`nb=1`nc=3`n" $null; Verifier ((Vue $p) -eq ' a=1| b=1|-c=2|+c=3') "remplacé : $(Vue $p)"
    $p = Proposer $f2 $true "a=1`r`nb=1`r`nc=2`r`n" $null; Verifier ($p.Message -like '*rien ne changera*') 'identique'
    $p = Proposer $f2 $true "a=1`nb=1`nc=2" $null; Verifier ($p.Message -like '*toute fin*' -and -not $p.Lignes.Count) 'fin de fichier'
    $p = Proposer $f2 $true '' $null; Verifier ($p.Moins -eq 3 -and $p.Plus -eq 0) 'vidé'
    # pas du texte, trop gros, réseau, verrouillé
    $b = Join-Path $d 'image.bin'; [IO.File]::WriteAllBytes($b, [byte[]](1, 0, 2, 0)); $p = Proposer $b $true "x`n" $null; Verifier ($p.Message -like "*pas du texte*en entier*" -and (Vue $p) -eq '+x') 'binaire'
    $g = Join-Path $d 'gros.txt'; $s = [IO.File]::Create($g); $s.SetLength(9MB); $s.Close(); $p = Proposer $g $false '' @(, @('a', 'b', $true)); Verifier ($p.Message -like '*8 Mo*partout*' -and (Vue $p) -eq '-a|+b') "gros : $($p.Message)"
    $t = [Diagnostics.Stopwatch]::StartNew(); $p = Proposer '\\serveur.invalid\part\a.txt' $false '' @(, @('a', 'b', $false)); Verifier ($p.Message -like '*réseau*' -and $t.ElapsedMilliseconds -lt 1000) 'réseau : jamais contacté'
    $s = [IO.File]::Open($f2, 'Open', 'Read', 'None'); try { $p = Proposer $f2 $false '' @(, @('a', 'b', $false)); Verifier ($p.Message -like '*pas pu être lu*') 'verrouillé' } finally { $s.Close() }
    # gros fichiers : vite ; tout remplacé : tout est compté, le début est montré et c'est dit
    $l = 1..60000 | ForEach-Object { "valeur $_ = $($_ * 7 % 1000)" }; $h = Ecrire 'long.txt' ($l -join "`n"); $l[100] = 'x'; $l[59000] = 'y'
    $t.Restart(); $p = Proposer $h $true ($l -join "`n") $null; $ms = $t.ElapsedMilliseconds; Verifier ($p.Plus -eq 2 -and $p.Moins -eq 2 -and $p.Lignes.Count -lt 25 -and $ms -lt 3000) "60 000 lignes : $ms ms, $($p.Lignes.Count) lignes"
    $t.Restart(); $p = Proposer $h $true ((1..9000 | ForEach-Object { "autre $_" }) -join "`n") $null; Verifier ($p.Plus -eq 9000 -and $p.Moins -eq 60000 -and $p.Lignes.Count -le 6000 -and $p.Message -like '*début*' -and $t.ElapsedMilliseconds -lt 6000) "tout remplacé : +$($p.Plus) -$($p.Moins) en $($t.ElapsedMilliseconds) ms"
    Verifier ([Convert]::ToBase64String([IO.File]::ReadAllBytes($f)) -eq [Convert]::ToBase64String($avant)) 'fichier touché'
    "Changements proposés : $($script:n) contrôles réussis ; 60 000 lignes en $ms ms"
} finally { if ((Split-Path $d -Leaf) -match '^hub-accord-[a-f0-9]{8}$') { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
