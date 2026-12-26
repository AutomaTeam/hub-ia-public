"""Corrections locales bornées des alertes référencées par la relecture."""
import ast
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import stat
import tempfile
import time

import mini_agents
import veille
import langages
from relecture_repos import BASE, LOCKS, RULES, Interrupted, atomic, issues, project_id, reference

SUIVI = LOCKS.parent / "LaboLLM/suivi-projets.json"
OFF = LOCKS / "corrections.off"
MAX = veille.MAX_SIZE


def read(path):
    try:
        return json.loads(path.read_bytes())
    except FileNotFoundError:
        return {}


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def register(dest, tid, name, rule, title):
    if not re.fullmatch("[a-f0-9]{32}", tid):
        raise ValueError("Identifiant invalide")
    path = dest / "agents.json"
    records = read(path)
    records[tid] = dict(name=name, rule=rule, title=title)
    atomic(path, json.dumps(records, ensure_ascii=False))


def pending(folder, dest):
    """Les titres seuls ne donnent jamais le droit de modifier une source."""
    if OFF.exists() or (dest/"pause").exists() or (dest/"corrections.off").exists():
        return []
    row = read(SUIVI).get(project_id(folder), {})
    if not row or Path(row["dossier"]) != folder:
        return []
    refs = read(dest/"agents.json")
    results = read(dest/"corrections.json")
    todo = []
    for task in row.get("tasks", []):
        tid = task["id"]
        ref = refs.get(tid)
        if not ref or task["title"] != ref["title"] or task["state"] != "todo":
            continue
        if results.get(tid, {}).get("state") in ("manuel", "termine", "annule"):
            continue
        todo.append((task, ref))
    return todo


def source(folder, name):
    rel = Path(name)
    if (not folder.is_absolute() or folder.anchor.startswith("\\") or folder.resolve() != folder
            or folder == Path.home() or folder.parent == folder or rel.anchor or ":" in name
            or not veille.allowed(rel.name) or any(p.startswith(".") or p.lower() in veille.SKIP for p in rel.parts)):
        raise ValueError("Chemin non autorisé")
    path = folder / rel
    if not path.resolve().is_relative_to(folder):
        raise ValueError("Hors projet")
    cur = folder
    for part in rel.parts:
        cur /= part
        if cur.lstat().st_file_attributes & (stat.FILE_ATTRIBUTE_REPARSE_POINT | stat.FILE_ATTRIBUTE_HIDDEN):
            raise ValueError("Lien ou fichier caché")
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or st.st_size > MAX:
        raise ValueError("Source non admissible")
    raw = path.read_bytes()
    if len(raw) > MAX or b"\0" in raw:
        raise ValueError("Format non pris en charge")
    return path, raw


def handler(tree, node):
    """Cas dont la famille d’exceptions attendues est connue. Pas de déduction depuis un titre."""
    if not isinstance(node.type, ast.Name) or node.type.id != "Exception" or node.name:
        return None
    owner = next((t for t in ast.walk(tree) if isinstance(t, ast.Try) and node in t.handlers), None)
    if not owner or len(owner.body) != 1 or len(owner.handlers) != 1:
        return None
    stmt = owner.body[0]
    value = getattr(stmt, "value", None)
    imports = {a.name for n in ast.walk(tree) if isinstance(n, ast.Import) for a in n.names if not a.asname}
    if isinstance(value, ast.Call):
        func = ast.unparse(value.func)
        if func == "ctypes.windll.shcore.SetProcessDpiAwareness":
            return "(AttributeError, OSError)", "API DPI absente ou indisponible"
        if func.endswith(".wait_for_load_state") and any(isinstance(n, ast.ImportFrom) and n.module == "playwright.sync_api" for n in ast.walk(tree)):
            return "PlaywrightTimeoutError", "Délai de chargement facultatif dépassé"
        if func in ("int", "float") and len(value.args) == 1 and isinstance(value.args[0], ast.Name):
            return "(ValueError, TypeError, OverflowError)", "Conversion numérique invalide"
        if func == "json.loads" and "json" in imports and len(value.args) == 1 and isinstance(value.args[0], ast.Name):
            return "(ValueError, TypeError)", "Document JSON invalide"
        if func.endswith(".read") and isinstance(value.func.value, ast.Name):
            var = value.func.value.id
            if any(isinstance(n, ast.ExceptHandler) and n.name == var and n.type and
                   ast.unparse(n.type) == "urllib.error.HTTPError" and owner in ast.walk(n) for n in ast.walk(tree)):
                return "(OSError, ValueError, http.client.HTTPException)", "Corps de la réponse HTTP illisible"
    if (isinstance(stmt, ast.For) and isinstance(stmt.iter, ast.Call) and
            ast.unparse(stmt.iter.func) == "json.load" and "json" in imports and
            len(stmt.iter.args) == 1 and isinstance(stmt.iter.args[0], ast.Call) and
            ast.unparse(stmt.iter.args[0].func) == "open" and len(stmt.body) == 1 and
            isinstance(stmt.body[0], ast.Assign) and isinstance(stmt.body[0].value, ast.Name)):
        return "(OSError, ValueError, TypeError, KeyError)", "Fichier de reprise illisible ou incomplet"


