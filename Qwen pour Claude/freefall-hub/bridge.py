"""One local request over anonymous pipes. A plan lives for one confirmation only."""
import sys
if __name__ == "__main__":
    # Yield to the local model even during Python's heavier imports.
    import ctypes
    ctypes.windll.kernel32.SetPriorityClass(ctypes.c_void_p(-1), 0x4000)  # BELOW_NORMAL_PRIORITY_CLASS
import base64
import json
import os
from pathlib import Path
import re
import time
import unicodedata

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ff_errors import Refused

HUB = {"agents": "Agents", "projects": "Projets", "suivi": "Suivi", "labo": "Labo",
       "serveur": "Serveur Qwen", "claude": "Discussions", "outils": "Réglages", "fichiers": "Modèles et disque"}
WIN = Path(os.environ["SystemRoot"])
LAUNCH = {
    "notes": ("Bloc-notes", WIN / "System32/notepad.exe"),
    "chrome": ("Chrome", Path(os.environ["ProgramFiles"]) / "Google/Chrome/Application/chrome.exe"),
    "edge": ("Edge", Path(os.environ.get("ProgramFiles(x86)", os.environ["ProgramFiles"])) / "Microsoft/Edge/Application/msedge.exe"),
    "firefox": ("Firefox", Path(os.environ["ProgramFiles"]) / "Mozilla Firefox/firefox.exe"),
    "calc": ("Calculatrice", WIN / "System32/calc.exe"),
    "files": ("Explorateur", WIN / "explorer.exe"),
    "vscode": ("VS Code", Path(os.environ["LOCALAPPDATA"]) / "Programs/Microsoft VS Code/Code.exe"),
}
MEDIA = {"louder": ("Monter le volume", 10), "quieter": ("Baisser le volume", 9),
         "mute": ("Couper ou rétablir le son", 8), "pause": ("Lecture ou pause du média", 14),
         "next": ("Piste suivante", 11), "previous": ("Piste précédente", 12)}
WINDOW = {"minimize": "Réduire la fenêtre", "maximize": "Agrandir la fenêtre",
          "restore": "Restaurer la fenêtre", "focus": "Mettre au premier plan"}
KEYS = {"down": ("Descendre d’une page", "pagedown"), "up": ("Monter d’une page", "pageup"),
        "top": ("Aller au début", "ctrl+home"), "bottom": ("Aller à la fin", "ctrl+end"),
        "find": ("Ouvrir la recherche", "ctrl+f"), "tab": ("Onglet suivant", "ctrl+tab"),
        "backtab": ("Onglet précédent", "ctrl+shift+tab")}
ALIASES = {
    "notes": "bloc notes|bloc note|blocnotes|notepad|un bloc notes",
    "chrome": "chrome|google chrome", "edge": "edge|microsoft edge", "firefox": "firefox|mozilla firefox",
    "calc": "calculatrice|calculette", "files": "explorateur|explorateur de fichiers|explorer",
    "vscode": "vs code|visual studio code|vscode", "agents": "agents|mini agents|tableau de bord des agents",
    "projects": "projets|mes projets", "suivi": "suivi|suivis|points a suivre", "serveur": "serveur|serveur qwen",
    "claude": "discussions|conversations", "outils": "reglages|parametres", "labo": "labo|labo llm",
    "fichiers": "modeles|modeles et disque", "louder": "monte le son|augmente le son|monte le volume|augmente le volume",
    "quieter": "baisse le son|baisse le volume|diminue le son", "mute": "coupe le son|remets le son|muet",
    "pause": "pause|lecture|mets en pause|lecture pause|reprends la lecture", "next": "piste suivante|musique suivante",
    "previous": "piste precedente", "minimize": "reduis|minimise|reduire", "maximize": "agrandis|maximise|agrandir",
    "restore": "restaure|restaurer", "focus": "premier plan|mets au premier plan|active",
    "down": "descends|descend|descends d une page|page suivante|defile vers le bas",
    "up": "monte|remonte|monte d une page|page precedente|defile vers le haut",
    "top": "tout en haut|debut|va au debut", "bottom": "tout en bas|fin|va a la fin",
    "find": "recherche|rechercher|cherche", "tab": "onglet suivant", "backtab": "onglet precedent",
}

def normalize(s):
    s = unicodedata.normalize("NFD", s.lower())
    return re.sub("[^a-z0-9]+", " ", "".join(c for c in s if not unicodedata.combining(c))).strip()

def direct(text):
    s = normalize(text)
    for k, labels in ALIASES.items():
        name = s
        if k in HUB or k in LAUNCH or k == "find":
            name = re.sub(r"^(?:(?:ouvre|ouvrir|lance|demarre|affiche|va dans|va sur|montre moi) )?(?:(?:l|le|la|les) )?", "", s)
        if k in WINDOW:
            name = re.sub(r" (?:la |cette )?fenetre$", "", s)
        if name in labels.split("|"):
            return k
    return None

