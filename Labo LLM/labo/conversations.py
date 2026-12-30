"""Conversations avec Qwen (Claude Code + serveur Qwen du hub) depuis le telephone : page « Conversations » du Labo.

Meme fonctionnement que la fenetre de conversation du hub (hub\\conversation.ps1) : le script du hub prepare le
lancement (reglages, serveur Qwen demarre), puis Claude Code tourne en flux JSON, entree et sortie branchees ici.
Une seule conversation a la fois. Le telephone interroge /api/conv/state (version incrementale) chaque seconde.
Depuis le telephone, la page n'est servie que si le PC l'autorise (interrupteur du hub, reglage remote_chat).
"""
import base64
import json
import os
import re
import subprocess
import tempfile
import threading
import time
import uuid
from pathlib import Path

from . import config, modifs, pieces
from .visuels import Visuels, decode

NO_WINDOW = 0x08000000
QWEN_DIR = Path.home() / ".claude-qwen"
PREFS = QWEN_DIR / "lanceur.json"
NOMS_OUTILS = {"Bash": "Commande", "Read": "Lecture", "Write": "Écriture", "Edit": "Modification", "MultiEdit": "Modification",
               "mcp__fichiers__lire": "Lecture de fichier", "mcp__codemode__mini_agents": "Mini-agents CPU",
               "mcp__codemode__audit": "Contrôle visuel", "mcp__codemode__capture": "Capture de page", "mcp__codemode__search": "Code Mode · Recherche", "mcp__codemode__execute": "Code Mode · JavaScript",
               "Grep": "Recherche", "Glob": "Fichiers", "WebFetch": "Page web", "WebSearch": "Recherche web",
               "TodoWrite": "Tâches", "Task": "Sous-agent", "Agent": "Sous-agent", "NotebookEdit": "Carnet"}


def dossier_projet(d):
    return QWEN_DIR / "projects" / re.sub(r"[^A-Za-z0-9]", "-", d)


def resume_outil(nom, entree):
    e = entree if isinstance(entree, dict) else {}
    for k in ("command", "file_path", "notebook_path", "pattern", "path", "url", "query", "code", "mission", "description", "prompt"):
        if e.get(k):
            s = str(e[k]).strip().splitlines()[0] if str(e[k]).strip() else ""
            return s[:160] + ("…" if len(s) > 160 else "")
    if nom == "TodoWrite":
        return f"{len(e.get('todos') or [])} tâches"
    s = json.dumps(e, ensure_ascii=False)
    return s[:160] + ("…" if len(s) > 160 else "")


def texte_resultat(c):
    if isinstance(c, str):
        s = c
    elif isinstance(c, list):
        s = "\n".join(str(x.get("text", "")) for x in c if isinstance(x, dict) and x.get("type") == "text")
    else:
        s = ""
    return s[:1500] + ("\n…" if len(s) > 1500 else "")


def lire_titre(f):
    """Debut du premier message (le titre automatique du hub, « Qwen 12/12 19:04 », ne dit rien), sinon titre donne."""
    titre = None
    try:
        with open(f, encoding="utf-8", errors="replace") as fh:
            for i, l in enumerate(fh):
                if i > 60:
                    break
                if '"custom-title"' in l:
                    titre = json.loads(l).get("customTitle") or titre
                    if titre and not re.match(r"^Qwen \d\d/\d\d \d\d:\d\d$", titre):
                        return titre
                if '"type":"user"' in l:
                    o = json.loads(l)
                    if o.get("isMeta"):
                        continue
                    c = (o.get("message") or {}).get("content")
                    if isinstance(c, list):
                        c = " ".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text" and not x.get("text", "").startswith("<hub-"))
                    c = re.sub(r"\s+", " ", str(c or "")).strip()
                    if c and not c.startswith("<"):
                        return c[:80] + ("…" if len(c) > 80 else "")
    except Exception:
        pass
    return titre or "(sans titre)"


def recent_dirs():
    try:
        dossiers = json.loads(PREFS.read_text(encoding="utf-8-sig")).get("dossiers") or []
    except Exception:
        dossiers = []
    if isinstance(dossiers, str):
        dossiers = [dossiers]
    return [d for d in dossiers if isinstance(d, str) and d]


