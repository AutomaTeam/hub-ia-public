"""Tests de l'accès mobile sur une copie isolée du Labo, sans Tailscale ni modèle."""
import gzip
import http.client
import json
from concurrent.futures import ThreadPoolExecutor
import shutil
import sqlite3
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import quote


class LaboIntegre(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        source = Path(__file__).resolve().parents[1] / "Labo LLM"
        copy = Path(temp.name) / source.name
        for folder in ("labo", "ui"):
            shutil.copytree(source / folder, copy / folder, ignore=shutil.ignore_patterns("__pycache__"))
        # Une autre classe peut avoir importé le paquet réel avant ce test.
        # Isoler tout le paquet, y compris config et db, avant de démarrer la copie.
        def detach():
            return {k: sys.modules.pop(k) for k in list(sys.modules) if k == "labo" or k.startswith("labo.")}
        previous = detach()
        cls.addClassCleanup(sys.modules.update, previous)
        cls.addClassCleanup(detach)
        sys.path.insert(0, str(copy))
        cls.addClassCleanup(sys.path.remove, str(copy))
        from labo import api, config, db, distant
        cls.addClassCleanup(db._conn.close)
        if (config.APP_DIR != copy or not config.SETTINGS_FILE.is_relative_to(Path(temp.name))
                or not api.capabilities.PREFS.is_relative_to(Path(temp.name))):
            raise RuntimeError("Le Labo de test n’est pas isolé")
        cls.api = api
        cls.code = distant.new_code()
        config.save_settings({"remote_code": cls.code, "remote_chat": False})
        server = api.Server(("127.0.0.1", 0), distant.make_handler(api.Handler))
        cls.port = server.server_port
        distant.STATE.update(ip="127.0.0.1", port=cls.port)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cls.addClassCleanup(server.server_close)
        cls.addClassCleanup(server.shutdown)

    def request(self, path, body=None, cookie=""):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=4)
        try:
            conn.request("GET" if body is None else "POST", path,
                         None if body is None else json.dumps(body),
                         {"Content-Type": "application/json", "Cookie": cookie})
            res = conn.getresponse()
            return res.status, res.headers, res.read()
        finally:
            conn.close()

    def test_fichiers_du_telephone(self):
        """Envoi d'un fichier depuis le téléphone, puis d'un message qui le cite ; rien d'autre du PC n'est ouvert à Qwen."""
        pieces, conv = self.api.pieces, self.api.conversations
        base = pieces.DOSSIER
        self.assertTrue(base.is_relative_to(Path(tempfile.gettempdir())))
        lecteur = Path(__file__).resolve().parents[1] / "Qwen pour Claude" / "lecture"
        self.enterContext(patch.object(pieces, "LECTEUR", lecteur))
        etat = {c: {"present": c != "voix"} for c in ("documents", "voix", "archives")}
        self.enterContext(patch.object(pieces, "composants", return_value=etat))
        fil = conv.Conversation(Mock())
        fil.etat, fil.dossier, fil.titre, fil.proc, fil.fichiers = "pret", str(base), "Nouvelle conversation", Mock(), True
        fil.distant = True          # ouverte depuis le téléphone (celle du PC est rouverte : test_telephone.py)
        ecrits = []
        fil._ecrire = ecrits.append
        fil._avec_memoire = lambda c: c
        self.enterContext(patch.object(self.api, "CONV", fil))
        self.enterContext(patch.object(self.api.config, "load_settings", return_value={"remote_chat": True, "remote_code": self.code}))
        cookie = self.request("/api/login", {"code": self.code})[1]["Set-Cookie"].split(";")[0]

        def envoyer(nom, octets, cookie=cookie, origine=None):
            c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=4)
            try:
                c.request("POST", "/api/conv/file", octets, {"Cookie": cookie, "X-Nom": quote(nom), **({"Origin": origine} if origine else {})})
                r = c.getresponse()
                return r.status, json.loads(r.read())
            finally:
                c.close()
        self.assertEqual(envoyer("a.txt", b"x", cookie="")[0], 401)
        self.assertEqual(envoyer("a.txt", b"x", origine="http://ailleurs.example")[0], 403)
        self.assertEqual(envoyer("a.txt", b"")[0], 400)
        code, f = envoyer("../..\\été 1.txt", b"bonjour" * 300000)
        self.assertEqual((code, f["taille"], f["manque"]), (200, 2100000, None))
        chemin = pieces.chemins([f["id"]])[0]
        self.assertTrue(chemin.resolve().is_relative_to((base / "telephone").resolve()))
        self.assertEqual(chemin.stat().st_size, 2100000)
        film = envoyer("film.MP4", b"x")[1]
        self.assertEqual(film["manque"]["cle"], "voix")
        self.assertEqual([pieces.nom_sur(n) for n in ("", "con.txt", "a:b?.pdf")], ["fichier", "_con.txt", "a_b_.pdf"])

        self.assertEqual(self.request("/api/conv/send", {"text": "Lis", "files": [str(Path.home() / "secret.txt")]}, cookie)[0], 400)
        self.assertEqual(ecrits, [])
        self.assertEqual(self.request("/api/conv/send", {"text": "Lis", "files": [f["id"]]}, cookie)[0], 200)
        contenu = ecrits[0]["message"]["content"]
        self.assertEqual(contenu[0]["text"], "Lis")
        self.assertIn(str(chemin), contenu[1]["text"])
        self.assertEqual((base / "joints.txt").read_text(encoding="utf-8").splitlines(), [str(chemin)])
        self.assertEqual((fil.items[-1]["text"], fil.titre), (f"📎 {chemin.name}\nLis", "Lis"))
        ligne = json.dumps({"type": "user", "message": {"content": contenu}}, separators=(",", ":")).encode()
        self.assertEqual(conv.elements_ligne(ligne)[0][1], f"📎 {chemin.name}\nLis")
        # sans l'outil : le texte part avec le message
        fil.fichiers = False
        petit = envoyer("note.txt", "code 4812".encode())[1]
        fil.send("", None, [petit["id"]])
        self.assertIn("code 4812", ecrits[1]["message"]["content"][1]["text"])

    def test_notification_fil_local(self):
        conv = self.api.conversations.Conversation(Mock())
        conv.etat, conv.occupe, conv.en_file = "pret", True, 1
        resultat = {"type": "result", "subtype": "success", "duration_ms": 3200}
        with patch.object(self.api, "CONV", conv), patch.object(self.api, "APP", Mock(hub_status=Mock(side_effect=lambda keep: {}))):
            def etat():
                return self.api._hub_status(Mock(remote=False), {})["fil"]
            self.assertNotIn("fil", self.api._hub_status(Mock(remote=True), {}))
            self.assertEqual(set(etat()), {"etat", "occupe", "gen", "fin"})
            conv._evenement(resultat)
            self.assertTrue(etat()["occupe"])
            self.assertFalse(etat()["fin"])
            conv._evenement(resultat)
            self.assertFalse(etat()["occupe"])
            fin = etat()["fin"]
            self.assertGreater(fin, 0)
            conv._evenement(dict(resultat, is_error=True))
            self.assertEqual(etat()["fin"], fin)
            conv.close()
            self.assertFalse(etat()["fin"])

    def workspace(self):
        from labo import suivi
        root = self.api.config.DATA_DIR / self._testMethodName
        root.mkdir()
        self.enterContext(patch.object(suivi, "FILE", root / "suivi.json"))
        self.enterContext(patch.object(suivi, "PARENT", root / "Projets"))
        self.enterContext(patch.object(suivi.conversations, "QWEN_DIR", root))
        self.enterContext(patch.object(suivi.conversations, "PREFS", root / "prefs.json"))
        suivi.conversations.PREFS.write_text(json.dumps({"dossiers": [str(root)]}))
        return suivi

    def test_memoire_isolee_mise_a_jour_et_desactivation(self):
        suivi = self.workspace()
        conv = suivi.conversations
        folder = str(conv.QWEN_DIR)
        ident = suivi.key(folder)
        def save(op, rev, **data):
            suivi.change(dict(id=ident, op=op, rev=rev, **data))
        save("edit", 0, goal="Livrer le site", notes="NOTE PRIVÉE")
        save("task", 1, task=dict(title="Adapter le menu", state="doing"))
        self.assertIn("Adapter le menu", suivi.context(ident))
        self.assertEqual(suivi.context(ident, "Muse"), "")
        self.assertNotIn("NOTE PRIVÉE", suivi.context(ident))
        save("memory", 2, memory="Conserver la palette verte", remember=True)
        self.assertEqual(suivi.context(suivi.key(folder + "/autre")), "")
        self.assertNotIn("NOTE PRIVÉE", suivi.context(ident))
        for model in ("Qwen4", "Muse"):
            chat = conv.Conversation(Mock())
            chat.dossier, chat.etat = folder, "pret"
            chat.send("Message pour " + model, [])
            context = chat.attente[0][1]["text"]
            self.assertIn("palette verte", context)
            self.assertIn("Adapter le menu", context)
            self.assertIn("Livrer le site", context)
            self.assertNotIn("palette verte", str(chat.state()))
            chat.send("suite", [])
            self.assertEqual(chat.attente[-1], "suite")
        save("memory", 3, memory="Palette bleue", remember=True)
        chat.send("suite", [])
        self.assertIn("Palette bleue", chat.attente[-1][1]["text"])
        save("memory", 4, memory="", remember=False)
        chat.send("suite", [])
        self.assertIn("Forget", chat.attente[-1][1]["text"])
        self.assertEqual(suivi.context(ident), "")

    def test_apercu_local_controle(self):
        suivi = self.workspace()
        ident = suivi.key(str(suivi.conversations.QWEN_DIR))
        url = "http://127.0.0.1:3100/#/atelier"
        for bad in ("file:///demo","http://localhost:8765/","http://localhost:3000@site.test",
                    "https://example.org/", "http://localhost:3210/?token=x", "http://localhost:99999"):
            with self.assertRaises(ValueError):
                suivi.preview_url(bad)
        op = dict(op="preview", id=ident, rev=0, preview=url)
        with self.assertRaises(ValueError):
            suivi.change(op, remote=True)
        suivi.change(op)
        self.assertEqual(suivi.read()[ident]["preview"], url)
        h = Mock(remote=False, headers={"Origin": "http://127.0.0.1:" + str(self.api.config.APP_PORT)})
        h.body.return_value = {"id":ident, "url":url+"other"}
        with self.assertRaises(ValueError):
            self.api._workspace_audit(h, {})
        h.body.return_value = {"id":ident, "url":url, "mobile":True}
        with patch.object(self.api.subprocess, "run", return_value=Mock(returncode=0, stdout=b"{}")) as run:
            self.api._workspace_audit(h, {})
            args = json.loads(run.call_args.kwargs["input"])
            self.assertEqual((args["width"],args["height"],args["url"]),(390,844,url))
            h.remote = True
            with self.assertRaises(ValueError):
                self.api._workspace_audit(h, {})

    def test_images_en_direct_et_reprise(self):
        import base64
        conv = self.workspace().conversations
        api = self.api
        chat = conv.Conversation(Mock())
        chat.dossier = str(conv.QWEN_DIR)
        chat.etat, chat.vision = "pret", True
        data = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        img = dict(type="image", source=dict(type="base64", data=data, media_type="image/png"))
        chat.send("Lis ceci", [img["source"]])
        blocks = [
            dict(type="user", message=dict(content=[img])),
            dict(type="assistant", message=dict(content=[dict(type="tool_use", id="abc", name="mcp__codemode__capture", input={})])),
            dict(type="user", message=dict(content=[dict(type="tool_result", tool_use_id="abc", content=[img])])),
            dict(type="assistant", message=dict(content=[dict(type="image", data=data, mimeType="image/png")])),
        ]
        for event in blocks[1:]:
            chat._evenement(event)
        def verify(chat):
            state = chat.state()
            self.assertNotIn(data, json.dumps(state))
            self.assertEqual([x["kind"] for x in state["items"] if x.get("media")], ["user", "tool", "image"])
            self.assertEqual(chat.state(state["v"])["items"], [])
            return state["items"][1]["media"][0]
        verify(chat)
        archive = conv.dossier_projet(chat.dossier)
        archive.mkdir(parents=True, exist_ok=True)
        (archive / "demo.jsonl").write_text("\n".join(json.dumps(x, separators=(",",":")) for x in blocks))
        chat.close()
        self.assertFalse(chat.visuels.cache)
        chat = conv.Conversation(Mock())
        chat.dossier = str(conv.QWEN_DIR)
        chat._historique("demo")
        token = verify(chat)
        with patch.object(api, "CONV", chat), patch.object(api, "APP", Mock()):
            handler = Mock(remote=True)
            with patch.object(api.config, "load_settings", return_value={"remote_chat": False}):
                with self.assertRaises(RuntimeError):
                    api._conv_image(handler, {}, token)
            server = api.Server(("127.0.0.1", 0), api.Handler)
            self.addCleanup(server.server_close)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.shutdown)
            self.port = server.server_port
            url = "/api/conv/image/" + token
            code, headers, raw = self.request(url)
            self.assertEqual((code, raw), (200, base64.b64decode(data)))
            self.assertEqual(headers["Content-Type"], "image/png")
            self.assertIn("no-store", headers["Cache-Control"])
            chat.close()
            self.assertEqual(self.request(url)[0], 404)

    def test_suivi_http(self):
        suivi = self.workspace()
        api = self.api
        with patch.object(api, "APP", Mock()), patch.object(api, "CONV", None):
            server = api.Server(("127.0.0.1", 0), api.Handler)
            self.addCleanup(server.server_close)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.shutdown)
            self.port = server.server_port
            def call(body=None, expected=200):
                code, _, data = self.request("/api/workspace", body)
                self.assertEqual(code, expected, data)
                return json.loads(data)
            project = call()["projects"][0]
            key = project["id"]
            edit = dict(op="edit", id=key, rev=0, goal="Objectif", notes="Décision")
            call(edit)
            call(edit, 400)
            task = dict(title="Réviser", state="todo", important=True, due="2028-04-04", session="demo-1")
            call(dict(op="task", id=key, rev=1, task=dict(task, session="../../hors")), 400)
            call(dict(op="task", id=key, rev=1, task=task))
            tid = call()["projects"][0]["tasks"][0]["id"]
            task["state"] = "done"
            call(dict(op="task", id=key, rev=2, task=task, taskId=tid))
            row = suivi.read()[key]
            self.assertEqual(row["tasks"][0]["session"], "demo-1")
            self.assertEqual((row["notes"], row["tasks"][0]["state"]), ("Décision", "done"))
            call(dict(op="remove", id=key, rev=3, taskId=tid))
            self.assertEqual(call()["projects"][0]["tasks"], [])

    def test_suivi_import_et_dossiers(self):
        s = self.workspace()
        project = s.listing()[0]
        body = dict(op="import", id=project["id"], rev=0, goal="But", tasks=[{"title":"Test"}])
        s.change(body)
        with self.assertRaises(ValueError):
            s.change(dict(body, rev=1))
        add = dict(op="add", folder="Projet démo", create=True)
        for args, remote in [(add, True), (dict(add, folder="../hors"), False)]:
            with self.assertRaises(ValueError):
                s.change(args, remote)
        key = s.change(add)["id"]
        self.assertTrue((s.PARENT / add["folder"]).is_dir())
        s.change(dict(op="pin", id=key, rev=1))
        self.assertEqual([p["pinned"] for p in s.listing()], [False, True])
        self.assertEqual(s.listing()[0]["tasks"][0]["title"], "Test")
        with self.assertRaises(ValueError):
            s.change(dict(op="task", id=key, rev=2, task={"title":"T", "due":"2026-02-31"}))
        self.assertEqual(s.listing()[1]["rev"], 2)

    def test_suivi_distant(self):
        self.workspace()
        with patch.object(self.api.config, "load_settings", return_value={"remote_chat":False}):
            for fn in (self.api._workspace, self.api._workspace_change):
                with self.assertRaises(RuntimeError):
                    fn(Mock(remote=True), {})

    def test_interrupteurs_et_modele_texte(self):
        caps = self.api.capabilities
        folder = self.api.config.MODELS_DIR / "exemple"
        path = str(folder / "exemple.gguf")
        model = dict(key=path, path=path, folder=str(folder), complete=True, template_tools=True)
        with patch.object(caps.gguf, "find", return_value=model):
            self.assertTrue(caps.configure(path, {"tools": True})["tools"])
            self.assertFalse(caps.configure(path, {"tools": False})["tools"])
            self.assertFalse(caps.enabled(path, "tools"))
            self.assertFalse(caps.enabled(self.api.config.hub_path(Path(path)), "tools"))
            for changes in ({"vision": True}, {"tools": "true"}, {"projector": "externe.gguf"}):
                with self.assertRaises(ValueError):
                    caps.configure(path, changes)
            self.assertFalse(caps.enabled(path, "tools"))
            proj = folder / "mmproj-F16.gguf"
            with patch.object(caps, "projector", return_value=proj):
                self.assertTrue(caps.configure(path, {"vision": True})["vision"])
                self.assertFalse(caps.configure(path, {"vision": False})["vision"])
                self.assertFalse(caps.enabled(path, "tools"))
                self.assertFalse(caps.enabled(path, "vision"))

    def test_images_et_api_externe(self):
        req = Mock()
        img = {"type":"image_url", "image_url":{"url":"data:image/jpeg;base64,QQ=="}}
        messages = [{"role":"user", "content":[img]}]
        self.assertTrue(self.api._has_images(messages))
        req.body.return_value = {"target":{"kind":"endpoint"}, "messages":messages}
        with patch.object(self.api.eng, "chat") as chat:
            with self.assertRaises(ValueError):
                self.api._chat(req, {})
            chat.assert_not_called()
        with self.assertRaises(ValueError):
            self.api._has_images(messages * 5)
        img["image_url"]["url"] = "https://example.invalid/photo.jpeg"
        with self.assertRaises(ValueError):
            self.api._has_images(messages)

    def test_fichier_auxiliaire_mtp(self):
        variants, projectors = self.api.hf._group_files(
            [{"path":p, "size":123} for p in ["mtp-test-Q8_0.gguf", "modele-Q8_0.gguf", "mmproj-F16.gguf"]])
        self.assertEqual(len(projectors), 1)
        self.assertEqual([x["key"] for x in variants], ["modele-Q8_0.gguf"])

    def test_dflash_catalogue_et_disque(self):
        hf, gguf = self.api.hf, self.api.gguf
        main = "Muse-Glimmer-1.5-30B-Q4_K_M.gguf"
        aux = ["dflash-Muse-Glimmer-1.5-30B-Q8_0.gguf", "DFLASH2_modele.gguf",
               "dflash-2.modele-Q4_0.gguf", "modele-DFlash-Q8_0.gguf"]
        tree = [dict(type="file", path="Q4/" + f, size=100) for f in aux + [main]]
        repo = "ggml-org/Muse-Glimmer-1.5-30B-GGUF"
        with patch.object(hf, "get_json", side_effect=[({"id": repo}, None), (tree, None)]), \
                patch.object(hf, "_request", return_value=("", {})), \
                patch.object(hf.sysinfo, "machine", return_value={}), \
                patch.object(hf.sysinfo, "fit", return_value={"level": "gpu"}), \
                patch.object(gguf, "scan", return_value=[]):
            info = hf.model(repo)
        self.assertEqual(info["recommended"], "Q4/" + main)
        self.assertEqual([v["key"] for v in info["variants"]], ["Q4/" + main])
        self.assertEqual(hf._group_files(tree[:-1]), ([], []))
        with tempfile.TemporaryDirectory() as folder, \
                patch.object(gguf.config, "model_dirs", return_value=[Path(folder)]), \
                patch.object(gguf, "describe", side_effect=lambda p: {"path": str(p)}):
            for name in aux + [main, "Flash-Q4_0.gguf"]:
                (Path(folder) / name).touch()
            self.assertEqual({Path(m["path"]).name for m in gguf.scan()}, {main, "Flash-Q4_0.gguf"})

    def test_vues_mobiles(self):
        db = self.api.db
        rid = db.create_run({"name":"Essai"}, ["expert_contexte"], {})
        self.addCleanup(db.delete_run, rid)
        for i in range(10):
            db.add_result(rid, {"suite":"expert_contexte", "test_id":f"id{i}", "score":i % 2,
                                "prompt":"Donnée " * 120, "expected":"abc", "output":"**abc**",
                                "reasoning":"aucune transmission " * 300})
        _, headers, _ = self.request("/api/login", {"code":self.code})
        cookie = headers["Set-Cookie"].split(";")[0]
        page = f"/api/runs/{rid}"
        summary = json.loads(self.request(page+"?view=progress", cookie=cookie)[2])
        self.assertNotIn("metrics", summary)
        self.assertNotIn("output", summary["results"][0])
        review = json.loads(self.request(page+"?view=review", cookie=cookie)[2])["results"]
        self.assertNotIn("reasoning", review[0])
        self.assertEqual(review[0]["output"], "**abc**")
        self.assertIsNone(review[1]["output"])
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=4)
        self.addCleanup(conn.close)
        conn.request("GET", page+"?view=compare", headers={"Cookie":cookie, "Accept-Encoding":"gzip, br"})
        res = conn.getresponse()
        self.assertEqual(res.headers["Content-Encoding"], "gzip")
        data = json.loads(gzip.decompress(res.read()))
        self.assertEqual(len(data["results"]), 10)
        self.assertNotIn("metrics", data)
        self.assertIn("reasoning", data["results"][0])

    def test_mobile(self):
        self.assertIn(b"apple-mobile-web-app-capable", self.request("/")[2])
        status, headers, body = self.request("/hub.webmanifest")
        self.assertEqual(status, 200)
        self.assertEqual(headers.get_content_type(), "application/manifest+json")
        manifest = json.loads(body)
        self.assertEqual(manifest["display"], "standalone")
        self.assertEqual(manifest["start_url"], "/")
        self.assertEqual(self.request(manifest["icons"][0]["src"])[1].get_content_type(), "image/png")
        self.assertEqual(self.request("/api/ping")[0], 401)
        _, headers, _ = self.request("/api/login", {"code": self.code})
        cookie = headers["Set-Cookie"].split(";")[0]
        self.assertIn(b"hub.js", self.request("/", cookie=cookie)[2])
        self.assertEqual(self.request("/api/ping", cookie=cookie)[0], 200)
        self.assertEqual(self.request("/api/settings", {}, cookie)[0], 403)
        self.assertEqual(self.request("/api/conv/state", cookie=cookie)[0], 400)

    def test_chargement_simultane(self):
        _, headers, _ = self.request("/api/login", {"code": self.code})
        cookie = headers["Set-Cookie"].split(";")[0]
        paths = ["/charts.js", "/hub.js", "/navigation.js", "/app.js", "/boot.js",
                 "/conversations.js", "/modeles.js", "/sandbox.js", "/hub.css", "/style.css"]
        with ThreadPoolExecutor(max_workers=12) as pool:
            responses = list(pool.map(lambda p: self.request(p, cookie=cookie), paths * 2))
        for status, headers, body in responses:
            self.assertEqual(status, 200)
            self.assertNotEqual(headers.get_content_type(), "text/html")
            self.assertTrue(body)

    def test_conversation_si_modele_change(self):
        app = Mock()
        app.engine.running.return_value = True
        app.engine.status.return_value = {"key": "B"}
        request = Mock()
        with patch.object(self.api, "APP", app), patch.object(self.api.eng, "chat") as chat, \
                patch.object(self.api.R, "resolve_model", return_value={"key":"hub:b.gguf"}):
            for target in [{"kind":"engine","key":"A"}, {"kind":"hub","model_path":"a.gguf"}]:
                request.body.return_value = {"messages": [], "target": target}
                with self.assertRaises(ValueError):
                    self.api._chat(request, {})
            chat.assert_not_called()

    def test_campagne_atomique_et_annulation(self):
        runner = self.api.R
        db = self.api.db
        with patch.object(threading.Thread, "start"):
            queue = runner.Runner(None, None, Mock())
        models = [{"kind": "local", "name": name, "key": name} for name in ("A", "B")]
        before = len(db.list_runs())
        with patch.object(runner.S, "all_suites", return_value=[{"id": "test"}]), \
                patch.object(runner.S, "get", return_value={"name": "Test"}):
            with patch.object(runner, "resolve_model", side_effect=[models[0], ValueError("absent")]):
                with self.assertRaises(ValueError):
                    queue.submit(models, ["test"], {})
            self.assertEqual(len(db.list_runs()), before)
            self.assertFalse(queue.busy())
            with self.assertRaises(sqlite3.ProgrammingError):
                db.create_runs([models[0], {"name": object()}], ["test"], {})
            self.assertEqual(len(db.list_runs()), before)
            with patch.object(runner, "resolve_model", side_effect=models):
                ids = queue.submit(models, ["test"], {"nuit": True})
        self.assertEqual(queue.state()["models"], dict(zip(ids, ["A", "B"])))
        with self.assertRaises(ValueError):
            queue.delete(ids[0])
        queue.cancel(ids[0])
        self.assertEqual(queue.nuit_attente(), 1)
        queue.cancel_all()
        self.assertFalse(queue.nuits or queue.specs or queue.queue)
        for rid in ids:
            self.assertEqual(db.get_run(rid)["status"], "annulé")
            queue.delete(rid)
        self.assertEqual(len(db.list_runs()), before)

    def test_classement_zero_et_mesure_sans_note(self):
        def run(rid, model, score):
            return dict(id=rid, model_key=model, model_kind="local", model_name=model,
                        status="terminé", finished=rid, quant="", params_b=1, size_bytes=1,
                        summary={"score": score, "by_suite": {"test": {"score": score}}})
        rows = [run(3,"B",None), run(2,"A",None), run(1,"A",0)]
        result = self.api.App.leaderboard(None, "best", rows)
        self.assertEqual([r["run_id"] for r in result], [1,3])
        self.assertEqual(result[0]["summary"]["score"], 0)

    def test_navigation_independante(self):
        app = Mock(goto="tests/hub")
        for component, method, result in (("monitor", "since", []), ("runner", "state", {}),
                                           ("log", "since", []), ("engine", "status", {}),
                                           ("downloads", "list", []), ("tuner", "status", {})):
            getattr(getattr(app, component), method).return_value = result
        live = self.api.App.live
        self.assertIsNone(live(app, 0, 0, detached=False)["goto"])
        self.assertEqual(live(app, 0, 0, detached=True)["goto"], "tests/hub")
        self.assertIsNone(live(app, 0, 0, detached=True)["goto"])


if __name__ == "__main__":
    unittest.main()
