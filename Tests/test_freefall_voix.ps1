param([Parameter(Mandatory=$true)][string]$TempDir)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Speech
$root=Join-Path (Split-Path $PSScriptRoot) 'Qwen pour Claude\freefall-hub'
[void][IO.Directory]::CreateDirectory($TempDir)
$tts=[System.Speech.Synthesis.SpeechSynthesizer]::new()
$voice=$tts.GetInstalledVoices()|Where-Object {$_.VoiceInfo.Culture.Name -eq 'fr-FR'}|Select-Object -First 1
if (!$voice) { throw 'Synthèse française absente' }
$tts.SelectVoice($voice.VoiceInfo.Name)
try {
    $phrases=@('Ouvre la calculatrice','Monte le son','Baisse le volume','Affiche le suivi','Ouvre les agents','Ouvre le bloc-notes','Lance Visual Studio Code','Agrandis la fenêtre','Page suivante')
    foreach ($phrase in $phrases) {
        $wave=Join-Path $TempDir ([guid]::NewGuid().ToString()+'.wav')
        try {
            $tts.SetOutputToWaveFile($wave)
            $tts.Speak($phrase)
            $tts.SetOutputToNull()
            $r=(& (Join-Path $root 'dictate.ps1') -Wave $wave)|ConvertFrom-Json
            if ($r.transcript -ne $phrase) {throw "Échec de reconnaissance de $phrase ($($r.transcript))"}
            [PSCustomObject]@{phrase=$phrase;transcript=$r.transcript;confidence=$r.confidence;error=$r.error}
        } finally {Remove-Item -LiteralPath $wave -ErrorAction SilentlyContinue}
    }
} finally {$tts.Dispose()}
