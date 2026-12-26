"""Migrations contrôlées Godot 4 et analyse syntaxique ECMAScript/TypeScript."""
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
DATA = HERE.parents[1] / "Données"
JS = {".js", ".mjs", ".cjs", ".jsx", ".ts", ".mts", ".cts", ".tsx"}
JS_HINT = re.compile(r"\bNaN\b|(?<![\w$'\x22])undefined\b|['\x22](?:Boolean|Number|String|Undefined|Function|Object|Symbol|BigInt)['\x22]")
JS_HELPER = HERE / "analyse-scripts.cjs"
PARSER = DATA / "MiniAgents/AnalyseJS/node_modules/@babel/parser/lib/index.js"
RENAME = {
    "deg2rad": "deg_to_rad", "rad2deg": "rad_to_deg",
    "linear2db": "linear_to_db", "db2linear": "db_to_linear",
    "stepify": "snapped", "range_lerp": "remap",
    "PoolByteArray": "PackedByteArray", "PoolIntArray": "PackedInt32Array",
    "PoolRealArray": "PackedFloat32Array", "PoolStringArray": "PackedStringArray",
    "PoolVector2Array": "PackedVector2Array", "PoolVector3Array": "PackedVector3Array",
    "PoolColorArray": "PackedColorArray",
}
OLD_CALL = re.compile(r"(?<![\w.$%&:])(" + "|".join(RENAME) + r")(?=\s*\()")
DECL = re.compile(r"^(?P<pad>[ \t]*)(?P<tag>onready|export)(?=[ \t]+var[ \t]+[A-Za-z_])")
TYPED = re.compile(r"^(?P<pad>[ \t]*)export\s*\(\s*(int|float|bool|String|Color|Vector2|Vector3|NodePath|Texture2D)\s*\)\s+var\s+([A-Za-z_]\w*)(?=[ \t]*(?:=[^=]|$))")
YIELD = re.compile(r"""^(?P<pad>[ \t]*)yield\s*\(\s*(?P<obj>get_tree\(\)(?:\.create_timer\(\s*(?:\d+(?:\.\d+)?|[a-zA-Z_]\w*)\s*\))?|\$[A-Za-z_]\w*(?:/[a-zA-Z_]\w*)*|[A-Za-z_]\w*)\s*,\s*(?P<q>["'])(?P<signal>[A-Za-z_]\w*)(?P=q)\s*\)(?P<tail>[ \t]*(?:#.*)?)$""")


class Unavailable(ValueError):
    pass


def godot_project(folder, name, cache=None):
    """Le projet imbriqué le plus proche prime. Ne jamais sortir de la racine."""
    parent = (folder/name).parent
    if cache is None:
        cache = {}
    while parent == folder or parent.is_relative_to(folder):
        if parent in cache:
            return cache[parent]
        config = parent/"project.godot"
        if config.is_file():
            if config.resolve().parent != parent or config.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                return False
            with config.open("rb") as stream:
                header=stream.read(8192).decode("utf-8-sig","replace")
            cache[parent]=bool(re.search(r"(?m)^[ \t]*config_version\s*=\s*5[ \t]*\r?$",header))
            return cache[parent]
        if parent==folder:
            break
        parent=parent.parent
    return False


def gd_code(text):
    """Masquer commentaires, chaînes simples et multilignes en gardant les positions."""
    quote=""
    for raw in text.splitlines(keepends=True):
        line=raw.rstrip("\r\n")
        mask=list(line)
        i=0
        while i<len(line):
            if quote:
                if line.startswith(quote,i):
                    n=len(quote)
                    quote=""
                else:
                    n=2 if line[i]=="\\" and i+1<len(line) else 1
            elif line[i]=="#":
                mask[i:]=[" "]*(len(line)-i)
                break
            elif line[i] in ('"',"'"):
                quote=line[i]*3 if line.startswith(line[i]*3,i) else line[i]
                n=len(quote)
            else:
                i+=1
                continue
            mask[i:i+n]=["~"]*n
            i+=n
        yield line,"".join(mask),raw[len(line):]


def gd_analyse(text):
    chunks=list(gd_code(text))
    code="\n".join(mask for _,mask,_ in chunks)
    shadow=set(re.findall(r"\b(?:func|var|const|class|signal)\s+(\w+)",code))
    changed=[]
    hits=[]
    unsafe=False
    for i,(line,mask,nl) in enumerate(chunks,1):
        replacements=[]
        if re.search(r"\byield\s*\(", mask):
            hits.append(("gd",i))
            m=YIELD.fullmatch(line)
            if not m:
                unsafe=True
            else:
                obj,signal=m["obj"],m["signal"]
                if obj=="get_tree()":
                    signal={"idle_frame":"process_frame","physics_frame":"physics_frame"}.get(signal)
                elif obj.startswith("get_tree().create_timer(") and signal!="timeout":
                    signal=None
                if not signal:
                    unsafe=True
                else:
                    line=m["pad"]+"await "+obj+"."+signal+m["tail"]
        else:
            typed=TYPED.match(mask)
            tag=DECL.match(mask)
            if typed:
                replacements.append((0,typed.end(),typed["pad"]+"@export var "+typed[3]+": "+typed[2]))
            if tag:
                replacements.append((tag.start("tag"),tag.start("tag"),"@"))
            if re.fullmatch(r"tool[ \t]*",mask):
                replacements.append((0,0,"@"))
            for m in OLD_CALL.finditer(mask):
                if m[1] not in shadow:
                    replacements.append((m.start(),m.end(),RENAME[m[1]]))
            if replacements:
                hits.append(("gd",i))
                for start,end,value in sorted(replacements,reverse=True):
                    line=line[:start]+value+line[end:]
        changed.append(line+nl)
    return hits, None if unsafe or not hits else "".join(changed)


