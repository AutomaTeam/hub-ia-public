# Rappel de relecture des sessions Qwen (hook SessionStart de Claude Code, branche par qwen-claude.ps1).
#
# Pourquoi : quand Claude Code resume une longue conversation, il oublie quels fichiers ont ete lus et refuse ensuite de
# les modifier ("File has not been read yet"), alors que Qwen croit encore les connaitre : 19 modifications refusees dans
# les vrais projets en 12/2026, souvent plusieurs d'affilee. Le texte ecrit ici est ajoute a la conversation.
# Mesure 23/12/2026 (Claude Code 2.1.355) :
#   - juste apres un resume (source "compact") : tous les fichiers sont oublies ;
#   - reprise d'une conversation deja resumee (source "resume") : une partie est oubliee ;
#   - reprise d'une conversation jamais resumee : rien n'est oublie, donc pas de rappel (il ferait relire pour rien).
# Claude Code ignore un texte identique au dernier rappel recu : celui de la reprise porte donc la date et l'heure.
# Ce script ne bloque jamais rien : en cas d'erreur il se tait.
$Consigne = 'so files read earlier may no longer count as read, and an Edit would be refused. ' +
    'Before the first Edit or Write of each existing file, call Read on it again and copy old_string exactly from that new output.'

function Test-ConversationResumee([string]$journal) {
    if (-not $journal -or -not [IO.File]::Exists($journal)) { return $false }
    # Claude Code peut encore ecrire dans ce fichier : lecture partagee, ligne par ligne (il peut peser des dizaines de Mo)
    $flux = New-Object IO.FileStream($journal, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sr = New-Object IO.StreamReader($flux, [Text.Encoding]::UTF8)
    try {
        while ($null -ne ($l = $sr.ReadLine())) { if ($l.Contains('"subtype":"compact_boundary"')) { return $true } }
    } finally { $sr.Dispose() }
    return $false
}

try {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
    $evt = [Console]::In.ReadToEnd() | ConvertFrom-Json
    if ($evt.source -eq 'compact') {
        [Console]::Out.Write("Reminder: this conversation has just been summarized, $Consigne")
    } elseif ($evt.source -eq 'resume' -and (Test-ConversationResumee ([string]$evt.transcript_path))) {
        [Console]::Out.Write("Reminder: this conversation, summarized earlier, was resumed on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Consigne")
    }
} catch { }
exit 0
