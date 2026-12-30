if (-not $ModeTest) { throw 'Test requis' }
# « Rapide » pour un seul message, et mémoire rapide rendue à Qwen quand la carte se libère
function Verif($vrai, [string]$quoi) { if (-not $vrai) { throw "Vitesse : $quoi" } }
$P.reflexion = 4096; $HP.rapide = $false
Reset-Chat 'new' ''; Select-PageHub 'claude'
$c = $script:Chat; $c.Desc = @{ env = @{ MAX_THINKING_TOKENS = '4096' } }; $c.Commence = $true
$script:envois = New-Object Collections.Generic.List[object]
function Send-VersClaude($o) { $script:envois.Add($o); return $true }
function Get-Plafond { return $script:envois[$script:envois.Count - 1].request.max_thinking_tokens }
$fin = '{"type":"result","subtype":"success","duration_ms":1000,"num_turns":1}' | ConvertFrom-Json

$l = @(Get-LignesRapide); Verif ($l.Count -eq 3 -and $l[0].coche -and $l[1].texte -eq 'Rapide pour ce message') 'menu'
& $l[1].action
Verif ((Get-Plafond) -eq 0 -and $c.Ui.CRapide.Content -match 'une fois' -and -not $HP.rapide) 'choix pour un message'
Verif (@(Get-LignesRapide)[1].coche) 'choix coché'
Set-ChatOccupe $true; Read-EvenementChat $fin
Verif ((Get-Plafond) -eq 4096 -and $c.Ui.CRapide.Content -eq 'Normal') 'retour à Normal après la réponse'
$n = $script:envois.Count; Set-ChatOccupe $true; Read-EvenementChat $fin; Verif ($script:envois.Count -eq $n) 'rien d''envoyé sans raison'
# pendant une réponse, avec un message en file : il reste rapide jusqu'à la dernière
Set-ChatOccupe $true; Verif (@(Get-LignesRapide)[1].texte -eq 'Rapide pour cette réponse') 'pendant une réponse'
& @(Get-LignesRapide)[1].action; $c.EnFile = 1; Read-EvenementChat $fin; Verif ((Get-Plafond) -eq 0 -and $c.RapideUneFois) 'message en file'
Read-EvenementChat $fin; Verif ((Get-Plafond) -eq 4096) 'fin de la file'
& @(Get-LignesRapide)[2].action; Verif ($HP.rapide -and (Get-Plafond) -eq 0) 'toujours'
Set-ChatOccupe $true; Read-EvenementChat $fin; Verif ($HP.rapide -and (Get-Plafond) -eq 0) 'toujours, après une réponse'
& @(Get-LignesRapide)[1].action; Verif (-not $HP.rapide -and $c.RapideUneFois) 'de toujours à une fois'
Reset-Chat 'new' ''; Verif (-not $script:Chat.RapideUneFois) 'nouvelle discussion'

# ---------- place sur la carte ----------
$sig = '--model x cache=1536 part=0 graphe= moteur=b13604'
$r = Read-CacheMoteur @('42', $sig, 'cache-reel=768', 'libre-avant=6000', 'libre-apres=300', 'occupee=0')
Verif ($r.Voulu -eq 1536 -and $r.Reel -eq 768 -and $r.Avant -eq 6000 -and $r.Apres -eq 300 -and -not $r.Occupee) 'état lu'
Verif ($null -eq (Read-CacheMoteur @('42', $sig)) -and $null -eq (Read-CacheMoteur @())) 'ancien état : rien'
Verif ((Get-CacheRepris $r 300 @() 'm' 131072) -eq 0) 'aucune place rendue'
Verif ((Get-CacheRepris $r 1900 @() 'm' 131072) -eq 1536) 'place rendue'
$e1 = [pscustomobject]@{ cle = 'm|131072|4096|13604'; taille = 1536; libre = 7700 }
Verif ((Get-CacheRepris $r 1900 @($e1) 'm' 131072) -eq 1024) 'taille qui a déjà débordé'
Verif ((Get-CacheRepris $r 1900 @($e1) 'autre' 131072) -eq 1536) 'essai d''un autre modèle'
$r.Occupee = $true; Verif ((Get-CacheRepris $r 300 @() 'm' 131072) -eq 1536) 'mesure faussée par un autre calcul'
$r.Reel = 1536; Verif ((Get-CacheRepris $r 1900 @() 'm' 131072) -eq 0) 'déjà entier'