def godot_exe():
    root=Path(os.environ["LOCALAPPDATA"])/"Microsoft/WinGet/Packages"
    paths=sorted(root.glob("GodotEngine.GodotEngine_*/Godot_v4.*-stable_win64.exe"),reverse=True)
    if not paths:
        raise Unavailable("Godot 4 absent. Vérification manuelle requise.")
    return paths[0]


def node_exe():
    paths=sorted((DATA/"GodotMCP").glob("node-v*-win-x64/node.exe"), reverse=True)
    if not paths or not PARSER.is_file():
        raise Unavailable("Node ou analyseur JavaScript absent. Vérification manuelle requise.")
    return paths[0]


def run(args, work, guard, payload=b""):
    """Processus local jetable sans console, interrompu à la reprise de l’activité."""
    if guard:
        guard.is_set()
    env={k:os.environ[k] for k in ("WINDIR","SystemRoot","SystemDrive") if k in os.environ}
    env.update(TEMP=str(work),TMP=str(work),APPDATA=str(work),LOCALAPPDATA=str(work),
               USERPROFILE=str(work),UV_THREADPOOL_SIZE="1",OMP_NUM_THREADS="1")
    flags=subprocess.IDLE_PRIORITY_CLASS|subprocess.CREATE_NO_WINDOW
    with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                          env=env,cwd=work,creationflags=flags) as proc:
        deadline=time.monotonic()+8
        try:
            while True:
                if guard:
                    guard.is_set()
                if time.monotonic()>deadline:
                    raise Unavailable("Délai de contrôle dépassé.")
                try:
                    out,err=proc.communicate(payload,timeout=.15)
                    return proc.returncode,out,err
                except subprocess.TimeoutExpired:
                    payload=None
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()


def js_analyse(ext,text,rule=None,guard=None):
    if not rule and (("NaN" not in text and "typeof" not in text) or not JS_HINT.search(text) or not re.search(r"[!=]==?",text)):
        return [],None
    with tempfile.TemporaryDirectory(prefix="HubJS-") as tmp:
        args=[str(node_exe()),"--max-old-space-size=96","--v8-pool-size=1",str(JS_HELPER)]
        code,out,_=run(args,Path(tmp),guard,json.dumps(dict(ext=ext,text=text,rule=rule)).encode())
    if code or not out:
        raise Unavailable("Analyseur JavaScript indisponible.")
    result=json.loads(out)
    if not result["ok"]:
        raise Unavailable("Syntaxe JavaScript ou TypeScript non prise en charge.")
    return [tuple(x) for x in result["findings"]],result["result"]


def check_godot(text,guard):
    # Aucun fichier de configuration, module ou autoload du projet n’est chargé.
    if re.search(r"""(?i)\b(?:preload|load)\s*\(|\bextends\s+["']|(?:res|user|uid|file)://""",text):
        raise Unavailable("Script dépendant de ressources externes. À vérifier dans Godot.")
    with tempfile.TemporaryDirectory(prefix="HubGD-") as tmp:
        root=Path(tmp)
        (root/"project.godot").write_text("config_version=5\n[threading]\nworker_pool/max_threads=1\n",encoding="utf-8")
        (root/"controle.gd").write_bytes(text.encode())
        args=[str(godot_exe()),"--headless","--single-threaded-scene","--check-only","--script","controle.gd"]
        code,out,err=run(args,root,guard)
        if code or b"ERROR:" in out+err or b"Godot Engine v4." not in out:
            raise Unavailable("Godot 4 n'a pas validé le script isolé. Vérification manuelle requise.")


def analyse(name,text,godot4,rule=None,guard=None):
    ext=Path(name).suffix.lower()
    if ext==".gd" and godot4:
        return gd_analyse(text)
    if ext in JS:
        return js_analyse(ext,text,rule,guard)
    return [],None


def validate(name,old,new,rule,godot4,guard):
    before,expected=analyse(name,old,godot4,rule,guard)
    if new!=expected or not any(k==rule for k,_ in before):
        raise ValueError("Écart inattendu dans le correctif.")
    if rule=="gd":
        if gd_analyse(new)[0]:
            raise ValueError("Migration incomplète.")
        check_godot(new,guard)
    elif Path(name).suffix.lower() in {".js",".mjs",".cjs"}:
        # Deuxième parseur indépendant, sur entrée standard, sans importer le module.
        with tempfile.TemporaryDirectory(prefix="HubJS-") as tmp:
            formats=["commonjs"] if name.lower().endswith(".cjs") else ["module"]
            if name.lower().endswith(".js"):
                formats.append("commonjs")
            for fmt in formats:
                args=[str(node_exe()),"--v8-pool-size=1","--check","--input-type="+fmt]
                if not run(args,Path(tmp),guard,new.encode())[0]:
                    return
            raise ValueError("Contrôle de syntaxe Node.js non concluant.")