def candidate(text, rule, lines):
    tree = ast.parse(text)
    rows = text.splitlines(keepends=True)
    nl = "\r\n" if "\r\n" in text else "\n"
    edits = {}
    if rule == "except":
        if re.search(r"\b(?:_journal_hub|_erreur_hub|_http_hub)\b", text):
            return None
        for n in ast.walk(tree):
            if not isinstance(n, ast.ExceptHandler) or n.lineno not in lines:
                continue
            spec = handler(tree, n)
            if not spec or len(n.body) != 1 or not isinstance(n.body[0], ast.Pass):
                return None
            kind, note = spec
            old = rows[n.lineno-1]
            pad = old[:len(old)-len(old.lstrip())]
            if not re.fullmatch(r"except Exception:\s*(pass)?\s*", old.strip()):
                return None
            inside = pad + ("\t" if "\t" in pad else "    ")
            if n.body[0].lineno != n.lineno:
                if n.end_lineno != n.lineno + 1 or not re.fullmatch(r"pass(\s*#.*)?", rows[n.lineno].strip()):
                    return None
                inside = rows[n.lineno].split("pass",1)[0]
            replacement = [pad + "except " + kind + " as _erreur_hub:",
                           inside + "import logging as _journal_hub",
                           inside + '_journal_hub.getLogger(__name__).debug("' + note + ' (%s)", type(_erreur_hub).__name__)']
            if kind == "PlaywrightTimeoutError":
                if "PlaywrightTimeoutError" in text:
                    return None
                start = next(t.lineno for t in ast.walk(tree) if isinstance(t,ast.Try) and n in t.handlers)
                edits[start] = (start, pad+"from playwright.sync_api import TimeoutError as PlaywrightTimeoutError"+nl+rows[start-1])
            if "http.client." in kind:
                start = next(t.lineno for t in ast.walk(tree) if isinstance(t,ast.Try) and n in t.handlers)
                edits[start] = (start, pad+"import http.client as _http_hub"+nl+rows[start-1])
                replacement[0] = replacement[0].replace("http.client.", "_http_hub.")
            edits[n.lineno] = (n.end_lineno, nl.join(replacement)+nl)
    elif rule == "assert":
        for n in ast.walk(tree):
            if not isinstance(n, ast.Assert) or n.lineno not in lines:
                continue
            if (n.lineno != n.end_lineno or n.msg or not isinstance(n.test, ast.Tuple) or len(n.test.elts)!=2
                    or not isinstance(n.test.elts[1],ast.Constant) or not isinstance(n.test.elts[1].value,str)):
                return None
            row = rows[n.lineno-1]
            if not row.strip().startswith("assert ") or ";" in row or "#" in row:
                return None
            pad = row[:len(row)-len(row.lstrip())]
            edits[n.lineno] = (n.lineno, pad+"assert ("+ast.unparse(n.test.elts[0])+"), "+ast.unparse(n.test.elts[1])+nl)
    if not lines or not set(lines).issubset(edits):
        return None
    for first,(last,repl) in sorted(edits.items(), reverse=True):
        rows[first-1:last] = [repl]
    return "".join(rows)


