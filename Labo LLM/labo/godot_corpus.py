"""Corpus vérifiable et corrigé de GODOT-256K, à partir de trois révisions publiques."""
import hashlib
import json
import os
import random
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

REVISIONS = {
    "engine": ("godot", "ed1daf0bf001b61586d9930840f2f1394092c079"),
    "docs": ("godot-docs", "9adca4c1c72917bfe1b7be3108abed5ce26696a6"),
    "demos": ("godot-demo-projects", "6ad6167e0577fe3622c18546138f456b107ce93c"),
}
BUDGET = {"cpp": 90_000, "docs": 45_000, "gd": 35_000, "scenes": 20_000,
          "shaders": 15_000, "tests": 20_000, "logs": 15_000}
SYMBOLS = (
    "Vector2::length", "Vector3::move_toward", "Node::queue_free", "SceneTree::process",
    "Object::disconnect", "Input::is_action_pressed", "FileAccess::get_line", "ResourceLoader::load",
    "PackedScene::instantiate", "Engine::get_singleton", "AnimationPlayer::play", "CanvasItem::queue_redraw",
    "Control::get_minimum_size", "CharacterBody2D::move_and_slide", "AStarGrid2D::update",
    "Viewport::get_camera_3d", "Timer::start", "SurfaceTool::commit", "Image::get_pixel",
    "AudioStreamPlayer::play",
)
ARCH = (
    ("scene_tree", "fixed", "Callback de physique", "_physics_process", "_input", "_draw", "_ready"),
    ("pausing_games", "However signals still work", "Pendant pause, normalement actif", "signals", "_input", "_process", "_physics_process"),
    ("pausing_games", 'in the "Inherit" state', "Mode de process par défaut", "Inherit", "Always", "Disabled", "When Paused"),
    ("thread_safe_apis", "node.add_child.call_deferred", "Ajout à arbre actif depuis thread", "call_deferred", "free", "set_physics_process", "emit_changed"),
    ("thread_safe_apis", "simulation is *not* thread-safe by default", "Simulation physique thread-safe par défaut", "non", "oui", "seulement 2D", "seulement 3D"),
    ("background_loading", "load_threaded_request", "Commencer chargement asynchrone", "load_threaded_request", "load_threaded_get", "load", "preload"),
    ("background_loading", "load_threaded_get_status", "Sonder chargement asynchrone", "load_threaded_get_status", "load_threaded_request", "get_dependencies", "get_resource_uid"),
    ("command_line_tutorial", "Enable headless mode", "CLI sans affichage", "--headless", "--editor", "--path", "--verbose"),
    ("command_line_tutorial", "Force a fixed number of frames", "CLI cadence fixe", "--fixed-fps", "--headless", "--max-fps", "--audio-driver"),
    ("command_line_tutorial", "Write output/error log", "CLI destination journal", "--log-file", "--path", "--debug", "--editor"),
    ("groups", "Groups in Godot work like tags", "Système équivalent à des étiquettes", "groups", "layers", "signals", "resources"),
    ("resources", "Resources can trigger responses", "Notification d'une Resource custom", "signal", "collision", "shader", "viewport"),
    ("shading_language", "GLSL", "Famille du langage shader Godot", "GLSL", "Python", "Lua", "GDScript"),
    ("thread_safe_apis", "Navigation > Pathfinding > Max Threads", "Réglage du parallélisme du pathfinding", "Navigation/Pathfinding", "Audio/Driver", "Physics/2D", "Rendering/Viewport"),
    ("pausing_games", "2D and 3D physics will be stopped", "Portée physique de pause", "2D et 3D", "2D seule", "3D seule", "aucune"),
)
# Les expressions ci-dessous sont du code de test écrit pour cette campagne.
BUGS = (
    ("Vector2(3,4).length_squared()", "25.0", "5.0", "7.0", "49.0"),
    ("Vector2(3,4).length()", "5.0", "25.0", "7.0", "4.0"),
    ("posmod(-3, 5)", "2", "-3", "3", "0"),
    ("wrapi(10, 0, 10)", "0", "10", "9", "1"),
    ("clampi(-1, 0, 9)", "0", "9", "-1", "1"),
    ("int(round(-2.6))", "-3", "-2", "2", "3"),
    ("int(-2.6)", "-2", "-3", "2", "3"),
    ("[2,3,5].find(5)", "2", "1", "3", "5"),
    ("[2,3,5].find(9)", "-1", "0", "3", "9"),
    ("[2,3,5].count(3)", "1", "0", "2", "3"),
    ('"aba".rfind("a")', "2", "0", "1", "3"),
    ('"abc".substr(1,1)', "b", "ab", "bc", "a"),
    ('"a,b,".split(",").size()', "3", "0", "1", "2"),
    ('"a,b,".split(",",false).size()', "2", "0", "1", "3"),
    ("range(2,5).size()", "3", "2", "5", "4"),
    ("range(5,2,-1).size()", "3", "2", "5", "0"),
    ("lerpf(4,8,0.25)", "5.0", "4.0", "6.0", "8.0"),
    ("snappedf(2.4,1.0)", "2.0", "3.0", "2.4", "1.0"),
    ("signi(-9)", "-1", "-9", "0", "1"),
    ("Vector2(1,0).dot(Vector2(0,1))", "0.0", "1.0", "-1.0", "2.0"),
)
FIXES = (
    ("distance exacte 3-4", "Vector2(3,4).length()", "5.0", "Vector2(3,4).length_squared()", "Vector2(3,4).x", "Vector2(3,4).y"),
    ("index circulaire -1 vers 4", "posmod(-1,5)", "4", "mini(-1,4)", "clampi(-1,0,4)", "absi(-1)"),
    ("saturer 12 dans [0,9]", "clampi(12,0,9)", "9", "wrapi(12,0,9)", "maxi(12,9)", "mini(12,0)"),
    ("prendre les deux premiers caractères", '"abcd".left(2)', "ab", '"abcd".right(2)', '"abcd".substr(2)', '"abcd".left(1)'),
    ("ignorer champs vides", '"a,,b".split(",",false).size()', "2", '"a,,b".split(",").size()', '"a,,b".length()', '"a,,b".count("a")'),
    ("chercher dernier a", '"aba".rfind("a")', "2", '"aba".find("a")', '"aba".count("b")', '"aba".length()'),
    ("arrondir 2.8 au plus proche", "int(round(2.8))", "3", "int(2.8)", "int(floor(2.8))", "int(2.8)*2"),
    ("limiter un pas à sa cible 5", "move_toward(3.0,5.0,4.0)", "5.0", "3.0+4.0", "maxf(3.0,4.0)", "3.0-4.0"),
    ("interpoler à mi-distance de 2 et 8", "lerpf(2,8,0.5)", "5.0", "lerpf(2,8,0.25)", "lerpf(2,8,1)", "lerpf(2,8,0)"),
    ("tester perpendicularité exacte X et Y unitaires", "Vector2.RIGHT.dot(Vector2.DOWN)==0", "true", "Vector2.RIGHT.dot(Vector2.DOWN)==1", "Vector2.RIGHT==Vector2.DOWN", "Vector2.RIGHT.length()==0"),
)
OPTIM = (
    ("Vector2", "length_squared", "Comparer normes sans racine", "length_squared", "length", "abs", "angle"),
    ("Vector3", "distance_squared_to", "Comparer distances 3D sans racine", "distance_squared_to", "distance_to", "dot", "cross"),
    ("Array", "bsearch", "Recherche dichotomique tableau trié", "bsearch", "find", "rfind", "shuffle"),
    ("Object", "CONNECT_ONE_SHOT", "Déconnecter automatiquement le premier signal", "CONNECT_ONE_SHOT", "CONNECT_DEFERRED", "CONNECT_PERSIST", "CONNECT_REFERENCE_COUNTED"),
    ("Node", "set_process", "Désactiver callback idle devenu inutile", "set_process(false)", "set_physics_process(false)", "set_process(true)", "set_process_input(false)"),
    ("StringName", "refer to the same name", "Identifiant de nom interné", "StringName", "PackedByteArray", "String", "NodePath"),
    ("ImageTexture", "faster than", "Mettre à jour texture même format à chaud", "update", "set_image", "get_image", "create_from_image"),
    ("PackedByteArray", "Packs data tightly", "Tableau dense d'octets", "PackedByteArray", "Array", "Dictionary", "PackedInt64Array"),
    ("Node", "create_tween", "Tween lié à la durée de vie d'un nœud", "Node.create_tween", "Tween.new", "Timer.new", "Object.new"),
    ("CanvasItem", "queue_redraw", "Planifier dessin à la demande", "queue_redraw", "hide", "move_local_x", "set_process_input"),
)


