"""Tests du serveur local. Données de démonstration et protocole stdio."""
import importlib.util
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "Qwen pour Claude" / "code-mode" / "serveur.py"
spec = importlib.util.spec_from_file_location("code_mode", SCRIPT)
cm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cm)


class CodeMode(unittest.TestCase):
    def test_audit_avec_et_sans_image(self):
        payload = {"metrics":{"width":390, "issues":[]}, "png":"YWJj"}
        for vision in (False, True):
            with patch.object(cm, "AUDIT", True), patch.object(cm, "CAPTURE", vision), patch.object(cm.subprocess,"run") as run:
                run.return_value.returncode = 0
                run.return_value.stdout = json.dumps(dict(payload,png="YWJj" if vision else "")).encode()
                result = cm.handle(dict(id=1,jsonrpc="2.0",method="tools/call",
                    params=dict(name="audit",arguments={"url":"http://localhost:3000/"})))["result"]
                self.assertFalse(result["isError"])
                self.assertEqual(json.loads(run.call_args.kwargs["input"])["image"], vision)
                self.assertEqual([x["type"] for x in result["content"]], ["text","image"] if vision else ["text"])

    def test_capture_locale_uniquement(self):
        loader = importlib.util.spec_from_file_location("capture", SCRIPT.with_name("capture.py"))
        capture = importlib.util.module_from_spec(loader)
        loader.loader.exec_module(capture)
        for url in ("file:///demo", "http://localhost:4000@example.org/", "http://localhost:80/",
                    "http://localhost.evil:3000", "http://127.0.0.1:65536/", "https://example.org/"):
            with self.assertRaises(ValueError):
                capture.render(url)
        self.assertEqual(capture.origin("http://localhost:3000/#/page"), "localhost:3000")
        with self.assertRaises(ValueError):
            capture.render("http://127.0.0.1:3000/", width=2400)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        data = Path(temp.name)
        sub = patch.object(cm, "DATA", data)
        sub.start()
        self.addCleanup(sub.stop)
        (data / "LaboLLM").mkdir()
        db = sqlite3.connect(data / "LaboLLM" / "labo.db")
        db.executescript("""
        CREATE TABLE runs(id,model_name,status,quant,summary,options);
        INSERT INTO runs VALUES(1,'Qwen4','terminé','Q4','{"score":90,"tests":1,"log":"secret"}','{"api_key":"secret"}');
        INSERT INTO runs VALUES(2,'Muse','terminé','Q4','{"score":100,"tests":1}','{}');
        CREATE TABLE results(id,run_id,suite,test_id,score,passed,tg_tps,ttft,completion_tokens,prompt,output,reasoning);
        INSERT INTO results VALUES(1,1,'code','c1',0,0,9,1,2,'secret','secret','secret');
        INSERT INTO results VALUES(2,2,'code','c1',1,1,2,2,3,'secret','secret','secret');
        """)
        db.close()
        for name in ["qwen4","dflash-Muse","mmproj-F16","mtp-a"]:
            d = data / "GodotLocalAI" / "HuggingFace" / name
            d.mkdir(parents=True)
            (d / (name + ".gguf")).touch()

    def test_stdio(self):
        calls = [{"method":"initialize","params":{"protocolVersion":"2025-06-18"},"id":1},
                 {"method":"notifications/initialized"},{"method":"tools/list","id":2},
                 {"method":"tools/call","id":3,"params":{"name":"search","arguments":{"query":"comparer"}}},
                 {"method":"tools/call","id":4,"params":{"name":"execute","arguments":{"code":"return 21*2;"}}}]
        raw = "".join(json.dumps(dict(r,jsonrpc="2.0"))+"\n" for r in calls)
        rows = [json.loads(s) for s in subprocess.check_output(
            [sys.executable,"-I","-S","-B",str(SCRIPT)],input=raw.encode(),timeout=12).splitlines()]
        self.assertEqual([r["id"] for r in rows],[1,2,3,4])
        self.assertEqual([t["name"] for t in rows[1]["result"]["tools"]],["search","execute"])
        self.assertIn("hub.compare",rows[2]["result"]["content"][0]["text"])
        self.assertEqual("42",rows[3]["result"]["content"][0]["text"])

    def test_summary_only(self):
        self.assertNotIn("secret",json.dumps(cm.snapshot(cm.DATA)))
        self.assertEqual(cm.execute("return hub.models().map(m=>m.alias);"),["qwen4"])
        diff = cm.execute("return hub.compare(1,2);")
        self.assertEqual(diff["shared"],1)
        self.assertEqual(diff["differences"][0]["right"],1)
        self.assertEqual(cm.execute("return hub.stats(data).median;",[1,2,3,4]),2.5)

    def test_isolation(self):
        self.assertEqual(cm.execute("return [typeof process, typeof fetch, typeof require, typeof std, typeof os];"),
                         ["undefined"]*5)
        cm.execute("globalThis.temporary=123; return true;")
        self.assertEqual(cm.execute("return typeof temporary;"),"undefined")

    def test_limits(self):
        for code in ["while(true){}", "return 'x'.repeat(9000);", "return new ArrayBuffer(100000000);",
                     "return badVariable;", "x"*12001]:
            with self.subTest(code=code[:40]), self.assertRaises(ValueError):
                cm.execute(code)
        self.assertEqual(cm.execute("return 3+4;"),7)

    def test_unsupported(self):
        for name,args in [("shell",{}),("execute",{"code":"return 42;","file":"a"}),("search",{"query":7})]:
            r = cm.handle(dict(jsonrpc="2.0",id=3,method="tools/call",params=dict(name=name,arguments=args)))
            self.assertTrue(r["result"]["isError"])


if __name__ == "__main__":
    unittest.main()
