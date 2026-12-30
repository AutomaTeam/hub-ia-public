"""Panneau « Modifications » du téléphone : vrai moteur du hub (suivi.cs) et vrai Git, projet inventé, sans Qwen ni modèle."""
import http.client
import json
import shutil
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import quote

RACINE = Path(__file__).resolve().parents[1]
PNG = bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000"
                    "1f15c4890000000d49444154789c6360f8cfc00000030101001827f5de0000000049454e44ae426082")


def evenement(fil, **o):
    with fil.lock:
        fil._evenement(o)


def outil(fil, ident, nom, entree):
    evenement(fil, type="assistant", message={"content": [{"type": "tool_use", "id": ident, "name": nom, "input": entree}]})
    evenement(fil, type="user", message={"content": [{"type": "tool_result", "tool_use_id": ident, "content": "ok"}]})


@unittest.skipUnless(shutil.which("git"), "Git absent")
class ModifsTelephone(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.addClassCleanup(temp.cleanup)
        cls.temp = Path(temp.name).resolve()
        source, copie = RACINE / "Labo LLM", cls.temp / "Labo LLM"
        for d in ("labo", "ui"):
            shutil.copytree(source / d, copie / d, ignore=shutil.ignore_patterns("__pycache__"))
        for f in ("suivi-pont.ps1", "hub/suivi.cs"):
            (cls.temp / "Qwen pour Claude" / f).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(RACINE / "Qwen pour Claude" / f, cls.temp / "Qwen pour Claude" / f)

        def detacher():
            return {k: sys.modules.pop(k) for k in list(sys.modules) if k == "labo" or k.startswith("labo.")}
        avant = detacher()
        cls.addClassCleanup(sys.modules.update, avant)
        cls.addClassCleanup(detacher)
        sys.path.insert(0, str(copie))
        cls.addClassCleanup(sys.path.remove, str(copie))
        from labo import api, config, conversations, db, distant, modifs
        cls.addClassCleanup(db._conn.close)
        if not modifs.MAGASINS.is_relative_to(cls.temp):
            raise RuntimeError("Le Labo de test n'est pas isolé")
        cls.api, cls.conv, cls.modifs = api, conversations, modifs
        cls.code = distant.new_code()
        config.save_settings({"remote_code": cls.code, "remote_chat": True})
        serveur = api.Server(("127.0.0.1", 0), distant.make_handler(api.Handler))
        cls.port = serveur.server_port
        distant.STATE.update(ip="127.0.0.1", port=cls.port)
        threading.Thread(target=serveur.serve_forever, daemon=True).start()
        cls.addClassCleanup(serveur.server_close)
        cls.addClassCleanup(serveur.shutdown)

    def setUp(self):
        self.d = self.temp / self._testMethodName / "Site du café"
        (self.d / "notes").mkdir(parents=True)
        self.ecrire("index.html", "<link rel=\"stylesheet\" href=\"style.css\">\n<h1>Café</h1>\n<p>Ouvert de 8 h à 18 h</p>\n<img src='logo.png'>\n")
        self.ecrire("style.css", "h1 { background: url(logo.png) }\n")
        self.ecrire("vieux.txt", "brouillon\n")
        (self.d / "logo.png").write_bytes(PNG)
        self.fils = []

    def ecrire(self, nom, texte):
        (self.d / nom).write_text(texte, encoding="utf-8", newline="\n")

    def fil(self, session=""):
        """Une conversation prête, sans Claude Code : les événements sont envoyés à la main."""
        fil = self.conv.Conversation(Mock())
        fil.etat, fil.dossier, fil.proc, fil.session_id = "pret", str(self.d), Mock(), session
        fil.ecrits = []
        fil._ecrire = fil.ecrits.append
        fil._avec_memoire = lambda c: c
        fil.modifs = self.modifs.Suivi(str(self.d), session, Mock())
        self.addCleanup(lambda: fil.modifs and fil.modifs.fermer())
        self.enterContext(patch.object(self.api, "CONV", fil))
        return fil

    def calme(self, fil):
        fil.modifs.fil.submit(lambda: None).result(60)

    def fin(self, fil):
        evenement(fil, type="result", subtype="success", duration_ms=2000)
        self.calme(fil)

    def demande(self, chemin, corps=None, cookie=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=60)
        try:
            c.request("GET" if corps is None else "POST", chemin, None if corps is None else json.dumps(corps), {"Cookie": self.cookie if cookie is None else cookie})
            r = c.getresponse()
            o = r.read()
            return r.status, json.loads(o) if "json" in (r.headers["Content-Type"] or "") else o, r.headers
        finally:
            c.close()

    def test_de_la_reponse_a_l_annulation(self):
        self.cookie = self.demande("/api/login", {"code": self.code}, "")[2]["Set-Cookie"].split(";")[0]
        fil = self.fil("essai-telephone-1")

        # une simple question : ni carte, ni version
        fil.send("Quels sont les horaires ?")
        self.fin(fil)
        self.assertEqual(fil.state()["modifs"], 0)
        self.assertEqual([x.get("nb") for x in fil.items if x["kind"] == "modifs"], [0])

        # modifié par un outil, créé, supprimé par une commande, et un fichier hors du projet
        fil.send("Change les horaires")
        fil.modifs.tour["avant"].result(60)
        self.assertEqual(self.demande("/api/conv/modifs/annuler", {"tour": 0, "chemin": "index.html"})[0], 400)
        self.ecrire("index.html", (self.d / "index.html").read_text(encoding="utf-8").replace("18 h", "19 h"))
        outil(fil, "o1", "Edit", {"file_path": str(self.d / "index.html")})
        self.ecrire("notes/idées.md", "# Idées\n\n- une terrasse\n")
        (self.d / "vieux.txt").unlink()
        outil(fil, "o2", "Write", {"file_path": "C:\\Ailleurs\\réglage.ini"})
        fil.send("Et le logo ?")            # en file : sa version portera son message
        self.fin(fil)
        kinds = [x["kind"] for x in fil.items]
        carte = [x for x in fil.items if x["kind"] == "modifs"][-1]
        self.assertEqual(kinds[kinds.index("note", kinds.index("tool")) - 1], "modifs")        # sous la réponse, avant la durée
        self.assertEqual((carte["titre"], carte["tour"], carte["hors"], carte["tot"]), ("3 fichiers changés", 0, ["C:\\Ailleurs\\réglage.ini"], False))
        (self.d / "logo.png").write_bytes(PNG + b"x")
        self.fin(fil)
        self.assertEqual(fil.state()["modifs"], 2)
        self.assertEqual(fil.modifs.tours[1]["message"], "Et le logo ?")
        self.assertFalse(fil.occupe)

        # le panneau, par le réseau du téléphone
        self.assertEqual(self.demande("/api/conv/modifs?tour=0", cookie="")[0], 401)
        code, v, _ = self.demande("/api/conv/modifs?tour=0")
        self.assertEqual((code, v["total"], v["message"]), (200, 2, "Change les horaires"))
        self.assertEqual({f["chemin"]: f["etat"] for f in v["fichiers"]}, {"index.html": "M", "notes/idées.md": "A", "vieux.txt": "D"})
        f = self.demande("/api/conv/modifs/fichier?tour=0&chemin=index.html")[1]
        self.assertEqual([l[0] for l in f["lignes"]].count("+"), 1)
        self.assertEqual(next(l for l in f["lignes"] if l[0] == "+")[4], "9")
        self.assertIn("18 h", f["avant"])
        f = self.demande("/api/conv/modifs/fichier?tour=1&chemin=logo.png")[1]
        self.assertEqual(f["genre"], "image")
        self.assertEqual(self.demande("/api/conv/image/" + f["imageAvant"])[1], PNG)
        self.assertEqual({x["chemin"] for x in self.demande("/api/conv/modifs?tour=-1")[1]["fichiers"]}, {"index.html", "notes/idées.md", "vieux.txt", "logo.png"})
        for tour, chemin in ((0, "../secret.txt"), (0, "style.css"), (7, "index.html"), (-2, "index.html")):
            self.assertEqual(self.demande(f"/api/conv/modifs/fichier?tour={tour}&chemin={quote(chemin)}")[0], 400, chemin)

        # annuler, rétablir ; Qwen est prévenu au message suivant
        texte = (self.d / "index.html").read_bytes()
        self.assertEqual(self.demande("/api/conv/modifs/annuler", {"tour": 0, "chemin": "index.html"})[1], {"remis": True})
        self.assertIn("18 h", (self.d / "index.html").read_text(encoding="utf-8"))
        self.assertTrue(next(f for f in self.demande("/api/conv/modifs?tour=0")[1]["fichiers"] if f["chemin"] == "index.html")["remis"])
        self.assertEqual(self.demande("/api/conv/modifs/annuler", {"tour": 0, "chemin": "index.html"})[0], 400)
        self.assertEqual(self.demande("/api/conv/modifs/annuler", {"tour": 0, "chemin": "index.html", "retablir": True})[1], {"remis": False})
        self.assertEqual((self.d / "index.html").read_bytes(), texte)
        self.assertEqual(self.demande("/api/conv/modifs/annuler", {"tour": 0, "chemin": "vieux.txt"})[0], 200)
        self.assertEqual((self.d / "vieux.txt").read_text(encoding="utf-8"), "brouillon\n")
        fil.send("Continue")
        contenu = fil.ecrits[-1]["message"]["content"]
        self.assertIn("vieux.txt", contenu[1]["text"])
        ligne = json.dumps({"type": "user", "message": {"content": contenu}}, separators=(",", ":")).encode()
        self.assertEqual(self.conv.elements_ligne(ligne)[0][1], "Continue")
        self.fin(fil)
        self.assertEqual(fil.state()["modifs"], 2)       # le retour en arrière n'est pas compté comme un changement de Qwen

    def test_reprise_et_partage_avec_le_pc(self):
        fil = self.fil("essai-telephone-2")
        self.calme(fil)
        fil.send("Ajoute une page")
        fil.modifs.tour["avant"].result(60)
        self.ecrire("menu.html", "<p>Menu</p>\n")
        # discussion fermée avant la fin : la version est gardée quand même
        m = fil.modifs
        fil.close()
        m.fil.shutdown(wait=True)
        self.assertIsNone(m.proc)
        d = json.loads((self.modifs.MAGASINS / "tours" / "essai-telephone-2.json").read_text(encoding="utf-8"))
        self.assertEqual(d["dossier"], str(self.d))
        self.assertEqual(set(d["tours"][0]), {"avant", "apres", "heure", "message", "nb", "plus", "moins", "titre", "noms", "hors"})     # format du hub
        # reprise : la carte revient sous la bonne réponse
        tours = self.modifs.lire_tours("essai-telephone-2")
        el = self.modifs.placer([("user", "Bonjour", 0, None), ("text", "Salut"), ("user", "Ajoute une page", 0, None), ("text", "Fait."), ("user", "Merci", 0, None)], tours)
        self.assertEqual([e[0] for e in el], ["user", "text", "user", "text", "modifs", "user"])
        fil = self.fil("essai-telephone-2")
        with fil.lock:
            fil._reprendre(el)
        self.assertEqual(next(x for x in fil.items if x["kind"] == "modifs")["titre"], "1 fichier créé")
        self.assertEqual(fil.modifs_version(0)["fichiers"][0]["chemin"], "menu.html")
        # liste d'un seul élément écrite par PowerShell sans crochets
        self.assertEqual(self.modifs.liste({"nom": "a"}), [{"nom": "a"}])
        self.assertEqual(self.modifs.lire_tours("../essai"), [])

    def test_apercu_reste_dans_le_projet(self):
        (self.d.parent / "secret.png").write_bytes(PNG)
        self.ecrire("index.html", "<link rel=stylesheet href=\"style.css?v=2\"><img src='logo.png'><img src=\"../secret.png\"><img src=\"https://exemple.fr/a.png\"><script src=\"/app.js\"></script>")
        self.ecrire("app.js", "document.title = 'ok'")
        t = self.modifs.page(self.d, "index.html")
        self.assertEqual(t.count("data:image/png"), 1)
        self.assertIn("data:text/css", t)
        self.assertIn("data:text/javascript", t)
        self.assertIn('src="../secret.png"', t)
        self.assertIn("https://exemple.fr/a.png", t)
        with self.assertRaises(ValueError):
            self.modifs.page(self.d, "../secret.png")

    def test_changements_avant_l_accord(self):
        fil = self.fil("essai-telephone-4")
        self.calme(fil)

        def demander(ident, nom, entree):
            evenement(fil, type="control_request", request_id=ident, request={"subtype": "can_use_tool", "tool_name": nom, "input": entree})
            it = [x for x in fil.items if x["kind"] == "perm"][-1]
            v = it["v"]
            self.calme(fil)
            return it, it.get("apercu"), v
        (self.d / "prix.txt").write_bytes("Pain 2\r\nBrioche 3\r\nTarte 4\r\n".encode())
        it, p, v = demander("r1", "Edit", {"file_path": str(self.d / "prix.txt"), "old_string": "Brioche 3\nTarte 4", "new_string": "Brioche 5\nTarte 4"})
        self.assertEqual((p["plus"], p["moins"], p["nouveau"], p["message"], p["total"]), (1, 1, False, "", 4))
        self.assertEqual([l[0] for l in p["lignes"]], [" ", "-", "+", " "])
        self.assertGreater(it["v"], v)          # le téléphone, qui demande ce qui a changé, reçoit l'aperçu
        self.assertEqual((self.d / "prix.txt").read_bytes(), "Pain 2\r\nBrioche 3\r\nTarte 4\r\n".encode())      # rien n'est écrit
        # l'accord part tel quel, et l'aperçu n'y change rien
        fil.permission(it["id"], "oui")
        self.assertEqual(fil.ecrits[-1]["response"]["response"]["updatedInput"]["new_string"], "Brioche 5\nTarte 4")
        # nouveau fichier, chemin relatif ; plusieurs passages dont un partout ; passage introuvable ; trop de lignes
        p = demander("r2", "Write", {"file_path": "notes/a.md", "content": "# A\n\nb\n"})[1]
        self.assertEqual((p["nouveau"], p["plus"], p["moins"]), (True, 3, 0))
        p = demander("r3", "MultiEdit", {"file_path": str(self.d / "prix.txt"), "edits": [{"old_string": "Pain", "new_string": "Baguette"}, {"old_string": "e ", "new_string": "e : ", "replace_all": True}]})[1]
        self.assertEqual((p["plus"], p["moins"]), (3, 3))
        self.assertIn("introuvable", demander("r4", "Edit", {"file_path": str(self.d / "prix.txt"), "old_string": "Flan", "new_string": "Far"})[1]["message"])
        p = demander("r5", "Write", {"file_path": str(self.d / "long.txt"), "content": "ligne\n" * 2000})[1]
        self.assertEqual((len(p["lignes"]), p["total"]), (1500, 2000))
        self.assertIn("réseau", demander("r6", "Write", {"file_path": "\\\\serveur\\partage\\x.txt", "content": "a"})[1]["message"])
        # une commande n'a pas d'aperçu ; une demande abîmée n'arrête rien
        self.assertIsNone(demander("r7", "Bash", {"command": "dir"})[1])
        self.assertIsNone(demander("r8", "Write", None)[1])
        self.assertEqual(demander("r9", "Edit", {"file_path": "x\0y", "old_string": "a", "new_string": "b"})[1]["total"] >= 0, True)
        self.assertEqual(demander("r10", "Write", {"file_path": "fin.txt", "content": "ok"})[1]["plus"], 1)

    def test_sans_git(self):
        with patch.object(self.modifs, "git", return_value=None):
            fil = self.fil("essai-telephone-3")
            for _ in range(2):
                fil.send("Bonjour")
                self.fin(fil)
        self.assertEqual([x.get("refus") for x in fil.items if x["kind"] == "modifs"], ["Git est absent de ce PC.", None])
        self.assertFalse(fil.occupe)


if __name__ == "__main__":
    unittest.main()