def project_info(d, limit):
    files = []
    for f in dossier_projet(d).glob("*.jsonl"):
        try:
            stat = f.stat()
            if stat.st_size > 400:
                files.append((stat.st_mtime, f))
        except OSError:
            continue
    return {"dossier": d, "nom": Path(d).name or d, "total": len(files),
            "convs": [{"id": f.stem, "titre": lire_titre(f), "quand": t}
                      for t, f in sorted(files, reverse=True)[:limit]]}


def lignes_depuis_la_fin(f, bloc=1024 * 1024):
    """Lignes (octets) de la derniere a la premiere, sans charger le fichier : une discussion peut depasser 60 Mo."""
    with open(f, "rb") as fh:
        pos, reste = fh.seek(0, os.SEEK_END), b""
        while pos:
            n = min(bloc, pos)
            pos -= n
            fh.seek(pos)
            morceaux = (fh.read(n) + reste).split(b"\n")
            reste = morceaux.pop(0)
            if not morceaux:
                bloc *= 2           # ligne plus longue que le bloc (image) : ne pas la recopier a chaque tour
            yield from reversed(morceaux)
        yield reste


def elements_ligne(l):
    """Elements a afficher pour une ligne d'historique de Claude Code (souvent aucun)."""
    if b'"compact_boundary"' in l:
        return [("note", "— conversation compactée : Qwen garde un résumé de ce qui précède —")]
    if b'"type":"user"' not in l and b'"type":"assistant"' not in l:
        return []
    try:
        o = json.loads(l.decode("utf-8", "replace"))
    except ValueError:
        return []
    if o.get("isMeta") or o.get("isSidechain") or o.get("isCompactSummary"):
        return []
    c = (o.get("message") or {}).get("content")
    if o["type"] == "user":
        if isinstance(c, str):
            return [("user", c, 0, None)] if c.strip() and not c.lstrip().startswith("<") else []
        c = c or []
        t = "\n".join(x.get("text", "") for x in c if x.get("type") == "text" and not str(x.get("text", "")).lstrip().startswith("<"))
        t = "\n".join([f"📎 {f}" for x in c if x.get("type") == "text" and str(x.get("text", "")).startswith("<hub-files>") for f in pieces.noms(x["text"])] + ([t] if t.strip() else []))
        n = sum(1 for x in c if x.get("type") == "image")
        return ([("user", t, n, c)] if t.strip() or n else []) + [
            ("result", x.get("tool_use_id"), texte_resultat(x.get("content")), bool(x.get("is_error")), x.get("content"))
            for x in c if x.get("type") == "tool_result"]
    el = []
    for x in c or []:
        if x.get("type") == "text" and str(x.get("text", "")).strip():
            el.append(("text", x["text"]))
        elif x.get("type") == "image":
            el.append(("image", [x]))
        elif x.get("type") == "tool_use":
            el.append(("tool", x.get("id"), x.get("name"), x.get("input")))
    return el


def lire_historique(f, limite=120):
    """Les derniers elements d'une conversation, dans l'ordre. Lecture arretee des qu'il y en a assez."""
    groupes, n = [], 0
    if f.exists():
        for l in lignes_depuis_la_fin(f):
            el = elements_ligne(l)
            if el:
                groupes.append(el)
                n += len(el)
                if n >= limite:
                    break
    return [e for el in reversed(groupes) for e in el][-limite:]


def projets():
    return [project_info(d, 20) for d in recent_dirs()[:8]]


def usage_entree(usage):
    """Comptes Anthropic, pour un appel ou un tour agrégé par Claude Code."""
    if not usage or usage.get("input_tokens") is None:
        return None
    lus = int(usage["input_tokens"]) + int(usage.get("cache_creation_input_tokens") or 0)
    repris = usage.get("cache_read_input_tokens")
    return lus, int(repris) if repris is not None else None


