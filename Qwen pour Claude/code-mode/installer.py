"""Installer le moteur dans Données/CodeMode, sans modifier le Python global."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HOME = Path(__file__).resolve().parent
RUNTIME = HOME.parents[1] / "Données" / "CodeMode"
PACKAGE = "quickjs-ng==0.18.0.2"
SHA256 = "b8d7376657094402ea6c214c9017633fb015568d0242ed1cb41c19620388864d"


def install_analysis():
    """Utiliser uniquement le Node du Hub et le verrou de dépendances fourni."""
    folder = RUNTIME.parent / "MiniAgents/AnalyseJS"
    if (folder / "node_modules/@babel/parser/lib/index.js").is_file():
        return
    nodes = sorted((RUNTIME.parent/"GodotMCP").glob("node-v*-win-x64/node.exe"), reverse=True)
    if not nodes:
        print("Analyse JS facultative indisponible. Installer le Node du Hub.")
        return
    node = nodes[0]
    folder.mkdir(parents=True,exist_ok=True)
    for name in ("package.json","package-lock.json"):
        shutil.copyfile(HOME/"analyse-js"/name,folder/name)
    subprocess.run([str(node),str(node.parent/"node_modules/npm/bin/npm-cli.js"),"ci","--ignore-scripts",
                    "--no-fund","--no-audit"],cwd=folder,check=True,timeout=90)


def install():
    RUNTIME.mkdir(parents=True, exist_ok=True)
    lib = RUNTIME / "lib"
    if not (lib / "_quickjs.pyd").is_file():
        with tempfile.TemporaryDirectory(dir=RUNTIME) as d:
            pip = [sys.executable, "-I", "-m", "pip", "--disable-pip-version-check"]
            subprocess.run(pip + ["download", "--only-binary=:all:", "--no-deps", "-d", d, PACKAGE], check=True)
            wheel, = Path(d).glob("*.whl")
            if hashlib.sha256(wheel.read_bytes()).hexdigest() != SHA256:
                raise RuntimeError("Archive non reconnue. Python 3.10+ Windows x64 requis.")
            subprocess.run(pip + ["install", "--no-compile", "--no-index", "--no-deps", "-t", str(lib), str(wheel)], check=True)
    command = {"command": sys.executable, "args": ["-I", "-S", "-B", str(HOME / "serveur.py")]}
    req = {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"execute","arguments":{"code":"return 6*7;"}}}
    response = subprocess.check_output([command["command"], *command["args"]],
                                       input=(json.dumps(req)+"\n").encode(), timeout=12)
    result = json.loads(response)["result"]
    if result["isError"] or result["content"][0]["text"] != "42":
        raise RuntimeError("Échec du test JavaScript")
    cfg = RUNTIME / "mcp.json"
    cfg.with_suffix(".tmp").write_text(json.dumps({"mcpServers":{"codemode":command}}, indent=2), encoding="utf-8")
    cfg.with_suffix(".tmp").replace(cfg)
    print("Code Mode disponible pour les prochaines conversations.")
    try:
        install_analysis()
    except (OSError,subprocess.SubprocessError) as exc:
        print("Analyse JS facultative non installée :", exc)


if __name__ == "__main__":
    install()