@dataclass(frozen=True)
class Document:
    kind: str
    path: str
    text: str


@dataclass(frozen=True)
class Question:
    category: str
    label: str
    choices: tuple
    answer: str
    sources: tuple
    excerpt: str


def read(path):
    return path.read_text(encoding="utf-8-sig")


def question(category, label, options, *sources, excerpt=""):
    if len(set(options)) != 4:
        raise ValueError(f"Choix ambigus {label}")
    shuffled = list(options)
    random.Random(label).shuffle(shuffled)
    return Question(category, label, tuple(shuffled), "ABCD"[shuffled.index(options[0])], sources, excerpt)


def source_line(text, key):
    lines = text.splitlines()
    for i, value in enumerate(lines, 1):
        if key in value:
            return i, value.strip()
    raise ValueError(f"Repère absent de la source : {key!r}")


def roots(path):
    result = {key: path / f"{name}-{sha}" for key, (name, sha) in REVISIONS.items()}
    for root in result.values():
        if not root.is_dir():
            raise FileNotFoundError(root)
    return result


def lookup_questions(engine, docs, demos):
    cpp = sorted(engine.rglob("*.cpp"))
    by_symbol = {}
    pattern = re.compile(r"^[A-Za-z_][^\n;{}]*?((?:[A-Za-z0-9_]+)::[A-Za-z0-9_]+)\(", re.M)
    for path in cpp:
        if path.relative_to(engine).parts[0] == "thirdparty":
            continue
        content = read(path)
        for match in pattern.finditer(content):
            symbol = match[1]
            if symbol in SYMBOLS and symbol not in by_symbol and match[0].strip().split("::")[0] != "return":
                by_symbol[symbol] = path, content.count("\n", 0, match.start()) + 1, match[0].strip()
    if set(by_symbol) != set(SYMBOLS):
        raise ValueError(f"Symboles absents {set(SYMBOLS) - set(by_symbol)}")
    qs = []
    for symbol in SYMBOLS:
        path, line, excerpt = by_symbol[symbol]
        others = sorted({item[0].name for item in by_symbol.values()} - {path.name})
        choices = [path.name] + random.Random(symbol).sample(others, 3)
        qs.append(question("recherche", symbol, choices, f"engine/{path.relative_to(engine).as_posix()}:{line}",
                           excerpt=f"{path.name}:{line} {excerpt}"))
    for stem, term, label, *choices in ARCH:
        path = next(iter(sorted(docs.rglob(stem + ".rst"))))
        line, excerpt = source_line(read(path), term)
        qs.append(question("architecture", label, choices, f"docs/{path.relative_to(docs).as_posix()}:{line}",
                           excerpt=f"{stem}:{line} {excerpt[:180]}"))
    for classname, term, label, *choices in OPTIM:
        path = engine / "doc" / "classes" / f"{classname}.xml"
        line, excerpt = source_line(read(path), term)
        qs.append(question("optimisation", label, choices, f"engine/doc/classes/{classname}.xml:{line}",
                           excerpt=f"{classname}:{line} {excerpt[:180]}"))
    return qs + dependency_questions(demos)


