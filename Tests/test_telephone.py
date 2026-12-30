"""Téléphone : réponses en continu, appareils enregistrés, routes permises, fichiers gardés en cache, puis les vraies pages dans Edge
au format d'un iPhone. Labo isolé, discussion simulée : ni Qwen, ni Tailscale, ni réseau."""
import base64
import http.client
import json
import os
import re
import shutil
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

RACINE = Path(__file__).resolve().parents[1]
IMAGES = os.environ.get("HUB_TEST_IMAGES")          # dossier où garder les images des pages
IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Mobile/15E148 Safari/604.1"
try:
    from playwright.sync_api import sync_playwright
except ImportError:
    sync_playwright = None


def evenement(fil, **o):
    with fil.lock:
        fil._evenement(o)


def flux_texte(fil, texte):
    evenement(fil, type="stream_event", event={"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": texte}})


def debut_texte(fil):
    evenement(fil, type="stream_event", event={"type": "message_start", "message": {"usage": {"input_tokens": 20000}}})
    evenement(fil, type="stream_event", event={"type": "content_block_start", "index": 0, "content_block": {"type": "text"}})


def fin_texte(fil):
    evenement(fil, type="stream_event", event={"type": "content_block_stop", "index": 0})


def outil(fil, ident, nom, entree, resultat="ok", erreur=False):
    evenement(fil, type="assistant", message={"content": [{"type": "tool_use", "id": ident, "name": nom, "input": entree}]})
    if resultat is not None:
        evenement(fil, type="user", message={"content": [{"type": "tool_result", "tool_use_id": ident, "content": resultat, "is_error": erreur}]})


def accord(fil, ident="r1", nom="Edit", chemin="style.css"):
    evenement(fil, type="control_request", request_id=ident, request={"subtype": "can_use_tool", "tool_name": nom, "input": {"file_path": chemin}})


REPONSE = """## Ce que j'ai changé

1. La **page d'accueil** charge plus vite
2. Le menu reste visible
   - sur téléphone
   - sur tablette

| Page | Avant | Après |
|:--|--:|--:|
| Accueil | 2,4 s | 0,8 s |
| Menu | 1,1 s | 0,3 s |

```python
def total(prix):  # somme des cafés
    return sum(prix) * 1.2
```
"""


PNG = bytes.fromhex("89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360f8cfc00000030101001827f5de0000000049454e44ae426082")


