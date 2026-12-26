"""Vrais échanges stdio sur copie isolée du seul module, sans importer le Labo ni sa configuration."""
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


class TestMcpBench(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(prefix="MCP isolé ")
        cls.addClassCleanup(tmp.cleanup)
        cls.folder = Path(tmp.name)
        source = Path(__file__).resolve().parents[1] / "Labo LLM" / "labo" / "mcp_bench.py"
        cls.script = cls.folder / source.name
        shutil.copyfile(source, cls.script)
        spec = importlib.util.spec_from_file_location("mcp_bench_isole", cls.script)
        cls.bench = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.bench)

    def invoke(self, session, name, args, error=False):
        result = session.call(name, args)
        self.assertIs(result["isError"], error, result)
        self.assertEqual(len(result["content"]), 1)
        self.assertEqual(result["content"][0]["type"], "text")
        return json.loads(result["content"][0]["text"])

    def test_negociation_catalogue_et_fermeture(self):
        session = self.bench.McpBench()
        with session as s:
            child = s._proc
            self.assertIsNone(child.poll())
            self.assertEqual(s.version, "2025-06-18")
            self.assertEqual(len(s.tools), 3)
            for tool in s.tools:
                self.assertEqual(tool["type"], "function")
                self.assertTrue(tool["function"]["description"])
            schemas = {t["function"]["name"]: t["function"]["parameters"] for t in s.tools}
            expected = {"resolve_alias": {"alias"}, "get_inventory": {"sku", "depot"},
                        "quote_shipping": {"sku", "depot", "quantity", "service"}}
            self.assertEqual(schemas.keys(), expected.keys())
            for name, fields in expected.items():
                self.assertEqual(schemas[name]["type"], "object")
                self.assertEqual(set(schemas[name]["required"]), fields)
                self.assertEqual(set(schemas[name]["properties"]), fields)
                self.assertFalse(schemas[name]["additionalProperties"])
        self.assertEqual(child.poll(), 0)
        self.assertTrue(child.stdin.closed and child.stdout.closed)
        self.assertIsNone(session._worker)
        session.close()
        with self.assertRaises(RuntimeError):
            session.call("resolve_alias", {"alias": "brume"})

    def test_reference_obsolete_puis_reprise(self):
        with self.bench.McpBench() as s:
            stale = self.invoke(s, "get_inventory", {"sku": "AU-17", "depot": "LYS"}, error=True)
            self.assertEqual(stale, {"error": "obsolete_sku", "alias": "aurore", "next": "resolve_alias"})
            current = self.invoke(s, stale["next"], {"alias": stale["alias"]})
            self.assertEqual(current, {"alias": "aurore", "sku": "AU-42"})
            stock = self.invoke(s, "get_inventory", {"sku": current["sku"], "depot": "LYS"})
            self.assertEqual(stock, {"sku": "AU-42", "depot": "LYS", "available": 17})

    def test_stocks_et_tarifs(self):
        with self.bench.McpBench() as s:
            for alias, sku, lys, nte in [("aurore", "AU-42", 17, 9), ("brume", "BR-08", 4, 26),
                                         ("corail", "CO-73", 32, 6)]:
                self.assertEqual(self.invoke(s, "resolve_alias", {"alias": alias}), {"alias": alias, "sku": sku})
                for depot, n in [("LYS", lys), ("NTE", nte)]:
                    args = {"depot": depot, "sku": sku}
                    self.assertEqual(self.invoke(s, "get_inventory", args), {**args, "available": n})
                    overflow = dict(args, service="standard", quantity=n + 1)
                    self.assertEqual(self.invoke(s, "quote_shipping", overflow, error=True),
                                     {"error": "insufficient_stock", "available": n})
            for sku, depot, qty, service, price in [("BR-08", "NTE", 12, "express", 2130),
                                                     ("CO-73", "LYS", 8, "standard", 650),
                                                     ("AU-42", "LYS", 5, "express", 1515),
                                                     ("BR-08", "LYS", 4, "standard", 710)]:
                args = dict(sku=sku, depot=depot, quantity=qty, service=service)
                self.assertEqual(self.invoke(s, "quote_shipping", args),
                                 {**args, "total_cents": price, "currency": "EUR"})

    def test_mauvais_appels_sans_perdre_la_session(self):
        with self.bench.McpBench() as s:
            valid = dict(sku="BR-08", depot="NTE", quantity=2, service="standard")
            for bad in [None, [], {}, {"sku": "BR-08"}, dict(valid, extra=5), dict(valid, depot="XXX"),
                        dict(valid, service="rapid"), dict(valid, sku=8), dict(valid, quantity=True),
                        dict(valid, quantity=0), dict(valid, quantity=101), dict(valid, quantity="3"),
                        dict(valid, quantity=3.5), dict(valid, quantity=float("inf")), dict(valid, sku="x" * 80000)]:
                self.assertEqual(self.invoke(s, "quote_shipping", bad, error=True)["error"], "invalid_arguments")
            self.assertEqual(self.invoke(s, "inconnu", {}, error=True)["error"], "unknown_tool")
            self.assertEqual(self.invoke(s, "resolve_alias", {"alias": "inconnu"}, error=True)["error"], "unknown_alias")
            self.assertEqual(self.invoke(s, "quote_shipping", dict(valid, sku="XX"), error=True)["error"], "unknown_sku")
            self.assertEqual(self.invoke(s, "quote_shipping", valid)["total_cents"], 730)

    def test_protocole_brut(self):
        # Initialise avec une version inconnue. Le serveur propose la sienne et attend la notification.
        def request(rid, method, params=None):
            return json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params or {}})

        lines = ["{", request(1, "tools/list"),
                 request("init", "initialize", {"protocolVersion": "autre", "clientInfo": {"name": "test", "version": "1"},
                                                 "capabilities": {}}),
                 request(3, "tools/list"), '{"jsonrpc":"2.0","method":"notifications/initialized"}',
                 request(4, "tools/list"), request(5, "indisponible"), request(6, "tools/call", {"name": "inconnu"}),
                 request(7, "ping")]
        exe = Path(sys.executable)
        if exe.name.lower() == "pythonw.exe":
            exe = exe.with_name("python.exe")
        proc = subprocess.run([str(exe), "-I", "-S", "-B", str(self.script), "--stdio"],
                              input=("\n".join(lines) + "\n").encode(), capture_output=True, timeout=5,
                              creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), check=True)
        self.assertFalse(proc.stderr)
        replies = [json.loads(line) for line in proc.stdout.splitlines()]
        self.assertEqual([r["id"] for r in replies], [None, 1, "init", 3, 4, 5, 6, 7])
        self.assertTrue(all(r["jsonrpc"] == "2.0" for r in replies))
        self.assertEqual(replies[0]["error"]["code"], -32700)
        self.assertEqual(replies[1]["error"]["code"], -32002)
        self.assertEqual(replies[2]["result"]["protocolVersion"], "2025-06-18")
        self.assertEqual(replies[3]["error"]["code"], -32002)
        self.assertEqual(len(replies[4]["result"]["tools"]), 3)
        self.assertEqual(replies[5]["error"]["code"], -32601)
        self.assertEqual(replies[6]["error"]["code"], -32602)
        self.assertEqual(replies[7]["result"], {})

    def test_echec_negociation_et_delai_sans_processus_residuel(self):
        for name, program, exception in [
            ("lent", "import time\ntime.sleep(30)\n", TimeoutError),
            ("sortie", "pass\n", RuntimeError),
            ("mauvais_id", """print('{"jsonrpc":"2.0","id":9,"result":{}}')""", RuntimeError),
            ("version", """print('{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"autre"}}')""", RuntimeError)
        ]:
            with self.subTest(name=name):
                child_script = self.folder / (name + ".py")
                child_script.write_text(program, encoding="utf-8")
                session = self.bench.McpBench(timeout=0.25 if name == "lent" else 5)
                processes = []
                real_popen = subprocess.Popen

                def launch(*args, **kw):
                    proc = real_popen(*args, **kw)
                    processes.append(proc)
                    return proc

                with patch.object(self.bench, "__file__", str(child_script)), patch.object(subprocess, "Popen", launch):
                    with self.assertRaises(exception):
                        with session:
                            self.fail("Négociation acceptée à tort")
                self.assertEqual(len(processes), 1)
                self.assertIsNotNone(processes[0].poll())
                self.assertTrue(processes[0].stdin.closed and processes[0].stdout.closed)
                self.assertIsNone(session._worker)


if __name__ == "__main__":
    unittest.main()
