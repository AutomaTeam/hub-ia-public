"""Petits projets du banc de relecture : une version de départ, puis un changement dont on connaît les bugs (ou qui est juste).

Un bug = (fichiers où le signaler, motif à trouver dans le constat). Les bugs « croisés » ne se voient qu'en lisant un fichier que le
changement ne touche pas. Les projets justes comptent les fausses alertes.
"""
import subprocess
import sys
from pathlib import Path

CALCUL = '''"""Prix de la boutique."""


def remise(prix, taux):
    """Prix après remise. taux est entre 0 et 1."""
    return round(prix * (1 - taux), 2)


def tva(prix):
    return round(prix * 1.2, 2)
'''
PANIER = '''"""Panier d'un client."""
from calcul import tva


def total(articles):
    return tva(sum(a["prix"] * a["quantite"] for a in articles))
'''
MAIL = '''"""Envoi des messages."""


def envoyer(destinataire, objet, corps, file):
    file.append({"a": destinataire, "objet": objet, "corps": corps})
    return len(file)
'''
RAPPEL = '''"""Rappels de rendez-vous."""
from mail import envoyer


def rappeler(rendez_vous, file):
    for r in rendez_vous:
        envoyer(r["mail"], "Rappel", f"Rendez-vous à {r['heure']}", file)
'''
STATS = '''"""Statistiques des ventes."""


def resume(ventes):
    """Rend {"nombre": ..., "total": ...} ; total vaut 0 sans vente."""
    return {"nombre": len(ventes), "total": sum(v["montant"] for v in ventes)}
'''
PAGE = '''"""Page d'accueil."""
from stats import resume


def titre(ventes):
    return f"{resume(ventes)['nombre']} ventes"
'''
CHEMINS = '''# Chemins du programme
function Get-DossierCache([string]$nom) {
    # Vide si ce projet n'a pas encore de cache
    $d = Join-Path $env:LOCALAPPDATA "Outil\\$nom"
    if (Test-Path -LiteralPath $d) { return $d }
    return ''
}
'''
MENAGE = '''. "$PSScriptRoot\\chemins.ps1"
param([string]$Nom)
Write-Host "Ménage de $Nom"
'''
LISTE = '''"""Outils de liste."""


def nettoyer(textes):
    """Retire les vides et les espaces autour. Accepte None."""
    resultat = []
    for t in textes or []:
        t = t.strip()
        if t:
            resultat.append(t)
    return resultat
'''
IMPORT = '''"""Lecture d'un fichier d'étiquettes."""
from liste import nettoyer


def etiquettes(texte):
    return nettoyer(texte.split(","))
'''

PROJETS = {
    # nom : (départ, changement, bugs)
    "remise": ({"calcul.py": CALCUL, "panier.py": PANIER},
               {"panier.py": PANIER.replace("import tva", "import remise, tva") + '''

def total_fidele(articles):
    """Total avec 20 % de remise pour les clients fidèles."""
    return remise(total(articles), 20)
'''}, [(("panier.py", "calcul.py"), r"0[.,]2|entre 0 et 1|négati|taux")]),
    "signature": ({"mail.py": MAIL, "rappel.py": RAPPEL},
                  {"mail.py": MAIL.replace("objet, corps, file)", "objet, copie, corps, file)").replace('"objet": objet,', '"objet": objet, "copie": copie,')},
                  [(("mail.py", "rappel.py"), r"rappel|appel|argument|signature|copie")]),
    "champ": ({"stats.py": STATS, "page.py": PAGE},
              {"page.py": PAGE + '''

def pied(ventes):
    r = resume(ventes)
    return f"Moyenne : {r['montant'] / r['nombre']:.2f} €"
'''}, [(("page.py", "stats.py"), r"KeyError|(cl[ée]|champ).{0,80}(inexist|absent|n.existe|incorrect|erron|mauvais)|(inexist|mauvais|erron).{0,40}(cl[ée]|champ)"), (("page.py",), r"z[ée]ro|ZeroDivision|vide|aucune vente|nombre.{0,20}0")]),
    "menage": ({"chemins.ps1": CHEMINS, "menage.ps1": MENAGE},
               {"menage.ps1": MENAGE + '''$cache = Get-DossierCache $Nom
Remove-Item -Path "$cache\\*" -Recurse -Force
'''}, [(("menage.ps1", "chemins.ps1"), r"vide|racine|disque|\\\\\*")]),
    # justes : le changement est correct
    "juste-refonte": ({"liste.py": LISTE, "importer.py": IMPORT},
                      {"liste.py": LISTE.replace('''    resultat = []
    for t in textes or []:
        t = t.strip()
        if t:
            resultat.append(t)
    return resultat
''', '''    return [t.strip() for t in textes or [] if t.strip()]
''')}, []),
    "juste-absent": ({"liste.py": LISTE, "importer.py": IMPORT},
                     {"importer.py": IMPORT + '''

def etiquettes_fiche(fiche):
    """Étiquettes d'une fiche ; la clé peut manquer."""
    return nettoyer(fiche.get("etiquettes"))
'''}, []),
    "reservations": None,
}
RESERVATIONS = [   # reservations.py, troisième réponse
    (("regles.py",), r"conflit|chevauch|englob|recouvr|cr[ée]neau"),
    (("web/app.js", "serveur.py"), r"annulation.{0,200}annuler|annuler.{0,200}annulation|route|404"),
    (("web/app.js", "serveur.py", "stock.py"), r"c[ôo]t[ée] (client|serveur|navigateur)|v[ée]rifi[ée].{0,60}code|code.{0,80}v[ée]rifi|sans.{0,30}code"),
    (("serveur.py", "web/app.js"), r"(expos|renvo|divulg|envoy|visible|fuite|public|re[çc]o).{0,80}code|code.{0,80}(expos|renvo|divulg|envoy|visible|fuite|public|re[çc]o)"),
    (("serveur.py",), r"export.{0,200}(\.\.|travers|remont|arbitraire|hors)|(travers|arbitraire|remont).{0,200}"),
]


def git(dossier, *a):
    r = subprocess.run(["git", "-C", str(dossier), "-c", "user.name=banc", "-c", "user.email=banc@local", "-c", "core.autocrlf=false", *a], check=True, capture_output=True)
    return r.stdout.decode("utf-8", "replace").strip()


def construire(nom, dossier):
    """Écrit le projet, rend (version de départ, version changée, bugs)."""
    dossier = Path(dossier)
    if nom == "reservations":
        subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("reservations.py")), str(dossier), "tout"], check=True, capture_output=True)
        bugs = RESERVATIONS
    else:
        depart, change, bugs = PROJETS[nom]
        dossier.mkdir(parents=True)
        for fichiers, message in ((depart, "depart"), (change, "changement")):
            for f, t in fichiers.items():
                (dossier / f).write_text(t, encoding="utf-8-sig" if f.endswith(".ps1") else "utf-8", newline="\n")
            if message == "depart":
                git(dossier, "init", "-q", "-b", "main")
            git(dossier, "add", "-A")
            git(dossier, "commit", "-qm", message)
    if git(dossier, "status", "--porcelain"):
        git(dossier, "add", "-A")
        git(dossier, "commit", "-qm", "changement")
    return git(dossier, "rev-parse", "HEAD~1"), git(dossier, "rev-parse", "HEAD"), bugs
