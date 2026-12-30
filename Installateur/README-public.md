# Hub IA

**[Télécharger Hub IA pour Windows x64 (.exe)](https://github.com/AutomaTeam/hub-ia-public/releases/download/v2026.12.28.1/Installer.Hub.IA.exe)**

Téléchargement direct sans compte GitHub · [Notes de version](https://github.com/AutomaTeam/hub-ia-public/releases/latest) · [Empreinte SHA-256](https://github.com/AutomaTeam/hub-ia-public/releases/download/v2026.12.28.1/SHA256.txt)

Une IA qui travaille sur ton PC, dans tes dossiers. Le Hub fait tourner un modèle local (Qwen, Gemma…) avec
[llama.cpp](https://github.com/ggml-org/llama.cpp) et le branche sur Claude Code : il lit, modifie et teste tes fichiers, avec ton accord.
Le modèle tourne chez toi, sans abonnement. Interface en français, pour Windows 10 et 11.

## Installer

1. Télécharge **Installer.Hub.IA.exe** avec le lien ci-dessus. L’exécutable n’est pas signé. Tu peux comparer son empreinte avec le fichier SHA256.txt de la même version.
2. Lance l’installateur avec une connexion Internet et choisis un modèle de conversation adapté à ton PC.
3. Laisse l’installateur préparer Whisper et les dix timbres de Supertonic 3. Prévois environ 4 Go libres pour la voix en plus du Hub et du modèle choisi.
4. Ouvre **Assistant vocal**, puis clique sur **Parler** et autorise le microphone. La conversation vocale fonctionne ensuite en local.

Blender, Godot, Unity, Node.js, Docker et Tailscale sont au choix. Une carte graphique NVIDIA de 8 Go ou plus est conseillée. Les cartes AMD et Intel
sont prises en charge mais n'ont pas encore été essayées. Sans carte graphique, cela marche aussi, lentement.

## Mise à jour sans compte GitHub

Dans **Réglages → Le Hub**, cliquez sur **Mettre à jour le Hub**. Si une version plus récente existe, le Hub télécharge l’archive du programme, vérifie son empreinte SHA-256 et remplace les fichiers modifiés. Les modèles, la voix déjà installée, les discussions et les réglages restent en place. La sauvegarde des fichiers remplacés se trouve dans `Données\Sauvegardes-Hub`. Quittez puis relancez le Hub quand vous avez terminé vos conversations.

**Version antérieure à 2026.12.28.1** — Lancez une seule fois [le nouvel installateur](https://github.com/AutomaTeam/hub-ia-public/releases/download/v2026.12.28.1/Installer.Hub.IA.exe), sélectionnez le dossier du Hub existant et cliquez sur **Mettre à jour le Hub uniquement**. Les mises à jour suivantes se font directement dans le Hub. Si vous voulez installer la voix pour la première fois, utilisez l’installation complète.

## Voir comment ça marche

[Bande-annonce, 29 s](Installateur/tuto/bande-annonce.mp4), à regarder aussi sur [automateam.fr](https://automateam.fr/projets/hub-ia/).

[Tuto vidéo, 1 min 26](Qwen%20pour%20Claude/hub/tuto.mp4). Il est aussi proposé à l'ouverture du Hub, puis dans les Réglages.

## Bon à savoir

- Un petit modèle peut se tromper ou inventer : commence par une demande courte et vérifie le résultat.
- Par défaut, l'IA demande ton accord avant chaque modification de fichier ou commande.
- Joins tes fichiers avec le bouton + ou un glisser-déposer : PDF (même scannés), Word, Excel, PowerPoint, images, archives, sons et vidéos. Ils sont lus
  sur ton PC ; ce qu'il faut pour les lire s'installe en un clic, au besoin.
- Après chaque réponse, le panneau « Modifications » montre les fichiers changés : ajouts en vert, retraits en rouge, aperçu des pages, et un bouton
  « Annuler » pour remettre un fichier comme avant. Ces versions restent sur ton PC. Le même panneau existe sur le téléphone.
- Mode d'emploi : [Installateur/lisez-moi-public.txt](Installateur/lisez-moi-public.txt).

## Dans ce dépôt

| Dossier | Contenu |
|---|---|
| `Qwen pour Claude` | le Hub (PowerShell et WPF) et ses scripts |
| `Labo LLM` | catalogue, tests et comparaison de modèles (Python) |
| `Installateur` | l'installateur, et la fabrication du tuto et de la bande-annonce |
| `Tests` | `python Tests/lancer.py`, ou `--tout` avec l'interface |
| `Sources Atelier Agent` | ancien programme compagnon (C#) |

Certains réglages et mesures viennent du PC sur lequel le Hub a été écrit. Trois tâches du banc d'essai (`pf-…`), tirées d'un projet
privé, ne sont pas incluses. Composants tiers, chacun avec sa licence :
[Freefall](Qwen%20pour%20Claude/freefall-hub/freefall/LICENSE) (MIT) et [WebView2](Qwen%20pour%20Claude/hub/WebView2/LICENSE.txt) (Microsoft).
La voix des vidéos est une voix de synthèse ([Qwen3-TTS](https://github.com/QwenLM/Qwen3-TTS), Apache 2.0) ; leur musique est calculée par `Installateur/tuto/son.py`.
