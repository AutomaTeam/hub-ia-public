"""Références Godot et écarts statiques. Ne charge ni moteur ni script du projet."""
from pathlib import Path
import re
import stat
from performance_hub import script_lines

FIELD = re.compile(r'(\w+)\s*=\s*(?:"([^"]*)"|([0-9]+))')
USE = re.compile(r'\b(ExtResource|SubResource)\(\s*"?([\w.-]+)"?\s*\)')
LOAD = re.compile(r"""\b(?:preload|load)\s*\(\s*['"]([^'"]+)['"]\s*\)""")
GODOT = {".tscn", ".tres", ".gd"}


def metadata(name, text, guard):
    ext = Path(name).suffix.lower()
    if ext not in GODOT:
        return None
    d = dict(paths=[], errors=[], links=[], scripts={}, methods=[], costs=[])
    if ext == ".gd":
        for i, raw, mask in script_lines(text, guard, d["costs"]):
            if m := re.match(r'\s*(?:static\s+)?func\s+(\w+)', mask):
                d["methods"].append(m[1])
            if re.match(r"\s*extends\s+~",mask):
                m = re.search(r"""extends\s+['"]([^'"]+)['"]""", raw)
                if m:
                    d["paths"].append([i,m[1]])
            for m in LOAD.finditer(raw):
                if mask[m.start()] in "pl":
                    d["paths"].append([i, m[1]])
        return d
    resources, sub, nodes, instances, uses, parents = {}, set(), set(), set(), [], []
    declarations = {}
    node = None
    for i, row in enumerate(text.splitlines(), 1):
        guard.is_set()
        line = row.strip()
        if not line or line.startswith(";"):
            continue
        if line.startswith("["):
            node = None
            a = {k: v or n for k, v, n in FIELD.findall(line)}
            if line.startswith("[ext_resource "):
                resources[a.get("id")] = a.get("path", "")
                if a.get("id") and a.get("path"):
                    declarations[a["id"]] = i
                if a.get("path"):
                    d["paths"].append([i, a["path"]])
            elif line.startswith("[sub_resource "):
                sub.add(a.get("id"))
            elif line.startswith("[node ") and "name" in a:
                parent = a.get("parent")
                node = "." if parent is None else ("" if parent == "." else parent + "/") + a["name"]
                nodes.add(node)
                if parent:
                    parents.append((i, parent))
                if "instance=" in line:
                    instances.add(node)
            elif line.startswith("[connection "):
                d["links"].append([i, a.get("from"), a.get("to"), a.get("method"), a.get("signal")])
        if "Resource(" in line:
            for kind, key in USE.findall(line):
                uses.append((i, kind, key))
                if node and kind == "ExtResource" and re.match(r"script\s*=", line):
                    d["scripts"][node] = resources.get(key)
    used = {key for _,kind,key in uses if kind=="ExtResource"}
    for key,line in declarations.items():
        if key not in used:
            d["costs"].append([line, "unused", "ExtResource " + key[:64]])
    for i, kind, key in uses:
        if key not in (resources if kind == "ExtResource" else sub):
            d["errors"].append([i, f"{kind} non déclaré · {key}"])
    def missing(p):
        if not p or p in nodes or "." in instances:
            return False
        while "/" in p:
            p = p.rsplit("/", 1)[0]
            if p in instances:
                return False
        return True
    for i, parent in parents:
        if missing(parent):
            d["errors"].append([i, "Parent absent · " + parent])
    for i, src, dst, method, signal in d["links"]:
        for endpoint in (src, dst):
            if missing(endpoint):
                d["errors"].append([i, f"Signal {signal} · nœud introuvable · {endpoint}"])
    return d


def inspect(folder, files, guard):
    results, bases, paths = [], {}, {}
    total = 0

    def root(parent):
        if parent not in bases:
            if (parent / "project.godot").is_file() or parent == folder:
                bases[parent] = parent if (parent / "project.godot").is_file() else None
            else:
                bases[parent] = root(parent.parent)
        return bases[parent]

    def resolve(base, path):
        # Aucune sonde hors projet, y compris via jonction ou chemin réseau.
        if not path or path.startswith(("uid://", "user://")):
            return None
        if path.startswith("res://"):
            base, path = root(base), path[6:]
        if not base:
            return None
        rel = Path(path)
        if ".." in rel.parts:
            return None
        if rel.anchor or ":" in path or not rel.parts:
            return False
        key = (base, rel)
        if key not in paths:
            cur = base
            try:
                for part in rel.parts:
                    guard.is_set()
                    cur /= part
                    if cur.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                        return None
                paths[key] = str(cur.relative_to(folder)) if cur.is_file() else False
            except FileNotFoundError:
                paths[key] = False
            except OSError:
                return None
        return paths[key]

    for name, info in files.items():
        guard.is_set()
        data = info.get("scene")
        if not data:
            continue
        total += 1
        base = (folder / name).parent
        for line, label in data["errors"]:
            results.append([name, line, label[:220]])
        for line, path in data["paths"]:
            guard.is_set()
            if resolve(base, path) is False:
                results.append([name, line, "Chemin à vérifier · " + path[:180]])
        for line, src, dst, method, signal in data["links"]:
            guard.is_set()
            target = resolve(base, data["scripts"].get(dst))
            gd = files.get(target, {}).get("scene")
            if gd and target.lower().endswith(".gd") and method and method not in gd["methods"]:
                results.append([name, line, f"Signal {signal} · méthode {method} absente de {target}, vérifier l’héritage"[:220]])
    return total, results


def deviations(files, previous, prior, godot, skipped, guard):
    """Les écarts restent visibles jusqu'au rétablissement du symbole ou de la règle."""
    risks = {}
    def symbols(info):
        return {token for kind, token, _ in info.get("index", []) if kind in ("fonction", "classe")}
    def rules(info):
        return {r for r, _ in info.get("findings", [])}
    for name, info in previous.items():
        guard.is_set()
        now = files.get(name)
        if now is None:
            if not skipped:
                risks[name] = dict(missing=True)
            continue
        old = prior.get(name, {})
        removed = (set(old.get("removed", [])) | symbols(info)) - symbols(now)
        added = (rules(now) - rules(info)) | (rules(now) & set(old.get("added", [])))
        if removed or added:
            risks[name] = dict(removed=sorted(removed)[:100], added=sorted(added))
    for name, old in prior.items():
        if old.get("missing") and name not in files:
            risks[name] = old
    # Une scène inchangée peut perdre une ressource à la suite d’une autre modification.
    for name, line, label in godot:
        risks.setdefault(name, {}).setdefault("scene", []).append([line, label])
    return risks
