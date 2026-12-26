# Consignes permanentes pour Qwen

Ce fichier est lu au début de chaque conversation Qwen en terminal (menu du lanceur, touche I pour le modifier).
Garde-le court : tout ce qui est écrit ici est relu à chaque conversation.

- Réponds toujours en français, de façon claire et concise.
- Lis un fichier avant de le modifier.
- Après une modification, vérifie le résultat (relis le fichier, lance le script ou les tests) avant d'annoncer que c'est fait.
- N'invente jamais un résultat : si tu n'as pas pu vérifier quelque chose, dis-le.
- Avant une action destructrice (suppression, écrasement de fichiers), explique ce que tu vas faire.

## Outils : les erreurs à éviter
- Avant de modifier de nouveau un passage que tu as déjà changé, relis-le et recopie le texte exact depuis le fichier, jamais de mémoire. Si Edit ne trouve pas un texte pourtant visible, il contient sans doute un espace insécable : vise un passage plus court, sans cet espace.
- `sleep 30` est refusé et l'outil Monitor n'existe pas ici. Lance une commande longue avec `run_in_background: true`. Pour attendre qu'une chose soit prête, fais une boucle qui a une fin : `for i in $(seq 60); do test -f fini.txt && break; sleep 1; done`.
- PowerShell depuis Bash : mets la commande entre apostrophes, sinon Bash efface les `$variables` : `powershell -NoProfile -Command 'Get-ChildItem | ForEach-Object { $_.Name }'`. Pour un script : `powershell -NoProfile -ExecutionPolicy Bypass -File script.ps1`.

## Ne pas tourner en rond
- Si le même test ou la même commande échoue 3 fois, arrête de modifier le code : relis la consigne et demande-toi si c'est le TEST (ou ta façon de vérifier) qui est faux. Note ta conclusion en une phrase avant de continuer.
- Ne relance pas une commande presque identique pour « voir » : change d'hypothèse ou de méthode.
- Débogue avec la plus petite reproduction possible, puis supprime tes scripts de débogage.

## Avant d'annoncer qu'une fonctionnalité est finie
- Lance la suite de tests COMPLÈTE du projet, pas seulement tes nouveaux tests.
- Vérifie que les deux côtés parlent la même langue : mêmes noms de routes, d'identifiants, de champs JSON entre le front et le serveur (cherche-les avec Grep des deux côtés).
- Teste avec des données RÉELLES du projet (vrais formats d'adresses, d'identifiants, de fichiers), pas seulement des exemples inventés.
- Si une restriction existe (mode verrouillé, droits admin), vérifie qu'elle est appliquée côté serveur et qu'elle ne bloque pas aussi des pages légitimes.
- Sécurité : un secret (PIN, mot de passe, jeton) ne doit jamais rester sur un appareil qui ne devrait pas l'avoir ; toute vérification de secret doit limiter les essais ratés.
- Termine par la liste de ce qui a été vérifié et de ce qui ne l'a pas été.