class Socle(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.addClassCleanup(temp.cleanup)
        cls.temp = Path(temp.name).resolve()
        source, copie = RACINE / "Labo LLM", cls.temp / "Labo LLM"
        for d in ("labo", "ui", "suites"):
            shutil.copytree(source / d, copie / d, ignore=shutil.ignore_patterns("__pycache__"))

        def detacher():
            return {k: sys.modules.pop(k) for k in list(sys.modules) if k == "labo" or k.startswith("labo.")}
        avant = detacher()
        cls.addClassCleanup(sys.modules.update, avant)
        cls.addClassCleanup(detacher)
        sys.path.insert(0, str(copie))
        cls.addClassCleanup(sys.path.remove, str(copie))
        from labo import api, config, conversations, db, distant
        cls.addClassCleanup(db._conn.close)
        if not distant.APPAREILS.is_relative_to(cls.temp):
            raise RuntimeError("Le Labo de test n'est pas isolé")
        cls.api, cls.conv, cls.distant, cls.config = api, conversations, distant, config
        # projets et discussions inventés : jamais ceux du PC
        cls.projet = cls.temp / "Site du café"
        cls.projet.mkdir()
        cls.enterClassContext(patch.multiple(conversations, QWEN_DIR=cls.temp / ".claude-qwen", PREFS=cls.temp / "lanceur.json"))
        conversations.PREFS.write_text(json.dumps({"dossiers": [str(cls.projet)]}), encoding="utf-8")
        dossier = conversations.dossier_projet(str(cls.projet))
        dossier.mkdir(parents=True)
        for i in range(7):
            lignes = [{"type": "user", "message": {"role": "user", "content": f"Question numéro {i} sur la carte du café " + "et ses prix " * 40}}]
            (dossier / f"essai-{i}.jsonl").write_text("\n".join(json.dumps(l, ensure_ascii=False, separators=(",", ":")) for l in lignes), encoding="utf-8")
        cls.code = distant.new_code()
        config.save_settings({"remote_code": cls.code, "remote_chat": True})
        cls.enterClassContext(patch.object(api, "APP", api.App()))
        cls.port = cls.ouvrir(distant.make_handler(api.Handler))
        cls.port_pc = cls.ouvrir(api.Handler)
        distant.STATE.update(ip="127.0.0.1", port=cls.port)

    @classmethod
    def ouvrir(cls, handler):
        serveur = cls.api.Server(("127.0.0.1", 0), handler)
        threading.Thread(target=serveur.serve_forever, daemon=True).start()
        cls.addClassCleanup(serveur.server_close)
        cls.addClassCleanup(serveur.shutdown)
        return serveur.server_port

    def fil(self):
        """Une discussion prête, sans Claude Code : les événements sont envoyés à la main."""
        fil = self.conv.Conversation(Mock())
        fil.etat, fil.dossier, fil.proc, fil.titre, fil.session_id = "pret", str(self.projet), Mock(), "Site du café", "essai"
        fil.vision = fil.tools = fil.code_mode = True
        fil.ecrits = []
        fil._ecrire = fil.ecrits.append
        fil._avec_memoire = lambda c: c
        self.enterContext(patch.object(self.api, "CONV", fil))
        return fil

    def demande(self, chemin, corps=None, cookie="", methode=None, entetes=None, port=None):
        c = http.client.HTTPConnection("127.0.0.1", port or self.port, timeout=20)
        try:
            c.request(methode or ("GET" if corps is None else "POST"), chemin, None if corps is None else json.dumps(corps),
                      {"Cookie": cookie, "User-Agent": IPHONE, **(entetes or {})})
            r = c.getresponse()
            o = r.read()
            return r.status, json.loads(o) if "json" in (r.headers["Content-Type"] or "") else o, r.headers
        finally:
            c.close()

    def connecter(self):
        statut, _, tetes = self.demande("/api/login", {"code": self.code})
        self.assertEqual(statut, 200)
        return tetes["Set-Cookie"].split(";")[0]


class Serveur(Socle):
    def test_reponse_en_continu(self):
        fil, cookie = self.fil(), self.connecter()
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        self.addCleanup(c.close)
        c.request("GET", "/api/conv/flux?v=0", headers={"Cookie": cookie})
        r = c.getresponse()
        self.assertEqual((r.status, r.headers["Content-Type"]), (200, "text/event-stream; charset=utf-8"))
        textes, octets = {}, 0

        def lire(fini):
            nonlocal octets
            limite = time.monotonic() + 10
            while time.monotonic() < limite:
                l = r.readline()
                if not l.startswith(b"data: {"):
                    continue
                octets += len(l)
                d = json.loads(l[6:])
                for it in d["items"]:
                    if "suite" in it:
                        textes[it["id"]] += it["suite"]
                        self.assertEqual(len(textes[it["id"]].encode("utf-16-le")) // 2, it["total"])
                    elif "text" in it:
                        textes[it["id"]] = it["text"]
                if fini(d):
                    return d
            self.fail("Le flux n'a pas suivi")
        fil.occupe = True
        debut_texte(fil)
        morceaux = [f"mot{i} é🙂 " for i in range(300)]
        depart = time.monotonic()
        flux_texte(fil, morceaux[0])
        lire(lambda d: any(morceaux[0] in t for t in textes.values()))
        self.assertLess(time.monotonic() - depart, 0.5, "Le premier mot arrive trop tard")

        def ecrire():
            for m in morceaux[1:]:
                flux_texte(fil, m)
                time.sleep(0.005)
            fin_texte(fil)
        threading.Thread(target=ecrire, daemon=True).start()
        lire(lambda d: any(it.get("done") for it in d["items"]))
        self.assertEqual("".join(morceaux), next(iter(textes.values())))
        # seulement les ajouts : renvoyer tout le texte à chaque fois en coûterait bien plus
        self.assertLess(octets, 40000)
        # discussions fermées au téléphone : le flux s'arrête de lui-même
        self.config.save_settings({"remote_chat": False})
        self.addCleanup(self.config.save_settings, {"remote_chat": True})
        c.sock and c.sock.settimeout(8)
        while r.readline():
            pass

    def test_appareils(self):
        self.distant.forget_sessions()
        un, deux = self.connecter(), self.connecter()
        self.assertEqual(self.demande("/api/ping", cookie=un)[0], 200)
        garde = self.distant.APPAREILS.read_text(encoding="utf-8")
        self.assertNotIn(un.split("=")[1], garde, "Le jeton ne doit jamais être écrit")
        # le Labo redémarre : le téléphone reste connecté
        self.distant._appareils = None
        self.assertEqual(self.demande("/api/ping", cookie=un)[0], 200)
        # depuis le PC : la liste, puis un téléphone retiré ; l'autre continue
        liste = self.demande("/api/remote/appareils", port=self.port_pc)[1]["appareils"]
        self.assertEqual([a["nom"] for a in liste], ["iPhone", "iPhone"])
        self.assertNotIn("empreinte", liste[0])
        premier = json.loads(garde)[0]["id"]
        self.assertEqual(self.demande("/api/remote/revoquer", {"id": premier}, port=self.port_pc)[0], 200)
        self.assertEqual([self.demande("/api/ping", cookie=c)[0] for c in (un, deux)], [401, 200])
        # un téléphone ne gère pas les téléphones
        self.assertEqual(self.demande("/api/remote/appareils", cookie=deux)[0], 403)
        self.assertEqual(self.demande("/api/remote/revoquer", {"id": "x"}, cookie=deux)[0], 403)
        # expiré, fichier abîmé, nouveau code : il faut ressaisir le code
        with patch.object(self.distant.time, "time", return_value=time.time() + 31 * 86400):
            self.assertFalse(self.distant.session_ok(deux))
        trois = self.connecter()
        self.distant.APPAREILS.write_text("{abîmé", encoding="utf-8")
        self.distant._appareils = None
        self.assertFalse(self.distant.session_ok(trois))
        quatre = self.connecter()
        self.distant.forget_sessions()
        self.assertFalse(self.distant.session_ok(quatre))

    def test_commandes_demandees_au_telephone(self):
        """Depuis le téléphone, Claude Code est préparé avec -Distant ; une discussion du PC est rouverte avant le premier message."""
        cookie, prets = self.connecter(), []

        class Faux:
            def __init__(self, args, **k):
                prets.append(args)

            def wait(self, *a):
                threading.Event().wait(30)

            def poll(self):
                return None

            def kill(self):
                pass

        def attendre(n):
            limite = time.monotonic() + 5
            while len(prets) < n and time.monotonic() < limite:
                time.sleep(0.01)
            self.assertEqual(len(prets), n)
            return "-Distant" in prets[-1]
        faux = Mock(wraps=self.conv.subprocess, Popen=Faux, DEVNULL=-3)
        with patch.object(self.conv, "subprocess", faux), patch.object(self.api, "CONV", self.conv.Conversation(Mock())):
            chat, corps = self.api.CONV, {"dossier": str(self.projet), "id": "essai-1"}
            self.assertEqual(self.demande("/api/conv/open", corps, port=self.port_pc)[0], 200)
            self.assertFalse(attendre(1), "Le PC garde ses droits")
            self.assertEqual(self.demande("/api/conv/send", {"text": "Bonjour"}, cookie=cookie)[0], 200)
            self.assertTrue(attendre(2), "Le premier message du téléphone rouvre la discussion, chaque commande demandée")
            self.assertEqual((chat.session_id, len(chat.attente)), ("essai-1", 1))
            self.assertEqual(self.demande("/api/conv/send", {"text": "Encore"}, cookie=cookie)[0], 200)
            attendre(2)
            self.assertEqual(self.demande("/api/conv/open", corps, cookie=cookie)[0], 200)
            self.assertTrue(attendre(3))
            # Qwen travaille pour le PC : le téléphone attend, sans rien couper
            self.assertEqual(self.demande("/api/conv/open", corps, port=self.port_pc)[0], 200)
            attendre(4)
            chat.occupe = True
            statut, r, _ = self.demande("/api/conv/send", {"text": "Et moi ?"}, cookie=cookie)
            self.assertGreaterEqual(statut, 400)
            self.assertIn("travaille encore", json.dumps(r, ensure_ascii=False))
            attendre(4)
            # une photo : la discussion du PC est rouverte, puis la photo part dès que Qwen est prêt
            chat.occupe, chat.etat, chat.titre = False, "pret", "Nouvelle conversation"

            def pret():
                attendre(5)
                chat.vision, chat.proc, chat._ecrire, chat.etat = True, Mock(), envois.append, "pret"
            envois = []
            threading.Thread(target=pret, daemon=True).start()
            photo = {"media_type": "image/png", "data": base64.b64encode(PNG).decode()}
            self.assertEqual(self.demande("/api/conv/send", {"text": "Regarde", "images": [photo]}, cookie=cookie)[0], 200)
            self.assertEqual([x["type"] for x in envois[0]["message"]["content"]], ["image", "text"])

    def test_tests_du_projet_a_accepter(self):
        fil = self.fil()
        fil.session_id = "essai-tests-telephone"
        f = Path(tempfile.gettempdir()) / "qwen-verif-tests" / "essai-tests-telephone.demande.json"
        f.parent.mkdir(exist_ok=True)
        f.write_text(json.dumps({"dossier": "x", "commande": "npm test"}), encoding="utf-8")
        self.addCleanup(f.unlink, True)
        evenement(fil, type="result", subtype="success", duration_ms=1000)
        self.assertTrue(any("npm test" in str(i.get("text")) for i in fil.items))
        self.assertFalse(f.exists())

    def test_seules_les_routes_permises(self):
        """Une route ajoutée au Labo est refusée au téléphone tant qu'on ne l'a pas décidé ici et dans distant.py."""
        pc = {("GET", "/api/remote/appareils"), ("POST", "/api/ui/goto"), ("POST", "/api/open"), ("POST", "/api/suites"), ("DELETE", r"/api/suites/([\w-]+)"),
              ("POST", "/api/endpoint/models"), ("POST", "/api/settings"), ("POST", "/api/remote/code"), ("POST", "/api/remote/revoquer"), ("POST", "/api/remote/qr"),
              ("POST", "/api/workspace/audit"), ("POST", "/api/judge/test"), ("POST", "/api/quit")}

        def exemple(motif):
            return (motif.replace(r"(\d+)", "7").replace(r"([\w-]+)", "essai").replace("([0-9a-f]{20})", "a" * 20).replace("([a-f0-9]{32})", "b" * 32)
                    .replace("(pause|resume|cancel|remove)", "pause").replace(r"\.", "."))
        refusees = {k for k, _ in self.api.ROUTES if not self.distant.PERMIS[k[0]].fullmatch(exemple(k[1]))}
        self.assertEqual(refusees, pc)
        cookie = self.connecter()
        for methode, motif in pc:
            self.assertEqual(self.demande(exemple(motif), {} if methode == "POST" else None, cookie, methode)[0], 403, motif)
        self.assertEqual(self.demande("/api/inconnue", cookie=cookie)[0], 403)

    def test_fichiers_en_cache(self):
        page = self.demande("/", port=self.port_pc)[1].decode("utf-8")
        adresses = re.findall(r'(?:src|href)="([\w-]+\.(?:js|css)\?[^"]*)"', page)
        self.assertGreater(len(adresses), 20)
        for a in adresses:
            self.assertRegex(a, r"\?e=[0-9a-f]{16}$")
            self.assertIn("immutable", self.demande("/" + a, port=self.port_pc)[2]["Cache-Control"], a)
        # mise à jour : nouvelle adresse, et l'ancienne n'est plus gardée
        f = self.config.UI_DIR / "boot.js"
        avant = f.read_bytes()
        self.addCleanup(f.write_bytes, avant)
        ancienne = next(a for a in adresses if a.startswith("boot.js"))
        f.write_bytes(avant + b"\n// mise a jour\n")
        self.assertNotIn(ancienne, self.demande("/", port=self.port_pc)[1].decode("utf-8"))
        self.assertIn("no-cache", self.demande("/" + ancienne, port=self.port_pc)[2]["Cache-Control"])


CIBLES = """() => {
  const vues = [], racine = document.querySelector("dialog[open]") || document;
  for (const e of racine.querySelectorAll("button, a[href], select, summary, input, textarea, [role=button], [role=option]")) {
    if (!e.checkVisibility({visibilityProperty:true, opacityProperty:true}) || e.disabled || e.type === "hidden") continue;
    // un lien dans une phrase suit la taille du texte
    if (e.tagName === "A" && getComputedStyle(e).display === "inline" && e.parentElement.textContent.trim() !== e.textContent.trim()) continue;
    const zone = (e.type === "checkbox" || e.type === "radio") && (e.closest("label") || e.classList.contains("r-sel") && e.closest("td")) || e;
    const r = zone.getBoundingClientRect(), z = getComputedStyle(zone, "::after"), s = getComputedStyle(zone);
    let l = r.width, h = r.height;
    if (!l || !h) continue;
    if (z.content !== "none" && z.position === "absolute" && s.position !== "static") { l = Math.max(l, parseFloat(z.width) || 0); h = Math.max(h, parseFloat(z.height) || 0); }
    if (Math.min(l, h) < 43.5) vues.push(`${e.tagName.toLowerCase()}${e.id ? "#" + e.id : ""}${e.className && typeof e.className === "string" ? "." + e.className.trim().replace(/\\s+/g, ".") : ""} « ${(e.getAttribute("aria-label") || e.textContent || e.type || "").trim().slice(0, 28)} » ${Math.round(l)}×${Math.round(h)}`);
  }
  return [...new Set(vues)];
}"""


@unittest.skipUnless(sync_playwright and (Path(os.environ.get("ProgramFiles(x86)", "")) / "Microsoft/Edge/Application/msedge.exe").exists(), "Playwright ou Edge absent")
class Pages(Socle):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        pw = sync_playwright().start()
        cls.addClassCleanup(pw.stop)
        cls.nav = pw.chromium.launch(channel="msedge", headless=True, args=["--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", "--disable-background-networking"])
        cls.addClassCleanup(cls.nav.close)

    def page(self, largeur=390, hauteur=844, resultats=0):
        ctx = self.nav.new_context(viewport={"width": largeur, "height": hauteur}, user_agent=IPHONE, has_touch=largeur < 800, is_mobile=largeur < 800,
                                   device_scale_factor=2, reduced_motion="reduce", service_workers="block")
        self.addCleanup(ctx.close)
        k, v = self.connecter().split("=")
        ctx.add_cookies([{"name": k, "value": v, "domain": "127.0.0.1", "path": "/"}])
        p = ctx.new_page()
        self.erreurs = []
        p.on("pageerror", lambda e: self.erreurs.append(str(e)))
        if resultats:
            suites = [s["id"] for s in self.demande("/api/suites", port=self.port_pc)[1]][:12]
            runs = [{"id": i, "run_id": i, "model_key": f"m{i}", "model_name": f"Modèle d'essai numéro {i}", "model_kind": "local", "kind": "local", "quant": "Q4_K_M", "status": "terminé",
                     "params_b": 8, "size_bytes": 5 * 2**30, "created": 1.79e9 + i, "started": 1.79e9, "finished": 1.79e9 + 900, "suites": suites, "tag": "", "runs": [i], "options": {},
                     "summary": {"score": 90 - i, "tg": 60 + i, "pp": 900, "ttft": .4, "vram_peak": 7.5, "by_suite": {s: {"score": 80 - i, "n": 5, "scored": 5} for s in suites}}} for i in range(1, resultats + 1)]
            p.route("**/api/runs", lambda r: r.fulfill(json=runs))
            p.route("**/api/leaderboard*", lambda r: r.fulfill(json=runs))
        self.url = f"http://127.0.0.1:{self.port}/"
        return p

    def image(self, p, nom):
        if IMAGES:
            p.screenshot(path=str(Path(IMAGES) / f"{nom}.png"))

    def remplir(self, fil):
        fil._add("user", text="Accélère le site du café et montre-moi les temps", images=0)
        for i, (n, e) in enumerate([("Read", {"file_path": "index.html"}), ("Read", {"file_path": "style.css"}), ("Bash", {"command": "npm test"}), ("Edit", {"file_path": "index.html"})]):
            outil(fil, f"o{i}", n, e, "raté" if n == "Bash" else "ok", n == "Bash")
        debut_texte(fil)
        flux_texte(fil, REPONSE)
        fin_texte(fil)

    def test_discussion(self):
        fil = self.fil()
        self.remplir(fil)
        p = self.page()
        p.goto(self.url + "#/conv")
        p.wait_for_selector(".msg.assistant table")
        self.image(p, "telephone-discussion")

        # T4 : vrai rendu
        self.assertEqual(p.locator(".msg.assistant ol > li").count(), 2)
        self.assertEqual(p.locator(".msg.assistant pre .c-mot").first.text_content(), "def")

        # T2 : une seule ligne en haut ; la discussion garde l'essentiel de l'écran
        haut = p.locator(".cv-top").bounding_box()["height"]
        self.assertLessEqual(haut, 60, f"En-tête de {haut} points")
        self.assertGreater(p.locator("#cv-fil").bounding_box()["height"], 560)
        p.click("#cv-plus")
        self.assertTrue(p.locator("#cv-memory").is_visible() and p.locator("#cv-vram").is_visible())
        self.assertEqual(p.evaluate(CIBLES), [])
        self.image(p, "telephone-feuille")
        p.keyboard.press("Escape")
        self.assertFalse(p.locator("#cv-memory").is_visible())
        p.click("#cv-plus")
        p.click("#cv-find")
        p.fill("#cv-query", "menu")
        self.assertRegex(p.locator("#cv-count").text_content(), r"\d+/\d+|1")
        p.click("#cv-end-search")
        self.assertTrue(p.locator("#cv-plus").is_visible())

        # T5 : les quatre actions tiennent en une ligne, et s'ouvrent
        tete = p.locator(".cv-actions-tete")
        self.assertEqual(tete.count(), 1)
        self.assertRegex(tete.text_content(), r"4 actions.*1 en erreur.*Lecture ×2, Commande, Modification")
        self.assertFalse(p.locator(".conv-outil").first.is_visible())
        tete.click()
        self.assertTrue(p.locator(".conv-outil").first.is_visible())
        tete.click()

        # T1 : le texte coule, sans attendre la lecture toutes les 0,9 s
        fil.occupe = True
        debut_texte(fil)
        p.evaluate("""() => { window.etapes = 0; new MutationObserver(() => etapes++).observe(document.querySelector("#cv-fil"), {childList:true, subtree:true, characterData:true}); }""")
        for i in range(40):
            flux_texte(fil, f"mot{i} ")
            time.sleep(0.04)
        fin_texte(fil)
        p.wait_for_function("document.querySelector('#cv-fil').textContent.includes('mot39')", timeout=3000)
        attendu = "".join(f"mot{i} " for i in range(40)).strip()
        self.assertIn(attendu, p.locator(".msg.assistant").last.text_content())
        self.assertGreater(p.evaluate("etapes"), 12, "Le texte arrive encore par paquets")

        # sans le flux, la lecture régulière prend le relais, puis le flux revient
        p.route("**/api/conv/flux*", lambda r: r.abort())
        with fil.lock:
            pass
        p.evaluate("CV.leave(); render()")
        p.wait_for_selector(".msg.assistant table")
        fil._add("note", text="par la lecture régulière")
        p.wait_for_function("document.querySelector('#cv-fil').textContent.includes('par la lecture régulière')", timeout=6000)
        fil.occupe = False
        self.assertEqual(p.evaluate(CIBLES), [])
        self.assertEqual(self.erreurs, [])

    def test_accord_demande(self):
        fil = self.fil()
        self.remplir(fil)
        fil.occupe = True
        accord(fil)
        lignes = [["-", 3, 0, "color: ", "red", ";"], ["+", 0, 3, "color: ", "teal", ";"]]
        demande = next(i for i in fil.items if i["kind"] == "perm")
        with fil.lock:
            fil._touch(demande, apercu={"plus": 1, "moins": 1, "nouveau": False, "message": "", "lignes": lignes, "total": 2})
        # depuis une autre page, une bande prévient et mène à la discussion
        p = self.page()
        p.goto(self.url + "#/settings")
        p.wait_for_selector("#mission", timeout=8000)
        self.image(p, "telephone-mission")
        p.click("#mission")
        p.wait_for_selector("#cv-accord")
        self.assertEqual(p.locator("#mission").count(), 0)
        p.click("#cv-accord")
        self.assertIn("teal", p.locator(".cv-accord-dlg .mf-diff").text_content())
        self.assertEqual(p.evaluate(CIBLES), [])
        self.image(p, "telephone-accord")
        self.assertEqual(fil.ecrits, [], "Rien ne doit partir avant le choix")
        p.click(".cv-accord-dlg button.primary")
        p.wait_for_selector("#cv-accord", state="hidden")
        self.assertEqual(fil.ecrits[-1]["response"]["response"]["behavior"], "allow")
        # fermer la fenêtre n'est pas une réponse ; une demande périmée la referme
        accord(fil, "r2", "Write", "menu.html")
        p.wait_for_selector("#cv-accord:not([hidden])")
        p.click("#cv-accord")
        p.keyboard.press("Escape")
        self.assertEqual(len(fil.ecrits), 1)
        p.click("#cv-accord")
        evenement(fil, type="result", subtype="success", duration_ms=1000)
        p.wait_for_selector(".cv-accord-dlg", state="detached")
        self.assertEqual(len(fil.ecrits), 1)
        self.assertEqual(self.erreurs, [])

    def test_boutons_au_bon_format(self):
        self.fil().etat = "arrete"
        p = self.page(resultats=30)
        petites = {}
        for page in ("projects", "discussions", "suivi", "labo", "dashboard", "local", "tests", "queue", "results", "results/pratique", "results/godot", "compare", "suites", "playground", "downloads", "settings", "catalog"):
            p.evaluate("document.querySelector('#pg')?.setAttribute('data-avant', '')")     # sinon la page d'avant, encore affichée, serait mesurée
            p.goto(self.url + "#/" + page)
            p.wait_for_function("!document.querySelector('#pg[data-avant]') && !document.querySelector('#main').hasAttribute('aria-busy') && document.querySelector('#pg')?.children.length")
            p.wait_for_load_state("networkidle")
            if page == "results":
                p.wait_for_selector("#r-hist tr[data-run]")
            # une page qui apparaît en fondu est encore transparente : rien n'y serait vu
            p.wait_for_function("document.getAnimations().every(a => a.playState !== 'running' || a.effect.getTiming().iterations === Infinity)")
            self.assertGreater(p.evaluate("document.querySelector('#pg').innerText.length"), 20, page)
            v = p.evaluate(CIBLES)
            if v:
                petites[page] = v
            large = p.evaluate("document.documentElement.scrollWidth - innerWidth")
            if large > 1:
                petites[page + " (déborde)"] = [large]
        self.assertEqual(petites, {}, json.dumps(petites, ensure_ascii=False, indent=1))
        self.assertEqual(self.erreurs, [])

    def test_resultats_en_cartes(self):
        self.fil().etat = "arrete"
        p = self.page(resultats=60)
        p.goto(self.url + "#/results")
        p.wait_for_selector("#r-lb tr[data-run]")
        self.image(p, "telephone-resultats")
        carte = p.locator("#r-lb tr[data-run]").first
        haut = carte.bounding_box()["height"]
        self.assertLess(haut, 185, f"Carte de {haut} points")
        self.assertEqual(carte.locator("td[data-label]:visible").count(), 2)       # avec le score : trois indicateurs
        carte.locator(".r-plus button").click()
        self.assertGreater(carte.locator("td[data-label]:visible").count(), 8)
        self.assertIn("#/results", p.url)
        carte.locator(".r-plus button").click()
        self.assertEqual(p.locator("#r-hist tr[data-run]").count(), 10)
        page = p.evaluate("document.querySelector('#main').scrollHeight")
        print(f"\nRésultats, 60 modèles : page de {page} points, carte de {haut:.0f}")
        self.assertLess(page, 60 * 190 + 1600)
        p.click("#r-graphes > summary")
        p.wait_for_selector("#r-scatter svg")
        self.assertEqual(self.erreurs, [])

    def test_ecran_large(self):
        fil = self.fil()
        self.remplir(fil)
        p = self.page(1280, 800)
        p.goto(self.url + "#/conv")
        p.wait_for_selector(".msg.assistant table")
        for i in ("#cv-memory", "#cv-find", "#cv-task", "#cv-close", "#cv-ram"):
            self.assertTrue(p.locator(i).is_visible(), i)
        self.assertFalse(p.locator("#cv-plus").is_visible())
        self.image(p, "large-discussion")
        # le même écran devient petit, puis redevient large
        p.set_viewport_size({"width": 390, "height": 844})
        p.wait_for_selector("#cv-plus", state="visible")
        self.assertFalse(p.locator("#cv-memory").is_visible())
        p.set_viewport_size({"width": 1280, "height": 800})
        p.wait_for_selector("#cv-memory", state="visible")
        self.assertEqual(self.erreurs, [])

    def test_ouverture_legere(self):
        self.fil().etat = "arrete"
        p = self.page()

        def ouvrir():
            p.goto(self.url + "#/labo")
            p.wait_for_function("window.S || document.querySelector('#pg')?.children.length")
            p.wait_for_timeout(700)
            reseau = p.evaluate("performance.getEntriesByType('resource').filter(r => r.transferSize > 0).map(r => [r.name.split('/').pop(), r.transferSize])")
            self.poids = sorted(reseau, key=lambda x: -x[1])[:5]
            return len(reseau) + 1, sum(t for _, t in reseau)
        premiere = ouvrir()
        p.goto("about:blank")
        seconde = ouvrir()
        print(f"\nOuverture : {premiere[0]} requêtes, {premiere[1] // 1024} Ko ; ouverture suivante : {seconde[0]} requêtes, {seconde[1] // 1024} Ko", self.poids)
        self.assertLessEqual(seconde[0], 9)
        self.assertLess(seconde[1], 20 * 1024)


if __name__ == "__main__":
    unittest.main()