def dependency_questions(demos):
    rows = []
    scripts = set()
    for path in sorted(demos.rglob("*.tscn")):
        relative = path.relative_to(demos)
        if relative.parts[0] not in ("2d", "3d", "gui", "loading", "shaders"):
            continue
        for line, text in enumerate(read(path).splitlines(), 1):
            match = re.search(r'^\[ext_resource type="Script".*path="res://([^"]+)"', text)
            if not match:
                continue
            project = next((parent for parent in path.parents if (parent / "project.godot").is_file()), None)
            if project is None:
                continue
            target = project / match[1]
            if target.is_file() and target.name not in scripts:
                extends = re.search(r"^extends ([A-Za-z0-9_]+)\s*$", read(target), re.M)
                if extends:
                    rows.append((relative.as_posix(), line, target, extends[1], text.strip()))
                    scripts.add(target.name)
                    break
    if len(rows) < 25:
        raise ValueError("Nombre de dépendances insuffisant.")
    qs = []
    distinct = sorted(scripts)
    for scene, line, target, base, excerpt in rows[:20]:
        others = random.Random(scene).sample([s for s in distinct if s != target.name], 3)
        qs.append(question("dependance", scene, [target.name] + others,
                           f"demos/{scene}:{line}", f"demos/{target.relative_to(demos).as_posix()}",
                           excerpt=f"{scene}:{line} {excerpt}"))
    for scene, line, target, base, excerpt in rows[20:25]:
        others = random.Random(scene).sample(sorted({r[3] for r in rows} - {base}), 3)
        target_line, _ = source_line(read(target), "extends " + base)
        qs.append(question("complexe", f"Base script de {scene}", [base] + others,
                           f"demos/{scene}:{line}", f"demos/{target.relative_to(demos).as_posix()}:{target_line}",
                           excerpt=f"{scene}:{line} {excerpt}\n{target.name}:{target_line} extends {base}"))
    return qs


