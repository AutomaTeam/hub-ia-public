"""Agent de fond, sans charger de modèle. python -B Tests/test_renfort.py"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

CODE = Path(__file__).resolve().parents[1] / "Qwen pour Claude/code-mode"
sys.path.insert(0, str(CODE))
import renfort as r
import repos_hub


class Faux:
    """Moteur simulé : renvoie les réponses prévues et garde les messages reçus."""
    def __init__(self, *answers, running=True):
        self.answers, self.seen, self.up = list(answers), [], running

    def chat(self, messages, **extra):
        self.seen.append((json.loads(json.dumps(messages)), extra))
        return self.answers.pop(0)

    def running(self):
        return self.up

    def start(self, free):
        self.up = True


def points(*rows):
    return {"content": json.dumps({"points": [dict(ligne=l, extrait=x, probleme="p", correction="c", gravite="haute") for l, x in rows]})}


def verdicts(*rows):
    return {"content": json.dumps({"verdicts": [dict(ligne=l, entree_precise="[]", resultat_obtenu="x", resultat_attendu=a, le_code_est=v)
                                                for l, v, a in rows]})}


def tool(name, **args):
    return {"content": "", "tool_calls": [{"id": "1", "type": "function", "function": {"name": name, "arguments": json.dumps(args)}}]}


class Renfort(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.folder = self.root / "projet"
        self.folder.mkdir()
        (self.folder / "a.py").write_text("def f(x):\n    return 1 / x\n", encoding="utf-8")
        data = self.root / "MiniAgents"
        for name, value in dict(LOCKS=data, DIR=data/"Renfort", QUEUE=data/"Renfort/file", OFF=data/"Renfort/off",
                                STATUS=data/"Renfort/statut.txt", LOAD=data/"Renfort/charge.txt").items():
            p = patch.object(r, name, value)
            p.start()
            self.addCleanup(p.stop)
        r.QUEUE.mkdir(parents=True)

    def test_signalements_inventes_ou_refutes(self):
        text = "def f(x):\n    return 1 / x\n\ny = f(2)\ntoken = 'abc'\n"
        engine = Faux(points((9, "2| return 1 / x"), (1, "ligne absente"), (4, "y = f(2)"), (5, "token = 'abc'"), (1, "def f(x):")),
                      verdicts((2, "fautif", "y"), (4, "correct", "y"), (1, "fautif", "x"), (5, "fautif", "y"), (99, "fautif", "y")))
        found = r.inspect(engine, "a.py", text)
        self.assertEqual([(p["ligne"], p["extrait"]) for p in found], [(2, "return 1 / x")])
        self.assertFalse(engine.answers)

    def test_lots(self):
        lines = [f"x{i} = {i}" for i in range(1200)]
        seen = set()
        for start, part in r.lots(lines):
            self.assertLessEqual(len(part), r.LOT_LIGNES)
            seen.update(range(start, start + len(part)))
        self.assertEqual(len(seen), 1200)
        self.assertEqual(len(list(r.lots(["a" * 50000] * 3))), 1)

    def test_outils_limites_au_projet(self):
        (self.root / "dehors.py").write_text("prive", encoding="utf-8")
        (self.folder / "secret.py").write_text("prive", encoding="utf-8")
        tools = r.Tools(self.folder, {"a.py": ((0, 0), "def f(x):\n    return 1 / x")})
        for name in ("../dehors.py", str(self.root / "dehors.py"), "secret.py", ".env", "C:a.py", "a.txt", None):
            self.assertTrue(tools.call("lire", {"fichier": name}).startswith("Erreur"), name)
        self.assertIn("2|     return 1 / x", tools.call("lire", {"fichier": "a.py"}))
        self.assertEqual(tools.call("chercher", {"texte": "1 / X"}), "a.py:2| return 1 / x")
        self.assertEqual(tools.call("lister", {}), "a.py")
        self.assertEqual(tools.call("ecrire", {}), "Outil inconnu.")
        self.assertTrue(tools.call("lire", {"fichier": "a.py", "debut": "x"}).startswith("Erreur"))

    def test_boucle_bornee(self):
        tools = r.Tools(self.folder, {})
        engine = Faux(tool("lire", fichier="a.py"), {"content": "<think>x</think>Division par zéro ligne 2."})
        self.assertEqual(r.explore(engine, tools, "Vérifie"), "Division par zéro ligne 2.")
        self.assertIn("1 / x", engine.seen[1][0][-1]["content"])
        engine = Faux(*[tool("lister")] * 3, {"content": "fin"})
        self.assertEqual(r.explore(engine, tools, "Vérifie", turns=4), "fin")
        self.assertEqual(engine.seen[-1][1]["tool_choice"], "none")

    def test_discussion(self):
        name = r.re.sub(r"[^A-Za-z0-9]", "-", str(self.folder))
        path = self.root / ".claude-qwen/projects" / name / "s1.jsonl"
        path.parent.mkdir(parents=True)
        def row(kind, content, **more):
            return json.dumps(dict(type=kind, message=dict(content=content), **more))
        path.write_text("\n".join([
            row("user", "Ajoute le son <hub-project>notes privées</hub-project>"), row("assistant", [{"type": "text", "text": "Je commence"}]),
            row("user", [{"type": "tool_result", "content": "ok"}]), row("assistant", [{"type": "text", "text": "Son ajouté"}]),
            row("user", "méta", isMeta=True), row("user", "<command-name>x</command-name>"), "pas du json user",
            json.dumps({"type": "api-request-blob", "message": {"content": "user"}}), row("user", "Puis le menu")]), encoding="utf-8")
        with patch.object(r.Path, "home", return_value=self.root):
            key, _, turns = r.transcript(self.folder)
        self.assertEqual(turns, [["Ajoute le son", "Son ajouté"], ["Puis le menu", ""]])
        self.assertTrue(key.startswith("s1:"))

    def test_depot_et_resultats(self):
        with patch.object(r, "allowed_project", return_value=True):
            with self.assertRaisesRegex(ValueError, "arrêté"):
                r.submit(self.folder, "Cherche")
            r.STATUS.write_text("En veille", encoding="utf-8")
            for bad in ("", " ", None, "a" * 6001, "\0"):
                with self.assertRaises(ValueError):
                    r.submit(self.folder, bad)
            r.submit(self.folder, "Cherche l’erreur")
            self.assertIn("1 mission(s) en attente", r.results(self.folder))
            worker = r.Worker(Faux({"content": "Ligne 2, division par zéro."}), None)
            worker.guard = type("G", (), {"ended": threading.Event(), "task": ""})()
            with patch.object(repos_hub, "active", side_effect=OSError):
                self.assertTrue(worker.step())
            out = r.results(self.folder)
            self.assertIn("0 mission(s) en attente", out)
            self.assertIn("Ligne 2, division par zéro.", out)
            for _ in range(10):
                r.submit(self.folder, "x")
            with self.assertRaisesRegex(ValueError, "Dix"):
                r.submit(self.folder, "x")
        with patch.object(r, "allowed_project", return_value=False), self.assertRaisesRegex(ValueError, "autorisé"):
            r.submit(self.folder, "x")
        r.OFF.write_text("1")
        with self.assertRaisesRegex(ValueError, "désactivé"):
            r.submit(self.folder, "x")

    def test_relecture_une_seule_fois(self):
        old = time.time() - 600
        os.utime(self.folder / "a.py", (old, old))
        worker = r.Worker(Faux(points((2, "return 1 / x")), verdicts((2, "fautif", "y"))), None)
        worker.guard = type("G", (), {"ended": threading.Event(), "task": ""})()
        with patch.object(r, "allowed_project", return_value=True), patch.object(repos_hub, "active", return_value=self.folder), \
                patch.object(r, "transcript", return_value=None):
            self.assertTrue(worker.step())
            self.assertFalse(worker.step())
            self.assertIn("a.py   ligne 2", r.results(self.folder))
            self.assertIn("Avec [] : obtenu x ; attendu y", r.results(self.folder))
            (self.folder / "a.py").unlink()
            (self.folder / "b.py").write_text("x = 1\n", encoding="utf-8")  # trop récent pour être relu
            self.assertFalse(worker.step())
            self.assertNotIn("a.py", r.results(self.folder))
        self.assertEqual([p.name for p in self.folder.iterdir()], ["b.py"])

    def test_derniere_version(self):
        """Le changement est relu avant les fichiers, une seule fois ; les points restent tant que leur ligne est là."""
        import subprocess
        def g(*a):
            return subprocess.run(["git", "-C", str(self.folder), "-c", "user.name=t", "-c", "user.email=t@t", *a], check=True, capture_output=True, text=True).stdout.strip()
        def version(texte):
            (self.folder / "a.py").write_text(texte, encoding="utf-8")
            old = time.time() - 600
            os.utime(self.folder / "a.py", (old, old))
            g("add", "-A")
            env = f"{int(old)} +0000"
            with patch.dict(os.environ, GIT_COMMITTER_DATE=env, GIT_AUTHOR_DATE=env):
                g("commit", "-qm", "v")
            g("update-ref", "refs/hub/derniere", "HEAD")
            return g("rev-parse", "HEAD")
        g("init", "-q")
        version("def f(x):\n    return 1 / x\n")
        self.assertIsNone(r.new_version(self.folder, {}))        # tout premier état : rien n'a changé
        v2 = version("def f(x):\n    if x:\n        return 1 / x\n    return 2 / x\n")
        (self.folder / "secret.py").write_text("x = 1\n", encoding="utf-8")
        parts = list(r.version_parts(self.folder, v2, v2 + "~1"))
        self.assertEqual([n for n, _ in parts], ["a.py"])
        self.assertIn("+    2 |     if x:", parts[0][1])
        self.assertIn("-      |     return 1 / x", parts[0][1])
        def pts(*rows):
            return {"content": json.dumps({"examen": [], "points": [dict(fichier=f, ligne=l, extrait=x, probleme="Division par zéro. Suite", correction="c", gravite="haute")
                                                                     for f, l, x in rows]})}
        moteur = Faux(pts(("a.py", 9, "return 2 / x"), ("b.py", 1, "x = 1"), ("a.py", 1, "ligne inventée")), verdicts((1, "fautif", "y")))
        worker = r.Worker(moteur, type("G", (), {"ended": threading.Event(), "task": ""})())
        with patch.object(r, "allowed_project", return_value=True), patch.object(repos_hub, "active", return_value=self.folder), \
                patch.object(r, "transcript", return_value=None), patch.object(r.veille, "snapshot", return_value=({}, [])):
            self.assertTrue(worker.step())
            self.assertFalse(worker.step())
            etat = r.read(r.DIR / r.project_id(self.folder) / "etat.json")["version"]
            self.assertEqual((etat["tete"], len(etat["constats"]), etat["constats"][0]["ligne"], etat["constats"][0]["titre"]), (v2, 1, 4, "Division par zéro."))
            self.assertEqual(etat["nouveaux"], [etat["constats"][0]["id"]])
            self.assertFalse(etat["constats"][0]["sur"])
            self.assertIn("DERNIÈRES VERSIONS   /   a.py   ligne 4", r.results(self.folder))
            version("import os\ndef f(x):\n    if x:\n        return 1 / x\n    return 2 / x\n")   # le point reste, sa ligne suit
            moteur.answers = [pts()]
            self.assertTrue(worker.step())
            etat = r.read(r.DIR / r.project_id(self.folder) / "etat.json")["version"]
            self.assertEqual((etat["nouveaux"], etat["constats"][0]["ligne"]), ([], 5))
            version("def f(x):\n    return 1 / x if x else 0\n")
            moteur.answers = [pts()]
            self.assertTrue(worker.step())
            self.assertNotIn("DERNIÈRES VERSIONS", r.results(self.folder))

    def test_echec_non_repete(self):
        old = time.time() - 600
        os.utime(self.folder / "a.py", (old, old))
        worker = r.Worker(Faux({"content": '{"points": [{"li'}), None)
        worker.guard = type("G", (), {"ended": threading.Event(), "task": ""})()
        with patch.object(r, "allowed_project", return_value=True), patch.object(repos_hub, "active", return_value=self.folder), \
                patch.object(r, "transcript", return_value=None):
            self.assertTrue(worker.step())
            worker.retry.clear()
            self.assertFalse(worker.step())
        self.assertIn("non aboutie   a.py", r.results(self.folder))
        self.assertIn("0 fichier(s) relus", r.results(self.folder))

    def test_priorites(self):
        guard = r.Guard(Faux(), 0)
        with patch.object(repos_hub, "free_memory", return_value=50 * r.GO), patch.object(r, "qwen_busy", return_value=True):
            for profile, expected in dict(qwen="", auto="", repos="", nuit="", agents="", labo="pause", gpu="pause",
                                          charge="pause", ralenti="pause", ram="stop").items():
                guard.hold = 0
                with patch.object(r, "budget", return_value=profile):
                    self.assertEqual(guard.pause_reason()[0], expected, profile)
            # La protection de Qwen tient même si une nouvelle réponse commence aussitôt.
            guard.hold = 0
            with patch.object(r, "budget", return_value="ralenti"):
                guard.pause_reason()
            with patch.object(r, "budget", return_value="qwen"):
                self.assertEqual(guard.pause_reason()[0], "pause")
                guard.hold = 0
                (r.LOCKS / "mode.txt").write_text("eco")
                self.assertEqual(guard.pause_reason()[0], "pause")
                (r.LOCKS / "mode.txt").write_text("auto")
                with patch.object(repos_hub, "free_memory", return_value=5 * r.GO):
                    self.assertEqual(guard.pause_reason()[0], "stop")
                r.OFF.write_text("1")
                self.assertEqual(guard.pause_reason()[0], "stop")

    def test_modele_selon_la_ram(self):
        ai = self.root / "ai"
        for _, rel in r.MODELS:
            path = ai / "HuggingFace" / rel
            path.parent.mkdir(parents=True)
            path.write_bytes(b"x")
        with patch.object(r, "AI", ai), patch.object(r, "model_file", side_effect=lambda p: (5 if "7b" in p.name else 19 if "30B" in p.name else 34) * r.GO):
            self.assertIn("35B", r.choose(60 * r.GO)[0])
            self.assertIn("30B", r.choose(40 * r.GO)[0])
            self.assertIn("7B", r.choose(20 * r.GO)[0])
            self.assertIsNone(r.choose(10 * r.GO))

    def test_charge_deduite(self):
        self.assertEqual(r.own_load(), 0)
        r.LOAD.write_text("20")
        self.assertEqual(r.own_load(), 20)
        self.assertEqual(repos_hub.reason(300, 45, 50 * r.GO), "")
        self.assertIn("CPU", repos_hub.reason(300, 55, 50 * r.GO))
        os.utime(r.LOAD, (time.time() - 60,) * 2)
        self.assertEqual(r.own_load(), 0)

    def test_threads_selon_qwen(self):
        """Huit threads seulement si Qwen laisse le processeur libre."""
        etat = self.folder / "serveur.txt"
        with patch.object(r, "SERVEUR", etat), patch.object(r, "THREADS", 4):
            self.assertIsNone(r.threads_voulus())
            for text, n in (("9\n--model x cache=1536 part=0 graphe= moteur=b13604", 8), ("9\ncache=1280 part=0.9 graphe=0 moteur=b13604", 4),
                            ("9\n--model x cache=2048", 4), ("9\ncache=0 part=0 graphe= moteur=b13604", 4),
                            ("9\ncache=1536 part=0 graphe=\ncache-reel=1024", 8), ("9\ncache=1536 part=0 graphe=\ncache-reel=0", 4)):
                etat.write_text(text)
                self.assertEqual(r.threads_voulus(), n, text)
            engine = r.Engine()
            engine.threads = 4
            with patch.object(engine, "running", return_value=True):
                self.assertTrue(engine.adapted())
                etat.write_text("9\ncache=1536 part=0 graphe=")
                self.assertFalse(engine.adapted())
                etat.unlink()
                self.assertTrue(engine.adapted())    # serveur arrêté : ne pas recharger pour rien

    def test_suspension_et_fermeture(self):
        engine = r.Engine()
        engine.proc = subprocess.Popen([sys.executable, "-c", "while True: pass"], creationflags=0x08000040)
        try:
            engine.job = r.bind(engine.proc)
            def cpu():
                t = [r.c.c_uint64() for _ in range(4)]
                r.c.windll.kernel32.GetProcessTimes(r.c.c_void_p(int(engine.proc._handle)), *map(r.c.byref, t))
                return t[2].value + t[3].value
            time.sleep(.5)
            engine.freeze(True)
            time.sleep(.1)
            before = cpu()
            time.sleep(.4)
            self.assertEqual(cpu(), before)
            engine.freeze(False)
            time.sleep(.6)
            self.assertGreater(cpu(), before)
            engine.freeze(True)  # l'arrêt doit marcher même suspendu
        finally:
            engine.stop()
        self.assertFalse(engine.running())

    def test_outil_mcp(self):
        script = CODE / "serveur.py"
        lines = "\n".join(json.dumps(dict(jsonrpc="2.0", id=i, method=m, params=p)) for i, (m, p) in enumerate([
            ("tools/list", {}), ("tools/call", {"name": "agent_fond", "arguments": {"action": "resultats"}}),
            ("tools/call", {"name": "agent_fond", "arguments": {"action": "effacer"}})])) + "\n"
        for flag in ("0", "1"):
            env = dict(os.environ, HUB_RENFORT=flag, HUB_MINI_AGENTS="0", CLAUDE_PROJECT_DIR=str(self.folder))
            out = subprocess.run([sys.executable, "-I", "-S", "-B", str(script)], input=lines.encode(), capture_output=True, env=env, timeout=20).stdout
            rows = [json.loads(x)["result"] for x in out.splitlines()]
            on = flag == "1" and r.available()
            self.assertEqual("agent_fond" in [t["name"] for t in rows[0]["tools"]], on)
            self.assertEqual(rows[1]["isError"], not on)
            self.assertTrue(rows[2]["isError"])


if __name__ == "__main__":
    unittest.main()
