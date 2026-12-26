"""Index des dépendances locales et pistes Godot. Aucune exécution des sources."""
from pathlib import Path
import posixpath
import re
from langages import JS, gd_code

SUGGESTIONS = {
    "load": "Chargement par image. Envisager preload ou une ressource en cache.",
    "search": "Parcours de l’arbre. Mémoriser les nœuds ou actualiser la liste par signal.",
    "spawn": "Création répétée. Vérifier la fréquence et envisager la réutilisation des instances.",
    "file": "Accès disque dans la boucle. Déplacer la lecture ou l’écriture hors du traitement par image.",
    "unused": "Ressource déclarée sans référence explicite. Vérifier son usage dans l’éditeur.",
}
CALLS = re.compile(r"\b(?:(?P<load>load|ResourceLoader\s*\.\s*load)|"
                   r"(?P<search>find_child|find_children|get_nodes_in_group|get_children)|"
                   r"(?P<spawn>instantiate|new)|(?P<file>FileAccess\s*\.\s*open))\s*\(")
ROOTS = {"_process","_physics_process","_draw"}


def script_lines(text, guard, costs):
    active = None
    depth = -1
    for i, (raw, mask, _) in enumerate(gd_code(text), 1):
        guard.is_set()
        yield i, raw, mask
        if len(costs) >= 250:
            continue
        code = mask.lstrip()
        if not code:
            continue
        indent = len(mask) - len(code)
        if indent <= depth:
            active = None
        match = re.match(r"func\s+(\w+)\s*\(", code)
        if match:
            active = match[1] if match[1] in ROOTS else None
            depth = indent
        if active:
            for hit in CALLS.finditer(code):
                costs.append([i, hit.lastgroup, active])
                if len(costs) >= 250:
                    break


def performance_report(files, guard):
    lines = []
    count = 0
    scripts = 0
    for name, info in files.items():
        guard.is_set()
        if scene := info.get("scene"):
            scripts += 1
            for line, kind, where in scene.get("costs", []):
                count += 1
                if count <= 200:
                    lines.extend([f"{name}   L{line}   /   {where}", "  " + SUGGESTIONS[kind], ""])
    header = ["OPTIMISATION GODOT   /   ANALYSE STATIQUE",
              f"{scripts} fichiers Godot   ·   {count} pistes à vérifier",
              "Confirmer le coût dans le profileur Godot avant toute modification.", ""]
    if not scripts:
        lines.append("Aucun fichier Godot dans le projet analysé.")
    elif not count:
        lines.append("Aucune des opérations surveillées n’a été repérée.")
    elif count > 200:
        lines.append("Affichage limité aux 200 premières pistes.")
    return count, "\n".join(header + lines)


def edges(folder, files, guard):
    """Résoudre uniquement les fichiers indexés, sans importer ni ouvrir leurs cibles."""
    lookup = {Path(n).as_posix().casefold(): n for n in files}
    roots = {}
    def godot_root(parent):
        if parent not in roots:
            if (folder/parent/"project.godot").is_file() or parent == Path("."):
                roots[parent] = parent.as_posix()
            else:
                roots[parent] = godot_root(parent.parent)
        return roots[parent]

    def targets(name, value):
        path = Path(name)
        ext = path.suffix.lower()
        parent = path.parent.as_posix()
        if ext == ".py":
            dots = len(value) - len(value.lstrip("."))
            module = value.lstrip(".").replace(".", "/")
            if dots:
                module = posixpath.join(parent, "../"*(dots-1) + module)
            for base in [module] if dots else [module, posixpath.join(parent, module), "src/"+module]:
                yield base+".py"
                yield base+"/__init__.py"
        elif ext in JS and value.startswith(("./","../")):
            base = posixpath.join(parent,value)
            yield base
            for suffix in (".ts",".tsx",".js",".jsx",".mjs",".cjs",".mts",".cts"):
                yield base+suffix
                yield base+"/index"+suffix
            if base.endswith(".js"):
                yield base[:-3]+".ts"
        elif ext in {".gd",".tres",".tscn"}:
            if value.startswith("res://"):
                yield posixpath.join(godot_root(path.parent), value[6:])
            elif "://" not in value:
                yield posixpath.join(parent, value)
        elif ext in {".c",".h",".cpp"}:
            yield posixpath.join(parent,value)
            yield value

    for name, info in files.items():
        guard.is_set()
        seen = set()
        refs = [(line, value) for kind, value, line in info["index"] if kind == "import"]
        if info.get("scene"):
            refs = info["scene"]["paths"]
        for line,value in refs:
            guard.is_set()
            if len(value)>512 or "\t" in value or "\n" in value:
                continue
            for candidate in targets(name,value):
                target = lookup.get(posixpath.normpath(candidate).casefold())
                if target:
                    if target != name and target not in seen:
                        seen.add(target)
                        yield name, target, line
                    break


def graph_index(folder, files, guard, index):
    total = len(index.encode("utf-8"))
    links = []
    for src, dst, line in edges(folder, files, guard):
        row = f"lien\t{dst}\t{src}\t{line}\n"
        total += len(row.encode("utf-8"))
        if len(links)>=12000 or total>12*1024*1024:
            index = index.replace("\n", "   ·   liens partiels\n", 1)
            break
        links.append(row)
    return index + "".join(links)
