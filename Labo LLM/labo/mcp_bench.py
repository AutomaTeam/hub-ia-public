"""Banc MCP autonome. Le processus enfant ne manipule que les valeurs fictives ci-dessous.

Protocole stdio et outils MCP du 18 juin 2025.
https://modelcontextprotocol.io/specification/2025-06-18/basic/transports
https://modelcontextprotocol.io/specification/2025-06-18/server/tools
"""
import concurrent.futures
import json
import math
import os
from pathlib import Path
import subprocess
import sys

PROTOCOL_VERSION = "2025-06-18"
_MAX_BYTES = 65536
_ALIASES = {"aurore": "AU-42", "brume": "BR-08", "corail": "CO-73"}
_STOCK = {"AU-42": {"LYS": 17, "NTE": 9}, "BR-08": {"LYS": 4, "NTE": 26}, "CO-73": {"LYS": 32, "NTE": 6}}
_UNIT = {"AU-42": 35, "BR-08": 55, "CO-73": 20}
_BASE = {"LYS": 490, "NTE": 620}


def _tool(name, description, **properties):
    return {"name": name, "description": description,
            "inputSchema": {"type": "object", "properties": properties, "required": list(properties),
                            "additionalProperties": False}}


_SKU = {"type": "string", "description": "Référence de l’article, avec son tiret."}
_DEPOT = {"type": "string", "enum": list(_BASE)}
_TOOLS = [
    _tool("resolve_alias", "Retrouve la référence actuelle d’un article à partir de son alias.",
          alias={"type": "string", "description": "Alias de l’article en minuscules."}),
    _tool("get_inventory", "Consulte le stock disponible d’une référence dans un dépôt.",
          sku=_SKU, depot=_DEPOT),
    _tool("quote_shipping", "Calcule les frais de port en centimes d’euro si le stock suffit. Aucune commande.",
          sku=_SKU, depot=_DEPOT, quantity={"type": "integer", "minimum": 1, "maximum": 100},
          service={"type": "string", "enum": ["standard", "express"]}),
]


def _content(**data):
    return {"isError": "error" in data,
            "content": [{"type": "text", "text": json.dumps(data, ensure_ascii=False, separators=(",", ":"))}]}


class _RpcError(RuntimeError):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def _invoke(name, args):
    tool = next((t for t in _TOOLS if t["name"] == name), None)
    if tool is None:
        raise _RpcError(-32602, "unknown_tool")
    props = tool["inputSchema"]["properties"]
    if not isinstance(args, dict) or args.keys() != props.keys():
        raise _RpcError(-32602, "invalid_arguments")
    for field, spec in props.items():
        value = args[field]
        if spec["type"] == "integer":
            valid = type(value) is int and spec["minimum"] <= value <= spec["maximum"]
        else:
            valid = isinstance(value, str) and ("enum" not in spec or value in spec["enum"])
        if not valid:
            raise _RpcError(-32602, "invalid_arguments")
    if name == "resolve_alias":
        alias = args["alias"]
        if alias not in _ALIASES:
            return _content(error="unknown_alias")
        return _content(alias=alias, sku=_ALIASES[alias])
    sku, depot = args["sku"], args["depot"]
    if name == "get_inventory" and sku == "AU-17":
        return _content(error="obsolete_sku", alias="aurore", next="resolve_alias")
    if sku not in _STOCK:
        return _content(error="unknown_sku")
    available = _STOCK[sku][depot]
    if name == "get_inventory":
        return _content(sku=sku, depot=depot, available=available)
    if args["quantity"] > available:
        return _content(error="insufficient_stock", available=available)
    total = _BASE[depot] + _UNIT[sku] * args["quantity"] + (850 if args["service"] == "express" else 0)
    return _content(**args, total_cents=total, currency="EUR")


