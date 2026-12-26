"""Vérification de la boucle, du barème et des programmes complets du Labo."""
import json
import os
import sys
import unittest
from copy import deepcopy
from pathlib import Path
from unittest.mock import patch


HERE = Path(__file__).resolve().parent
LAB = HERE.parent / "Labo LLM"


class Pratique(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(LAB))
        cls.addClassCleanup(sys.path.remove, str(LAB))
        from labo import practical
        cls.p = practical
        cls.suites = {sid: json.loads((LAB / "suites" / (sid + ".json")).read_text(encoding="utf-8"))
                      for sid in practical.SUITES}

    def simulate(self, sid, test, turns):
        trace = []
        row = dict(suite=sid)
        payload = {"messages": [{"role":"user", "content":test["prompt"]}]}

        def reply(base, data, key, **options):
            trace.append(deepcopy(data))
            out = turns[len(trace)-1]
            return dict(text=out if isinstance(out,str) else "", tool_calls=[] if isinstance(out,str) else out,
                        prompt_tokens=13, completion_tokens=7, ttft=0.1, finish="stop")

        with patch.object(self.p.engine, "chat", side_effect=reply):
            self.p.run(row, test, "local", payload, "", 2, lambda: False)
        self.assertEqual(row["completion_tokens"], 7*len(trace))
        self.assertEqual(row["prompt_tokens"], 13*len(trace))
        return row, trace

    def test_round_trips(self):
        for sid in ("outils_reels", "mcp_reel"):
            self.assertEqual(len(self.suites[sid]["tests"]), 5)
            for test in self.suites[sid]["tests"]:
                spec = test["eval"]
                turns = [[{"name":step["name"], "arguments":step["args"]}] for step in spec["steps"]]
                row, requests = self.simulate(sid,test, turns+[spec["answer"]])
                self.assertEqual(row["score"], 1, row)
                self.assertEqual(set(requests[0]), {"messages","tools"})
                self.assertTrue(requests[0]["tools"])
                self.assertEqual(len(requests), len(turns)+1)
                for i, req in enumerate(requests[1:]):
                    assistant, tool = req["messages"][-2:]
                    call = assistant["tool_calls"][0]
                    self.assertEqual(tool["role"], "tool")
                    self.assertEqual(tool["tool_call_id"],call["id"])
                    self.assertEqual(json.loads(call["function"]["arguments"]),spec["steps"][i]["args"])
                    self.assertIn(tool["content"], row["output"])
                    self.assertTrue(json.loads(tool["content"]))
                if sid == "mcp_reel":
                    self.assertIn("MCP 2025-06-18",row["output"])

    def test_no_credit_for_guess_bad_types_or_extra_call(self):
        sid = "outils_reels"
        t = self.suites[sid]["tests"][1]
        answer = t["eval"]["answer"]
        step = t["eval"]["steps"][0]
        call = {"name":step["name"], "arguments":step["args"]}
        bad = deepcopy(call)
        bad["arguments"]["guide"] = 1
        for seq in ([answer], [[bad],answer], [[call],[call],answer], [[call,call]], [[call],answer+" €"]):
            self.assertEqual(self.simulate(sid,t,seq)[0]["score"],0)
        self.assertEqual(self.simulate(sid,t,[[call]]*5)[0]["score"],0)

    def test_files_only_no_tools_or_hidden_cases(self):
        t = self.suites["code_integral"]["tests"][0]
        with patch.object(self.p.programs, "evaluate",return_value=(4/9, "4/9")) as evaluate:
            row,requests = self.simulate("code_integral",t,["print(1)"])
        self.assertEqual(requests,[{"messages":[{"role":"user","content":t["prompt"]}]}])
        self.assertEqual(row["strict_cases"],4)
        self.assertFalse(row["passed"])
        evaluate.assert_called_once_with("print(1)",t["eval"]["cases"])

    def test_diagnostic_preserves_score(self):
        t = self.suites["code_integral"]["tests"][0]
        with patch.object(self.p.programs, "evaluate",side_effect=[(0,"format"),(1,"9/9")]):
            row,_ = self.simulate("code_integral",t,["```python\nprint(1)\n```"])
        self.assertEqual((row["score"],row["functional_cases"]),(0,9))
        self.assertEqual(self.p.programs.totals([row,row]),dict(cases=18,strict_cases=0,functional_cases=18))

    def test_code_disabled(self):
        with patch.object(self.p.programs.config,"load_settings",return_value={"run_code":False}), \
             patch.object(self.p.programs,"_docker") as docker:
            with self.assertRaises(ValueError):
                self.p.programs.evaluate("print(1)",[])
            docker.assert_not_called()

    def test_no_remote_execution(self):
        with patch.dict(os.environ, {"DOCKER_HOST":"tcp://example.invalid:2376"}), \
             patch.object(self.p.programs.config,"load_settings",return_value={"run_code":True}), \
             patch.object(self.p.programs,"_docker") as docker:
            with self.assertRaises(ValueError):
                self.p.programs.check()
            docker.assert_not_called()

    @unittest.skipUnless(os.environ.get("LABO_TEST_DOCKER")=="1","Docker local et image de test requis")
    def test_docker_cases(self):
        refs = json.loads((HERE / "code_integral_references.json").read_text(encoding="utf8"))
        tests = self.suites["code_integral"]["tests"]
        self.assertEqual(len(tests),4)
        with patch.object(self.p.programs.config,"load_settings",return_value={"run_code":True}):
            for t in tests:
                cases = t["eval"]["cases"]
                self.assertEqual(len(cases),9)
                score, detail = self.p.programs.evaluate(refs[t["id"]],cases)
                self.assertEqual(score,1,detail)
            case = [{"stdin":"","stdout":"OK\n"}]
            for source in ("while True: pass","print('OK',end='')","print('OK ')", "```python\nprint('OK')\n```"):
                self.assertEqual(self.p.programs.evaluate(source,case)[0],0)


if __name__ == "__main__":
    unittest.main()
