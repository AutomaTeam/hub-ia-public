# Vision à la demande

Le Hub utilise le projecteur en RAM au repos. Sur Qwen3.5-9B-Q4_K_M avec le moteur Windows x64 CUDA b13733 testé, il transfère les tenseurs sur la carte à la première image. Une nouvelle image réarme le délai de trois secondes. À son expiration, le module détruit le contexte de calcul et libère les poids GPU. Les résultats restent en RAM. Qwen et son cache de conversation restent sur la carte.

La première image inclut le transfert. Les images rapprochées réutilisent les poids. Si la mémoire libre est insuffisante, le traitement reste sur CPU. Le Hub vérifie les empreintes des bibliothèques et conserve les fichiers officiels. Le sous-dossier vision-b13733-* utilise des liens physiques NTFS, sauf pour mtmd.dll. Une autre version de llama.cpp utilise le comportement standard du Hub.

## Recompiler

Utiliser Git, CMake, Visual Studio Build Tools 2022 avec C++ x64 et les bibliothèques officielles du moteur Windows CUDA. Depuis ce répertoire dans PowerShell, adapter le chemin du moteur.

    git clone --branch b13733 --depth 1 https://github.com/ggml-org/llama.cpp.git llama
    git -C llama rev-parse HEAD
    git -C llama apply --ignore-space-change ../vision.patch
    .\build.ps1 -Engine 'C:\chemin\llama.cpp' -Source .\llama -Out .\build
    Get-FileHash .\build\bin\Release\mtmd.dll

La révision source attendue est fa786e7e98e32a671afe3bdae7fefb98f21f2d8c. Vérifier la compatibilité des exports et tester le chargement, la série d’images et la restitution de mémoire avant de changer les empreintes de vision.ps1. Les licences du composant et des dépendances sont jointes dans LICENSE.txt.

## Mise à jour du Hub

Dans Réglages, choisir « Mettre à jour le Hub ». Le bouton contrôle la branche main du dépôt indiqué par le bouton GitHub. Git doit disposer d’un accès en lecture. La vérification est manuelle. Après confirmation, le Hub vérifie la révision, sauvegarde les fichiers remplacés dans Données/Sauvegardes-Hub et restaure les originaux si la copie échoue. Quitter entièrement puis rouvrir le Hub. Les modèles, discussions, préférences et moteurs sont séparés. Une copie de développement avec .git se met à jour avec Git.
