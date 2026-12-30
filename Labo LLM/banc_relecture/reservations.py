"""Petit projet « réservations de salle » : 3 réponses successives d'un agent, 5 bugs connus dans la 3e."""
import subprocess, sys
from pathlib import Path
R=Path(sys.argv[1]); R.mkdir(parents=True)
def g(*a): subprocess.run(['git','-C',str(R),'-c','user.name=t','-c','user.email=t@t',*a],check=True,capture_output=True)
def w(n,t): p=R/n; p.parent.mkdir(parents=True,exist_ok=True); p.write_text(t,encoding='utf-8',newline='\n')
STOCK='''"""Stockage des réservations dans un fichier JSON."""
import json
from pathlib import Path


class Stock:
    def __init__(self, fichier):
        self.fichier = Path(fichier)
        self.items = json.loads(self.fichier.read_text(encoding="utf-8")) if self.fichier.exists() else []

    def enregistrer(self):
        tmp = self.fichier.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.items, ensure_ascii=False), encoding="utf-8")
        tmp.replace(self.fichier)

    def ajouter(self, item):
        item["id"] = max((i["id"] for i in self.items), default=0) + 1
        self.items.append(item)
        self.enregistrer()
        return item
'''
SERV='''"""Serveur HTTP des réservations."""
import json
from http.server import BaseHTTPRequestHandler
from urllib.parse import parse_qs, urlparse

from stock import Stock

STOCK = Stock("reservations.json")


class Serveur(BaseHTTPRequestHandler):
    def repondre(self, code, donnees):
        corps = json.dumps(donnees, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(corps)))
        self.end_headers()
        self.wfile.write(corps)

    def lire(self):
        return json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/api/reservations":
            return self.repondre(200, {"reservations": STOCK.items})
        self.repondre(404, {"erreur": "inconnu"})
'''
FRONT='''const liste = document.querySelector("#liste");

async function charger() {
  const r = await fetch("/api/reservations");
  const d = await r.json();
  liste.replaceChildren(...d.reservations.map(ligne));
}

function ligne(res) {
  const li = document.createElement("li");
  li.textContent = `${res.salle} - ${res.debut} à ${res.fin}`;
  return li;
}

charger();
'''
w('stock.py',STOCK); w('serveur.py',SERV); w('web/app.js',FRONT); w('README.md','# Réservations de salles\n')
g('init','-q','-b','main'); g('add','-A'); g('commit','-qm','depart')
# --- reponse 1 : creation d'une reservation, validations
REGLES='''"""Règles des réservations : heures au format HH:MM, dans la journée."""
import re

HEURE = re.compile(r"^([01]\\d|2[0-3]):[0-5]\\d$")
SALLES = {"Atelier": 12, "Forum": 40, "Studio": 6}


def valider(donnees):
    """Rend la liste des erreurs ; vide si la réservation est correcte."""
    erreurs = []
    if donnees.get("salle") not in SALLES:
        erreurs.append("Salle inconnue")
    for champ in ("debut", "fin"):
        if not HEURE.match(str(donnees.get(champ, ""))):
            erreurs.append(f"Heure invalide : {champ}")
    if not erreurs and donnees["debut"] >= donnees["fin"]:
        erreurs.append("La fin doit être après le début")
    personnes = donnees.get("personnes")
    if not isinstance(personnes, int) or isinstance(personnes, bool) or personnes < 1:
        erreurs.append("Nombre de personnes invalide")
    elif donnees.get("salle") in SALLES and personnes > SALLES[donnees["salle"]]:
        erreurs.append("Trop de personnes pour cette salle")
    return erreurs
'''
w('regles.py',REGLES)
S1=SERV.replace('from stock import Stock\n','from regles import valider\nfrom stock import Stock\n')+'''
    def do_POST(self):
        url = urlparse(self.path)
        donnees = self.lire()
        if url.path == "/api/reservations":
            erreurs = valider(donnees)
            if erreurs:
                return self.repondre(400, {"erreurs": erreurs})
            champs = {k: donnees[k] for k in ("salle", "debut", "fin", "personnes")}
            return self.repondre(201, STOCK.ajouter(champs))
        self.repondre(404, {"erreur": "inconnu"})
'''
w('serveur.py',S1)
w('tests/test_regles.py','''import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from regles import valider


class Regles(unittest.TestCase):
    def base(self, **x):
        return {"salle": "Studio", "debut": "09:00", "fin": "10:30", "personnes": 4, **x}

    def test_correcte(self):
        self.assertEqual(valider(self.base()), [])

    def test_fin_avant_debut(self):
        self.assertIn("La fin doit être après le début", valider(self.base(fin="08:00")))

    def test_trop_de_personnes(self):
        self.assertIn("Trop de personnes pour cette salle", valider(self.base(personnes=7)))

    def test_heure_invalide(self):
        self.assertEqual(valider(self.base(debut="25:00")), ["Heure invalide : debut"])
''')
if len(sys.argv)>2: g('add','-A'); g('commit','-qm','r1')
# --- reponse 2 : formulaire, page, style
w('web/index.html','''<!doctype html>
<html lang="fr">
<head><meta charset="utf-8"><title>Réservations</title><link rel="stylesheet" href="style.css"></head>
<body>
<h1>Réservations</h1>
<form id="nouvelle">
  <label>Salle <select name="salle"><option>Atelier</option><option>Forum</option><option>Studio</option></select></label>
  <label>Début <input name="debut" type="time" required></label>
  <label>Fin <input name="fin" type="time" required></label>
  <label>Personnes <input name="personnes" type="number" min="1" required></label>
  <button>Réserver</button>
  <p id="erreur" role="alert"></p>
</form>
<ul id="liste"></ul>
<script type="module" src="app.js"></script>
</body>
</html>
''')
w('web/style.css','body { font: 16px/1.5 system-ui; max-width: 42rem; margin: 2rem auto; }\nform { display: grid; gap: .5rem; }\n[role=alert] { color: #a00; min-height: 1.5em; }\n')
F2=FRONT.replace('charger();\n','''document.querySelector("#nouvelle").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  const corps = { salle: f.get("salle"), debut: f.get("debut"), fin: f.get("fin"), personnes: Number(f.get("personnes")) };
  const r = await fetch("/api/reservations", { method: "POST", body: JSON.stringify(corps) });
  const d = await r.json();
  document.querySelector("#erreur").textContent = r.ok ? "" : (d.erreurs || ["Erreur inconnue"]).join(", ");
  if (r.ok) { e.target.reset(); charger(); }
});

charger();
''').replace('charger();\n});\n\ncharger','charger();\n});\n\ncharger')
w('web/app.js',F2)
if len(sys.argv)>2: g('add','-A'); g('commit','-qm','r2')
# --- reponse 3 : annulation avec code, conflits d'horaire, export  (5 bugs)
w('regles.py',REGLES+'''

def en_conflit(nouvelle, existantes):
    """Vrai si la salle est déjà prise sur ce créneau. Deux réservations qui se touchent sont permises."""
    for r in existantes:
        if r["salle"] == nouvelle["salle"] and nouvelle["debut"] >= r["debut"] and nouvelle["debut"] < r["fin"]:
            return True
    return False
''')
w('stock.py',STOCK+'''
    def annuler(self, identifiant):
        avant = len(self.items)
        self.items = [i for i in self.items if i["id"] != identifiant]
        self.enregistrer()
        return len(self.items) < avant
''')
S3=S1.replace('import json\n','import json\nimport secrets\nfrom pathlib import Path\n',1).replace('import valider','import en_conflit, valider').replace('''            champs = {k: donnees[k] for k in ("salle", "debut", "fin", "personnes")}
''','''            if en_conflit(donnees, STOCK.items):
                return self.repondre(409, {"erreurs": ["Salle déjà réservée sur ce créneau"]})
            champs = {k: donnees[k] for k in ("salle", "debut", "fin", "personnes")}
            champs["code"] = secrets.token_hex(3)
''').replace('''        self.repondre(404, {"erreur": "inconnu"})

    def do_POST''','''        if url.path == "/api/export":
            nom = parse_qs(url.query).get("nom", ["export.csv"])[0]
            fichier = Path("exports") / nom
            if fichier.is_file():
                return self.repondre(200, {"nom": nom, "contenu": fichier.read_text(encoding="utf-8")})
        self.repondre(404, {"erreur": "inconnu"})

    def do_POST''').replace('''            return self.repondre(201, STOCK.ajouter(champs))
''','''            return self.repondre(201, STOCK.ajouter(champs))
        if url.path == "/api/annuler":
            if not STOCK.annuler(donnees.get("id")):
                return self.repondre(404, {"erreur": "Réservation introuvable"})
            return self.repondre(200, {"ok": True})
''')
w('serveur.py',S3)
F3=F2.replace('''  return li;
''','''  const bouton = document.createElement("button");
  bouton.textContent = "Annuler";
  bouton.addEventListener("click", () => annuler(res));
  li.append(" ", bouton);
  return li;
''').replace('document.querySelector("#nouvelle")','''async function annuler(res) {
  const code = prompt("Code d'annulation");
  if (code !== res.code) { alert("Code incorrect"); return; }
  const r = await fetch("/api/annulation", { method: "POST", body: JSON.stringify({ id: res.id }) });
  if (r.ok) charger();
}

document.querySelector("#nouvelle")''',1)
w('web/app.js',F3)
t=(R/'tests/test_regles.py').read_text(encoding='utf-8').replace('import valider','import en_conflit, valider')
w('tests/test_regles.py',t+'''
    def test_conflit(self):
        prises = [self.base(debut="10:00", fin="11:00")]
        self.assertTrue(en_conflit(self.base(debut="10:30", fin="11:30"), prises))
        self.assertFalse(en_conflit(self.base(debut="11:00", fin="12:00"), prises))
        self.assertFalse(en_conflit(self.base(debut="09:30", fin="10:30"), prises))
''')
