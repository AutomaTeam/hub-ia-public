"""Installation locale de la voix Windows x64, sans Python système."""
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib.request import Request, urlopen
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import zipfile

source = Path(__file__).resolve().parent
base = Path(sys.executable).parent
lock = source / "versions.json"


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def fetch(item):
    rel, (url, expected) = item
    path = base / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and digest(path) == expected:
        return path
    part = path.with_suffix(path.suffix + ".part")
    for attempt in range(4):
        try:
            offset = part.stat().st_size if part.exists() else 0
            headers = {"Range": f"bytes={offset}-"} if offset else {}
            with urlopen(Request(url, headers=headers), timeout=300) as response:
                append = offset and response.status == 206
                with part.open("ab" if append else "wb") as stream:
                    shutil.copyfileobj(response, stream, 1024 * 1024)
            if digest(part) != expected:
                part.unlink()
                raise ValueError("SHA-256 incorrect")
            part.replace(path)
            return path
        except (OSError, ValueError) as error:
            print(rel, error, flush=True)
            if getattr(error, "code", None) == 416:
                part.unlink(missing_ok=True)
            if attempt == 3:
                raise RuntimeError(f"{rel} : {error}") from error
            time.sleep(2 ** attempt)


def download(mode):
    files = json.loads(lock.read_text(encoding="utf-8"))
    if mode == "cpu":
        files = {k: v for k, v in files.items() if not k.startswith("wheels/nvidia_")}
    files.pop("cpu.zip" if mode == "cuda" else "cuda.zip")
    with ThreadPoolExecutor(5) as pool:
        tasks = [pool.submit(fetch, item) for item in files.items()]
        for i, task in enumerate(as_completed(tasks), 1):
            path = task.result()
            print(f"{i}/{len(files)} {path.name}", flush=True)
    return [base / name for name in files if name.endswith(".whl")]


def install(mode):
    if not (base / "python313._pth").is_file() or base.name != "runtime":
        raise SystemExit("Utiliser le Python embarqué de l’installateur du Hub.")
    wheels = download(mode)
    bootstrap = next(w for w in wheels if w.name.startswith("pip-"))
    # Le Python embarqué ignore le PATH et les paquets Python de Windows.
    pth = base / "python313._pth"
    pth.write_text("python313.zip\n.\nimport site\n", encoding="ascii")
    cmd = "import sys,runpy;sys.path.insert(0,sys.argv.pop(1));runpy.run_module('pip',run_name='__main__')"
    subprocess.run([sys.executable, "-c", cmd, str(bootstrap), "--isolated", "install",
                    "--no-index", "--no-deps", "--no-cache-dir", "--no-compile",
                    "--disable-pip-version-check", "--no-warn-script-location", "--upgrade",
                    "--target", str(base / "Lib/site-packages"),
                    *(str(w) for w in wheels if w != bootstrap)], check=True)
    archive = base / (mode + ".zip")
    with zipfile.ZipFile(archive) as z:
        z.extractall(base / "whisper/engine")
    exe = base / "whisper/engine/Release/whisper-server.exe"
    if not exe.is_file():
        raise FileNotFoundError(exe)
    env = dict(os.environ, HUB_MODELES_VOIX=str(base))
    subprocess.run([sys.executable, str(source / "assistant.py"), "--verifier-voix"],
                   check=True, timeout=180, env=env)
    for path in [archive, *wheels]:
        path.unlink(missing_ok=True)
    (base / "pret.txt").write_text(mode + "-" + digest(lock), encoding="ascii")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("cpu", "cuda"):
        raise SystemExit("Mode attendu : cpu ou cuda")
    install(sys.argv[1])
