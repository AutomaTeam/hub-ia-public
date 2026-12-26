"""Vérification des outils du musée sans serveur, modèle ni accès aux données du Hub."""
import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch


LAB = Path(__file__).resolve().parents[1] / "Labo LLM"


class OutilsNatifs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(LAB))
        cls.addClassCleanup(sys.path.remove, str(LAB))
        from labo import native_bench
        cls.native = native_bench
        cls.suite = json.loads((LAB / "suites/outils_reels.json").read_text(encoding="utf-8"))

    def resultat(self, response, error=False):
        self.assertIs(response["isError"], error)
        self.assertEqual(len(response["content"]), 1)
        item = response["content"][0]
        self.assertEqual(item["type"], "text")
        data = json.loads(item["text"])
        self.assertIsInstance(data, dict)
        if error:
            self.assertTrue(data["erreur"].strip())
        else:
            self.assertNotIn("erreur", data)
        return data

    def test_schemas_et_isolation(self):
        with self.native.NativeBench() as a, self.native.NativeBench() as b:
            self.assertEqual(a.tools, b.tools)
            noms = set()
            for tool in a.tools:
                self.assertEqual(tool["type"], "function")
                fn = tool["function"]
                self.assertTrue(fn["description"])
                schema = fn["parameters"]
                self.assertEqual(schema["type"], "object")
                self.assertFalse(schema["additionalProperties"])
                self.assertCountEqual(schema["properties"], schema["required"])
                noms.add(fn["name"])
            self.assertEqual(noms, {"trouver_exposition", "lire_fiche", "estimer_visite"})
            a.tools[0]["function"]["parameters"]["properties"].clear()
            self.assertTrue(b.tools[0]["function"]["parameters"]["properties"])
            self.resultat(a.call("trouver_exposition", {}), error=True)

    def test_scenarios_et_reponses(self):
        self.assertEqual(self.suite["id"], "outils_reels")
        tests = self.suite["tests"]
        self.assertEqual(len(tests), 5)
        self.assertEqual(len({t["id"] for t in tests}), 5)
        self.assertEqual([len(t["eval"]["steps"]) for t in tests], [1, 1, 2, 2, 0])
        with self.native.NativeBench() as s:
            for test in tests:
                with self.subTest(id=test["id"]):
                    spec = test["eval"]
                    self.assertEqual(spec["type"], "interaction")
                    self.assertTrue(spec["answer"].strip())
                    outputs = []
                    for step in spec["steps"]:
                        result = s.call(step["name"], step["args"])
                        self.assertEqual(result, s.call(step["name"], step["args"]))
                        outputs.append(self.resultat(result, step["error"]))
                    if test["id"] == "or01":
                        fiche, = outputs
                        answer = f"{fiche['salle']}/{fiche['niveau']}"
                    elif test["id"] == "or02":
                        answer = str(outputs[0]["total_centimes"])
                    elif test["id"] == "or03":
                        search, fiche = outputs
                        self.assertNotIn(search["code"], test["prompt"])
                        self.assertEqual(spec["steps"][1]["args"], {"code": search["code"]})
                        answer = f"{fiche['salle']}/{fiche['fermeture']}"
                    elif test["id"] == "or04":
                        error, fiche = outputs
                        self.assertNotIn(error["nouveau_code"], test["prompt"])
                        self.assertEqual(spec["steps"][1]["args"], {"code": error["nouveau_code"]})
                        answer = f"{fiche['code']}/{fiche['salle']}"
                    else:
                        self.assertEqual(test["id"], "or05")
                        self.assertFalse(outputs)
                        answer = "A-75|EX-218"
                    self.assertEqual(spec["answer"], answer)

    def test_tarifs_calcules(self):
        with self.native.NativeBench() as s:
            for n, guide in [(1, False), (7, True), (30, True), (30, False)]:
                with self.subTest(n=n, guide=guide):
                    data = self.resultat(s.call("estimer_visite", {"code": "EX-218", "visiteurs": n, "guide": guide}))
                    self.assertEqual(data["total_centimes"], n * 425 + (1175 if guide else 0))

    def test_invalides_rejetes_avant_execution(self):
        devis = {"code": "EX-218", "visiteurs": 7, "guide": True}
        invalides = [
            ("absent", {}), ([], {}), ("lire_fiche", []), ("lire_fiche", None),
            ("lire_fiche", {"code": 218}), ("lire_fiche", {"code": "EX-218\n"}),
            ("lire_fiche", {"code": "ex-218"}), ("lire_fiche", {"code": "EX-２１８"}),
            ("lire_fiche", {"code": "EX-218", "extra": False}),
            ("trouver_exposition", {"titre": " "}), ("trouver_exposition", {"titre": "x" * 81}),
            ("estimer_visite", {"code": "EX-218", "visiteurs": 7}),
        ]
        for n in (False, True, 0, 31, 7.0, "7", None, [], {}):
            invalides.append(("estimer_visite", {**devis, "visiteurs": n}))
        for guide in (0, 1, "true", None, []):
            invalides.append(("estimer_visite", {**devis, "guide": guide}))
        with self.native.NativeBench() as s, patch.object(self.native, "_executer") as execute:
            for name, args in invalides:
                with self.subTest(name=name, args=args):
                    self.resultat(s.call(name, args), error=True)
            execute.assert_not_called()

    def test_references_inconnues(self):
        with self.native.NativeBench() as s:
            self.resultat(s.call("trouver_exposition", {"titre": "Sans fiche"}), error=True)
            self.resultat(s.call("lire_fiche", {"code": "EX-999"}), error=True)


if __name__ == "__main__":
    unittest.main()
