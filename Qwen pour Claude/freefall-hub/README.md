# Freefall dans le Hub IA

Ouvre **Freefall** avec **Ctrl+9**, par la recherche du Hub ou par son icône près de l’horloge. Si le Hub était déjà ouvert pendant l’installation, enregistre tes travaux puis clique sur **Quitter le hub** dans le menu de cette icône et relance **Hub IA**.

## Première commande

1. Écris « Ouvre le Bloc-notes » ou clique sur **Dicter** et prononce la phrase. La dictée française de Windows s’arrête après une phrase. Tu peux modifier le texte.
2. Appuie sur **Entrée** ou sur **Préparer**. Vérifie l’action et sa destination.
3. Clique sur **Exécuter** pour confirmer une seule fois. **Échap** annule la dictée ou l’aperçu. Une modification de la cible ou de la phrase invalide l’aperçu. Il expire au bout de 45 secondes.
4. Pour écrire, ouvre un document vide du Bloc-notes et place le curseur dedans. Dans Freefall, clique sur **Actualiser**, sélectionne cette fenêtre puis dicte « Écris bonjour ». Vérifie la sélection dans le document avant de confirmer, car le texte sélectionné peut être remplacé. Pendant la frappe, maintenir Échap interrompt la suite de la saisie.

## Commandes directes

| Usage | Exemples |
| --- | --- |
| Hub IA | Ouvre les agents · Affiche le suivi · Ouvre les projets · Affiche le serveur Qwen |
| Applications | Lance VS Code · Ouvre Chrome · Ouvre Edge · Calculatrice · Ouvre l’Explorateur |
| Médias Windows | Monte le son · Baisse le son · Lecture pause · Piste suivante |
| Fenêtres | Agrandis Chrome · Réduis le Bloc-notes · Restaure la fenêtre · Mets au premier plan |
| Navigation | Descends d’une page · Onglet suivant · Recherche · Va au début |
| Bloc-notes | Écris Préparer la prochaine scène |

Pour la navigation, sélectionne un navigateur compatible, l’Explorateur ou le Bloc-notes. Le comportement des raccourcis dépend du champ actif. Si tu nommes une application et que plusieurs fenêtres correspondent, Freefall demande une sélection explicite. Les fenêtres VS Code, Godot et Blender reconnues acceptent les actions de gestion de fenêtre uniquement.

## Mode GPU max

Dans Freefall, coche **GPU max** puis prépare une phrase écrite ou dictée. La comparaison des variantes de commandes, dont les petites fautes de frappe, se fait en parallèle sur la carte graphique via OpenCL. L’aperçu indique le moteur qui a réellement servi. La dictée française de Windows et la saisie de texte dans le Bloc-notes restent sur CPU.

Le mode CPU direct est sélectionné au démarrage. Sur NVIDIA, le Hub lit la VRAM disponible directement dans le champ `memory.free` du pilote. La mémoire réservée par le pilote est ainsi exclue. La même mesure est affichée dans Freefall, dans Agents et dans l’infobulle de la carte graphique du serveur. Si cette mesure manque ou date de plus de huit secondes, Freefall reste sur CPU.

Le GPU est libéré avant la confirmation. Le Hub revient au CPU en cas de génération Qwen, de test du Labo, de GPU chargé ou chaud, ou s’il reste moins de 192 Mio de VRAM. Le mode GPU ne réserve aucun pourcentage de la carte. Pour les formulations exactes, le CPU direct est généralement plus rapide, car il évite le démarrage du pilote. Tu peux activer le mode GPU pour la session en cours.

La dictée combine le vocabulaire de 46 commandes et la dictée libre. Si aucune entrée audio n’est accessible, utilise le bouton **Paramètres du son** pour vérifier le micro par défaut puis relance **Dicter**.

## Ressources et confidentialité

Par défaut, les commandes directes passent par un processus Python temporaire sur CPU. Le Hub ne lance aucun agent Freefall permanent. Il ne capture pas l’écran et n’enregistre pas ta voix dans un fichier. Les titres des fenêtres compatibles restent dans le module local. Le champ conserve la dernière commande tant que le Hub reste ouvert. Évite les secrets.

**Interpréter avec Qwen** propose une action existante quand une formulation libre échappe au dictionnaire. Seule la phrase accompagne les instructions de classement envoyées au serveur local. La cible et le texte à saisir ne peuvent pas être générés par Qwen. L’assistance est bloquée pendant une discussion ouverte ou si le serveur est occupé. Une inférence explicite utilise le modèle et peut modifier son cache. **Préparer** fonctionne sans serveur.

## Origine et limites

Cette intégration utilise 19 fichiers Python du [projet Freefall 0.3.0](https://github.com/walidboulanouar/freefall/tree/67d375713405aab12cea4bc5eadab121d822af71/src/freefall), conservés dans le dossier freefall avec leur licence MIT. Le Hub utilise le parseur, le filtre de sécurité, le planificateur d’événements et le moteur de saisie Windows de Freefall. Le dictionnaire français, la dictée Windows, les commandes multimédias et la validation de la cible sont propres au Hub.

Ce mode sélectionne une action à la fois. Il ne pilote pas la souris, ne lit pas l’écran, ne lance pas de commande de terminal et ne réalise pas de séquence autonome. Windows peut refuser la mise au premier plan, en particulier pour une application ouverte en administrateur.

Prérequis locaux — Windows, Python 3.11 ou supérieur et, pour la voix, le moteur de reconnaissance vocale français de Windows. La saisie au clavier reste disponible sans micro.
