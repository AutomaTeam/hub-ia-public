"""Vérification locale sans charger de modèle. python -B Tests/test_mini_agents.py"""
import http.server
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

CODE = Path(__file__).resolve().parents[1] / "Qwen pour Claude/code-mode"
sys.path.insert(0, str(CODE))
import mini_agents as agents
import activite
import veille


class MiniAgents(unittest.TestCase):
    def test_tableau_sans_contenu(self):
        with tempfile.TemporaryDirectory() as d, patch.object(activite, "STATE", Path(d)):
            with patch.object(agents, "_compute", return_value={"avis":"privé"}):
                agents.run("plan", "mission confidentielle")
            with patch.object(agents, "_compute", side_effect=ValueError("erreur privée")):
                with self.assertRaises(ValueError):
                    agents.run("tests", "extrait privé")
            journal = [json.loads(p.read_bytes()) for p in Path(d).glob("*.json")]
            self.assertEqual({r["phase"] for r in journal}, {"done", "error"})
            self.assertNotIn("privé",str(journal))
            self.assertNotIn("confidentielle",str(journal))
            for _ in range(34):
                activite.Signal("job","manual","tests").finish("done")
            self.assertEqual(len(list(Path(d).glob("*.json"))),32)
            watch=activite.Signal("monitor","watch")
            watch.update("watching",files=3)
            self.assertEqual(json.loads(watch.path.read_bytes())["files"],3)
            watch.close()
            self.assertFalse(watch.path.exists())

    def test_cpu(self):
        args = agents.command("plan", "fichier")
        for flag, value in (("--device", "none"), ("--fit", "off"), ("-ngl", "0")):
            self.assertEqual(args[args.index(flag)+1], value)
        self.assertIn("--no-op-offload", args)
        self.assertIn("--no-kv-offload", args)
        self.assertLessEqual(agents.THREADS, 3)

    def test_validation(self):
        for roles in [[], ["tests", "tests"], ["plan", "tests", "synthese"], [None], ["shell"], "plan"]:
            with self.assertRaises(ValueError):
                agents.consult("a", roles)
        for text in ["", " ", None, "a"*3601, "é"*2600, "\0"]:
            with self.assertRaises(ValueError):
                agents.validate(text)

    def test_deux_places(self):
        with tempfile.TemporaryDirectory() as d, patch.object(agents, "LOCKS", Path(d)):
            stop = threading.Event()
            with agents.slot(stop), agents.slot(stop):
                with patch.object(agents.time, "monotonic", side_effect=[0, 60]), self.assertRaises(ValueError):
                    with agents.slot(stop):
                        self.fail("troisième mission simultanée")
            with agents.slot(stop):
                pass

    def test_avis(self):
        barrier = threading.Barrier(2, timeout=5)
        def fake(role, text):
            barrier.wait()
            if role == "tests":
                raise ValueError("indisponible")
            return {"role": role, "avis": "OK"}
        with patch.object(agents, "run", fake):
            result = agents.consult("question", ["plan", "tests"])
        self.assertEqual(result[0]["avis"], "OK")
        self.assertIn("erreur", result[1])

    def test_gros_modele(self):
        """Le gros modèle répond si son serveur est au repos. Sinon le 3B garde la main."""
        seen, etat = [], {"slots": [{"is_processing": False, "n_prompt_tokens": 30000}], "code": 200}

        class Faux(http.server.BaseHTTPRequestHandler):
            def reply(self, code, value):
                raw = json.dumps(value).encode()
                self.send_response(code)
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
            def do_GET(self):
                self.reply(200, etat["slots"])
            def do_POST(self):
                seen.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
                self.reply(etat["code"], {"choices": [{"message": {"content": "Avis"}, "finish_reason": "stop"}]})
            def log_message(self, *args):
                pass

        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Faux) as srv, tempfile.TemporaryDirectory() as d:
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            real = agents.http.client.HTTPConnection
            port = srv.server_address[1]
            marque = Path(d) / "etat.txt"
            marque.write_text("1")
            with patch.object(agents.http.client, "HTTPConnection", lambda host, _port, timeout: real(host, port, timeout=timeout)), \
                    patch.object(agents, "SERVEUR", marque), patch.object(agents, "LOCKS", Path(d)), \
                    patch.object(activite, "STATE", Path(d) / "etat"), patch.object(agents.subprocess, "Popen", side_effect=OSError("3B")):
                self.assertEqual([r["avis"] for r in agents.consult("def f(): pass", ["relecture", "tests"])], ["Avis", "Avis"])
                self.assertEqual(len(seen), 2)
                self.assertEqual(seen[0]["messages"][0], seen[1]["messages"][0])   # début commun, lu une seule fois
                self.assertFalse(seen[0]["chat_template_kwargs"]["enable_thinking"])
                self.assertTrue(agents.serveur_libre("qwen"))
                self.assertFalse(agents.serveur_libre("manual"))     # une conversation occupe la place
                self.assertFalse(agents.serveur_libre("watch"))      # la veille reste sur le processeur
                etat["slots"][0]["n_prompt_tokens"] = 0
                self.assertTrue(agents.serveur_libre("manual"))
                etat["code"] = 500
                with self.assertRaises(ValueError):                  # refus du serveur : le 3B est appelé
                    agents.consult("a", ["plan"])
                self.assertEqual(len(seen), 3)
                etat["slots"][0]["is_processing"] = True
                self.assertFalse(agents.serveur_libre("qwen"))
                marque.unlink()
                etat["slots"][0]["is_processing"] = False
                self.assertFalse(agents.serveur_libre("qwen"))       # serveur d'un autre programme
            srv.shutdown()
        self.assertEqual(agents._emprunts, 0)

    def test_mcp(self):
        requests = [{"method":"tools/list"}, {"method":"tools/call","params":{
            "name":"mini_agents","arguments":{"mission":"a","roles":["plan"],"path":"x"}}}]
        data = "".join(json.dumps(dict(r,jsonrpc="2.0",id=i))+"\n" for i,r in enumerate(requests)).encode()
        for flag in ("0", "1"):
            out = subprocess.check_output([sys.executable, "-I", "-S", "-B", str(CODE/"serveur.py")],
                                          input=data,env={**os.environ,"HUB_MINI_AGENTS":flag},timeout=10)
            tools, call = [json.loads(line)["result"] for line in out.splitlines()]
            self.assertEqual("mini_agents" in [t["name"] for t in tools["tools"]], flag=="1" and agents.available())
            self.assertTrue(call["isError"])

    def test_veille(self):
        with tempfile.TemporaryDirectory() as d:
            root, stop = Path(d), threading.Event()
            for sub in ("node_modules", ".git", "build"):
                (root/sub).mkdir()
                (root/sub/"a.js").write_text("non")
            for name in (".env", "secret.py", ".cache.js", "page.min.js", "a.txt"):
                (root/name).write_text("non")
            code = root/"a.gd"
            code.write_text("pass\n"*500+"return 0")
            first, _ = veille.snapshot(root, {}, stop)
            self.assertEqual(list(first), ["a.gd"])
            self.assertIsNone(veille.changes(first, first))
            code.write_text("pass\n"*500+"return 123")
            new, _ = veille.snapshot(root, first, stop)
            title, mission = veille.changes(first, new)
            self.assertEqual(title, "a.gd")
            self.assertIn("+return 123", mission)
            self.assertIn("-return 0", mission)
            self.assertIn("supprimé", veille.changes(new, {})[1])
            self.assertIn("créé", veille.changes({}, new)[1])
            self.assertEqual(code.read_text(), "pass\n"*500+"return 123")
            agents.validate(mission)


if __name__ == "__main__":
    unittest.main()