APP_NAMES = {"bloc notes": "Bloc-notes", "bloc note": "Bloc-notes", "notepad": "Bloc-notes",
             "explorateur": "Explorateur", "chrome": "Chrome", "google chrome": "Chrome",
             "edge": "Edge", "microsoft edge": "Edge", "firefox": "Firefox", "brave": "Brave",
             "vs code": "VS Code", "visual studio code": "VS Code", "godot": "Godot",
             "blender": "Blender", "calculatrice": "Calculatrice"}

def named_target(text, target):
    """Only resolve names from the user's words, never from a model response."""
    match = re.fullmatch(r"(.+?) (?:(?:dans|sur|de) )?(?:(?:le|la|l) )?(" +
                         "|".join(APP_NAMES) + ")", normalize(text))
    if not match:
        return None, target
    key = direct(match[1])
    if key not in KEYS and key not in WINDOW:
        return None, target
    app = APP_NAMES[match[2]]
    if target:
        if target["app"] != app:
            raise Refused("La fenêtre choisie ne correspond pas à la commande. Vérifie la sélection.")
        return key, target
    import desktop
    candidates = [w for w in desktop.windows() if w["app"] == app]
    if not candidates:
        raise Refused("Aucune fenêtre compatible ouverte pour " + app + ".")
    if len(candidates) != 1:
        raise Refused("Plusieurs fenêtres pour " + app + ". Sélectionne celle à piloter.")
    return key, candidates[0]

