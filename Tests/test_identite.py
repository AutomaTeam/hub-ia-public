"""Un seul signe pour le Hub : >_ dans la fenetre, sur le Bureau et au telephone. Les icones viennent de faire-icone.py."""
import importlib.util
import json
import struct
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("faire_icone", BASE / "Labo LLM/outils/faire-icone.py")
icone = importlib.util.module_from_spec(spec)
spec.loader.exec_module(icone)
faites = icone.icones()
for fichier, octets in faites.items():
    assert fichier.read_bytes() == octets, f"{fichier.name} : relancer Labo LLM/outils/faire-icone.py"
ico = (BASE / "Qwen pour Claude/qwen-lanceur.ico").read_bytes()
assert struct.unpack("<HHH", ico[:6]) == (0, 1, 7) and ico != (BASE / "Labo LLM/ui/icone.ico").read_bytes()
fond = json.loads((BASE / "Qwen pour Claude/hub/couleurs.json").read_text(encoding="utf-8"))["Fond"]
page = json.loads((BASE / "Labo LLM/ui/hub.webmanifest").read_text(encoding="utf-8"))
assert page["background_color"] == page["theme_color"] == fond, "le telephone n'a pas le fond du Hub"
zone = (BASE / "Qwen pour Claude/hub/zone-notification.ps1").read_text(encoding="utf-8-sig")
assert "DrawString" not in zone and "sur Q" not in zone, "l'ancien Q est encore pres de l'horloge"
print("OK : un seul signe, icones a jour.")