def verify(name, old, new, rule):
    # Ne jamais lancer un programme ou un test arbitraire du projet en tâche de fond.
    compile(new, name, "exec", dont_inherit=True)
    before = [k for k,_ in issues(name, old, False)]
    after = [k for k,_ in issues(name, new, False)]
    if not before.count(rule) or sorted(after) != sorted(k for k in before if k != rule):
        raise ValueError("Contrôle statique non concluant")
    a,b = ast.parse(old), ast.parse(new)
    def functions(tree):
        return [(n.name,ast.dump(n.args)) for n in ast.walk(tree) if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))]
    if functions(a) != functions(b):
        raise ValueError("Signature modifiée")
    if rule=="except":
        fixed = [n for n in ast.walk(b) if isinstance(n,ast.ExceptHandler) and n.name=="_erreur_hub"]
        if len(fixed) != before.count(rule) or any(not n.type or ast.unparse(n.type)=="Exception" for n in fixed):
            raise ValueError("Exception encore masquée")
    if rule=="assert":
        if sum(isinstance(n, ast.Assert) and n.msg is not None for n in ast.walk(b)) != sum(
                isinstance(n, ast.Assert) and n.msg is not None for n in ast.walk(a)) + before.count(rule):
            raise ValueError("Message de test invalide")