def request(route, data=None):
    import http.client
    conn = http.client.HTTPConnection("127.0.0.1", 8080, timeout=9 if data else 1)
    try:
        conn.request("POST" if data else "GET", route, json.dumps(data) if data else None,
                     {"Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200:
            raise Refused("Qwen local indisponible. Les commandes directes restent accessibles.")
        return json.loads(response.read(131072))
    except http.client.HTTPException as error:
        raise Refused("Réponse locale incomplète. Réessaie.") from error
    finally:
        conn.close()

def classify(text):
    slots = request("/slots")
    if not isinstance(slots, list) or not slots or any(not isinstance(s, dict) or s.get("is_processing") is not False for s in slots):
        raise Refused("Qwen est occupé. Utilise une commande directe ou réessaie plus tard.")
    labels = {**{k: "Ouvrir " + v for k, v in HUB.items()}, **WINDOW,
              **{k: v[0] for k, v in {**KEYS, **LAUNCH, **MEDIA}.items()}, "none": "Autre"}
    schema = {"type": "object", "properties": {"action": {"type": "string", "enum": list(labels)}},
              "required": ["action"], "additionalProperties": False}
    prompt = ("Choisis une seule action correspondant exactement à la demande. Si ambiguë, multiple, "
              "interdite ou absente, choisis none. Réponds en JSON avec la clé action. " + json.dumps(labels, ensure_ascii=False))
    result = request("/v1/chat/completions", {"model": "claude-sonnet-4-5", "temperature": 0, "max_tokens": 32,
        "chat_template_kwargs": {"enable_thinking": False}, "messages": [{"role": "system", "content": prompt},
        {"role": "user", "content": text}], "response_format": {"type": "json_object", "schema": schema}})
    answer = json.loads(result["choices"][0]["message"]["content"])
    if isinstance(answer, dict) and set(answer) == {"action"} and isinstance(answer["action"], str) and answer["action"] in labels:
        return answer["action"]
    return None

def command_catalogue():
    # Keep one action per normalized phrase. No user text or window titles in this table.
    table = {}
    prefixes = ("", "ouvre ", "ouvrir ", "lance ", "demarre ", "affiche ", "va dans ",
                "va sur ", "montre moi ", "peux tu ouvrir ", "je voudrais ouvrir ")
    for key, names in ALIASES.items():
        for name in names.split("|"):
            if key in LAUNCH or key in HUB or key == "find":
                for prefix in prefixes:
                    for article in ("", "le ", "la ", "les ", "l "):
                        table[prefix + article + name] = key
            elif key in WINDOW:
                for suffix in ("", " la fenetre", " cette fenetre"):
                    table[name + suffix] = key
            else:
                table[name] = key
    return table

def gpu_lookup(text):
    # The helper exits before confirmation, including the driver's GPU context.
    try:
        slots = request("/slots")
    except ConnectionRefusedError:
        # A stopped local Qwen server leaves the GPU available.
        slots = [{"is_processing": False}]
    if not isinstance(slots, list) or not slots or any(not isinstance(s, dict) or s.get("is_processing") is not False for s in slots):
        return None, "CPU · Qwen prioritaire"
    import subprocess
    table = command_catalogue()
    child = subprocess.run([sys.executable, "-I", "-S", "-B", str(Path(__file__).with_name("gpu_commands.py"))],
                           input=json.dumps([text, table]).encode("ascii"), capture_output=True,
                           timeout=5, check=True, creationflags=subprocess.CREATE_NO_WINDOW)
    gpu, key, distance = json.loads(child.stdout)
    if key not in ALIASES:
        return None, "GPU · sans correspondance"
    return key, ("Suggestion GPU" if distance else "GPU") + " · " + gpu

def plan(text, target, assist=False, gpu=False, fallback=None):
    if not isinstance(text, str) or not text.strip() or len(text) > 400 or not text.isprintable():
        raise Refused("Utilise une seule ligne de 1 à 400 caractères.")
    typed = re.fullmatch(r"(?:écris|ecris|écrire|dicte|tape|saisis)\s*[: ]\s*(.+)", text.strip(), re.I)
    key = "type" if typed else direct(text)
    source = "Commande directe"
    if not key:
        key, target = named_target(text, target)
    if fallback:
        source = "CPU · " + fallback
    normalized = normalize(text)
    if gpu and not typed and 0 < len(normalized) < 64 and not re.search(r"\b(?:ne|non|pas|jamais|sans|puis|annule|stop|sauf|ni)\b", normalized):
        try:
            import subprocess
            proposal, engine = gpu_lookup(normalized)
            if engine == "CPU · Qwen prioritaire":
                source = engine
            elif not key or proposal == key:
                key, source = proposal, engine
            else:
                source = "CPU · correspondance directe"
        except (OSError, ValueError, subprocess.SubprocessError, Refused):
            source = "CPU · GPU indisponible"
    if not key and assist and not fallback and source != "CPU · Qwen prioritaire":
        key = classify(text)
        source = "Proposition de Qwen"
    events = []
    detail = "Windows"
    if key in LAUNCH:
        title, path = LAUNCH[key]
        if not path.is_file():
            raise Refused("Cette application est introuvable sur ce PC.")
        title = "Ouvrir " + title
    elif key in HUB:
        title, detail = "Afficher " + HUB[key], "Hub IA"
    elif key in MEDIA:
        title = MEDIA[key][0]
    elif key in KEYS or key in WINDOW or (key == "type" and typed):
        if not target:
            raise Refused("Sélectionne la fenêtre à piloter dans la liste, puis prépare à nouveau la commande.")
        import desktop
        desktop.verify(target)
        exe = target["exe"]
        detail = target["app"] + "   ·   " + target["title"]
        if key in WINDOW:
            title = WINDOW[key]
        else:
            import asyncio
            from freefall.commands import Command, parse_line, quote
            from freefall.act.events import HeldState, plan_events
            from freefall.safety import SafetyGate
            if key == "type":
                if exe != "notepad.exe":
                    raise Refused("La saisie de texte est réservée au Bloc-notes.")
                value = typed[1]
                raw, title = "type " + quote(value), "Saisir « " + value + " » à la sélection actuelle"
            else:
                if exe not in desktop.BROWSERS and exe not in ("notepad.exe", "explorer.exe"):
                    raise Refused("Navigation disponible dans les navigateurs, l’Explorateur et le Bloc-notes.")
                title, shortcut = KEYS[key]
                raw = "press " + shortcut
                detail += "   ·   " + shortcut
            cmd = parse_line(raw)
            if not isinstance(cmd, Command) or (key == "type" and cmd.args.get("text") != value):
                raise Refused("Freefall ne peut pas reproduire cette commande fidèlement.")
            verdict = asyncio.run(SafetyGate(platform="windows").check(cmd))
            if verdict.action not in ("allow", "confirm"):
                raise Refused("Commande refusée par le filtre de sécurité de Freefall.")
            events = plan_events(cmd, None, HeldState())
    else:
        raise Refused("Commande non reconnue. Essaie un exemple ou demande une interprétation à Qwen.")
    return dict(title=title, detail=detail, source=source, refresh=key in LAUNCH), (key, target, events)

def execute(key, target, events):
    if key in HUB:
        return {"page": key}
    if key in LAUNCH:
        import subprocess
        subprocess.Popen([str(LAUNCH[key][1])], cwd=WIN, stdin=subprocess.DEVNULL,
                         creationflags=subprocess.NORMAL_PRIORITY_CLASS,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    elif key in MEDIA:
        import desktop
        desktop.media(MEDIA[key][1])
    elif key in WINDOW or key in KEYS or key == "type":
        import desktop
        desktop.control(target, key, events)
    else:
        raise Refused("Commande non autorisée.")
    return {}

def emit(**data):
    print(json.dumps(data, ensure_ascii=True), flush=True)

def main():
    data = json.loads(base64.b64decode(sys.stdin.readline(), validate=False).decode("utf-8-sig"))
    if data["op"] == "list":
        import desktop
        emit(windows=desktop.windows())
        return
    if data["op"] not in ("plan", "assist"):
        raise Refused("Mode inconnu.")
    preview, pending = plan(data["text"], data.get("target"), data["op"] == "assist",
                            data.get("gpu") is True, data.get("fallback"))
    start = time.monotonic()
    emit(preview=preview)
    if sys.stdin.readline().strip() != "CONFIRM":
        return
    if time.monotonic() - start > 45:
        raise Refused("Aperçu expiré. Prépare à nouveau la commande.")
    emit(done=True, **execute(*pending))

if __name__ == "__main__":
    try:
        main()
    except Refused as e:
        emit(error=str(e))
    except (OSError, ValueError, KeyError, TypeError, IndexError):
        emit(error="Opération indisponible. Vérifie la cible ou le serveur local puis réessaie.")

