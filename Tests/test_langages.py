"""Tests sur projets temporaires. Aucun script du poste n’est exécuté."""
from pathlib import Path
import codecs
import json
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Qwen pour Claude/code-mode"))
import langages as la
import repos_hub as watcher
import corrections as fixes
import relecture_repos as scan


class Extensions(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base=Path(temp.name).resolve()
        self.folder=base/"Mon Jeu"
        self.folder.mkdir()
        self.dest=base/"agent"
        self.guard=Mock()
        self.guard.is_set.return_value=False
        self.enterContext(patch.object(fixes,"OFF",base/"pause"))
        self.enterContext(patch.object(fixes,"SUIVI",base/"suivi.json"))
        self.done=self.enterContext(patch.object(fixes,"complete",return_value=True))
        self.enterContext(patch.object(scan,"publish",return_value="a"*32))
        self.enterContext(patch.object(fixes,"advice",return_value="Vérifier"))
        self.config=self.folder/"project.godot"
        self.config.write_text("config_version=5\n",encoding="utf-8")

    def stage(self,name,text):
        self.file=self.folder/name
        self.original=codecs.BOM_UTF8+text.replace("\n","\r\n").encode()
        self.file.write_bytes(self.original)
        result=scan.review(self.folder,self.dest,self.guard)
        self.assertGreater(result["count"],0)
        self.ref=fixes.read(self.dest/"agents.json")["a"*32]
        self.task=dict(id="a"*32,state="todo",title=self.ref["title"])
        fixes.SUIVI.write_text(json.dumps({scan.project_id(self.folder):dict(
            dossier=str(self.folder),tasks=[self.task])}),encoding="utf-8")

    def apply(self):
        return fixes.process(self.folder,self.dest,self.task,self.ref,self.guard)

    def verify_change(self,expected):
        self.assertTrue(self.apply())
        self.done.assert_called_once()
        raw=self.file.read_bytes()
        self.assertEqual(next(self.dest.rglob("*.bak")).read_bytes(),self.original)
        self.assertTrue(raw.startswith(codecs.BOM_UTF8))
        self.assertNotIn(b"\n",raw.replace(b"\r\n",b""))
        self.assertIn(expected,raw.decode("utf-8-sig"))
        self.assertEqual(scan.review(self.folder,self.dest,self.guard)["count"],0)

    def test_godot(self):
        self.stage("personnage.gd",'''extends Node
export(int) var speed = 5
onready var cible = $Sprite
func test():
    yield(get_tree(), "idle_frame") # suite
    yield(get_tree().create_timer(0.1), 'timeout')
    var a = PoolByteArray()
    print(deg2rad(45), rad2deg(PI), linear2db(1), db2linear(0), stepify(3.1, 0.1))
''')
        self.verify_change("await get_tree().process_frame # suite")
        data=self.file.read_text(encoding="utf-8-sig")
        for value in ("@export var speed: int","@onready var cible","await get_tree().create_timer(0.1).timeout","PackedByteArray()", "snapped("):
            self.assertIn(value,data)

    def test_godot3_et_projets_imbriques(self):
        root=self.folder/"Ancien"
        root.mkdir()
        path=root/"project.godot"
        path.write_text("config_version=4")
        (root/"a.gd").write_text("extends Node\nfunc f():\n    yield(get_tree(),'idle_frame')\n")
        self.assertEqual(scan.review(self.folder,self.dest,self.guard)["count"],0)
        path.write_text("config_version=5")
        self.assertEqual(scan.review(self.folder,self.dest,self.guard)["count"],1)

    def test_pas_de_migration_sans_godot4(self):
        self.config.unlink()
        (self.folder/"a.gd").write_text("export var vitesse = 2")
        self.assertEqual(scan.review(self.folder,self.dest,self.guard)["count"],0)

    def test_commentaires_gd(self):
        text = '# yield(timer, "timeout")\nvar doc = """\nexport var x = 1\nyield(x,"ok")\n"""\nvar s = "deg2rad(90)"\n'
        self.assertEqual(la.gd_analyse(text),([],None))
        self.assertIsNone(la.gd_analyse('func f():\n    yield(get_timer(), "timeout")')[1])

    def test_script_invalide(self):
        self.stage("incomplet.gd","extends Node\nexport var x = 5\nfunc toto(:\n    pass")
        self.apply()
        self.done.assert_not_called()
        self.assertEqual(self.file.read_bytes(),self.original)

    def test_godot_ressources_externes(self):
        self.stage("dependance.gd",'extends Node\nexport var x = 5\nvar z = preload("res://autre.gd")')
        with patch.object(la,"run",side_effect=AssertionError):
            self.apply()
        self.done.assert_not_called()
        self.assertEqual(self.file.read_bytes(),self.original)

    def test_javascript_et_non_execution(self):
        self.stage("moteur.js","throw new Error('jamais exécuté');\nfunction invalide(n) { return n === NaN; }\n")
        self.verify_change("return Number.isNaN(n);")

    def test_typescript(self):
        self.stage("moteur.ts","export function absent(x?:number) { return typeof x === undefined; }\n")
        self.verify_change('typeof x === "undefined"')

    def test_modules_et_jsx(self):
        for ext in (".mjs",".cjs",".ts",".cts",".mts",".jsx",".tsx"):
            code="const ok = NaN !== objet.valeur;\n"
            if ext in (".jsx",".tsx"):
                code+="const view = <p>{ok}</p>;"
            hits,new=la.js_analyse(ext,code,"nan")
            self.assertEqual(hits,[("nan",1)])
            self.assertIn("!Number.isNaN(objet.valeur)",new)
            la.validate("x"+ext,code,new,"nan",False,None)

    def test_protection_script(self):
        for js in ("// val == NaN\nconst t = 'val == NaN';", "const Number={}; x === NaN;",
                   "function f(NaN){return x != NaN}", "const s = /x === NaN/;", "const t = " + chr(96)+"x == NaN"+chr(96)+";",
                   "function f(undefined){return typeof x === undefined}"):
            self.assertEqual(la.js_analyse(".js",js,"nan")[0],[])
        self.assertIsNone(la.js_analyse(".js","getValue() === NaN","nan")[1])
        self.assertIsNone(la.js_analyse(".js","x /* ok */ === NaN","nan")[1])

    def test_interruption_apres_ecriture(self):
        self.stage("attente.gd","extends Node\nexport var vie = 1\n")
        original=la.validate
        def abort(*args):
            if self.file.read_bytes()!=self.original:
                raise scan.Interrupted()
            original(*args)
        with patch.object(la,"validate",side_effect=abort),self.assertRaises(scan.Interrupted):
            self.apply()
        self.assertEqual(self.file.read_bytes(),self.original)
        self.done.assert_not_called()
        self.verify_change("@export var vie")

    def test_rollback_javascript(self):
        self.stage("score.js","function valide(n) {return n !== NaN;}\n")
        original=la.validate
        def fail(*args):
            if self.file.read_bytes()!=self.original:
                raise ValueError()
            original(*args)
        with patch.object(la,"validate",side_effect=fail):
            self.apply()
        self.assertEqual(self.file.read_bytes(),self.original)
        self.done.assert_not_called()

    def test_cache(self):
        self.stage("mod.js","const e = x == NaN;")
        with patch.object(la,"run",side_effect=AssertionError):
            self.assertEqual(scan.review(self.folder,self.dest,self.guard)["count"],1)

    def test_priorite_qwen(self):
        # Le signal du Hub apparaît pendant un contrôle déjà lancé.
        self.dest.mkdir()
        (self.dest/"autorise").touch()
        with patch.object(watcher,"kernel") as kernel, patch.object(watcher,"active",return_value=self.folder), \
                patch.object(watcher,"idle",return_value=150),patch.object(watcher,"times",return_value=(0,0)), \
                patch.object(watcher,"defer_background",side_effect=[False,True]):
            kernel.WaitForSingleObject.return_value=258
            guard=watcher.Rest(None,self.folder,self.dest,repair=True)
            with self.assertRaises(scan.Interrupted):
                la.run([str(la.node_exe()),"-e","setTimeout(()=>{},5000)"],self.folder,guard)

    def test_fichier_js_sans_alerte(self):
        with patch.object(la,"run",side_effect=AssertionError):
            self.assertEqual(la.js_analyse(".js",'if (typeof x === "undefined") {}'),([],None))

    def test_interruption_moteur(self):
        self.guard.is_set.side_effect=[False,scan.Interrupted()]
        with self.assertRaises(scan.Interrupted):
            la.run([str(la.node_exe()),"-e","setTimeout(()=>{},5000)"],self.folder,self.guard)


if __name__=="__main__":
    unittest.main()
