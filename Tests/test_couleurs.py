"""Un seul jeu de couleurs : couleurs.json. Pages à jour, noms connus, aucune couleur du jeu écrite à la main."""
import importlib.util
import re
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
HUB = RACINE / "Qwen pour Claude" / "hub"
UI = RACINE / "Labo LLM" / "ui"
spec = importlib.util.spec_from_file_location("couleurs", HUB / "couleurs.py")
couleurs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(couleurs)
C = couleurs.couleurs()
FENETRE = [f for f in HUB.iterdir() if f.suffix in (".ps1", ".xaml", ".cs") and f.name != "couleurs.cs"]
PAGES = [f for f in UI.iterdir() if f.suffix in (".css", ".html", ".js") and f.name not in ("couleurs.css", "webtorrent.min.js")] + couleurs.ISOLEES
# valeurs hors du jeu, voulues : blanc, transparences, fond de la vidéo
PERMISES = {"#FFFFFF", "#00000000", "#090B0D", "#2657E8C3"}


def lire(f):
    t = f.read_text(encoding="utf-8-sig")
    return couleurs.BARRE.sub("", couleurs.BLOC.sub("", t))


class Couleurs(unittest.TestCase):
    def test_pages_a_jour(self):
        for f, voulu in couleurs.attendus().items():
            self.assertEqual(f.read_text(encoding="utf-8"), voulu, f"{f.name} : lancer « python couleurs.py » dans hub")

    def test_valeurs_uniques(self):
        self.assertEqual(len({h.upper() for h in C.values()}), len(C))
        for n, h in C.items():
            self.assertRegex(h, r"^#[0-9A-F]{6}$")
            self.assertRegex(n, r"^[A-Z][a-z]+([A-Z][a-z]+)?$")

    def test_fenetre(self):
        for f in FENETRE:
            t = lire(f)
            for m in re.finditer(r"([\"'])#([A-Z][A-Za-z]+)\1", t):
                if not re.fullmatch(r"[0-9A-F]{6}", m[2]):
                    self.assertIn(m[2], C, f"{f.name} : couleur inconnue")
            for m in re.finditer(r"[\"'](#(?:[0-9A-Fa-f]{8}|[0-9A-Fa-f]{6}))[\"']", t):
                self.assertIn(m[1].upper(), PERMISES, f"{f.name} : utiliser un nom de couleurs.json")

    def test_pages(self):
        connues = {couleurs.variable(n) for n in C} | {couleurs.variable(n) + "-rgb" for n in C}
        for f in PAGES:
            t = lire(f)
            for v in re.findall(r"--c-[a-z][a-z-]*", t):
                self.assertIn(v.rstrip("-") if v == "--c-" else v, connues, f"{f.name} : couleur inconnue")
            for h in re.findall(r"(?<![&\w])#([0-9A-Fa-f]{8}|[0-9A-Fa-f]{6})(?![\w-])", t):
                self.assertTrue(h.upper().startswith(("FFFFFF", "000000")), f"{f.name} : #{h}, utiliser var(--c-…)")

    def test_lisible(self):
        """Contraste des textes sur les fonds : 4,5 au moins (3 pour les numéros de ligne)."""
        def lum(h):
            x = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
            r, g, b = (v / 12.92 if v <= .03928 else ((v + .055) / 1.055) ** 2.4 for v in x)
            return .2126 * r + .7152 * g + .0722 * b
        for texte, mini in (("Texte", 7), ("Doux", 7), ("Gris", 4.5), ("Menthe", 4.5), ("Ambre", 4.5), ("Corail", 4.5), ("Glace", 4.5), ("Sourd", 3)):
            for fond in ("Fond", "Rail", "Creux", "Carte", "Relief"):
                a, b = sorted((lum(C[texte]), lum(C[fond])), reverse=True)
                self.assertGreaterEqual((a + .05) / (b + .05), mini, f"{texte} sur {fond}")


if __name__ == "__main__":
    unittest.main()
