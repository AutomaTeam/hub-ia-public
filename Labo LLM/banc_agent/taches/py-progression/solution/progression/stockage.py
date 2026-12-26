"""Progression de lecture de VIDEOTHEQUE (ou j'en suis dans chaque film / episode).

Fichier (version 2) : {"version": 2, "titres": {"<href>": {"position": s, "duree": s, "maj": horodatage, "vu": bool}}}
L'ancien format (version 1, {"<href>": position}) est migre au chargement (copie dans <fichier>.v1.bak).

    p = Progression.charger(chemin)
    p.maj(href, position, duree)     # appele toutes les 10 s par le lecteur
    p.position(href) -> secondes (0 si inconnu)
    p.vus() / p.en_cours(n)
    p.sauver()
"""
import json
import math
import os
import shutil
import tempfile
import threading
import time

SEUIL_VU = 0.9
PURGE_JOURS = 365


def _nombre(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


class Progression:
    def __init__(self, chemin, titres=None):
        self.chemin = str(chemin)
        self.titres = titres or {}
        self.verrou = threading.RLock()

    @classmethod
    def charger(cls, chemin):
        chemin = str(chemin)
        try:
            with open(chemin, encoding="utf-8") as f:
                data = json.load(f)
        except FileNotFoundError:
            return cls(chemin)
        except (OSError, ValueError):
            return cls._corrompu(chemin)
        if isinstance(data, dict) and data.get("version") == 2 and isinstance(data.get("titres"), dict):
            titres = {}
            for href, t in data["titres"].items():
                if isinstance(t, dict) and _nombre(t.get("position")) and t["position"] >= 0:
                    titres[href] = {"position": t["position"], "duree": t.get("duree") if _nombre(t.get("duree")) else 0,
                                    "maj": t.get("maj") if _nombre(t.get("maj")) else 0, "vu": bool(t.get("vu"))}
            return cls(chemin, titres)
        if isinstance(data, dict) and "version" not in data:
            bak = chemin + ".v1.bak"
            if not os.path.exists(bak):
                shutil.copy2(chemin, bak)
            titres = {href: {"position": p, "duree": 0, "maj": 0, "vu": False}
                      for href, p in data.items() if isinstance(href, str) and _nombre(p) and p >= 0}
            return cls(chemin, titres)
        return cls._corrompu(chemin)

    @classmethod
    def _corrompu(cls, chemin):
        cible = chemin + ".corrompu-" + time.strftime("%Y%m%d-%H%M%S")
        n = 1
        while os.path.exists(cible):
            n += 1
            cible = chemin + ".corrompu-" + time.strftime("%Y%m%d-%H%M%S") + "-%d" % n
        os.replace(chemin, cible)
        return cls(chemin)

    def maj(self, href, position, duree, maintenant=None):
        if not _nombre(position) or not _nombre(duree):
            return
        with self.verrou:
            position = max(0, position)
            if duree > 0:
                position = min(position, duree)
            t = self.titres.get(href, {"vu": False})
            vu = t["vu"] or (duree > 0 and position >= SEUIL_VU * duree)
            self.titres[href] = {"position": position, "duree": max(0, duree),
                                 "maj": time.time() if maintenant is None else maintenant, "vu": vu}

    def position(self, href):
        with self.verrou:
            return self.titres.get(href, {}).get("position", 0)

    def vus(self):
        with self.verrou:
            return sorted(h for h, t in self.titres.items() if t["vu"])

    def en_cours(self, n=10):
        with self.verrou:
            liste = [(t["maj"], h) for h, t in self.titres.items() if not t["vu"] and t["position"] > 0]
        return [h for _, h in sorted(liste, key=lambda x: -x[0])][:n]

    def sauver(self, maintenant=None):
        with self.verrou:
            limite = (time.time() if maintenant is None else maintenant) - PURGE_JOURS * 86400
            self.titres = {h: t for h, t in self.titres.items() if not t["maj"] or t["maj"] >= limite}
            texte = json.dumps({"version": 2, "titres": self.titres}, ensure_ascii=False)
            dossier = os.path.dirname(os.path.abspath(self.chemin))
            fd, tmp = tempfile.mkstemp(prefix=".progression-", suffix=".tmp", dir=dossier)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    f.write(texte)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(tmp, self.chemin)
            except BaseException:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