def verify_fixtures(godot, output):
    """Exécute le corrigé et les trois alternatives de chaque correctif dans un projet jetable."""
    project = output / "fixtures-godot"
    project.mkdir()
    (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="GODOT-256K fixtures"\n',
                                           encoding="utf-8")
    commands = ["extends SceneTree", "func _initialize():"]
    qs = []
    for i, (expr, expected, *others) in enumerate(BUGS):
        marker = f"B{i + 1:02d}"
        commands.append(f'\tprint("{marker}=", var_to_str({expr}))')
        broken_spec = random.Random(marker).choice(others)
        qs.append(question("bug", f"Attendu {broken_spec}, obtenu avec {expr}", [expected] + others,
                           f"fixtures-godot/verify.gd#{marker}"))
    for i, (goal, expr, expected, *others) in enumerate(FIXES):
        marker = f"F{i + 1:02d}"
        for j, candidate in enumerate([expr] + others):
            commands.append(f'\tprint("{marker}-{j}=", var_to_str({candidate}))')
        qs.append(question("correction", goal, [expr] + others, f"fixtures-godot/verify.gd#{marker}"))
    commands.append("\tquit()")
    (project / "verify.gd").write_text("\n".join(commands) + "\n", encoding="utf-8")
    env = dict(os.environ)
    env.update(APPDATA=str(project / "profile"), XDG_DATA_HOME=str(project / "profile"),
               GODOT_SILENCE_ROOT_WARNING="1")
    run = subprocess.run([str(godot), "--headless", "--path", str(project), "--script", "res://verify.gd"],
                         cwd=project, env=env, capture_output=True, encoding="utf-8", timeout=30)
    log = run.stdout + run.stderr
    (output / "godot-fixtures.log").write_text(log, encoding="utf-8")
    if run.returncode or "SCRIPT ERROR" in log or "Parse Error" in log:
        raise ValueError("Validation Godot échouée. Voir godot-fixtures.log.")
    actual = dict(line.split("=", 1) for line in log.splitlines() if re.match(r"^[BF]\d\d(?:-\d)?=", line))
    for i, (_, expected, *_) in enumerate(BUGS, 1):
        marker = f"B{i:02d}"
        value = actual.get(marker, "").replace('"', "")
        if value != expected:
            raise ValueError(f"Référence {marker} : {value!r} au lieu de {expected!r}")
    for i, (_, _, expected, *_) in enumerate(FIXES, 1):
        options = [actual.get(f"F{i:02d}-{j}", "").replace('"', "") for j in range(4)]
        if options[0] != expected or not all(options) or expected in options[1:]:
            raise ValueError(f"Référence F{i:02d} : {options!r} ne démontre pas {expected!r}")
    return qs


def documents(tree, version_stdout):
    engine, docs, demos = (tree[name] for name in ("engine", "docs", "demos"))
    streams = {
        "cpp": (("engine", engine, ("core", "scene", "modules/gdscript", "servers"), ("*.cpp", "*.h")),),
        "docs": (("docs", docs, ("tutorials", "engine_details"), ("*.rst",)),
                 ("engine", engine, ("doc/classes",), ("*.xml",))),
        "gd": (("demos", demos, ("2d", "3d", "gui", "loading", "shaders"), ("*.gd",)),),
        "scenes": (("demos", demos, ("2d", "3d", "gui", "loading", "shaders"), ("*.tscn",)),),
        "shaders": (("engine", engine, ("servers/rendering", "drivers/gles3"), ("*.glsl",)),
                    ("demos", demos, ("2d", "3d", "shaders"), ("*.gdshader",))),
        "tests": (("engine", engine, ("tests", "modules/gdscript/tests"), ("*.h", "*.gd", "*.out")),),
    }
    for kind, sources in streams.items():
        candidates = sorted({(name, root, path) for name, root, dirs, patterns in sources
                             for dirname in dirs for pattern in patterns
                             for path in (root / dirname).rglob(pattern)})
        random.Random(kind).shuffle(candidates)
        for name, root, path in candidates:
            string = f"{name}/{path.relative_to(root).as_posix()}"
            try:
                lines = read(path).splitlines()[:240]
            except UnicodeError:
                continue
            if len(lines) >= 3:
                yield Document(kind, string, "\n".join(lines))
    yield Document("logs", "Godot --version", version_stdout)


def save_questions(questions, output):
    key = [q.__dict__ for q in questions]
    data = json.dumps(key, ensure_ascii=False, indent=2)
    (output / "questions-verifiees.json").write_text(data + "\n", encoding="utf-8")
    return hashlib.sha256(data.encode("utf-8")).hexdigest()
