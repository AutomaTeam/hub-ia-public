import json
import subprocess
import tempfile
import unittest
from pathlib import Path

ICI = Path(__file__).resolve().parent
SCRIPT = ICI.parent / "rapport-sessions.ps1"


class Base(unittest.TestCase):
    def test_session_simple_en_texte(self):
        r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(SCRIPT),
                            "-Dossier", str(ICI / "donnees")], capture_output=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stderr.decode("cp850", "replace"))
        self.assertIn(b"Sessions : 1", r.stdout)


if __name__ == "__main__":
    unittest.main()
