# GODOT-256K

Le benchmark fonctionne sous Windows avec Python 3.10+, Godot 4.7.2 et llama.cpp. Il utilise un serveur d’inférence privé sur la boucle locale et crée le corrigé, les mesures et les journaux dans un nouveau dossier de campagne. La campagne tourne en dehors de la file des conversations du Hub.

## Sources publiques

Dans PowerShell, créer un dossier de données de travail avec les trois archives suivantes extraites. Garder les noms des dossiers produits par les archives. Chaque dossier porte le nom du projet et le commit complet.

| Répertoire extrait | Révision |
| --- | --- |
| godot-ed1daf0bf001b61586d9930840f2f1394092c079 | [Moteur Godot 4.7.2](https://github.com/godotengine/godot/archive/ed1daf0bf001b61586d9930840f2f1394092c079.tar.gz) |
| godot-docs-9adca4c1c72917bfe1b7be3108abed5ce26696a6 | [Documentation 4.7](https://github.com/godotengine/godot-docs/archive/9adca4c1c72917bfe1b7be3108abed5ce26696a6.tar.gz) |
| godot-demo-projects-6ad6167e0577fe3622c18546138f456b107ce93c | [Démos 4.7](https://github.com/godotengine/godot-demo-projects/archive/6ad6167e0577fe3622c18546138f456b107ce93c.tar.gz) |

La campagne de référence utilise llama.cpp b13171 (88405c1af) et Qwen3.5-2B Q4_K_M d’Unsloth, révision f6d5376be1edb4d416d56da11e5397a961aca8ae. Le SHA-256 du GGUF est aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223. [Fiche du modèle](https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/tree/f6d5376be1edb4d416d56da11e5397a961aca8ae)

## Exécution

Depuis le dossier « Labo LLM », adapter les chemins dans cette commande.

    python -m labo.godot_256k --sources "C:\bench\sources" --godot "C:\Godot\Godot_v4.7.2-stable_win64_console.exe" --llama "C:\llama.cpp\llama-server.exe" --model "C:\bench\Qwen3.5-2B-Q4_K_M.gguf" --output "C:\bench\campagne-01" --repeat 3

Le dossier de sortie doit être neuf. L’option --cases T01,T05 lance uniquement les deux configurations indiquées. Pour le tableau de bord, passer le dossier de campagne puis le dossier où écrire le rapport HTML, le CSV et la synthèse JSON.

    python -m labo.godot_report "C:\bench\campagne-01" "C:\bench\rapport-01"

Ajouter --publish pour afficher cette synthèse dans « Résultats > Godot 4.7.2 » sur le PC. Le tableau HTML autonome s’ouvre aussi directement depuis son dossier.

## Voir le cache dans une conversation du Hub

Envoie un premier message à Qwen local, puis relance-le dans le même fil. Après chaque réponse, la ligne « Cache » affiche le nombre de jetons repris et le nombre de jetons lus pour ce tour. Les chiffres proviennent du serveur local. Un tour avec des appels d’outils peut totaliser plusieurs appels au modèle.

Sur le serveur Qwen du Hub configuré à 256K, le premier message de contrôle a lu 9 640 jetons et en a repris 13. Le suivi dans le même fil a repris 9 938 jetons et en a lu 64. Qwen a correctement retrouvé le code donné dans le premier message. Les réponses ont pris 30,30 s puis 1,99 s, génération comprise.

## Délégation locale

Le relevé du journal de la campagne peut être confié à un petit modèle local. Le contrôle compare les quatre valeurs extraites avec le journal. En cas d’échec, le routeur essaie le prochain niveau local configuré, puis emploie la lecture déterministe si aucun modèle ne passe le contrôle. Ajouter des options --tier pour les niveaux L2 à L4 disponibles.

    python -m labo.godot_delegate --llama "C:\llama.cpp\llama-server.exe" --journal-godot "C:\bench\campagne-01\godot-fixtures.log" --output "C:\bench\audit-01" --tier "L1=C:\bench\Qwen3-0.6B-Q4_K_M.gguf"

## Protocole et limites

- Le tokenizer natif produit les listes de jetons envoyées à llama.cpp. La fenêtre est vérifiée dans le GGUF et dans /props. Le banc contrôle ensuite le nombre de jetons traité par le serveur et son indicateur de troncature. Toute campagne demande une fenêtre effective de 262 144, y compris les configurations qui utilisent une partie de cette fenêtre.
- Les budgets d’entrée sont de 7 168, 30 720, 61 440, 122 880 puis 250 000 jetons. Les références du corpus sont réparties en trois sections. Les fichiers sources sont échantillonnés selon un ordre déterministe et leurs extraits figurent au manifeste.
- Les 100 exercices à choix multiple comportent 20 recherches, 20 dépendances, 20 défauts synthétiques, 15 questions d’architecture, 10 optimisations, 10 choix de correctif et 5 analyses de chaînes de dépendances. Les trente cas synthétiques passent par une instance Godot headless dans un projet de test séparé. Pour les correctifs, le corrigé exécute les quatre propositions et exige une seule correspondance à la spécification.
- T01 à T08 repartent d’un cache KV froid. T09 et T10 mesurent deux passages à chaud et imposent un passage à froid lors de la deuxième répétition. Le journal enregistre la phase effectivement constatée, selon le nombre de jetons KV réutilisés. Le chargement du modèle est mesuré séparément.
- Les agents du banc sont des tâches L0. Ils mutualisent le corpus, construisent des compteurs d’index par spécialité et transmettent ces informations à l’inférence. Le cache de préparation est versionné par dossier de références et modèle. L’anticipation prépare le prochain essai T10 et charge son coût au temps total de cet essai. Les passages T08 à T10 gardent le même prompt pour isoler l’effet du cache.
- Les mesures système distinguent la RAM physique, l’engagement mémoire et l’usage du fichier d’échange. Les relevés du fichier d’échange arrivent toutes les quinze secondes. Les pics dépendent de l’échantillonnage. Le moteur met en attente les tâches secondaires sous 20 % de RAM disponible et arrête le banc sous 15 %, avec des seuils de VRAM et d’espace disque. Le banc cède les ressources quand les ports de conversation ou de test standard prennent la priorité.
- GODOT-256K mesure principalement les latences et le rappel de références. Les scores de correctifs portent sur le choix du fragment prévalidé. Le Hub utilise le modèle Qwen sélectionné pour les conversations. La cascade de délégation s’exécute avec la commande de relevé du Labo.

Les résultats bruts incluent les prompts sous forme d’empreintes, les réponses et le détail des scores, le journal llama.cpp, la progression, les états d’agents, les mesures échantillonnées et le manifeste.

## Campagne de référence du 14 décembre 2026

Qwen3.5‑2B sur RTX 3060 Ti a terminé les 30 essais de la matrice. Chaque passage en 256K a traité 250 000 jetons avec une réserve de sortie de 12 144. Compteurs de campagne à zéro pour les erreurs et les troncatures.

| Mesure | Résultat |
| --- | ---: |
| T05 à froid, sans agent, temps médian | 100,29 s |
| T09 à froid, temps total | 101,00 s |
| T09 à chaud, temps médian | 7,13 s |
| Réduction du temps de T09 à prompt identique | 92,94 % |
| Jetons réutilisés par T09 à chaud | 249 996 |
| T10 à chaud avec anticipation, temps médian | 7,14 s |
| Meilleure précision de la matrice (T02) | 36 / 100 |
| Précision en 256K, sans agent / avec agents | 27 / 100 à 33 / 100 |
| Réserve minimale de RAM | 88,6 % |
| Pic de VRAM système | 4,63 Gio |

Le gain principal vient du cache KV. Les médianes de T09 et T10 à chaud diffèrent de 0,01 s. Le cache de préparation ramène cette étape à 1,74 ms en médiane sur ses deux accès réussis, pour un gain de 94,6 % face à T08. La précision maximale reste sous l’objectif de 90 / 100.

La délégation L1 avec Qwen3‑0,6B a restitué quatre valeurs vérifiées dans le journal Godot. Le contrôle de pression a mesuré des paliers réels jusqu’à 384 Mio et leur libération. Les tests simulent séparément l’approche du seuil de pause et le franchissement du seuil d’arrêt. Les 50 tests Python ont réussi, y compris les validations Docker. Le test JavaScript du Labo a validé 24 réponses et contre-exemples.

Un essai distinct avec Qwen3.5‑9B Q4_K_M a obtenu 87 / 100 en 94,61 s sur T02 et ses 30 720 jetons d’entrée. L’empreinte du prompt est identique à celle du 2B, qui a obtenu 36 / 100 en 7,48 s médianes sur T02.
