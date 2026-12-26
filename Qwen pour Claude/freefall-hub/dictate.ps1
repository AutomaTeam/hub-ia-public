param([switch]$Probe,[switch]$CheckMic,[string]$Wave,[switch]$Diagnostic)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$engine = $null
try {
    Add-Type -AssemblyName System.Speech
    $fr = [System.Speech.Recognition.SpeechRecognitionEngine]::InstalledRecognizers() |
        Where-Object { $_.Culture.TwoLetterISOLanguageName -eq 'fr' } | Select-Object -First 1
    if (!$fr) { throw 'fr' }
    $engine = [System.Speech.Recognition.SpeechRecognitionEngine]::new($fr)
    $phrases = [IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'voice-fr.txt'))
    $builder = [System.Speech.Recognition.GrammarBuilder]::new()
    $builder.Culture = $fr.Culture
    $builder.Append([System.Speech.Recognition.Choices]::new($phrases))
    $commands = [System.Speech.Recognition.Grammar]::new($builder)
    $commands.Name = 'Freefall'
    $commands.Priority = 3
    $engine.LoadGrammar($commands)
    $engine.LoadGrammar([System.Speech.Recognition.DictationGrammar]::new())
    if ($Probe) { $result = @{engine=$fr.Culture.Name; commands=$phrases.Count} }
    elseif ($CheckMic) {
        $engine.SetInputToDefaultAudioDevice()
        $result = @{input=$true;engine=$fr.Culture.Name}
    } else {
        if ($Wave) { $engine.SetInputToWaveFile($Wave) }
        else {
            try { $engine.SetInputToDefaultAudioDevice() }
            catch { throw 'NoInput' }
        }
        $duration = if ($Diagnostic) { 10 } else { 7 }
        $speech = $engine.Recognize([TimeSpan]::FromSeconds($duration))
        $result = if ($speech -and $speech.Text) { @{transcript=$speech.Text; confidence=$speech.Confidence} }
                  else { @{error="Aucune phrase reconnue. Vérifie ton micro et réessaie."} }
        if ($Diagnostic) {
            $result = @{expected=($speech.Text -eq 'Ouvre les agents');recognized=[bool]$speech.Text;confidence=[double]$speech.Confidence}
        }
    }
} catch {
    if ($CheckMic -or $_.Exception.Message -eq 'NoInput') {
        $result = @{noInput=$true;error="Aucune entrée audio accessible. Branche un micro et vérifie le périphérique par défaut dans les paramètres de son."}
    } else {
        $result = @{error="Dictée indisponible. Vérifie le module de reconnaissance vocale français de Windows."}
    }
} finally {
    if ($engine) { $engine.Dispose() }
}
Write-Output ($result | ConvertTo-Json -Compress)