def replace(path, expected, data):
    fd, tmp = tempfile.mkstemp(prefix=".hub-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if path.read_bytes() != expected or path.lstat().st_nlink != 1 or path.resolve()!=path:
            raise Interrupted()
        os.replace(tmp,path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def complete(folder, task):
    ident = project_id(folder)
    row = read(SUIVI).get(ident,{})
    if not any(t==task for t in row.get("tasks",[])):
        return False
    payload = dict(op="task",id=ident,taskId=task["id"],rev=row["rev"],task=dict(task,state="done"))
    conn=http.client.HTTPConnection("127.0.0.1",8765,timeout=2)
    try:
        conn.request("POST","/api/workspace",json.dumps(payload),{"Content-Type":"application/json"})
        res=conn.getresponse()
        return res.status==200 and json.loads(res.read(4096)).get("id")==ident
    finally:
        conn.close()


def record(dest, tid, item):
    file=dest/"corrections.json"
    data=read(file)
    item["date"]=time.strftime("%d/%m/%Y %H:%M")
    data[tid]=item
    atomic(file,json.dumps(data,ensure_ascii=False,indent=2))
    names={"annule":"Restauré sur demande", "pret":"Sauvegardé", "sync":"Correction testée · synchronisation en attente", "termine":"Corrigé et testé",
           "manuel":"À examiner", "retour":"Sauvegarde restaurée"}
    lines=[]
    for row in reversed(list(data.values())[-60:]):
        lines += [row["date"]+"   /   "+names[row["state"]],row["name"],row["info"]]
        if row.get("backup"):
            lines.append("Sauvegarde   "+str(dest/row["backup"]))
        lines.append("")
    atomic(dest/"journal.txt","\n".join(lines))
    n=sum(v["state"]=="termine" for v in data.values())
    m=sum(v["state"]=="manuel" for v in data.values())
    atomic(dest/"resume.txt",f"{n} corrections validées   ·   {m} à examiner")


    if item["state"] in ("termine","sync","annule"):
        from observatoire import memory
        memory(dest, data)


def advice(text, rule, lines, guard):
    # Le mini-Qwen ne voit que le voisinage utile et ne peut pas exécuter son texte.
    code=text.splitlines()
    line=lines[0]
    part="\n".join(code[max(0,line-6):line+3])[:1200]
    if re.search(r"(?i)secret|token|password|credential|api.?key|authorization",part):
        return "Examen manuel requis. Extrait potentiellement confidentiel."
    signal=mini_agents.Signal("job","watch","relecture")
    signal.update("queued",verification=True)
    class Stop:
        def is_set(self):
            return guard.is_set()
        def wait(self,delay):
            time.sleep(delay)
            return self.is_set()
    try:
        ans=mini_agents.run("relecture",RULES[rule]+"\n"+part, cancel=Stop(),signal=signal)
        return "Avis de Qwen CPU · "+ans["avis"][:600]
    except mini_agents.Deferred:
        raise Interrupted() from None
    except (ValueError,OSError):
        return "Correction non déterministe. Vérification humaine requise."


def process(folder,dest,task,ref,guard):
    from historique import exclusive
    with exclusive(dest):
        return _process(folder,dest,task,ref,guard)


def _process(folder,dest,task,ref,guard):
    guard.check()
    tid=task["id"]
    name,rule=ref["name"],ref["rule"]
    item=dict(name=name,state="manuel",info="Signalement à revalider.")
    def manual(info):
        item.update(state="manuel",info=info)
        record(dest,tid,item)
    try:
        path,raw=source(folder,name)
    except (OSError,ValueError):
        return manual("Source absente ou non admissible. Aucune modification.")
    if read(dest/"restaures.json").get(name)==digest(raw):
        return manual("Version restaurée sur demande. Vérification manuelle uniquement.")
    external=rule in ("gd","nan","js_type")
    def gd4():
        return rule=="gd" and langages.godot_project(folder,name)
    def control(old,new):
        if external:
            langages.validate(name,old,new,rule,gd4(),guard)
        else:
            verify(name,old,new,rule)
    previous=read(dest/"corrections.json").get(tid,{})
    if previous.get("state") in ("sync","pret") and previous.get("after")==digest(raw):
        item=previous
        try:
            control((dest/item["backup"]).read_bytes().decode("utf-8-sig"),raw.decode("utf-8-sig"))
        except (ValueError,SyntaxError,OSError):
            return manual("Reprise interrompue. Vérifier le correctif et sa sauvegarde.")
    else:
        text=raw.decode("utf-8-sig")
        proposed=None
        try:
            if external:
                findings,proposed=langages.analyse(name,text,gd4(),rule,guard)
            else:
                findings=issues(name,text,False)
            lines=sorted({n for k,n in findings if k==rule})
        except (ValueError,OSError):
            return manual("Analyse locale indisponible. Aucune modification.")
        if not lines or reference(name,lines[0],rule)[1]!=task["title"]:
            return manual("Le code a changé. Vérifier la tâche avant de la clôturer.")
        state=read(dest/"etat.json")
        stamp=state.get("files",{}).get(name,{}).get("stamp")
        # Une restauration atomique change la date du fichier, mais pas son contenu.
        retry = previous.get("state")=="retour" and previous.get("before")==digest(raw)
        if not retry and stamp!=[path.stat().st_mtime_ns,len(raw)]:
            return manual("Version modifiée depuis la relecture. Aucun fichier remplacé.")
        if name.lower().endswith(".py") and rule in ("except","assert"):
            proposed=candidate(text,rule,lines)
        if not proposed:
            return manual(advice(text,rule,lines,guard))
        try:
            from bac_validation import check
            new=check(dest,name,raw,proposed,control,guard)
        except langages.Unavailable as exc:
            return manual(str(exc))
        except (ValueError,SyntaxError,OSError):
            return manual("Tests préalables non concluants. Aucune modification.")
        guard.check()
        if (task,ref) not in pending(folder,dest):
            raise Interrupted()
        backup=dest/"sauvegardes"/tid/(digest(raw)+".bak")
        backup.parent.mkdir(exist_ok=True,parents=True)
        if not backup.exists():
            with backup.open("xb") as out:
                out.write(raw)
                out.flush()
                os.fsync(out.fileno())
        if backup.read_bytes()!=raw:
            raise ValueError("Échec de vérification de la sauvegarde")
        from historique import archive
        archive(dest,tid,new)
        tests = ("Godot 4 sans rendu et nouvelle analyse" if rule=="gd" else
                 "Analyse syntaxique JS/TS et contrôle des changements" if external else
                 "Compilation, signatures et nouvelle analyse")
        item.update(state="pret",backup=str(backup.relative_to(dest)),before=digest(raw),after=digest(new),
                    info=f"{RULES[rule]} · Lignes {', '.join(map(str,lines))}. {tests}.")
        record(dest,tid,item)
        guard.check()
        if (task,ref) not in pending(folder,dest):
            raise Interrupted()
        replace(path,raw,new)
        try:
            actual=path.read_bytes()
            if actual!=new:
                raise Interrupted()
            control(text,actual.decode("utf-8-sig"))
        except Interrupted:
            # La priorité revient au PC. Pas de clôture sans le deuxième contrôle.
            if path.read_bytes()==new:
                replace(path,new,raw)
                item.update(state="retour", info="Analyse interrompue. Original restauré, reprise au repos.")
                record(dest,tid,item)
            raise
        except Exception:
            if path.read_bytes()==new:
                replace(path,new,raw)
                return manual("Échec des tests après écriture. Sauvegarde restaurée.")
            return manual("Modification concurrente détectée. Dernière version conservée.")
    item["state"]="sync"
    record(dest,tid,item)
    guard.check()
    if digest(path.read_bytes())==item["after"] and complete(folder,task):
        item["state"]="termine"
        record(dest,tid,item)
        return True
    return False

