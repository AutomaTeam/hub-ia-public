param([string]$ImagePath)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
function Await-Result($operation, [Type]$type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
    $task.GetAwaiter().GetResult()
}
$fileType = [Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$streamType = [Windows.Storage.Streams.IRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
$decoderType = [Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$bitmapType = [Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$engineType = [Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
$resultType = [Windows.Media.Ocr.OcrResult,Windows.Foundation,ContentType=WindowsRuntime]
$engine = $engineType::TryCreateFromUserProfileLanguages()
if (!$engine) { throw 'Aucune langue OCR Windows disponible.' }
$file = Await-Result ($fileType::GetFileFromPathAsync($ImagePath)) $fileType
$stream = Await-Result ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) $streamType
$decoder = Await-Result ($decoderType::CreateAsync($stream)) $decoderType
$bitmap = Await-Result ($decoder.GetSoftwareBitmapAsync()) $bitmapType
$result = Await-Result ($engine.RecognizeAsync($bitmap)) $resultType
$result.Lines | ForEach-Object { $_.Text }