$script:relances = 0; function Start-ServeurHub([switch]$Redemarrer) { if ($Redemarrer) { $script:relances++ } }
function Read-EssaisCarte { return @() }
Verif (-not $HP.recharge) 'recharge éteinte au départ'
$HP.recharge = $true; $c = $script:Chat
$e = @{ Props = $true; AnotreScript = $true; VramFree = 1900.0; VramTotal = 8192.0; VramUsed = 6292.0; GpuUtil = 1; ModelFile = 'm'; NCtx = 131072; Cache = @{ Voulu = 1536; Reel = 768; Avant = 6000; Apres = 300; Occupee = $false } }
$t = [datetime]'2026-01-10 10:00'
Step-RechargeCarte $e $t; Step-RechargeCarte $e $t.AddMinutes(4); Verif ($script:relances -eq 0) 'pas avant 5 minutes de repos'
$c.Occupe = $true; Step-RechargeCarte $e $t.AddMinutes(4.5); $c.Occupe = $false
Step-RechargeCarte $e $t.AddMinutes(5.5); Verif ($script:relances -eq 0) 'le repos repart de zéro après un travail'
Step-RechargeCarte $e $t.AddMinutes(11); Verif ($script:relances -eq 1) 'recharge au repos'
Step-RechargeCarte $e $t.AddMinutes(12); Step-RechargeCarte $e $t.AddMinutes(30); Verif ($script:relances -eq 1) 'une seule fois'
$script:RechargeVu = [datetime]::MinValue; $HP.recharge = $false; Step-RechargeCarte $e $t.AddHours(9); Step-RechargeCarte $e $t.AddHours(10); Verif ($script:relances -eq 1) 'réglage éteint'
$HP.recharge = $true
foreach ($x in @{ Busy = $true }, @{ Sessions = 1 }, @{ Desktop = $true }, @{ AnotreScript = $false }, @{ GpuUtil = 60 }, @{ Labo = @{ current = @{ model = 'x' } } }) {
    $e2 = $e.Clone(); foreach ($k in $x.Keys) { $e2[$k] = $x[$k] }; Verif (-not (Test-QwenAuRepos $e2)) "au repos avec $($x.Keys)"
}
Verif ((Get-NoteCarte @{ VramTotal = 8192; VramUsed = 3072 }) -match '3,0 Go|3\.0 Go') 'note de l''accueil'
Verif (-not (Get-NoteCarte @{ VramTotal = 8192; VramUsed = 700 }) -and -not (Get-NoteCarte @{ Props = $true; VramTotal = 8192; VramUsed = 7000 })) 'pas de note pour rien'

# ---------- lecture d'avance ----------
$faux = Join-Path $Test 'faux-claude.exe'
Add-Type -OutputAssembly $faux -OutputType ConsoleApplication -TypeDefinition @'
using System; using System.IO; using System.Threading;
class F { static void Main(string[] a) {
  string d = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR"); File.WriteAllLines(Path.Combine(d, "args.txt"), a);
  File.WriteAllText(Path.Combine(d, "recu.txt"), Console.In.ReadLine()); Console.WriteLine("{\"type\":\"system\"}"); Thread.Sleep(400);
  Console.WriteLine("{\"type\":\"stream_event\",\"event\":{\"type\":\"message_start\"}}"); Thread.Sleep(60000); } }
'@
$config = $QwenConfigDir; $QwenConfigDir = Join-Path $Test 'cfg-avance'; [void][IO.Directory]::CreateDirectory($QwenConfigDir)
function Attendre([scriptblock]$si, [string]$quoi) { $t = [Diagnostics.Stopwatch]::StartNew(); while (-not (& $si)) { if ($t.ElapsedMilliseconds -gt 12000) { throw "Vitesse : rien : $quoi" }; Start-Sleep -Milliseconds 40 } }
try {
    $regl = Join-Path $QwenConfigDir 'r.json'; [IO.File]::WriteAllText($regl, '{"env":{"A":"1"},"hooks":{"Stop":[]},"statusLine":{"type":"command"}}')
    $d = [pscustomobject]@{ exe = $faux; dossier = $Test; env = [pscustomobject]@{ CLAUDE_CONFIG_DIR = $QwenConfigDir }; args = @('--settings', $regl, '--name', 'Qwen 01/02 03:04', '--append-system-prompt', "Dis ""bonjour""`net rien d'autre") }
    Reset-Chat 'new' ''; $c = $script:Chat; $c.Commence = $false; $c.EnAttente = $false
    $pret = @{ Props = $true; Owner = 77 }
    Request-LectureAvance $d; Step-LectureAvance @{ Props = $false }; Step-LectureAvance @{ Props = $true; Busy = $true }; Verif (-not $script:Avance -and $script:AvanceVoulue) 'avance : attend un moteur libre'
    Step-LectureAvance $pret; Verif ($script:Avance -and -not $script:AvanceVoulue) 'avance lancée'; $pr = $script:Avance.Proc
    Attendre { Step-LectureAvance $pret; -not $script:Avance } 'arrêt au premier mot'; Attendre { $pr.HasExited } 'programme fermé'
    $a = [IO.File]::ReadAllLines((Join-Path $QwenConfigDir 'args.txt')); $f = Join-Path $QwenConfigDir 'reglages-avance.json'
    Verif ($a -contains '--no-session-persistence' -and $a -contains $f -and ($a -join "`n") -match "Dis ""bonjour""`r?`net rien d'autre") "avance : arguments $($a -join ' ')"
    $r = [IO.File]::ReadAllText($f) | ConvertFrom-Json; Verif ($r.disableAllHooks -and -not $r.hooks -and -not $r.statusLine -and $r.env.A -eq '1' -and [IO.File]::ReadAllText($regl) -match 'hooks') 'avance : crochets coupés, vrais réglages intacts'
    # une seule fois par moteur ; pas pour une discussion reprise, ni si un message attend
    Request-LectureAvance $d; Step-LectureAvance $pret; Verif (-not $script:Avance) 'avance : déjà lue'
    $d.args = @($d.args) + '--resume'; Request-LectureAvance $d; Verif (-not $script:AvanceVoulue) 'avance : discussion reprise'
    $d.args = @($d.args | Where-Object { $_ -ne '--resume' }); $c.EnAttente = $true; Request-LectureAvance $d; Verif (-not $script:AvanceVoulue) 'avance : message en attente'; $c.EnAttente = $false
    # un message envoyé l'arrête tout de suite
    Request-LectureAvance $d; Step-LectureAvance @{ Props = $true; Owner = 78 }; $pr = $script:Avance.Proc; Verif $pr 'avance : moteur relancé'
    Stop-LectureAvance; Verif (-not $script:Avance) 'avance : arrêtée'; Attendre { $pr.HasExited } 'fermée par un message'
} finally { Stop-LectureAvance; $QwenConfigDir = $config }
'vitesse : ok'
