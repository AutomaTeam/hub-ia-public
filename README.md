# Hub IA

Une IA qui travaille sur ton PC, dans tes dossiers. Le Hub fait tourner un modèle local (Qwen, Gemma…) avec
[llama.cpp](https://github.com/ggml-org/llama.cpp) et le branche sur Claude Code : il lit, modifie et teste tes fichiers, avec ton accord.
Le modèle tourne chez toi, sans abonnement. Interface en français, pour Windows 10 et 11.

## Installer

1. Télécharge l'installateur dans la [dernière version](../../releases/latest).
2. Windows peut afficher « Windows a protégé votre ordinateur », car l'installateur n'est pas signé : « Informations complémentaires »,
   puis « Exécuter quand même ».
3. L'assistant regarde ton PC, conseille un modèle adapté et télécharge ce qui manque (compte 4 Go ou plus selon le modèle).

Blender, Godot, Unity, Node.js, Docker et Tailscale sont au choix. Une carte graphique NVIDIA de 8 Go ou plus est conseillée. Les cartes AMD et Intel
sont prises en charge mais n'ont pas encore été essayées. Sans carte graphique, cela marche aussi, lentement.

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
