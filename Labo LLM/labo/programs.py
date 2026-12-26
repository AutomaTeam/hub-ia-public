"""Exécute les programmes du banc pratique uniquement dans Docker local."""
import json
import os
import re
import subprocess
import uuid

from . import config

IMAGE = "python@sha256:7032841967d07aa3353905945dc186901c89b6b319c61425f4439f677a4a8a34"
_LIMIT = 2
# Python isolé, sans volume partagé. Les sorties de référence restent sur l'hôte.
_HARNESS = r"""
import json, os, resource, signal, subprocess, sys, tempfile
data = json.load(sys.stdin)
resource.setrlimit(resource.RLIMIT_FSIZE, (131072,131072))
results = []
for text in data["inputs"]:
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        proc = subprocess.Popen([sys.executable,'-I','-S','-B','-c',data["source"]],
            stdin=subprocess.PIPE, stdout=out, stderr=err, start_new_session=True)
        status = ""
        try:
            proc.communicate(text.encode(),timeout=data["timeout"])
            if proc.returncode:
                err.seek(0)
                status = (err.read(600).decode("utf8","replace").strip() or "arrêt " + str(proc.returncode))
        except subprocess.TimeoutExpired:
            status = "délai dépassé"
        finally:
            try: os.killpg(proc.pid,signal.SIGKILL)
            except ProcessLookupError: pass
            proc.wait()
        out.seek(0)
        results.append([status, out.read(32768).decode("utf8","replace")])
print(json.dumps(results))
"""


def _docker(*args, data=None, timeout=10):
    p = subprocess.run(["docker", *args], input=data or b"", capture_output=True,
                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), timeout=timeout)
    if p.returncode:
        raise RuntimeError(p.stderr.decode("utf8", "replace").strip()[:500] or "Docker indisponible")
    return p.stdout.decode("utf8").strip()


def check_local():
    if not config.load_settings().get("run_code"):
        raise ValueError("Active l’exécution du code dans les réglages du Labo.")
    try:
        host = os.environ.get("DOCKER_HOST") or _docker("context", "inspect", "--format", "{{.Endpoints.docker.Host}}")
        if not host.startswith(("npipe:////./pipe/", "unix:///")) or os.environ.get("DOCKER_HOST") and os.environ.get("DOCKER_CONTEXT"):
            raise ValueError("Sélectionne un moteur Docker local pour exécuter les programmes.")
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
        raise ValueError("Ouvre Docker Desktop en mode Linux.") from exc


def check():
    check_local()
    try:
        _docker("image", "inspect", IMAGE, "--format", "{{.Id}}")
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
        raise ValueError(f"Ouvre Docker Desktop en mode Linux et installe l’image avec docker pull {IMAGE}") from exc


def evaluate(source, cases):
    check()
    if not source.strip() or "\0" in source or len(source.encode()) > 65536:
        return 0., f"0/{len(cases)} · source absente ou invalide"
    name = "labo-code-" + uuid.uuid4().hex
    data = json.dumps(dict(source=source, inputs=[c["stdin"] for c in cases], timeout=_LIMIT)).encode()
    try:
        raw = _docker("run", "--rm", "-i", "--name", name, "--pull=never", "--network=none",
                      "--read-only", "--memory=192m", "--cpus=1", "--pids-limit=32",
                      "--cap-drop=ALL", "--security-opt=no-new-privileges", "--log-driver=none",
                      "--tmpfs", "/tmp:rw,noexec,nosuid,size=12m", "--user", "65534:65534",
                      IMAGE, "python", "-I", "-S", "-B", "-c", _HARNESS,
                      data=data, timeout=20 + _LIMIT * len(cases))
    except subprocess.TimeoutExpired:
        try:
            _docker("rm", "-f", name)
        except (OSError, RuntimeError, subprocess.TimeoutExpired):
            pass
        raise RuntimeError("Délai du conteneur dépassé")
    rows = json.loads(raw)
    errors = []
    for i, (case, (error, actual)) in enumerate(zip(cases, rows, strict=True), 1):
        wanted = case["stdout"].replace("\r\n", "\n")
        actual = actual.replace("\r\n", "\n")
        if error or actual != wanted:
            reason = error or f"attendu {wanted[:120]!r} · obtenu {actual[:120]!r}"
            errors.append(f"Cas {i} · entrée {case['stdin'][:100]!r} · {reason}")
    passed = len(cases) - len(errors)
    detail = [f"{passed}/{len(cases)} cas réussis · Python 3.11 · {_LIMIT} s par cas"]
    if source.startswith("```"):
        detail.append("Le fichier contient des balises Markdown. Un programme brut était demandé.")
    return passed / len(cases), "\n".join(detail + errors[:3])


def diagnostic(source, cases, score):
    """Enlève uniquement les balises d'un bloc unique, sans compléter le code."""
    passed = round(score * len(cases))
    match = re.fullmatch(r"```(?:python3?|py)?[ \t]*\r?\n(.*?)(?:\r?\n```)?", source, re.I | re.S)
    if not match or "```" in match[1]:
        return passed, ""
    functional, details = evaluate(match[1], cases)
    return round(functional * len(cases)), "\n\nDiagnostic sans balises, hors note\n" + details


def totals(rows):
    if not rows or any("cases" not in row for row in rows):
        return {}
    return {k: sum(row[k] for row in rows) for k in ("cases", "strict_cases", "functional_cases")}
