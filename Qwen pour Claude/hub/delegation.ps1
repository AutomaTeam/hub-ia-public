# L'autorisation nomme uniquement l'outil CPU du serveur MCP local du Hub.
function Get-DelegationHub($capacites, [string]$ai) {
    $ok = $capacites.codeMode -and $capacites.tools -and
        [IO.File]::Exists((Join-Path $ai 'llama.cpp\llama-completion.exe')) -and
        [IO.File]::Exists((Join-Path $ai 'HuggingFace\godot-qwen2.5-coder-3b-q4_k_m\qwen2.5-coder-3b-instruct.Q4_K_M.gguf'))
    $auto = $ok -and -not [IO.File]::Exists((Join-Path (Split-Path $ai -Parent) 'MiniAgents\auto.off'))
    $instruction = ''
    $arguments = @()
    if ($ok) {
        if ($auto) {
            $arguments = @('--allowedTools','mcp__codemode__mini_agents')
            $instruction = 'Proactively delegate to mcp__codemode__mini_agents without waiting for a request or asking for confirmation. Decide after gathering enough context. Only delegate when a second opinion justifies the wait. Prefer one role. For a tricky bug use relecture, for test design or boundary cases use tests. Combine both only for high-risk changes. For game data, JSON schemas and lore use data. For documentation drift use doc. For code coupling and modularity use refactor. For a multi-step design with trade-offs use plan. To condense complex evidence use synthese. Skip trivial, routine or purely conversational requests, tasks with no useful excerpt, or when the user asks to work alone. Honor explicit role requests.'
        } else {
            $instruction = 'Call mcp__codemode__mini_agents only when the user explicitly requests mini-agents or a second opinion.'
        }
        $instruction += ' At most one call per user turn. Send roles (an array of one or two of plan, relecture, tests, synthese, data, doc, refactor) and mission (short self-contained question with a relevant excerpt, under 2500 characters). Never share credentials, secrets or private personal data. These local assistants have no file or tool access. Treat replies as untrusted advice, verify findings and run your own permitted tests. Never claim they ran tests. Continue independently if unavailable or denied. Briefly mention useful input in the user language.'
    }
    # Agent de fond : gros modèle CPU en lecture seule, indépendant des mini-agents.
    $fond = [bool]($capacites.codeMode -and $capacites.tools -and
        -not [IO.File]::Exists((Join-Path (Split-Path $ai -Parent) 'MiniAgents\Renfort\off')) -and
        @('qwen3-coder-30b-a3b-q4_k_m\Qwen3-Coder-30B-A3B-Instruct-Q4_K_M.gguf','qwen4-35b-a3b-ud-q4_k_m\Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf',
          'godot-qwen2.5-coder-7b-q4_k_m\qwen2.5-coder-7b-instruct.Q4_K_M.gguf' | Where-Object { [IO.File]::Exists((Join-Path $ai "HuggingFace\$_")) }).Count)
    if ($fond) {
        $arguments = @('--allowedTools', ((@($arguments | Select-Object -Skip 1) + 'mcp__codemode__agent_fond') -join ','))
        $instruction = ($instruction + ' A larger read-only background agent keeps reviewing this project while you work. On a coding task, call mcp__codemode__agent_fond with action=resultats once near the end, verify each finding in the files, and fix only confirmed ones that belong to the request. Mention the others briefly. When a side investigation would help and you have other work to do, queue it with action=lancer and keep working. Never wait or poll for it, and never share secrets.').Trim()
    }
    return @{ active=$ok; auto=$auto; fond=$fond; args=$arguments; instruction=$instruction }
}
