# Assistant vocal local

La voix utilise le serveur du Hub sur 127.0.0.1:8080 et un micro dans une fenêtre Edge locale. L’application Web écoute uniquement sur 127.0.0.1:17843. Aucun modèle n’est inclus dans Git. La fermeture de la voix laisse le serveur du Hub disponible. « Pause » libère Whisper. « Parler » le recharge. Le premier usage demande une autorisation du micro.

## Installation sur Windows x64

Lancez **Installer Hub IA.exe** et choisissez un modèle de conversation compatible. Pendant l’installation complète, le Hub télécharge Python 3.13 embarqué, les bibliothèques, Whisper large-v3-turbo Q5, Supertonic 3 et ses dix timbres. Le moteur Whisper utilise CUDA sur les configurations NVIDIA détectées par le Hub et le processeur sur les autres. Prévoyez environ 4 Go libres pour la voix pendant l’installation, en plus du modèle de conversation et du Hub.

Les versions et empreintes SHA-256 sont dans versions.json. Les fichiers sont installés dans Données\AssistantVocal\runtime. Le programme vérifie la synthèse française et la transcription sans ouvrir le micro. En cas de coupure, relancez l’installation dans le même dossier. Les journaux sont dans Données\AssistantVocal. La commande « Ajouter » reste réservée aux logiciels et modèles de conversation.

Après l’installation, ouvrez « Assistant vocal » et autorisez le micro au premier usage. La voix fonctionne localement. Un modèle de conversation est nécessaire pour répondre. Le mode « aucun modèle » permet de l’ajouter plus tard.

Les installations manuelles précédentes restent utilisables. La variable HUB_MODELES_VOIX permet de choisir un autre dossier contenant supertonic3 et whisper.
