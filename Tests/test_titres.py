"""Titre proposé par le petit modèle : lecture de la discussion et nettoyage de la réponse. Aucun modèle n'est lancé."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RACINE / "Qwen pour Claude" / "code-mode"))
import titres

for brut, attendu in [("Bug de lancement des épisodes [end of text]", "Bug de lancement des épisodes"), ("Titre : « site de vélos ».\nautre", "Site de vélos"),
                      ("", ""), ("x" * 80, ""), ("un deux trois quatre cinq six sept huit neuf dix onze", ""), ("<|im_end|>", "")]:
    assert titres.nettoyer(brut) == attendu, (brut, titres.nettoyer(brut))

with tempfile.TemporaryDirectory() as d:
    f = Path(d) / "d.jsonl"
    def ligne(contenu, **plus):
        return json.dumps({"type": "user", "message": {"role": "user", "content": contenu}, **plus}, ensure_ascii=False, separators=(",", ":"))
    f.write_text("\n".join([ligne("caché par Claude Code", isMeta=True), "pas du json \"type\":\"user\"", ligne("Salut"),
                            ligne([{"type": "tool_result", "content": "sortie"}]),
                            ligne([{"type": "text", "text": "Crée  un site\nde vélos"}, {"type": "text", "text": "<hub-project>privé</hub-project>"}])]), encoding="utf-8")
    assert titres.demandes(f) == ["Salut", "Crée un site de vélos"], titres.demandes(f)
    assert titres.choisir(titres.demandes(f)) == "Crée un site de vélos"
    # sans modèle, ou fichier absent : une réponse vide, jamais une erreur
    titres.mini.available = lambda: False
    assert titres.titrer(f) == ""
    s = Path(d) / "s.json"
    subprocess.run([sys.executable, "-I", "-S", "-B", str(RACINE / "Qwen pour Claude/code-mode/titres.py"), str(Path(d) / "absent.jsonl"), str(s)], check=True)
    assert json.loads(s.read_text(encoding="utf-8")) == {"titre": ""}
print("titres : ok")