class Conversation:
    def __init__(self, log):
        self.log = log
        self.lock = threading.Lock()
        self.v = 0
        self.fin_reponse = 0
        self.items = []
        self.visuels = Visuels()
        self.project_model = ""
        self.proc = None
        self.prep = None
        self.etat = "arrete"          # arrete | preparation | pret | erreur
        self.occupe = False
        self.en_file = 0
        self.attente = []             # messages envoyes avant que Claude Code soit pret
        self.dossier = ""
        self.distant = False          # menee depuis le telephone : chaque commande est demandee
        self.session_id = ""
        self.titre = ""
        self.outils = {}              # id outil -> item
        self.blocs = {}               # index de bloc -> item (message en cours)
        self.vision = self.tools = self.code_mode = None
        self.fichiers = False         # Qwen a l'outil de lecture des fichiers
        self.project_memory = ""
        self.memoire = None
        self.entree_appel = None
        self.vitesse = None
        self.modifs = None            # suivi des fichiers modifies (modifs.py)
        self.images_modifs = Visuels()
        self.suite = []               # messages en file, pour nommer les versions suivantes
        self.gen = 0                  # change a chaque ouverture : les fils d'une ancienne conversation s'arretent

    # ---------- elements affiches ----------
    def _add(self, kind, **kw):
        self.v += 1
        it = {"id": self.v, "v": self.v, "kind": kind, **kw}
        self.items.append(it)
        if len(self.items) > 400:
            del self.items[:len(self.items) - 400]
        return it

    def _touch(self, it, **kw):
        self.v += 1
        it.update(kw)
        it["v"] = self.v

    def _meta(self):
        self.v += 1

    def state(self, since=0):
        with self.lock:
            return {"v": self.v, "etat": self.etat, "occupe": self.occupe, "dossier": self.dossier, "nom": Path(self.dossier).name if self.dossier else "",
                    "vision": self.vision, "tools": self.tools, "codeMode": self.code_mode,
                    "titre": self.titre, "session": self.session_id, "memoire": self.memoire, "vitesse": self.vitesse,
                    "modifs": len(self.modifs.tours) if self.modifs else 0,
                    "first": self.items[0]["id"] if self.items else 0,
                    "items": [public(it) for it in self.items if it["v"] > since]}

    def resume(self):
        """L'essentiel pour les autres pages : Qwen travaille, attend un accord ou a fini."""
        with self.lock:
            return {"etat": self.etat, "occupe": self.occupe, "nom": Path(self.dossier).name if self.dossier else "", "fin": self.fin_reponse,
                    "accords": sum(1 for it in self.items if it["kind"] == "perm" and not it.get("answered"))}

    # ---------- historique d'une conversation reprise ----------
    def _historique(self, sid):
        f = dossier_projet(self.dossier) / f"{sid}.jsonl"
        if f.exists():
            self._reprendre(lire_historique(f))

    def _reprendre(self, el):
        for e in el:
            if e[0] == "user":
                self._add("user", text=e[1], images=e[2], media=self.visuels.add(e[3]))
            elif e[0] == "image":
                self._add("image", media=self.visuels.add(e[1]))
            elif e[0] == "text":
                self._add("text", text=e[1], done=True)
            elif e[0] == "note":
                self._add("note", text=e[1])
            elif e[0] == "modifs":
                self._add("modifs", **modifs.carte(self.modifs.tours[e[1]], e[1]))
            elif e[0] == "tool":
                self.outils[e[1]] = self._add("tool", name=NOMS_OUTILS.get(e[2], e[2]), resume=resume_outil(e[2], e[3]), result=None, error=False)
            elif e[0] == "result" and e[1] in self.outils:
                self._touch(self.outils[e[1]], result=e[2], error=e[3], media=self.visuels.add(e[4]))
        self._add("note", text="— reprise de la conversation —")

    # ---------- ouverture / fermeture ----------
    def open(self, dossier, sid=None, distant=False):
        """distant : menee depuis le telephone, chaque commande est demandee (qwen-claude.ps1 -Distant)."""
        if not dossier or not Path(dossier).is_dir():
            raise ValueError("dossier du projet introuvable")
        self.close()
        # Lu avant de prendre le verrou : l'etat demande chaque seconde par les ecrans ne doit pas attendre le disque.
        f = dossier_projet(dossier) / f"{sid}.jsonl" if sid else None
        titre = lire_titre(f) if f else "Nouvelle conversation"
        passe = lire_historique(f) if f and f.exists() else None
        suivi = modifs.Suivi(dossier, sid, self.log)
        if passe is not None:
            passe = modifs.placer(passe, suivi.tours)
        with self.lock:
            self.gen += 1
            gen = self.gen
            self.distant = bool(distant)
            self.fin_reponse = 0
            self.items, self.outils, self.blocs, self.attente = [], {}, {}, []
            self.dossier, self.session_id, self.occupe, self.en_file = dossier, sid or "", False, 0
            self.vision = self.tools = self.code_mode = None
            self.fichiers = False
            self.project_memory = ""
            self.project_model = ""
            self.memoire = self.vitesse = None
            self.entree_appel = None
            self.titre = titre
            self.modifs, self.suite = suivi, []
            if passe is not None:
                self._reprendre(passe)
            self.etat = "preparation"
            self._meta()
        threading.Thread(target=self._preparer, args=(gen,), daemon=True).start()
        self.log(f"Conversation Qwen ouverte depuis le Labo : {Path(dossier).name}")

    def close(self):
        p, self.proc = self.proc, None
        if self.prep and self.prep.poll() is None:
            try:
                self.prep.kill()
            except Exception:
                pass
        if p and p.poll() is None:
            try:
                p.stdin.close()
                p.wait(1.5)
            except Exception:
                subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], capture_output=True, creationflags=NO_WINDOW)
        with self.lock:
            self.gen += 1
            self.fin_reponse = 0
            self.visuels, self.images_modifs = Visuels(), Visuels()
            if self.modifs:
                self.modifs.fermer(self.session_id)
                self.modifs = None
            if self.etat != "arrete":
                self.etat, self.occupe = "arrete", False
                self._meta()

    def _preparer(self, gen):
        fic = Path(tempfile.gettempdir()) / f"labo-prep-{uuid.uuid4().hex}.json"
        a = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(config.HUB_SCRIPT), "-Action", "Preparer",
             "-Dossier", self.dossier, "-Sortie", str(fic)] + (["-Session", "pick", "-SessionId", self.session_id] if self.session_id else ["-Session", "new"]) + (["-Distant"] if self.distant else [])
        try:
            self.prep = subprocess.Popen(a, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=NO_WINDOW)
            self.prep.wait(600)
            if gen != self.gen:
                return
            if not fic.exists():
                raise RuntimeError("la préparation du hub n'a rien donné (serveur Qwen ?)")
            d = json.loads(fic.read_text(encoding="utf-8-sig"))
            fic.unlink(missing_ok=True)
            env = {k: v for k, v in os.environ.items() if not re.match(r"^(CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|ANTHROPIC_)", k)}
            env.update({k: str(v) for k, v in (d.get("env") or {}).items()})
            args = [d["exe"], *[str(x) for x in (d.get("args") or [])], "-p", "--input-format", "stream-json", "--output-format", "stream-json",
                    "--verbose", "--include-partial-messages", "--permission-prompt-tool", "stdio"]
            p = subprocess.Popen(args, cwd=d.get("dossier") or self.dossier, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, creationflags=NO_WINDOW, encoding="utf-8", errors="replace", bufsize=1)
            with self.lock:
                if gen != self.gen:
                    p.kill()
                    return
                self.proc = p
                self.project_model = d.get("modele") or ""
                self.vision, self.tools = d.get("vision"), d.get("tools")
                self.code_mode = d.get("codeMode", False)
                self.fichiers = bool(d.get("fichiers"))
                self.etat = "pret"
                self._meta()
                attente, self.attente = self.attente, []
            threading.Thread(target=self._lire, args=(p, gen), daemon=True).start()
            threading.Thread(target=self._lire_err, args=(p,), daemon=True).start()
            for m in attente:
                m = self._avec_memoire(m)
                self._ecrire({"type": "user", "message": {"role": "user", "content": m}})
            with self.lock:
                self.en_file = max(0, len(attente) - 1)
        except Exception as e:
            with self.lock:
                if gen == self.gen:
                    self.etat = "erreur"
                    self._add("error", text=f"Impossible de lancer Claude Code : {e}")

    def _lire_err(self, p):
        self.stderr = []
        for l in p.stderr:
            self.stderr = (self.stderr + [l.rstrip()])[-20:]

    def _ecrire(self, o):
        p = self.proc
        if not p or p.poll() is not None:
            return False
        try:
            p.stdin.write(json.dumps(o, ensure_ascii=False) + "\n")
            p.stdin.flush()
            return True
        except Exception:
            return False

    # ---------- actions du telephone ----------
    def _avec_memoire(self, contenu):
        from . import suivi
        current = suivi.context(suivi.key(self.dossier), self.project_model) if self.dossier else ""
        block = suivi.memory_block(current, self.project_memory)
        if block:
            if isinstance(contenu, str):
                contenu = [{"type": "text", "text": contenu}]
            contenu.append({"type": "text", "text": block})
            self.project_memory = current
        return contenu

    def _passer_distant(self):
        """Message du telephone dans une discussion ouverte sur le PC, avec les droits du PC : elle est rouverte, chaque commande demandee."""
        if self.distant or self.etat not in ("preparation", "pret"):
            return
        if self.occupe:
            raise RuntimeError("Qwen travaille encore pour le PC. Attends la fin de sa réponse.")
        if not self.session_id:
            self.open(self.dossier, distant=True)
            return
        f = dossier_projet(self.dossier) / f"{self.session_id}.jsonl"
        self.open(self.dossier, self.session_id if f.exists() else None, distant=True)

    def send(self, text, images=None, files=None, distant=False):
        text = (text or "").strip()
        images = [i for i in (images or []) if i.get("data")][:6]
        fichiers = pieces.chemins(files or [])
        if not text and not images and not fichiers:
            raise ValueError("message vide")
        if self.etat in ("arrete", "erreur"):
            raise RuntimeError("aucune conversation ouverte")
        if distant:
            self._passer_distant()
            limite = time.time() + 90            # photos et fichiers : Qwen doit etre pret pour dire s'il sait les lire
            while (images or fichiers) and self.etat == "preparation" and time.time() < limite:
                time.sleep(0.1)
        if images and (self.etat != "pret" or not self.vision):
            raise ValueError("Attendez un modèle prêt avec Vision activée pour envoyer vos photos")
        if fichiers and self.etat != "pret":
            raise ValueError("Attends que Qwen soit prêt pour envoyer tes fichiers")
        if images:
            if any(not decode(i) for i in images):
                raise ValueError("Image illisible ou trop volumineuse (6 Mo maximum par image)")
            contenu = [{"type": "image", "source": {"type": "base64", "media_type": i.get("media_type") or "image/jpeg", "data": i["data"]}} for i in images]
            contenu.append({"type": "text", "text": text or "Voici une image."})
        else:
            contenu = text
        montre = text
        if fichiers:
            if isinstance(contenu, str):
                contenu = [{"type": "text", "text": text or "Voici des fichiers."}]
            contenu.append({"type": "text", "text": pieces.bloc(fichiers, self.fichiers)})
            montre = "\n".join([f"📎 {f.name}" for f in fichiers] + ([text] if text else []))
        note = self.modifs.note() if self.modifs else ""
        if note:
            contenu = ([{"type": "text", "text": contenu}] if isinstance(contenu, str) else contenu) + [{"type": "text", "text": note}]
        with self.lock:
            if self.proc or self.etat != "preparation":
                contenu = self._avec_memoire(contenu)
            self._add("user", text=montre, images=len(images), media=self.visuels.add(contenu))
            if self.titre == "Nouvelle conversation":
                t = text or (fichiers[0].name if fichiers else "Image")
                self.titre = t[:67] + ("…" if len(t) > 70 else "")
            if self.modifs:
                if self.occupe:
                    self.suite.append(montre)
                else:
                    self.modifs.debut(montre)
            if self.proc:
                if self.occupe:
                    self.en_file += 1
                self.occupe = True
                self._meta()
            else:
                self.attente.append(contenu)
                self.occupe = True
                self._meta()
                return
        self._ecrire({"type": "user", "message": {"role": "user", "content": contenu}})

    def interrupt(self):
        self._ecrire({"type": "control_request", "request_id": str(uuid.uuid4()), "request": {"subtype": "interrupt"}})

    def permission(self, item_id, rep):
        with self.lock:
            it = next((x for x in self.items if x["id"] == item_id and x["kind"] == "perm"), None)
            if not it or it.get("answered"):
                raise ValueError("demande déjà traitée")
            self._touch(it, answered=rep)
            r = it["_req"]
        if rep == "non":
            resp = {"behavior": "deny", "message": "L'utilisateur a refusé cette action."}
        else:
            resp = {"behavior": "allow", "updatedInput": r["request"].get("input")}
            if rep == "toujours":
                resp["updatedPermissions"] = r["request"].get("permission_suggestions") or []
        self._ecrire({"type": "control_response", "response": {"subtype": "success", "request_id": r["request_id"], "response": resp}})

    # ---------- fichiers modifies ----------
    def _fin_tour(self):
        """Reponse finie : la carte prend sa place tout de suite, vide, et se remplit quand la comparaison est prete."""
        if not self.modifs or not self.modifs.tour:
            return
        gen, it = self.gen, self._add("modifs", nb=0)

        def montrer(**kw):
            with self.lock:
                if gen == self.gen:
                    self._touch(it, **kw)
        self.modifs.fin(self.session_id, montrer)

    def _tests_a_accepter(self):
        """Tests du projet non lances, faute d'accord (verif-tests.ps1) : il se donne dans le Hub, jamais d'ici."""
        f = Path(tempfile.gettempdir()) / "qwen-verif-tests" / f"{re.sub(r'[^0-9A-Za-z_-]', '', self.session_id or '-')}.demande.json"
        try:
            commande = json.loads(f.read_text(encoding="utf-8-sig"))["commande"]
            f.unlink()
        except (OSError, ValueError, KeyError):
            return
        self._add("note", text=f"Tests du projet non lancés : « {commande[:200]} » attend ton accord. Ouvre ce projet dans le Hub, sur le PC, pour l'accepter.")

    def _apercu(self, it, nom, entree):
        """Demande d'accord sur un fichier : ses changements, en vert et rouge, arrivent dès qu'ils sont calculés."""
        gen = self.gen

        def montrer(p):
            with self.lock:
                if gen == self.gen:
                    self._touch(it, apercu=p)
        if self.modifs and self.modifs.proposer(nom, entree, montrer):
            it["apercu"] = {"attente": True}

    def _suivi(self):
        m = self.modifs
        if not m:
            raise RuntimeError("aucune conversation ouverte")
        return m

    def modifs_version(self, i):
        return self._suivi().version(i)

    def modifs_fichier(self, i, chemin):
        """Contenu d'un fichier dans une version. Les images passent par /api/conv/image, comme celles du fil."""
        v = self._suivi().voir(i, chemin)
        r = {"genre": v["Genre"], "message": v["Message"] or "", "extrait": v["Extrait"], "avant": v["TexteAvant"], "apres": v["TexteApres"],
             "lignes": modifs.en_lignes(v["Lignes"])}
        if v["Genre"] == "image":
            for cle, f in (("imageAvant", v["ImageAvant"]), ("imageApres", v["ImageApres"])):
                bloc = {"type": "image", "data": base64.b64encode(Path(f).read_bytes()).decode()} if f else None
                with self.lock:
                    r[cle] = (self.images_modifs.add([bloc]) or [None])[0] if bloc else None
                if bloc and not r[cle]:
                    r["message"] = "Cette image ne peut pas être affichée ici. Ouvre-la sur le PC."
        return r

    def modifs_page(self, i, chemin):
        return {"html": self._suivi().page(i, chemin)}

    def modifs_annuler(self, i, chemin, retablir):
        m = self._suivi()
        if self.occupe:
            raise ValueError("Qwen travaille encore : attends la fin de sa réponse.")
        m.annuler(i, chemin, retablir)
        nom = Path(chemin).name
        with self.lock:
            self._add("note", text=f"↪ « {nom} » : changements rétablis." if retablir else f"↩ « {nom} » remis comme avant.")
        return {"remis": not retablir}

    # ---------- flux de Claude Code ----------
    def _lire(self, p, gen):
        for l in p.stdout:
            if gen != self.gen:
                return
            try:
                o = json.loads(l)
            except Exception:
                continue
            with self.lock:
                try:
                    self._evenement(o)
                except Exception as e:
                    self._add("error", text=f"Événement illisible : {e}")
        with self.lock:
            if gen == self.gen:
                self.etat, self.occupe = "erreur", False
                err = " ".join(getattr(self, "stderr", [])[-3:])
                self._fin_tour()
                self._add("error", text="Claude Code s'est arrêté." + (f" {err}" if err else ""))
                self.proc = None

    def _evenement(self, o):
        if o.get("parent_tool_use_id"):
            return
        t = o.get("type")
        if t == "system":
            st = o.get("subtype")
            if st == "init" and o.get("session_id"):
                self.session_id = o["session_id"]
                self._meta()
            elif st == "compact_boundary":
                self.project_memory = ""
                self._add("note", text="— conversation compactée : Qwen garde un résumé de ce qui précède —")
        elif t == "stream_event":
            ev = o.get("event") or {}
            et = ev.get("type")
            if et == "message_start":
                self.blocs = {}
                if self.modifs:
                    self.modifs.debut(None)     # sans effet pendant une reponse ; sinon Qwen reprend seul
                entree = usage_entree((ev.get("message") or {}).get("usage"))
                self.entree_appel = entree[0] + (entree[1] or 0) if entree is not None else None
                self.memoire = self.entree_appel
                self._meta()
            elif et == "content_block_start":
                cb = ev.get("content_block") or {}
                if cb.get("type") == "text":
                    self.blocs[ev.get("index")] = self._add("text", text="", done=False)
                elif cb.get("type") == "thinking":
                    self.blocs[ev.get("index")] = self._add("thinking", text="", done=False)
                elif cb.get("type") == "tool_use" and cb.get("id") not in self.outils:
                    self.outils[cb["id"]] = self._add("tool", name=NOMS_OUTILS.get(cb.get("name"), cb.get("name")), resume="…", result=None, error=False)
            elif et == "content_block_delta":
                b = self.blocs.get(ev.get("index"))
                d = ev.get("delta") or {}
                if b and d.get("type") == "text_delta":
                    self._touch(b, text=b["text"] + d.get("text", ""))
                elif b and d.get("type") == "thinking_delta":
                    self._touch(b, text=b["text"] + d.get("thinking", ""))
            elif et == "content_block_stop":
                b = self.blocs.get(ev.get("index"))
                if b:
                    self._touch(b, done=True)
            elif et == "message_delta":
                tm = ev.get("timings") or {}
                sortie = (ev.get("usage") or {}).get("output_tokens")
                if tm.get("predicted_per_second"):
                    self.vitesse = round(float(tm["predicted_per_second"]), 1)
                    self._meta()
                if self.entree_appel is not None and sortie is not None:
                    self.memoire = self.entree_appel + int(sortie)
                    self._meta()
        elif t == "assistant":
            for x in (o.get("message") or {}).get("content") or []:
                if x.get("type") == "image":
                    self._add("image", media=self.visuels.add([x]))
                elif x.get("type") == "tool_use":
                    nom = NOMS_OUTILS.get(x.get("name"), x.get("name"))
                    if x.get("id") in self.outils:
                        self._touch(self.outils[x["id"]], name=nom, resume=resume_outil(x.get("name"), x.get("input")))
                    else:
                        self.outils[x["id"]] = self._add("tool", name=nom, resume=resume_outil(x.get("name"), x.get("input")), result=None, error=False)
                    self.outils[x["id"]]["_debut"] = time.time()
                    if x.get("name") in modifs.ECRITURES:
                        self.outils[x["id"]]["_ecrit"] = (x.get("input") or {}).get("file_path") or (x.get("input") or {}).get("notebook_path")
        elif t == "user":
            for x in (o.get("message") or {}).get("content") or []:
                if isinstance(x, dict) and x.get("type") == "tool_result" and x.get("tool_use_id") in self.outils:
                    self._touch(self.outils[x["tool_use_id"]], duree=round(time.time() - self.outils[x["tool_use_id"]].get("_debut", time.time()), 1), result=texte_resultat(x.get("content")), error=bool(x.get("is_error")), media=self.visuels.add(x.get("content")))
                    if self.modifs and not x.get("is_error"):
                        self.modifs.ecrit(self.outils[x["tool_use_id"]].get("_ecrit"))
        elif t == "control_request":
            r = o.get("request") or {}
            if r.get("subtype") == "can_use_tool":
                nom = r.get("tool_name") or "?"
                it = self._add("perm", tool=NOMS_OUTILS.get(nom, nom), resume=resume_outil(nom, r.get("input")), answered=None, _req=o)
                self._apercu(it, nom, r.get("input"))
            else:
                threading.Thread(target=self._ecrire, args=({"type": "control_response", "response": {"subtype": "error", "request_id": o.get("request_id"), "error": "non pris en charge"}},), daemon=True).start()
        elif t == "result":
            for b in self.blocs.values():
                if not b.get("done"):
                    self._touch(b, done=True)
            for it in self.items:
                if it["kind"] == "perm" and not it.get("answered"):
                    self._touch(it, answered="expiré")
            self._fin_tour()
            if self.en_file > 0:
                self.en_file -= 1
                if self.modifs:
                    self.modifs.debut(self.suite.pop(0) if self.suite else None)
            else:
                self.occupe = False
            if o.get("subtype") != "success" or o.get("is_error"):
                msg = o.get("result") or " ".join(o.get("errors") or []) or o.get("subtype")
                self._add("note" if "interrupt" in str(msg).lower() else "error", text=f"Claude Code : {msg}")
            else:
                s = float(o.get("duration_ms") or 0) / 1000
                dur = f"{int(s // 60)} min {int(s % 60):02d} s" if s >= 60 else f"{s:.0f} s"
                note = f"terminé en {dur}" + (f"  ·  {o['num_turns']} étapes" if (o.get("num_turns") or 0) > 1 else "")
                entree = usage_entree(o.get("usage"))
                if entree is not None:
                    lus, repris = entree
                    if repris is not None and lus + repris > 0:
                        cache = f"{repris:,}".replace(",", "\u202f")
                        nouveaux = f"{lus:,}".replace(",", "\u202f")
                        note += f"  ·  Cache : {cache} jetons repris, {nouveaux} lus"
                self._add("note", text=note)
                self._tests_a_accepter()
                if not self.occupe:
                    self.fin_reponse = self.v


class Flux:
    """Ce qu'un écran suit en continu : l'état complet au départ, puis, pour un texte qui s'écrit, seulement sa suite."""

    def __init__(self, chat, v=0):
        self.chat, self.v = chat, v
        self.ecrits = {}            # id -> nombre de caractères déjà envoyés

    def suivant(self):
        if self.chat.v == self.v:
            return None
        d = self.chat.state(self.v)
        if d["v"] == self.v:
            return None
        self.v = d["v"]
        for it in d["items"]:
            if it["kind"] not in ("text", "thinking"):
                continue
            texte, deja = it["text"], self.ecrits.get(it["id"])
            self.ecrits[it["id"]] = len(texte)
            if deja:
                del it["text"]
                # « total » : l'écran vérifie qu'il ne lui manque rien (longueur comptée comme en JavaScript)
                it["suite"], it["total"] = texte[deja:], len(texte.encode("utf-16-le", "surrogatepass")) // 2
        return d


def public(it):
    return {k: v for k, v in it.items() if not k.startswith("_")}
