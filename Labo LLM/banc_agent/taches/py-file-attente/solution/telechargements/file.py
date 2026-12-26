"""File de telechargements en arriere-plan (utilisee par le module hors-ligne de VIDEOTHEQUE).

Contrat :
- FileTelechargements(telecharger, max_paralleles=3, essais=3, attente_essai=0.5)
  telecharger(url, annule) est fourni par l'appelant : il telecharge url et doit s'arreter vite quand
  annule (un threading.Event) est leve. Il leve une exception en cas d'echec.
- ajouter(url) -> identifiant. Une url deja en attente, en cours ou finie n'est pas ajoutee une 2e fois :
  on renvoie l'identifiant existant. Une url en erreur ou annulee repart (meme identifiant).
- etat(id) -> "attente", "en_cours", "fini", "erreur" ou "annule".
- annuler(id) -> True si le telechargement a ete annule (en attente ou en cours), False sinon.
- attendre(timeout=None) -> True quand plus rien n'est en attente ni en cours, False si le delai expire.
- arreter() : arrete les fils de travail (les telechargements en cours sont annules).
Au plus max_paralleles telechargements en meme temps. Un echec est reessaye jusqu'a `essais` fois au total,
avec attente_essai secondes entre deux essais.
"""
import collections
import itertools
import threading
import time


class FileTelechargements:
    def __init__(self, telecharger, max_paralleles=3, essais=3, attente_essai=0.5):
        self.telecharger = telecharger
        self.essais = max(1, essais)
        self.attente_essai = attente_essai
        self.taches = {}
        self.par_url = {}
        self.attente = collections.deque()
        self.compteur = itertools.count(1)
        self.cond = threading.Condition()
        self.arrete = False
        self.fils = [threading.Thread(target=self._boucle, daemon=True, name="telechargement-%d" % i)
                     for i in range(max(1, max_paralleles))]
        for f in self.fils:
            f.start()

    def ajouter(self, url):
        with self.cond:
            if self.arrete:
                raise RuntimeError("file arretee")
            ident = self.par_url.get(url)
            if ident is not None:
                t = self.taches[ident]
                if t["etat"] not in ("erreur", "annule"):
                    return ident
            else:
                ident = next(self.compteur)
                self.par_url[url] = ident
            self.taches[ident] = {"url": url, "etat": "attente", "annule": threading.Event()}
            self.attente.append(ident)
            self.cond.notify_all()
            return ident

    def _boucle(self):
        while True:
            with self.cond:
                while not self.attente and not self.arrete:
                    self.cond.wait()
                if self.arrete:
                    return
                ident = self.attente.popleft()
                t = self.taches[ident]
                if t["etat"] != "attente":
                    continue
                t["etat"] = "en_cours"
            etat = self._executer(t)
            with self.cond:
                if t["etat"] == "en_cours":
                    t["etat"] = etat
                self.cond.notify_all()

    def _executer(self, t):
        for essai in range(self.essais):
            if t["annule"].is_set():
                return "annule"
            try:
                self.telecharger(t["url"], t["annule"])
            except Exception:
                if t["annule"].is_set():
                    return "annule"
                if essai + 1 < self.essais and t["annule"].wait(self.attente_essai):
                    return "annule"
                continue
            return "annule" if t["annule"].is_set() else "fini"
        return "erreur"

    def etat(self, ident):
        with self.cond:
            return self.taches[ident]["etat"]

    def annuler(self, ident):
        with self.cond:
            t = self.taches.get(ident)
            if not t or t["etat"] not in ("attente", "en_cours"):
                return False
            t["etat"] = "annule"
            t["annule"].set()
            self.cond.notify_all()
            return True

    def attendre(self, timeout=None):
        fin = None if timeout is None else time.monotonic() + timeout
        with self.cond:
            while any(t["etat"] in ("attente", "en_cours") for t in self.taches.values()):
                reste = None if fin is None else fin - time.monotonic()
                if reste is not None and reste <= 0:
                    return False
                self.cond.wait(reste)
            return True

    def arreter(self):
        with self.cond:
            self.arrete = True
            for t in self.taches.values():
                if t["etat"] in ("attente", "en_cours"):
                    t["etat"] = "annule"
                    t["annule"].set()
            self.cond.notify_all()
        for f in self.fils:
            f.join(5)
