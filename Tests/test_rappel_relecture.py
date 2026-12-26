"""Rappel de relecture après un résumé (rappel-relecture.ps1), sans modèle ni serveur. python -B Tests/test_rappel_relecture.py"""
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

HUB = Path(__file__).resolve().parents[1] / "Qwen pour Claude"
SCRIPT = HUB / "rappel-relecture.ps1"
RESUME = '{"type":"user"}\n{"type":"system","subtype":"compact_boundary"}\n'


class Rappel(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="rappel é ")
        self.addCleanup(temp.cleanup)
        self.dossier = Path(temp.name)

    def lancer(self, source, journal=None, brut=None):
        evt = {"source": source}
        if journal is not None:
            f = self.dossier / "discussion.jsonl"
            f.write_text(journal, encoding="utf-8")
            evt["transcript_path"] = str(f)
        r = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(SCRIPT)],
                           input=(brut or json.dumps(evt, ensure_ascii=False)).encode("utf-8"), capture_output=True, timeout=60)
        self.assertEqual((r.returncode, r.stderr), (0, b""))
        return r.stdout.decode("utf-8")

    def test_apres_un_resume(self):
        self.assertIn("call Read on it again", self.lancer("compact"))

    def test_reprise_d_une_discussion_resumee(self):
        texte = self.lancer("resume", RESUME)
        self.assertIn("call Read on it again", texte)
        # Claude Code ignore un texte identique au rappel précédent
        self.assertNotEqual(texte, self.lancer("compact"))
        self.assertRegex(texte, r"resumed on \d{4}-\d\d-\d\d \d\d:\d\d:\d\d")

    def test_silence_quand_rien_n_est_oublie(self):
        self.assertEqual(self.lancer("resume", '{"type":"user"}\n'), "")
        self.assertEqual(self.lancer("startup", RESUME), "")

    def test_marqueur_seulement_cite_dans_un_message(self):
        cite = json.dumps({"type": "user", "message": '"subtype":"compact_boundary"'}) + "\n"
        self.assertEqual(self.lancer("resume", cite), "")

    def test_entree_abimee_sans_erreur(self):
        self.assertEqual(self.lancer("resume"), "")
        self.assertEqual(self.lancer("", brut="{abc"), "")

    def test_branche_dans_le_lanceur(self):
        lanceur = (HUB / "qwen-claude.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'rappel-relecture.ps1'", lanceur)
        self.assertIn("matcher = 'compact|resume'", lanceur)


if __name__ == "__main__":
    unittest.main()
