"""Freefall Windows, sans entrée réelle, capture ni inférence."""
import base64
import io
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1] / "Qwen pour Claude"
if sys.platform == "win32":
    sys.path.insert(0, str(ROOT / "freefall-hub"))
    import bridge as b
    import desktop
    import subprocess
    from freefall.safety import Verdict, SafetyGate
    from freefall.act.windows import VK_NAMES

NOTES = dict(app="Bloc-notes", exe="notepad.exe", title="Sans titre", hwnd=811, pid=23, birth="1000")

@unittest.skipUnless(sys.platform == "win32", "Freefall Windows")
class FreefallTests(unittest.TestCase):
    def test_examples(self):
        xml = ET.fromstring('<root xmlns:x="urn:wpf">' + (ROOT / "hub/freefall.xaml").read_text(encoding="utf-8-sig") + "</root>")
        samples = [e.get("Content") for e in xml.iter() if e.get("Style") == "{StaticResource FChip}" and e.get("Content") not in ("Actualiser","Paramètres du son")]
        self.assertGreaterEqual(len(samples), 14)
        with patch.object(desktop, "verify"), patch.object(b, "request", side_effect=AssertionError), patch.object(Path, "is_file", return_value=True):
            for text in samples:
                with self.subTest(text=text):
                    preview, _ = b.plan(text, NOTES, True)
                    self.assertEqual(preview["source"], "Commande directe")

    def test_keyboard(self):
        with patch.object(desktop, "verify"):
            for action, (_, shortcut) in b.KEYS.items():
                with self.subTest(action=action):
                    preview, (key, _, events) = b.plan(b.ALIASES[action].split("|")[0], NOTES)
                    self.assertEqual(action, key)
                    self.assertIn(shortcut, preview["detail"])
                    self.assertEqual(events[0].kind, "key_down")
                    self.assertEqual(events[-1].kind, "key_up")
                    self.assertTrue(all(e.key in VK_NAMES for e in events))

    def test_unicode(self):
        with patch.object(desktop, "verify"):
            text = 'Été 2026 "Salut" !'
            _, (_, _, events) = b.plan("Écris " + text, NOTES)
            self.assertEqual("".join(e.text for e in events), text)
            self.assertTrue(all(e.kind == "unicode" for e in events))

    def test_named_target(self):
        chrome = dict(NOTES, exe="chrome.exe", app="Chrome")
        with patch.object(desktop, "verify"), patch.object(desktop, "windows", return_value=[NOTES, chrome]):
            self.assertEqual(b.plan("Agrandis Chrome", None)[1][:2], ("maximize", chrome))
            self.assertEqual(b.plan("Descends dans le Bloc-notes", None)[1][:2], ("down", NOTES))
            with self.assertRaises(b.Refused):
                b.plan("Agrandis Chrome", NOTES, True)
        with patch.object(desktop, "windows", return_value=[chrome, chrome]), self.assertRaises(b.Refused):
            b.plan("Agrandis Chrome", None, True)

    def test_gpu_fallback(self):
        for slots in [[], [{}], [{"is_processing":True}]]:
            with patch.object(b, "request", return_value=slots), patch.object(subprocess, "run") as worker:
                preview, result = b.plan("Ouvre les agents", None, gpu=True)
                self.assertIn("prioritaire", preview["source"])
                self.assertEqual(result[0], "agents")
                worker.assert_not_called()
        with patch.object(b, "gpu_lookup", side_effect=OSError):
            self.assertEqual(b.plan("Monte le son", None, gpu=True)[1][0], "louder")

    def test_gpu_never_gets_dictated_text(self):
        with patch.object(desktop, "verify"), patch.object(b, "gpu_lookup") as rank:
            b.plan("Écris Mon document", NOTES, gpu=True)
            rank.assert_not_called()

    def test_gpu_suggestions(self):
        with patch.object(b, "gpu_lookup", return_value=("calc","Suggestion GPU")):
            self.assertEqual(b.plan("Ouvre la calculatirce",None,gpu=True)[1][0], "calc")
            self.assertEqual(b.plan("Ouvre les agents",None,gpu=True)[1][0], "agents")
            with self.assertRaises(b.Refused):
                b.plan("Ne lance pas la calculatrice",None,gpu=True)

    def test_voice_commands(self):
        with patch.object(desktop, "verify"), patch.object(Path, "is_file", return_value=True):
            for cmd in (ROOT / "freefall-hub/voice-fr.txt").read_text(encoding="utf-8").splitlines():
                with self.subTest(cmd=cmd):
                    target = dict(NOTES, app="Chrome", exe="chrome.exe") if cmd.endswith(" Chrome") else NOTES
                    self.assertTrue(b.plan(cmd,target)[0]["title"])

    def test_safety_gate(self):
        with patch.object(desktop, "verify"), patch.object(SafetyGate, "check", return_value=Verdict("deny")) as gate:
            with self.assertRaises(b.Refused):
                b.plan("Écris Test", NOTES)
            gate.assert_awaited_once()

    def test_fail_closed(self):
        with patch.object(desktop, "verify"):
            for text, target in [("Tape bonjour", dict(NOTES, exe="chrome.exe")), ("Agrandis", None),
                    ("Ouvre un terminal", None), ("Ouvre le suivi puis lance VS Code", None),
                    ("Écris un\ntest", NOTES), ("Écris ici\toui", NOTES), ("Écris A\u202Etxt", NOTES),
                    ("Écris " + "x"*400, NOTES), ("", None), ("Recherche", dict(NOTES,exe="code.exe"))]:
                with self.subTest(text=text), self.assertRaises(b.Refused):
                    b.plan(text, target)

    def test_window_changed(self):
        for changed in [None, dict(NOTES,pid=44), dict(NOTES,title="Autre"), dict(NOTES,birth="1001")]:
            with patch.object(desktop, "identify", return_value=changed), patch.object(desktop, "activate") as activate:
                with self.assertRaises(b.Refused):
                    desktop.control(NOTES, "focus", [])
                activate.assert_not_called()

    def test_focus_changes_block_dispatch(self):
        with patch.object(desktop, "focus_check", side_effect=[11, 12]), patch.object(desktop.WindowsBackend, "_dispatch") as post:
            backend = desktop.GuardedBackend(NOTES, True)
            with self.assertRaises(b.Refused):
                backend.checked_post([])
            post.assert_not_called()

    def test_confirmation_protocol(self):
        data = base64.b64encode(json.dumps(dict(op="plan",text="Affiche le suivi")).encode()).decode()
        for answer, seconds in [("", 1),("ok", 1),("CONFIRM", 46)]:
            stdin = io.StringIO(data+"\n"+answer+"\n")
            with patch.object(sys, "stdin", stdin), patch.object(b, "execute") as launch, patch.object(b, "emit"), patch.object(b.time,"monotonic",side_effect=[0,seconds]):
                if seconds > 45:
                    with self.assertRaises(b.Refused):
                        b.main()
                else:
                    b.main()
                launch.assert_not_called()
        with patch.object(sys, "stdin", io.StringIO(data+"\nCONFIRM\nCONFIRM\n")), patch.object(b, "emit") as output:
            b.main()
            self.assertEqual(output.call_count, 2)
            output.assert_called_with(done=True, page="suivi")

    def test_no_inference_if_busy(self):
        for slots in [[], [{}], [{"is_processing":True}], [{"is_processing": False}, {"is_processing":True}]]:
            with patch.object(b, "request", return_value=slots) as api:
                with self.assertRaises(b.Refused):
                    b.plan("Je voudrais prendre des notes", None, True)
                api.assert_called_once_with("/slots")

    def test_qwen_uses_text_only(self):
        def answer(value):
            return [[dict(is_processing=False)], {"choices":[{"message":{"content": json.dumps(value)}}]}]
        with patch.object(b, "request", side_effect=answer({"action":"agents"})) as api:
            preview, result = b.plan("Montre les assistants CPU", NOTES, True)
            self.assertEqual(result[0], "agents")
            self.assertIn("Qwen", preview["source"])
            self.assertNotIn(NOTES["title"], str(api.call_args_list))
        for bad in [{"action":"type"}, {"action":"notes","exe":"anything"}, {"action":"exec"}, {"action":"none"}]:
            with patch.object(b, "request", side_effect=answer(bad)), self.assertRaises(b.Refused):
                b.plan("Une instruction imprécise", NOTES, True)

if __name__ == "__main__":
    unittest.main()


