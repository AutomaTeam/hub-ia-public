"""Index local de navigation. Uniquement les noms, chemins relatifs et lignes."""
import ast
from collections import Counter
from pathlib import Path
import re
import warnings

LIMIT = 24000
DECL = re.compile(r"^(?:(?:export|default|public|private|internal|async|static|abstract|protected|pub|final|partial|virtual|override)\s+)*(?:(class|interface|enum|struct|class_name|trait|type)\s+|(?:func|function|fn|def)\s+)([\w$-]+)")
ARROW = re.compile(r"^(?:export\s+)?(?:let|const|var)\s+([\w$]+)\s*=\s*(?:async\s*)?(?:\([^)]*\)|\w+)\s*=>")
METHOD = re.compile(r"^(?:(?:public|private|static|protected|virtual|override|internal|async|final|abstract)\s+)*[\w.<>\[\]?]+\s+([A-Za-z_]\w*)\s*\(")
IMPORT = re.compile(r"""(?:\bfrom\s*|\b(?:import|require|load|preload)\s*\(?\s*)['"]([\w./:@-]+)['"]""")
USING = re.compile(r"^(?:using|import|use|#include)\s+[<" + '"' + r"]?([\w./:]+)")
EXT = {".gd",".js",".ts",".mjs",".cjs",".mts",".cts",".tsx",".jsx",".cs",".rs",".go",".java",".cpp",".h",".c",".ps1",".rb",".php",".swift",".kt",".lua",".dart",".svelte",".vue"}


def symbols(name, text):
    ext = Path(name).suffix.lower()
    if ext == ".py":
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                tree = ast.parse(text)
        except (SyntaxError, ValueError, RecursionError, OverflowError):
            return
        for n in ast.walk(tree):
            if isinstance(n, (ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
                yield ("classe" if isinstance(n, ast.ClassDef) else "fonction", n.name, n.lineno)
            elif isinstance(n, ast.Import):
                for a in n.names:
                    yield ("import", a.name, n.lineno)
            elif isinstance(n, ast.ImportFrom):
                yield ("import", "." * n.level + (n.module or n.names[0].name), n.lineno)
    elif ext in EXT:
        for i, raw in enumerate(text.splitlines(), 1):
            line = raw.strip()[:500]
            if not line or line.startswith(("//", "*", "/*", "# ")):
                continue
            declaration = DECL.match(line)
            if declaration:
                yield ("classe" if declaration[1] else "fonction", declaration[2], i)
            elif ext in {".ts",".js",".mjs",".cjs",".mts",".cts",".tsx",".jsx",".vue",".svelte"} and (arrow := ARROW.match(line)):
                yield ("fonction", arrow[1], i)
            elif ext in {".cs",".java",".cpp",".h",".c"} and not line.startswith(("return ","new ","throw ","await ")) and (method := METHOD.match(line)):
                yield ("fonction", method[1], i)
            elif match := IMPORT.search(line) or USING.match(line):
                yield ("import", match[1], i)


def extract(name, text):
    result = []
    for kind, token, line in symbols(name, text):
        result.append((kind, token[:120], line))
        if len(result) >= 500:
            break
    return result


def build(files, skipped, guard):
    rows, counts = [], Counter()
    langs = Counter()
    for name in files:
        langs[Path(name).suffix.lower()] += 1
        rows.append(f"fichier\t{Path(name).name}\t{name}\t1")
    limited = False
    for name, info in files.items():
        guard.is_set()
        items = info["index"]
        for kind, token, line in items:
            if len(rows) >= LIMIT:
                limited = True
                break
            rows.append(f"{kind}\t{token}\t{name}\t{line}")
            counts[kind] += 1
        limited |= len(items) >= 500
    summary = "   ·   ".join(f"{ext}  {n}" for ext,n in langs.most_common(5))
    if skipped or limited:
        summary += "   ·   index partiel"
    header = f"{len(files)}\t{counts['fonction'] + counts['classe']}\t{counts['import']}\t{summary}"
    return "\n".join([header, *rows]) + "\n"
