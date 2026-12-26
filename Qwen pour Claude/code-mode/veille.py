"""Veille locale et bornée. Aucun fichier du projet n'est écrit."""
import difflib
import os
from pathlib import Path
import stat

EXT = set(".py .js .mjs .cjs .jsx .ts .mts .cts .tsx .css .html .gd .cs .cpp .h .c .rs .go .java .php .vue .ps1 .sql .swift .kt .lua .svelte .rb .dart".split())
SKIP = set("node_modules vendor build dist target bin obj out venv env __pycache__ coverage logs archives packages addons third_party".split())
MAX_FILES, MAX_SIZE, MAX_TOTAL = 3000, 256 * 1024, 48 * 1024 * 1024


def allowed(name, scenes=False):
    low = name.lower()
    return (not low.startswith(".") and (Path(low).suffix in EXT or (scenes and Path(low).suffix in {".tscn", ".tres"}))
            and not any(word in low for word in ("secret", "credential", "password", "token", "private_key", ".min.", ".bundle.")))


def snapshot(root, previous, stop, scenes=False):
    # L'horodatage et la taille évitent de relire tout le projet à chaque passage.
    root = Path(root)
    if not root.is_dir() or root == Path(root.anchor) or root == Path.home() or root.anchor.startswith("\\\\"):
        raise ValueError("Choisis un dossier de projet local plus précis.")
    current, skipped, size, visited = {}, 0, 0, 0
    dirs = [root]
    while dirs and not stop.is_set():
        folder = dirs.pop()
        try:
            if folder.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                if folder == root:
                    raise ValueError("Choisis le dossier d’origine, sans lien ni jonction.")
                continue
            with os.scandir(folder) as entries:
                for entry in entries:
                    if stop.is_set():
                        return {}, 0
                    visited += 1
                    if visited > 30000 or len(current) >= MAX_FILES or size >= MAX_TOTAL:
                        raise ValueError("Projet trop grand. Choisis un sous-dossier de sources.")
                    if entry.name.startswith("."):
                        continue
                    try:
                        info = entry.stat(follow_symlinks=False)
                        if info.st_file_attributes & (stat.FILE_ATTRIBUTE_REPARSE_POINT | stat.FILE_ATTRIBUTE_HIDDEN):
                            continue
                        path = Path(entry.path)
                        if stat.S_ISDIR(info.st_mode):
                            if entry.name.lower() not in SKIP:
                                dirs.append(path)
                            continue
                        if not stat.S_ISREG(info.st_mode) or not allowed(entry.name, scenes):
                            continue
                        if info.st_size > MAX_SIZE:
                            skipped += 1
                            continue
                        key = str(path.relative_to(root))
                        stamp = (info.st_mtime_ns, info.st_size)
                        if key in previous and previous[key][0] == stamp:
                            current[key] = previous[key]
                        else:
                            if not path.resolve().is_relative_to(root):
                                continue
                            with path.open("rb") as source:
                                data = source.read(MAX_SIZE + 1)
                            if len(data) > MAX_SIZE or b"\0" in data:
                                skipped += 1
                                continue
                            current[key] = (stamp, data.decode("utf-8-sig"))
                        size += info.st_size
                    except (OSError, UnicodeError):
                        skipped += 1
        except OSError:
            if folder == root:
                raise ValueError("Dossier inaccessible. Veille arrêtée.") from None
            skipped += 1
    return current, skipped


def changes(before, after):
    keys = sorted(k for k in before.keys() | after.keys()
                  if k not in before or k not in after or before[k][1] != after[k][1])
    if not keys:
        return None
    parts = [f"Relis ces modifications partielles de {len(keys)} fichier(s). Signale les régressions possibles.\n"]
    for key in keys[:5]:
        old = before.get(key, (None, ""))[1]
        new = after.get(key, (None, ""))[1]
        # Conserver le voisinage de la première modification même en fin de gros fichier.
        a, b = old.splitlines(), new.splitlines()
        i = next((i for i, pair in enumerate(zip(a, b)) if pair[0] != pair[1]), min(len(a), len(b)))
        start = max(0, i - 2)
        diff = difflib.unified_diff(a[start:i+32], b[start:i+32], n=2, lineterm="")
        excerpt = "\n".join(list(diff)[2:])
        kind = "supprimé" if key not in after else "créé" if key not in before else "modifié"
        parts.append(f"{key} ({kind}, vers la ligne {i+1})\n" + excerpt[:max(480, 2700 // len(keys))])
    if len(keys) > 5:
        parts.append(f"{len(keys)-5} autre(s) fichier(s) non inclus.")
    text = "\n".join(parts)[:3550].encode("utf-8")[:4900].decode("utf-8", "ignore")
    return keys[0] + (f" (+{len(keys)-1})" if len(keys) > 1 else ""), text
