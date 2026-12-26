"""Client et processus llama.cpp privés pour GODOT-256K."""
import json
import os
import secrets
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.request

from . import engine, gguf

WINDOW = 262144
RESERVE = 12144


class Llama:
    def __init__(self, exe, model, directory, guard, window=WINDOW, threads=8, cache="q8_0", gpu=True):
        self.guard = guard
        self.proc = None
        self.stop = threading.Event()
        self.watcher = None
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        self.api_key = secrets.token_urlsafe(24)
        self.log_path = directory / "llama-server.log"
        metadata = gguf.describe(model)
        self.native_window = metadata.get("ctx_train")
        if not self.native_window or window > self.native_window:
            raise ValueError(f"Contexte demandé {window}, plafond natif GGUF {self.native_window}.")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        self.base = f"http://127.0.0.1:{port}"
        args = [
            str(exe), "-m", str(model), "--host", "127.0.0.1", "--port", str(port),
            "--ctx-size", str(window), "--parallel", "1", "--jinja", "--no-context-shift",
            "--flash-attn", "on", "--cache-type-k", cache, "--cache-type-v", cache,
            "--ctx-checkpoints", "2", "--cache-ram", "0", "--no-ui", "--no-warmup",
            "--threads", str(threads), "--batch-size", "2048", "--ubatch-size", "512",
        ]
        if gpu:
            args += ["--fit", "on", "--fit-ctx", str(window), "--fit-target", "768"]
        else:
            args += ["--fit", "off", "--n-gpu-layers", "0", "--device", "none"]
        self.settings = {"model": model.name, "window_requested": window, "arguments": args[2:],
                         "threads": threads, "kv_type": cache}
        start = time.perf_counter()
        try:
            self.guard.check()
            with self.log_path.open("w", encoding="utf-8") as log:
                flags = engine.NO_WINDOW if os.name == "nt" else 0
                env = os.environ | {"LLAMA_API_KEY": self.api_key}
                self.proc = subprocess.Popen(args, cwd=exe.parent, env=env, stdin=subprocess.DEVNULL,
                                             stdout=log, stderr=subprocess.STDOUT, creationflags=flags)
            if os.name == "nt":
                engine._attach(self.proc)
            self.watcher = threading.Thread(target=self._watch, daemon=True)
            self.watcher.start()
            while time.perf_counter() - start < 180:
                self.guard.check()
                if self.proc.poll() is not None:
                    raise RuntimeError(f"llama-server arrêté au chargement. Journal {self.log_path.name}.")
                try:
                    if self.request("/health", timeout=2).get("status") == "ok":
                        break
                except (OSError, ValueError):
                    pass
                time.sleep(0.25)
            else:
                raise TimeoutError("llama-server indisponible après 180 s.")
            self.window = self.request("/props")["default_generation_settings"]["n_ctx"]
            if self.window != window:
                raise RuntimeError(f"Contexte effectif {self.window}, contexte demandé {window}.")
            self.load_seconds = time.perf_counter() - start
        except BaseException:
            self.close()
            raise

    def _watch(self):
        while not self.stop.wait(0.5):
            if not engine.port_free(8080) or not engine.port_free(8091):
                self.guard.failure = "Un moteur interactif du Hub ou du Labo a repris la priorité."
            if self.guard.failure and self.proc.poll() is None:
                self.proc.terminate()
                return

    def close(self):
        self.stop.set()
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        if self.watcher is not None:
            self.watcher.join()

    def _open(self, path, data, timeout):
        self.guard.check()
        body = json.dumps(data).encode("utf-8") if data is not None else None
        req = urllib.request.Request(self.base + path, data=body, headers={
            "Content-Type": "application/json", "Authorization": f"Bearer {self.api_key}",
        })
        return self.opener.open(req, timeout=timeout)

    def request(self, path, data=None, timeout=30):
        with self._open(path, data, timeout) as response:
            return json.load(response)

    def tokens(self, text, special=False):
        return self.request("/tokenize", {"content": text, "add_special": False, "parse_special": special})["tokens"]

    def complete(self, prompt, reserve, cached, deadline=900, answer_count=None):
        if len(prompt) + reserve > self.window:
            raise ValueError("Le prompt et la réserve dépassent la fenêtre effective.")
        started = time.perf_counter()
        first_token = None
        pieces = []
        last = None
        payload = {"prompt": prompt, "n_predict": reserve, "cache_prompt": cached,
                   "stream": True, "return_progress": True, "temperature": 0, "seed": 42,
                   "stop": ["<|im_end|>"]}
        if answer_count is not None:
            responses = [f'"{i}:" [ABCD]' for i in range(1, answer_count + 1)]
            payload["grammar"] = 'root ::= ' + r' "\n" '.join(responses)
        with self._open("/completion", payload, timeout=min(180, deadline)) as response:
            for line in response:
                self.guard.check()
                elapsed = time.perf_counter() - started
                if elapsed > deadline:
                    raise TimeoutError(f"Génération interrompue après {elapsed:.1f} s.")
                if not line.startswith(b"data: "):
                    continue
                message = line[6:].strip()
                if message == b"[DONE]":
                    break
                data = json.loads(message)
                if data.get("error"):
                    raise RuntimeError(str(data["error"]))
                content = data.get("content", "")
                if content:
                    if first_token is None:
                        first_token = elapsed
                    pieces.append(content)
                if data.get("stop"):
                    last = data
        if last is None:
            raise RuntimeError("Réponse finale absente du flux llama.cpp.")
        actual = last.get("tokens_evaluated")
        if last.get("truncated") or actual != len(prompt):
            raise RuntimeError(f"Entrée altérée par le serveur ({actual} / {len(prompt)} jetons).")
        return {"text": "".join(pieces), "ttft_s": first_token,
                "inference_s": time.perf_counter() - started, "timings": last.get("timings", {}),
                "tokens_evaluated": actual, "tokens_cached": last.get("tokens_cached"),
                "stop_type": last.get("stop_type"), "truncated": last.get("truncated"),
                "output_limit_reached": last.get("stop_type") == "limit"}
