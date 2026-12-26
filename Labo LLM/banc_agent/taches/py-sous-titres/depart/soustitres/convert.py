"""Conversion de sous-titres SRT en WebVTT (pour le lecteur web de VIDEOTHEQUE).
Premiere version rapide : ne gere que les fichiers SRT "propres". Voir SPEC.md pour le comportement attendu."""
import sys


def convertir(octets, decalage_ms=0):
    """Convertit le contenu d'un fichier SRT (bytes) en texte WebVTT. Renvoie (vtt, avertissements)."""
    texte = octets.decode("utf-8")
    blocs = texte.strip().split("\n\n")
    sortie = ["WEBVTT", ""]
    for bloc in blocs:
        lignes = bloc.split("\n")
        temps = lignes[1].replace(",", ".")
        sortie.append(temps)
        sortie.extend(lignes[2:])
        sortie.append("")
    return "\n".join(sortie), []


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    src, dst = argv[0], argv[1]
    with open(src, "rb") as f:
        vtt, _ = convertir(f.read())
    with open(dst, "w", encoding="utf-8") as f:
        f.write(vtt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