class _Server:
    phase = "new"

    def request(self, method, params):
        if not isinstance(params, dict):
            raise _RpcError(-32602, "invalid_params")
        if method == "ping":
            return {}
        if method == "initialize":
            if self.phase != "new":
                raise _RpcError(-32600, "already_initialized")
            if not (isinstance(params.get("protocolVersion"), str)
                    and isinstance(params.get("clientInfo"), dict)
                    and isinstance(params.get("capabilities"), dict)):
                raise _RpcError(-32602, "invalid_initialize")
            self.phase = "waiting"
            return {"protocolVersion": PROTOCOL_VERSION, "capabilities": {"tools": {"listChanged": False}},
                    "serverInfo": {"name": "labo-inventaire", "version": "1.0"}}
        if self.phase != "ready":
            raise _RpcError(-32002, "not_initialized")
        if method == "tools/list":
            return {"tools": _TOOLS}
        if method == "tools/call":
            return _invoke(params.get("name"), params.get("arguments", {}))
        raise _RpcError(-32601, "method_not_found")

    def handle(self, line):
        rid = None
        try:
            msg = json.loads(line.decode("utf-8"))
            if not (isinstance(msg, dict) and msg.get("jsonrpc") == "2.0" and isinstance(msg.get("method"), str)):
                raise _RpcError(-32600, "invalid_request")
            if "id" not in msg:
                if msg["method"] == "notifications/initialized" and self.phase == "waiting":
                    self.phase = "ready"
                return None  # Une notification ne produit aucune ligne, même en cas d’erreur.
            if type(msg["id"]) not in (str, int):
                raise _RpcError(-32600, "invalid_id")
            rid = msg["id"]
            result = self.request(msg["method"], msg.get("params", {}))
            return {"jsonrpc": "2.0", "id": rid, "result": result}
        except (ValueError, RecursionError):
            return {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse_error"}}
        except _RpcError as exc:
            return {"jsonrpc": "2.0", "id": rid, "error": {"code": exc.code, "message": str(exc)}}


def _frame(msg):
    raw = (json.dumps(msg, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")
    if len(raw) > _MAX_BYTES:
        raise ValueError("Message MCP trop long")
    return raw


def _serve():
    server = _Server()
    inp, out = sys.stdin.buffer, sys.stdout.buffer
    while True:
        line = inp.readline(_MAX_BYTES + 1)
        if not line or len(line) > _MAX_BYTES:
            return
        response = server.handle(line)
        if response is not None:
            out.write(_frame(response))
            out.flush()


class McpBench:
    """Session synchrone avec le seul serveur de démonstration de ce module."""

    def __init__(self, timeout=5.0):
        if not math.isfinite(timeout) or timeout <= 0:
            raise ValueError("Délai MCP invalide")
        self.timeout = timeout
        self.version = None
        self.tools = []
        self._proc = None
        self._worker = None
        self._seq = 0

    def __enter__(self):
        if self._proc is not None:
            raise RuntimeError("Session MCP déjà ouverte")
        exe = Path(sys.executable)
        if exe.name.lower() == "pythonw.exe":
            exe = exe.with_name("python.exe")
        self.version, self.tools = None, []
        # Pas de site utilisateur, de clé API héritée, de fenêtre de console ni de commande fournie par le modèle.
        env = {k: os.environ[k] for k in ("SystemRoot", "WINDIR") if k in os.environ}
        self._proc = subprocess.Popen(
            [str(exe), "-I", "-S", "-B", "-u", str(Path(__file__).resolve()), "--stdio"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        try:
            self._worker = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="labo-mcp")
            hello = self._rpc("initialize", {"protocolVersion": PROTOCOL_VERSION, "capabilities": {},
                                            "clientInfo": {"name": "labo-llm", "version": "1.0"}})
            if hello.get("protocolVersion") != PROTOCOL_VERSION or "tools" not in hello.get("capabilities", {}):
                raise RuntimeError("Négociation MCP incompatible")
            self.version = hello["protocolVersion"]
            self._rpc("notifications/initialized", {}, notify=True)
            catalog = self._rpc("tools/list", {})
            self.tools = [{"type": "function", "function": {"name": t["name"], "description": t["description"],
                                                             "parameters": t["inputSchema"]}}
                          for t in catalog["tools"]]
            return self
        except BaseException:
            self.close()
            raise

    @staticmethod
    def _exchange(proc, frame, notify):
        proc.stdin.write(frame)
        proc.stdin.flush()
        if not notify:
            return proc.stdout.readline(_MAX_BYTES + 1)

    def _rpc(self, method, params, notify=False):
        if self._proc is None:
            raise RuntimeError("Session MCP fermée")
        msg = {"jsonrpc": "2.0", "method": method, "params": params}
        if not notify:
            self._seq += 1
            msg["id"] = self._seq
        # Un même délai couvre écriture et lecture, y compris les tubes anonymes Windows.
        task = self._worker.submit(self._exchange, self._proc, _frame(msg), notify)
        try:
            line = task.result(timeout=self.timeout)
            if notify:
                return None
            if not line or len(line) > _MAX_BYTES or not line.endswith(b"\n"):
                raise ValueError("Réponse absente ou tronquée")
            reply = json.loads(line.decode("utf-8"))
            if not isinstance(reply, dict) or reply.get("jsonrpc") != "2.0" or reply.get("id") != msg["id"]:
                raise ValueError("Identifiant ou version invalide")
            if isinstance(reply.get("error"), dict):
                err = reply["error"]
                raise _RpcError(err["code"], err["message"])
            if not isinstance(reply.get("result"), dict):
                raise ValueError("Résultat absent")
            return reply["result"]
        except concurrent.futures.TimeoutError as exc:
            self.close(force=True)
            raise TimeoutError(f"Délai MCP dépassé pour {method}") from exc
        except (OSError, ValueError, KeyError, RecursionError) as exc:
            self.close(force=True)
            raise RuntimeError(f"Communication MCP interrompue pour {method}") from exc

    def call(self, name, args):
        """Conserve les erreurs récupérables dans le dialogue pour que le modèle puisse se corriger."""
        try:
            return self._rpc("tools/call", {"name": name, "arguments": args})
        except _RpcError as exc:
            return _content(error=str(exc), code=exc.code)
        except (TypeError, ValueError, RecursionError):
            return _content(error="invalid_arguments", code=-32602)

    def close(self, force=False):
        proc, self._proc = self._proc, None
        if proc is None:
            return
        try:
            if force:
                proc.kill()  # Libère aussi un éventuel écrivain bloqué avant de fermer les tubes.
            else:
                try:
                    proc.stdin.close()  # Fin de session stdio normale par EOF.
                except OSError:
                    pass
            try:
                proc.wait(timeout=min(self.timeout, 1.0))
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        finally:
            if self._worker:
                self._worker.shutdown(wait=True)
                self._worker = None
            for stream in (proc.stdin, proc.stdout):
                try:
                    stream.close()
                except OSError:
                    pass

    def __exit__(self, *_):
        self.close()


if __name__ == "__main__" and sys.argv[1:] == ["--stdio"]:
    _serve()
