import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Labo LLM"))

from labo import adaptive, api, godot_256k, godot_corpus, godot_report


class Guard:
    pressure = False

    def check(self):
        pass

    def pause_background(self):
        return self.pressure


class AdaptiveTests(unittest.TestCase):
    def test_active_project_precedes_secondary_jobs(self):
        scheduler = adaptive.Scheduler(["active", "secondary"], Guard(), 2, "project")
        try:
            secondary = scheduler.submit("secondary", lambda: "secondaire", 0, project="other")
            active = scheduler.submit("active", lambda: "actif", 200)
            scheduler.drain()
            self.assertEqual(active.result(timeout=0), "actif")
            self.assertFalse(secondary.done())
            self.assertEqual(scheduler.states["secondary"], "PAUSED")
            scheduler.drain(active_project=False)
            self.assertEqual(secondary.result(timeout=0), "secondaire")
        finally:
            scheduler.close()
        self.assertEqual(set(scheduler.states.values()), {"SLEEP"})

    def test_failed_task_reaches_caller(self):
        scheduler = adaptive.Scheduler(["read"], Guard(), 1, "project")
        try:
            future = scheduler.submit("read", lambda: {}["absent"])
            scheduler.drain()
            with self.assertRaises(KeyError):
                future.result()
        finally:
            scheduler.close()

    def test_secondary_job_resumes_when_pressure_clears(self):
        guard = Guard()
        guard.pressure = True
        scheduler = adaptive.Scheduler(["study"], guard, 1, "project")
        try:
            job = scheduler.submit("study", lambda: "done", project="other")
            scheduler.drain(active_project=False)
            self.assertFalse(job.done())
            self.assertEqual(scheduler.states["study"], "PAUSED")
            guard.pressure = False
            scheduler.drain(active_project=False)
            self.assertEqual(job.result(timeout=0), "done")
        finally:
            scheduler.close()

    def test_memory_is_bounded_and_cache_is_opt_in(self):
        memory = adaptive.ProjectMemory("rev1", capacity=1)
        self.assertEqual(memory.get(1, lambda: "first", True), "first")
        self.assertEqual(memory.get(1, lambda: "cache bypass", False), "cache bypass")
        self.assertEqual(memory.get(1, lambda: "new", True), "first")
        self.assertEqual(memory.hits, 1)
        memory.get(2, lambda: "evict", True)
        self.assertEqual(memory.get(1, lambda: "after eviction", True), "after eviction")

    def test_cascade_stops_on_first_valid_response(self):
        ran = []
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "route.jsonl"
            candidates = [
                adaptive.AccessTier(1, "premier", lambda task: "incorrect"),
                adaptive.AccessTier(2, "second", lambda task: task),
                adaptive.AccessTier(3, "troisième", ran.append),
            ]
            cascade = adaptive.Cascade(candidates, Guard(), log)
            self.assertEqual(cascade.execute("acceptable", lambda value: value == "acceptable"), "acceptable")
            self.assertEqual(ran, [])
            events = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]
            self.assertEqual([event["accepted"] for event in events], [False, True])

    def test_pool_shares_instance_and_closes_it(self):
        class Model:
            closed = False

            def close(self):
                self.closed = True

        pool = adaptive.ModelPool(Model)
        with pool.lease() as first:
            with self.assertRaises(RuntimeError):
                raise RuntimeError("consumer error")
        with pool.lease() as second:
            self.assertIs(first, second)
        pool.close()
        self.assertTrue(first.closed)

    def test_guard_pauses_at_threshold_without_allocating_memory(self):
        guard = adaptive.ResourceGuard(Path("."))
        with patch("labo.adaptive.os.name", "test"):
            for free in (30, 18, 15, 14.9):
                sample = {"ram": {"total": 100, "free": free}, "disk": {"free": 30},
                          "commit": {"free_gib": 25}, "gpu": {}}
                with patch("labo.adaptive.resources", return_value=sample):
                    guard._sample()
                if free < 15:
                    with self.assertRaises(adaptive.ResourceLimit):
                        guard.check()
                else:
                    guard.check()
                self.assertEqual(guard.pause_background(), free < 20)


class BenchmarkTests(unittest.TestCase):
    def test_published_summary_available_only_on_pc(self):
        with tempfile.TemporaryDirectory() as directory:
            campaign = Path(directory)
            settings = {"godot": "4.7.2", "model": {"model": "qwen.gguf"}, "context_effective": 262144}
            (campaign / "configuration.json").write_text(json.dumps(settings), encoding="utf-8")
            with patch.object(godot_report, "LATEST", campaign / "summary" / "last.json"):
                self.assertEqual(api._godot_context(SimpleNamespace(remote=False), {}), {"campaign": None})
                godot_report.publish(campaign, {"ok": 30})
                result = api._godot_context(SimpleNamespace(remote=False), {})["campaign"]
                self.assertEqual(result["summary"], {"ok": 30})
                self.assertEqual(api._godot_context(SimpleNamespace(remote=True), {}), {"campaign": None})

    def test_numbered_answers_and_wrong_order(self):
        questions = [
            godot_corpus.question("test", "first", ("yes", "no", "before", "after")),
            godot_corpus.question("test", "second", ("true", "false", "any", "all")),
        ]
        expected = [q.answer for q in questions]
        result = godot_256k.score(f"1:{expected[0]}\n2:{expected[1]}", questions)
        self.assertEqual(result["correct"], 2)
        self.assertEqual(result["categories"]["test"], {"correct": 2, "total": 2})
        self.assertFalse(godot_256k.score("2:A\n1:B", questions)["format_valid"])
        self.assertFalse(godot_256k.score("1:A", questions)["format_valid"])

    def test_exact_budget_preserves_references(self):
        case = godot_256k.Case("T01", 8000, 20)
        pool = {kind: list(range(20, 100)) for kind in godot_corpus.BUDGET}
        refs = [[101], [102], [103]]
        args = (case, pool, {}, ([1], [2]), refs, refs, None, None)
        first = godot_256k.prompt_for(*args)
        second = godot_256k.prompt_for(*args)
        self.assertEqual(first, second)
        tokens, budget, _ = first
        self.assertEqual(len(tokens), 20)
        self.assertEqual(sum(budget.values()), 20)
        self.assertEqual((tokens[0], tokens[-1]), (1, 2))
        self.assertEqual([x for x in tokens if x > 100], [101, 102, 103])

    def test_invalid_configuration_rejected(self):
        for ids in ("T00", "T01,T01"):
            with self.subTest(ids=ids), self.assertRaises(ValueError):
                godot_256k.plan_cases(ids)

    def test_events_are_append_only(self):
        with tempfile.TemporaryDirectory() as directory:
            journal = Path(directory) / "events.jsonl"
            adaptive.append_event(journal, {"state": "WARM"})
            adaptive.append_event(journal, {"state": "HOT"})
            self.assertEqual([json.loads(r)["state"] for r in journal.read_text().splitlines()], ["WARM", "HOT"])


if __name__ == "__main__":
    unittest.main()
