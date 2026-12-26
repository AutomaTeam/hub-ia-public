"""Scripts GDScript exécutés par Godot 4.7.2 dans un conteneur local sans réseau."""
import hashlib
import json
import re
import subprocess
import tempfile
import urllib.request
import uuid
import zipfile
from pathlib import Path

from . import programs

VERSION = "4.7.2"
IMAGE = "hub-ia-godot:" + VERSION
BINARY = "Godot_v4.7.2-stable_linux.x86_64"
ARCHIVE_SHA256 = "cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4"
GODOT_SHA256 = "8d106cbe6144c2dc7e881d61d2429c1a8a76e6b22ef48bd5e48dcf934953f71e"


def prepare():
    """Installation explicite depuis le dossier Labo LLM via python -m labo.godot_bench."""
    programs.check_local()
    url = f"https://github.com/godotengine/godot/releases/download/{VERSION}-stable/{BINARY}.zip"
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        archive = path / "godot.zip"
        urllib.request.urlretrieve(url, archive)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != ARCHIVE_SHA256:
            raise ValueError("Empreinte de l’archive Godot incorrecte.")
        with zipfile.ZipFile(archive) as z:
            z.extract(BINARY, path)
        archive.unlink()
        (path / "Dockerfile").write_text(f"FROM {programs.IMAGE}\nCOPY --chmod=755 {BINARY} /usr/local/bin/godot\n",
                                         encoding="utf-8")
        programs._docker("build", "--network=none", "-q", "-t", IMAGE, tmp, timeout=300)


def check():
    programs.check_local()
    try:
        return programs._docker("image", "inspect", IMAGE, "--format", "{{.Id}}")
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
        raise ValueError("Installe le moteur isolé depuis le dossier Labo LLM avec python -m labo.godot_bench") from exc


# Les valeurs attendues restent sur le PC. Un projet et un processus neufs par cas.
_HARNESS = r"""
import hashlib, json, os, resource, signal, subprocess, sys, tempfile
from pathlib import Path
data = json.load(sys.stdin)
if hashlib.file_digest(open("/usr/local/bin/godot","rb"),"sha256").hexdigest() != data["sha"]:
    raise SystemExit("Binaire Godot inattendu")
resource.setrlimit(resource.RLIMIT_FSIZE,(131072,131072))
results = []
for probe in data["probes"]:
    with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryFile() as logs:
        root = Path(tmp)
        (root/"project.godot").write_text("config_version=5\n[application]\nconfig/name=\"Labo\"\n")
        (root/"candidate.gd").write_text(data["source"])
        (root/"runner.gd").write_text(probe)
        proc = subprocess.Popen(["godot","--headless","--disable-crash-handler","--script","runner.gd"],
            stdin=subprocess.DEVNULL, stdout=logs, stderr=logs, start_new_session=True, cwd=tmp,
            env=dict(os.environ, HOME=tmp))
        error = ""
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            error = "Délai de 3 s dépassé"
        finally:
            try: os.killpg(proc.pid,signal.SIGKILL)
            except ProcessLookupError: pass
            proc.wait()
        logs.seek(0)
        lines = logs.read(131072).decode("utf8","replace").splitlines()
        issues = [x for x in lines if "SCRIPT ERROR:" in x or x.startswith("ERROR:")]
        output = [x[8:] for x in lines if x.startswith("GDRESULT")]
        if issues:
            error = issues[0][:300]
        if not error and (proc.returncode or len(output)!=1):
            error = "Résultat absent ou ambigu"
        results.append([error,output[0][:4096] if output else ""])
        if "Parse Error" in error and "candidate.gd" in "\n".join(lines):
            break
print(json.dumps(results))
"""
_PROBE = """extends SceneTree
func _initialize():
    var script = load("res://candidate.gd")
    if script == null or not script.can_instantiate():
        quit(1)
        return
    var s = script.new()
    var result = probe(s)
    if is_instance_valid(s) and s is Node:
        s.free()
    print("GDRESULT", JSON.stringify(result))
    quit()

func probe(s) -> Variant:
"""


def _matches(actual, expected):
    # Les propriétés de Range sont des flottants. Ne jamais confondre 0 et false.
    if isinstance(expected, list):
        return isinstance(actual, list) and len(actual) == len(expected) and all(
            _matches(a, b) for a, b in zip(actual, expected))
    if type(expected) in (float, int):
        return type(actual) in (float, int) and actual == expected
    return type(actual) is type(expected) and actual == expected


def evaluate(source, cases):
    image = check()
    if not source.strip() or "\0" in source or len(source.encode()) > 65536:
        return 0., f"0/{len(cases)} · source absente ou invalide"
    name = "labo-godot-" + uuid.uuid4().hex
    probes = [_PROBE + "\n".join("    " + line.expandtabs(4) for line in c["body"].splitlines()) + "\n"
              for c in cases]
    data = json.dumps(dict(source=source, probes=probes, sha=GODOT_SHA256)).encode()
    try:
        raw = programs._docker("run", "--rm", "-i", "--name", name, "--pull=never", "--network=none",
                               "--read-only", "--memory=640m", "--cpus=1", "--pids-limit=64",
                               "--cap-drop=ALL", "--security-opt=no-new-privileges", "--log-driver=none",
                               "--tmpfs", "/tmp:rw,noexec,nosuid,size=32m", "--user", "65534:65534",
                               image, "python", "-I", "-S", "-B", "-c", _HARNESS,
                               data=data, timeout=20+3*len(cases))
    except subprocess.TimeoutExpired:
        try:
            programs._docker("rm", "-f", name)
        except (RuntimeError, OSError, subprocess.TimeoutExpired):
            pass
        raise RuntimeError("Délai du conteneur Godot dépassé")
    rows = json.loads(raw)
    passed = 0
    notes = []
    for case, (error, output) in zip(cases, rows):
        if not error:
            expected = json.dumps(case["expected"], ensure_ascii=False, separators=(",", ":"))
            try:
                actual = json.loads(output)
            except (ValueError, RecursionError):
                error = "Sortie Godot invalide ou trop longue"
            else:
                if _matches(actual, case["expected"]):
                    passed += 1
                else:
                    error = f"attendu {expected} · obtenu {output[:200]}"
        notes.append(("✗ " if error else "✓ ") + case["label"] + (" · " + error if error else ""))
    if len(rows) < len(cases):
        notes.append(f"{len(cases)-len(rows)} cas non exécutés après l’arrêt du script.")
    return passed/len(cases), f"{passed}/{len(cases)} cas réussis · Godot {VERSION}\n" + "\n".join(notes)


def diagnostic(source, cases, score):
    match = re.fullmatch(r"```(?:gdscript|gd|godot)?[ \t]*\r?\n(.*?)(?:\r?\n```)?", source, re.I | re.S)
    if not match:
        # Certains modèles commencent directement par extends et ferment un bloc jamais ouvert.
        match = re.fullmatch(r"(extends[ \t]+.*?)\r?\n[ \t]*```", source, re.S)
    if not match or "```" in match[1]:
        return round(score*len(cases)), ""
    value, details = evaluate(match[1], cases)
    return round(value*len(cases)), "\n\nDiagnostic sans balises, hors note\n" + details


if __name__ == "__main__":
    prepare()
    print("Godot " + VERSION + " prêt dans Docker.")
