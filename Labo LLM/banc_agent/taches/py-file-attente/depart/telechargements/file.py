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
import itertools
import threading
import time


class FileTelechargements:
    def __init__(self, telecharger, max_paralleles=3, essais=3, attente_essai=0.5):
        self.telecharger = telecharger
        self.max_paralleles = max_paralleles
        self.essais = essais
        self.attente_essai = attente_essai
        self.taches = {}          # id -> dict(url, etat)
        self.par_url = {}
        self.attente = []
        self.actifs = 0
        self.compteur = itertools.count(1)
        self.verrou = threading.Lock()

    def ajouter(self, url):
        if url in self.par_url:
            return self.par_url[url]
        ident = next(self.compteur)
        self.taches[ident] = {"url": url, "etat": "attente", "annule": threading.Event()}
        self.par_url[url] = ident
        self.attente.append(ident)
        self._lancer()
        return ident

    def _lancer(self):
        while self.attente and self.actifs < self.max_paralleles:
            ident = self.attente.pop(0)
            self.actifs += 1
            threading.Thread(target=self._travail, args=(ident,), daemon=True).start()

    def _travail(self, ident):
        t = self.taches[ident]
        t["etat"] = "en_cours"
        try:
            self.telecharger(t["url"], t["annule"])
            t["etat"] = "fini"
        except Exception:
            t["etat"] = "erreur"
        self.actifs -= 1
        self._lancer()

    def etat(self, ident):
        return self.taches[ident]["etat"]

    def annuler(self, ident):
        t = self.taches.get(ident)
        if not t:
            return False
        if t["etat"] == "attente":
            self.attente.remove(ident)
            t["etat"] = "annule"
            return True
        if t["etat"] == "en_cours":
            t["etat"] = "annule"
            return True
        return False

    def attendre(self, timeout=None):
        fin = None if timeout is None else time.time() + timeout
        while True:
            if all(t["etat"] in ("fini", "erreur") for t in self.taches.values()):
                return True
            if fin is not None and time.time() > fin:
                return False
            time.sleep(0.05)

    def arreter(self):
        for ident in list(self.taches):
            self.annuler(ident)
