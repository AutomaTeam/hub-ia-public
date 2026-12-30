# Extension facultative de llama.cpp. Les fichiers d'origine restent intacts.
function Get-VisionHub {
    if ($VersionMoteur -ne 13733 -or $Machine.backend -ne 'cuda' -or
        [IO.Path]::GetFileName($Model) -ne 'Qwen3.5-9B-Q4_K_M.gguf') { return }
    $base = Split-Path $Server -Parent
    $dll = Join-Path $PSScriptRoot 'mtmd.dll'
    $id = '5C47C0482DA812DFD7B62D048F30209FE74B66691D9DFBB312072CB1642EF139'
    try {
        if ((Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash -ne $id) { return }
        if ((Get-FileHash -LiteralPath "$base\mtmd.dll").Hash -ne 'D0F1FA78C062B914D5B92026945599C7DF358CF9FEE051D229F747AD8A14FAAE') { return }
        if ((Get-FileHash -LiteralPath "$base\llama-server-impl.dll").Hash -ne '06FA5FA7A7157487D676AB8FCA50E6B9212DA4A7F089146172452F9E867975DB') { return }
        return $id
    } catch { return }
}

function New-MoteurVisionHub([string]$id) {
    $base = Split-Path $Server -Parent
    $dst = Join-Path $AiDir ('vision-b13733-' + $id.Substring(0,12))
    # Appelé dans le verrou du serveur. Créer le répertoire puis le publier en une seule opération.
    if (!(Test-Path -LiteralPath $dst)) {
        $stage = $dst + '-' + [guid]::NewGuid().ToString('N')
        [void][IO.Directory]::CreateDirectory($stage)
        foreach ($f in Get-ChildItem -LiteralPath $base -File) {
            if ($f.Name -eq 'mtmd.dll' -or ($f.Extension -ne '.dll' -and $f.Name -ne 'llama-server.exe')) { continue }
            [void](New-Item -ItemType HardLink -Path (Join-Path $stage $f.Name) -Target $f.FullName -ErrorAction Stop)
        }
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mtmd.dll') -Destination $stage
        [IO.Directory]::Move($stage,$dst)
    }
    if ((Get-FileHash -LiteralPath "$dst\mtmd.dll").Hash -ne $id) { throw 'Module de vision invalide.' }
    return (Join-Path $dst 'llama-server.exe')
}
