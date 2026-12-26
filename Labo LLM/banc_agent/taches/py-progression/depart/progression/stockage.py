"""Progression de lecture de VIDEOTHEQUE (ou j'en suis dans chaque film / episode).

Format actuel du fichier (version 1) : {"<href>": <position en secondes>, ...}

    p = Progression.charger(chemin)
    p.maj(href, position, duree)     # appele toutes les 10 s par le lecteur
    p.position(href) -> secondes (0 si inconnu)
    p.sauver()
"""
import json
import time


class Progression:
    def __init__(self, chemin, positions=None):
        self.chemin = chemin
        self.positions = positions or {}

    @classmethod
    def charger(cls, chemin):
        try:
            with open(chemin, encoding="utf-8") as f:
                return cls(chemin, json.load(f))
        except FileNotFoundError:
            return cls(chemin)

    def maj(self, href, position, duree, maintenant=None):
        self.positions[href] = position

    def position(self, href):
        return self.positions.get(href, 0)

    def sauver(self):
        with open(self.chemin, "w", encoding="utf-8") as f:
            json.dump(self.positions, f)
