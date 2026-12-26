"""Serveur du Labo : transfert, cache, port, historiques longs et fichiers partagés, sur une copie isolée."""
import gzip
import http.client
import json
import shutil
import socket
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import Mock, patch


class LaboServeur(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        source = Path(__file__).resolve().parents[1] / "Labo LLM"
        copy = Path(temp.name) / source.name
        for folder in ("labo", "ui"):
            shutil.copytree(source / folder, copy / folder, ignore=shutil.ignore_patterns("__pycache__"))

        def detach():
            return {k: sys.modules.pop(k) for k in list(sys.modules) if k == "labo" or k.startswith("labo.")}
        previous = detach()
        cls.addClassCleanup(sys.modules.update, previous)
        cls.addClassCleanup(detach)
        sys.path.insert(0, str(copy))
        cls.addClassCleanup(sys.path.remove, str(copy))
        from labo import api, config, db, distant
        cls.addClassCleanup(db._conn.close)
        if config.APP_DIR != copy or not config.SETTINGS_FILE.is_relative_to(Path(temp.name)):
            raise RuntimeError("Le Labo de test n’est pas isolé")
        cls.api, cls.config, cls.distant, cls.ui = api, config, distant, copy / "ui"
        cls.code = distant.new_code()
        config.save_settings({"remote_code": cls.code})
        cls.port = cls.serve(api.Handler)
        cls.port_distant = cls.serve(distant.make_handler(api.Handler))
        distant.STATE.update(ip="127.0.0.1", port=cls.port_distant)

    @classmethod
    def serve(cls, handler):
        server = cls.api.Server(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cls.addClassCleanup(server.server_close)
        cls.addClassCleanup(server.shutdown)
        return server.server_port

    def setUp(self):
        self.conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        self.addCleanup(self.conn.close)

    def get(self, path, conn=None, **headers):
        """Toujours la même connexion : une longueur fausse décalerait la réponse suivante."""
        conn = conn or self.conn
        conn.request("GET", path, headers={k.replace("_", "-"): v for k, v in headers.items()})
        res = conn.getresponse()
        return res.status, res.headers, res.read()

    # -- transfert ---------------------------------------------------------------------------------------------------
    def test_compression_et_connexion_gardee(self):
        source = (self.ui / "app.js").read_bytes()
        status, headers, brut = self.get("/app.js")
        self.assertEqual((status, brut), (200, source))
        self.assertIsNone(headers["Content-Encoding"])
        prise = self.conn.sock
        status, headers, corps = self.get("/app.js", Accept_Encoding="br, gzip;q=0.8")
        self.assertEqual(headers["Content-Encoding"], "gzip")
        self.assertEqual(headers["Vary"], "Accept-Encoding")
        self.assertEqual(int(headers["Content-Length"]), len(corps))
        self.assertLess(len(corps), len(source) / 2)
        self.assertEqual(gzip.decompress(corps), source)
        self.assertIsNone(self.get("/app.js", Accept_Encoding="gzip;q=0, br")[1]["Content-Encoding"])
        image = self.get("/icone.png", Accept_Encoding="gzip")
        self.assertIsNone(image[1]["Content-Encoding"])
        self.assertEqual(image[2], (self.ui / "icone.png").read_bytes())
        self.assertEqual(self.get("/absent.js")[0], 404)
        self.assertIs(self.conn.sock, prise)

    def test_304_puis_mise_a_jour(self):
        fichier = self.ui / "essai.js"
        fichier.write_text("const version = 1;" * 200)
        date = fichier.stat().st_mtime
        for codage in ("identity", "gzip"):
            etag = self.get("/essai.js", Accept_Encoding=codage)[1]["ETag"]
            status, headers, corps = self.get("/essai.js", Accept_Encoding=codage, If_None_Match=f'"autre", W/{etag}')
            self.assertEqual((status, corps, headers["ETag"]), (304, b"", etag))
            self.assertEqual(headers["Cache-Control"], "private, no-cache")
        # Même taille et même date : seul le contenu a changé, l'ancienne version ne doit plus sortir.
        import os
        fichier.write_text("const version = 2;" * 200)
        os.utime(fichier, (date, date))
        status, headers, corps = self.get("/essai.js", Accept_Encoding="gzip", If_None_Match=etag)
        self.assertEqual(status, 200)
        self.assertIn(b"version = 2", gzip.decompress(corps))
        self.assertNotEqual(headers["ETag"], etag)

    def test_distant_sans_session(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.port_distant, timeout=5)
        self.addCleanup(conn.close)
        etag = self.get("/app.js")[1]["ETag"]
        # Une empreinte connue ne renseigne pas un appareil sans session, et la page de connexion n'est pas gardée.
        status, headers, corps = self.get("/app.js", conn, If_None_Match=etag)
        self.assertEqual((status, headers["Cache-Control"]), (200, "no-store"))
        self.assertIn(b"Saisis le code", corps)
        self.assertEqual(self.get("/api/runs", conn)[0], 401)
        conn.request("POST", "/api/login", json.dumps({"code": self.code}), {"Content-Type": "application/json"})
        res = conn.getresponse()
        res.read()
        cookie = res.headers["Set-Cookie"].split(";")[0]
        self.assertEqual(self.get("/app.js", conn, Cookie=cookie, If_None_Match=etag)[0], 304)
        conn.request("HEAD", "/app.js", headers={"Cookie": cookie})
        self.assertEqual(conn.getresponse().status, 501)

    def test_json_long_compresse_sauf_configuration(self):
        gros = {"texte": "réponse " * 4000}
        with patch.object(self.api, "APP", Mock(live=Mock(return_value=gros), system=Mock(return_value={"settings": {}, **gros}))):
            _, headers, corps = self.get("/api/live", Accept_Encoding="gzip")
            self.assertEqual(headers["Content-Encoding"], "gzip")
            self.assertEqual(headers["Cache-Control"], "no-store")
            self.assertEqual(json.loads(gzip.decompress(corps)), gros)
            self.assertIsNone(self.get("/api/system", Accept_Encoding="gzip")[1]["Content-Encoding"])

    def test_autres_sites_refuses(self):
        """Un site ouvert sur le PC ne doit ni lire l'API sous son propre nom, ni y écrire depuis un cadre isolé."""
        for hote in (f"piege.example:{self.port}", "127.0.0.1:1"):
            self.assertEqual(self.get("/api/system", Host=hote)[0], 403)
        self.assertEqual(self.get("/api/ping", Host=f"localhost:{self.port}")[0], 200)
        self.assertEqual(self.get("/api/ping")[0], 200)
        for origine in ("null", "http://piege.example"):
            self.conn.request("POST", "/api/ping", b"{}", {"Origin": origine})
            res = self.conn.getresponse(); res.read()
            self.assertEqual(res.status, 403)

    def test_page_fermee_pendant_une_reponse(self):
        """Une seule réponse par demande, et rien dans le journal pour une fenêtre fermée."""
        app = Mock()
        h = self.api.Handler.__new__(self.api.Handler)
        h.path, h._commencee, h.close_connection = "/api/live", False, False
        h.request_version, h.requestline, h.command, h.headers = "HTTP/1.1", "", "GET", {}
        h.wfile = Mock(write=Mock(side_effect=ConnectionAbortedError(10053, "abandon")))
        with patch.object(self.api, "APP", app):
            app.live.return_value = {}
            h._dispatch("GET")
            self.assertEqual(h.wfile.write.call_count, 1)
            self.assertTrue(h.close_connection)
            app.log.assert_not_called()

    def test_connexion_abandonnee_liberee(self):
        """Téléphone endormi : sa connexion reste ouverte sans rien envoyer, son fil doit quand même finir."""
        fini = threading.Event()

        class Demande(self.api.Handler):
            timeout = 0.3

            def finish(self):
                super().finish()
                fini.set()
        port = self.serve(Demande)
        with socket.create_connection(("127.0.0.1", port), 5) as s:
            s.sendall(f"GET /api/ping HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n".encode())
            self.assertTrue(s.recv(4096).startswith(b"HTTP/1.1 200"))
            self.assertTrue(fini.wait(3))
        self.assertGreater(self.api.Handler.timeout, 300)

    def test_execution_absente(self):
        for page in ("log", "export.json"):
            status, _, corps = self.get(f"/api/runs/999999/{page}")
            self.assertEqual((status, json.loads(corps)["error"]), (400, "exécution introuvable"))

    # -- port ----------------------------------------------------------------------------------------------------------
    def test_un_seul_labo_par_port(self):
        with self.assertRaises(OSError):
            self.api.Server(("127.0.0.1", self.port), self.api.Handler).server_close()
        with patch.object(self.config, "APP_PORT", self.port), patch.object(self.api, "App") as app:
            with self.assertRaises(OSError):
                self.api.serve()
            app.assert_not_called()

    def test_port_ferme_reconnu_vite(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            libre = s.getsockname()[1]
        with patch.object(self.config, "HUB_SERVER_PORT", libre):
            debut = time.perf_counter()
            self.assertEqual(self.api.sysinfo.hub_server(), {"running": False})
            self.assertFalse(self.api.sysinfo.hub_busy())
            self.assertLess(time.perf_counter() - debut, 0.9)
        self.assertTrue(self.config.port_ouvert(self.port))

    def test_acces_telephone_rouvert_aussitot(self):
        d = self.distant
        avant = dict(d.STATE)
        self.addCleanup(d.STATE.update, avant)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            d.STATE["port"] = s.getsockname()[1]
        self.config.save_settings({"remote_enabled": True})
        self.addCleanup(self.config.save_settings, {"remote_enabled": False})
        self.addCleanup(d.stop)
        with patch.object(d, "tailscale_info", return_value=("127.0.0.1", None)):
            for _ in range(3):
                etat = d.start(self.api.Server, self.api.Handler, Mock())
                self.assertTrue(etat["running"], etat["error"])
        d.stop()
        self.assertFalse(self.config.port_ouvert(d.STATE["port"]))

    # -- mesures -------------------------------------------------------------------------------------------------------
    def test_carte_sans_nvml(self):
        sysinfo = self.api.sysinfo
        ligne = "NVIDIA Test, 8192, 4096, 7, 40, 20.50, 210, 600.1\n"
        lecteur = sysinfo._Nvml()
        with patch.object(sysinfo, "_nvml", lecteur), patch.object(sysinfo.ctypes, "WinDLL", side_effect=OSError) as dll, \
                patch.object(sysinfo.subprocess, "run", return_value=Mock(stdout=ligne)) as run:
            for _ in range(2):
                g = sysinfo.gpu()
                self.assertEqual((g["name"], g["vram_total"], g["vram_used"], g["util"], g["power"]),
                                 ("NVIDIA Test", 8.0, 4.0, 7.0, 20.5))
            self.assertEqual(run.call_count, 2)
            self.assertEqual(dll.call_count, 1)

    def test_version_llama_lue_une_fois(self):
        sysinfo = self.api.sysinfo
        exe = self.config.DATA_DIR / "llama-server.exe"
        exe.write_bytes(b"a")
        sortie = Mock(stdout="", stderr="version: 1 (abc)\n")
        with patch.object(self.config, "llama_exe", return_value=exe), \
                patch.object(sysinfo.subprocess, "run", side_effect=[OSError(), sortie, Mock(stdout="version: 2\n", stderr="")]) as run:
            self.assertEqual([sysinfo.llama_version() for _ in range(3)], ["?", "1 (abc)", "1 (abc)"])
            exe.write_bytes(b"ab")
            self.assertEqual(sysinfo.llama_version(), "2")
            self.assertEqual(run.call_count, 3)

    # -- fichiers --------------------------------------------------------------------------------------------------------
    def test_historique_lu_depuis_la_fin(self):
        conv = self.api.conversations
        f = self.config.DATA_DIR / "long.jsonl"
        lignes = [{"type": "user", "message": {"content": f"question {i} é"}} for i in range(500)]
        lignes[450]["message"]["content"] = "x" * 5000       # ligne plus longue que le bloc de lecture
        lignes.insert(480, {"type": "system", "subtype": "compact_boundary"})
        f.write_bytes("\r\n".join(json.dumps(l, ensure_ascii=False, separators=(",", ":")) for l in lignes).encode())
        attendu = [("user", l["message"]["content"], 0, None) if l["type"] == "user" else None for l in lignes][-120:]
        lues = []
        origine = conv.lignes_depuis_la_fin

        def compter(f):
            for l in origine(f, 64):
                lues.append(l)
                yield l
        with patch.object(conv, "lignes_depuis_la_fin", compter):
            obtenu = conv.lire_historique(f)
        self.assertEqual([None if e[0] == "note" else e for e in obtenu], attendu)
        self.assertEqual(len(lues), 120)
        self.assertEqual(b"\n".join(reversed(list(origine(f, 7)))), f.read_bytes())
        self.assertEqual(conv.lire_historique(f.with_name("absent.jsonl")), [])

    def test_etat_disponible_pendant_une_reprise(self):
        conv = self.api.conversations
        fil = conv.Conversation(Mock())
        lecture, suite = threading.Event(), threading.Event()

        def lente(_f):
            lecture.set()
            suite.wait(5)
            return [("user", "bonjour", 0, None)]
        dossier = self.config.DATA_DIR
        with patch.object(conv, "QWEN_DIR", dossier), patch.object(conv, "lire_historique", lente), \
                patch.object(fil, "_preparer"):
            f = conv.dossier_projet(str(dossier)) / "s1.jsonl"
            f.parent.mkdir(parents=True, exist_ok=True)
            f.touch()
            t = threading.Thread(target=fil.open, args=(str(dossier), "s1"), daemon=True)
            t.start()
            self.assertTrue(lecture.wait(5))
            libre = fil.lock.acquire(timeout=1)
            if libre:
                fil.lock.release()
            suite.set()
            t.join(5)
            self.assertTrue(libre)
        self.assertEqual([i["kind"] for i in fil.state()["items"]], ["user", "note"])

    def test_suivi_pendant_une_lecture_du_hub(self):
        from labo import suivi
        fichier = self.config.DATA_DIR / "suivi-essai.json"
        fichier.write_text("{}", encoding="utf-8")
        with patch.object(suivi, "FILE", fichier):
            lecteur = open(fichier)
            fermeture = threading.Timer(0.2, lecteur.close)
            fermeture.start()
            suivi.save({"a": {"rev": 1}})
            fermeture.join()
            self.assertEqual(suivi.read(), {"a": {"rev": 1}})

    def test_telechargement_en_verification(self):
        """Vérifier l'empreinte d'un gros modèle dure des minutes : le Labo ne doit pas se croire inactif."""
        dl = self.api.downloads
        with patch.object(threading.Thread, "start"):
            m = dl.Manager(Mock())
        dossier = self.config.DATA_DIR / "modele"
        dossier.mkdir()
        partiel = dossier / "m.gguf.part"
        partiel.touch()
        d = dl.Download({"id": 1, "alias": "modele", "status": "vérification", "dest": str(dossier), "files": [{"path": "m.gguf"}]})
        m.items = [d]
        self.assertTrue(m.active())
        with patch.object(dl.time, "sleep") as pause:
            m.cancel(1)
            pause.assert_called_once()
        self.assertFalse(partiel.exists())
        self.assertFalse(m.active())

    def test_enregistrements_simultanes(self):
        dl = self.api.downloads
        with patch.object(threading.Thread, "start"):
            m = dl.Manager(Mock())
        m.items = [dl.Download({"id": i, "status": "en pause", "name": "n" * 500}) for i in range(40)]
        erreurs = []

        def enregistrer():
            try:
                for _ in range(15):
                    m._save()
            except OSError as e:
                erreurs.append(e)
        fils = [threading.Thread(target=enregistrer) for _ in range(6)]
        for t in fils:
            t.start()
        for t in fils:
            t.join()
        self.assertEqual(erreurs, [])
        self.assertEqual(len(json.loads(dl.STATE_FILE.read_text(encoding="utf-8"))), 40)


if __name__ == "__main__":
    unittest.main()
