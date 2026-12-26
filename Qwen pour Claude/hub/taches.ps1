# Commandes de qwen-claude.ps1 sans fenetre, fenetre de texte
# (charge par qwen-lanceur.ps1, dans son etendue : memes variables et fonctions)

# ---------- commandes de qwen-claude.ps1 sans fenetre (sortie lue a la fin) ----------
$script:Taches = @()
function Start-Cache([string]$psArgs, [scriptblock]$fin, [string]$annonce = '') {
    $sortie = Join-Path $env:TEMP ("hub-ia-{0}.txt" -f [guid]::NewGuid().ToString('N'))
    $pr = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass $psArgs" -WindowStyle Hidden -PassThru -RedirectStandardOutput $sortie
    $script:Taches += , @{ pr = $pr; sortie = $sortie; fin = $fin }
    if ($annonce) { Show-Toast $annonce 'Cyan' }
}
function Step-Taches {
    foreach ($t in @($script:Taches)) {
        if (-not $t.pr.HasExited) { continue }
        $script:Taches = @($script:Taches | Where-Object { $_ -ne $t })
        $txt = if (Test-Path $t.sortie) { (Get-Content $t.sortie -Encoding UTF8 | Where-Object { $_ -notmatch '^\s*$' -or $true }) -join "`n" } else { '' }
        Remove-Item $t.sortie -Force -ErrorAction SilentlyContinue
        try { & $t.fin $txt.TrimEnd() $t.pr.ExitCode } catch { Add-Content $JournalErreurs "$(Get-Date -Format s) tache : $($_.Exception.Message)" }
    }
}
function Show-Texte([string]$titre, [string]$texte) {
    $w = New-Object Windows.Window
    $w.Title = $titre; $w.Width = 820; $w.Height = 560; $w.Owner = $(if ($Win.IsVisible) { $Win } else { $null }); $w.WindowStartupLocation = $(if ($Win.IsVisible) { 'CenterOwner' } else { 'CenterScreen' })
    $w.Background = Get-Brosse '#0F1214'; if ($grand) { $w.Icon = $grand }
    $tb = New-Object Windows.Controls.TextBox
    $tb.Text = $texte; $tb.IsReadOnly = $true; $tb.FontFamily = 'Cascadia Mono, Consolas'; $tb.FontSize = 12.5; $tb.Background = Get-Brosse '#0C0F11'
    $tb.Foreground = Get-Brosse '#C6CED4'; $tb.BorderThickness = 0; $tb.Padding = '16,12'; $tb.VerticalScrollBarVisibility = 'Auto'; $tb.HorizontalScrollBarVisibility = 'Auto'
    $w.Content = $tb
    $w.Add_SourceInitialized({ param($s) $h = (New-Object Windows.Interop.WindowInteropHelper $s).Handle; $v = 1; [void][QwenUi.Natif]::DwmSetWindowAttribute($h, 20, [ref]$v, 4) })
    $w.Show()
}
