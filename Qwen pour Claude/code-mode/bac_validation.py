"""Valider une copie éphémère. Aucun lancement du programme ni des tests du projet."""
import ast
from pathlib import Path
import tempfile
import time
import cartographe
from relecture_repos import atomic, Interrupted


def interface(name, text):
    if name.lower().endswith(".py"):
        tree = ast.parse(text)
        return sorted((type(node).__name__, node.name) for node in ast.walk(tree)
                      if isinstance(node,(ast.ClassDef,ast.FunctionDef,ast.AsyncFunctionDef)))
    return sorted((kind, token) for kind, token, _ in cartographe.symbols(name,text)
                  if kind in {"classe","fonction","import"})


def report(dest, name, status):
    log = dest/"validation.txt"
    past = log.read_text(encoding="utf-8").splitlines()[:39] if log.exists() else []
    entry = time.strftime("%d/%m/%Y %H:%M") + "   /   " + status + "   ·   " + name
    atomic(log, "\n".join([entry,*past]))


def check(dest, name, raw, proposed, control, guard):
    guard.is_set()
    suffix = Path(name).suffix.lower()
    new = (b"\xef\xbb\xbf" if raw.startswith(b"\xef\xbb\xbf") else b"") + proposed.encode("utf-8")
    try:
        if len(new)>256*1024 or not new or new == raw or b"\0" in new:
            raise ValueError("Format du correctif non admissible.")
        with tempfile.TemporaryDirectory(prefix="HubValidation-") as directory:
            root = Path(directory)
            original, candidate = root/("avant"+suffix), root/("apres"+suffix)
            original.write_bytes(raw)
            candidate.write_bytes(new)
            old, trial = (p.read_bytes().decode("utf-8-sig") for p in (original,candidate))
            guard.is_set()
            control(old,trial)
            if interface(name,old)!=interface(name,trial):
                raise ValueError("Déclarations ou dépendances modifiées.")
            guard.is_set()
            if candidate.read_bytes()!=new or original.read_bytes()!=raw:
                raise ValueError("La copie a changé pendant les tests.")
    except Interrupted:
        raise
    except Exception:
        report(dest, name, "Bloqué avant écriture")
        raise
    report(dest, name, "Copie validée")
    return new
