"""Tests isolés du tableau et des rôles. Pas de modèle ou de serveur requis."""
from pathlib import Path
import tempfile
import threading
import time
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Qwen pour Claude/code-mode"))
import activite
import mini_agents as agents


class Priorite(unittest.TestCase):
    def test_json(self):
        for text in ['{"id":1,"id":2}', '{"id":NaN}', '[1,]', '{"a":{"x":1,"x":2}}']:
            with patch.object(agents, "Signal"), patch.object(agents.subprocess, "Popen") as run:
                self.assertEqual(agents.run("data",text)["secondes"],0)
                run.assert_not_called()
        for text in ['{"a":1,"b":true}', 'Compare deux schémas', '[{"id":1},{"id":2}]']:
            self.assertIsNone(agents.json_issue(text))

    def test_priorite(self):
        with patch.object(agents.http.client,"HTTPConnection") as client:
            response=client.return_value.getresponse.return_value
            response.status=200
            response.read.return_value=b'[{"is_processing":true}]'
            self.assertTrue(agents.qwen_busy())
            response.read.return_value=b'[{"is_processing":false}]'
            self.assertFalse(agents.qwen_busy())
            response.status=503
            self.assertTrue(agents.qwen_busy())
            client.return_value.request.side_effect=TimeoutError
            self.assertTrue(agents.qwen_busy())
            client.return_value.request.side_effect=ConnectionRefusedError
            self.assertFalse(agents.qwen_busy())

    def test_roles(self):
        names = agents.TOOL["inputSchema"]["properties"]["roles"]["items"]["enum"]
        self.assertEqual(set(names), {"tests","doc","data","refactor","relecture","plan","synthese"})
        self.assertEqual(agents.TOOL["inputSchema"]["properties"]["roles"]["maxItems"],2)
        for name in names:
            args=agents.command(name,"test.txt",2)
            self.assertEqual(args[args.index("--threads")+1],"2")
            self.assertEqual(args[args.index("--device")+1],"none")

    def test_veille_regroupe_les_changements(self):
        import panneau
        class Tick(threading.Event):
            def wait(self, delay=None):
                return super().wait(min(delay or .1,.12))
        class Fake:
            def config(self,**kwargs):pass
        class Events:
            count=0
            def put(self, msg):
                kind,stop,*data=msg
                if kind=="deferred":
                    self.count+=1
                    file.write_text("return 345")
                if kind=="scan":
                    if data[2]:
                        self.payload=data[2][1]
                        stop.set()
                    else:
                        file.write_text("return 12")
                    data[-1].set()
        class Local:
            # Remplacer uniquement la minuterie de la fenêtre.
            Event=Tick
            Thread=threading.Thread
        with tempfile.TemporaryDirectory() as temp, patch.object(activite,"STATE",Path(temp)/"status"), \
             patch.object(panneau,"threading",Local), patch.object(agents,"defer_background",return_value=False), patch.object(agents,"qwen_busy",side_effect=[True,False]):
            folder=Path(temp)/"project"
            folder.mkdir()
            file=folder/"test.gd"
            file.write_text("return 0")
            w=panneau.Panel.__new__(panneau.Panel)
            w.watch_button=w.watch_title=w.watch_info=Fake()
            w.events=Events()
            w.start_watch(folder)
            w.watcher.join(3)
            w.watching.set()
            self.assertEqual(w.events.count,1)
            self.assertIn("-return 0",w.events.payload)
            self.assertIn("+return 345",w.events.payload)
            self.assertNotIn("return 12",w.events.payload)
            self.assertEqual(file.read_text(),"return 345")


if __name__=="__main__":
    unittest.main()
