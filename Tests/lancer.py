"""Lance les tests du HUB IA, en parallele, sans modele ni serveur.

  python Tests/lancer.py            tests rapides (syntaxe des scripts, Python, JavaScript, PowerShell sans fenetre) : ~30 s
  python Tests/lancer.py --tout     en plus, les tests d'interface dans un hub d'essai hors ecran : ~1 min
  python Tests/lancer.py --liste    montre ce qui serait lance

Sortie 0 si tout passe, 1 sinon (le journal des echecs est affiche). Le crochet git Tests/crochets/pre-commit lance la
version rapide avant chaque commit. Trois hubs d'essai au plus tournent ensemble (dossiers et verrous separes).
"""
import json
import argparse
import concurrent.futures as cf
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
TESTS = RACINE / "Tests"
SANS_FENETRE = 0x08000000 if os.name == "nt" else 0
POWERSHELL = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass"]
LANCEUR = RACINE / "Qwen pour Claude" / "qwen-lanceur.ps1"

# Utilisent Node, le moteur ou les modeles installes dans Données : impossibles dans une copie de travail git (worktree)
OUTILS = RACINE / "Données" / "GodotMCP"
AVEC_DONNEES = {"test_code_mode.py", "test_langages.py", "test_mini_agents.py", "test_relecture_repos.py"}
# PowerShell sans fenetre ; {tmp} = dossier temporaire propre au test
PS_SEULS = {"test_code_mode.ps1": [], "test_accord.ps1": [], "test_delegation.ps1": [], "test_relecture_claude.ps1": [], "test_demarrage.ps1": [], "test_cache_discussions.ps1": [], "test_liberer_carte.ps1": [], "test_garde_fous.ps1": [], "test_protections.ps1": [], "test_suivi.ps1": [], "test_relecture_suivi.ps1": [],
            "test_arret_serveur.ps1": [], "test_git_projet.ps1": [], "test_frise.ps1": [], "test_git_auto.ps1": [], "test_relecture_moteur.ps1": [], "test_controles_relecture.ps1": [],
            "test_ouverture.ps1": [], "test_mise_a_jour.ps1": [], "test_voix_etat.ps1": [],
            "test_installateur.ps1": ["-Dossier", "{tmp}"]}
# Longs, sans verrou commun : avec --tout seulement
PS_LONGS = {"test_essai_complet.ps1": ["-Dossier", "{tmp}"]}
PS_VOIX = {"test_freefall_voix.ps1": ["-TempDir", "{tmp}"]}
# Dans le hub d'essai (qwen-lanceur.ps1 -Test) ; plusieurs scripts = meme hub, dans cet ordre
PS_HUB = [["test_interface.ps1"], ["test_navigation.ps1"], ["test_discussion_integree.ps1"], ["test_freefall.ps1"],
          ["test_pilotage.ps1", "test_performance_hub.ps1"], ["test_tactile.ps1"], ["test_reglages.ps1", "test_fenetre_carte.ps1", "test_reactivite.ps1"], ["test_vitesse.ps1"], ["test_missions.ps1"], ["test_fil.ps1"], ["test_petit_pc.ps1"], ["test_autorisations.ps1"], ["test_tuto.ps1"], ["test_fichiers.ps1"], ["test_modifs.ps1"], ["test_rendu.ps1"], ["test_constats.ps1"], ["test_git_discussion.ps1"], ["test_trace.ps1"], ["test_accueil.ps1"], ["test_avant_accord.ps1"],
          ["test_cadrans.ps1"], ["test_etapes.ps1"], ["test_lecture_seule.ps1"], ["test_brouillons.ps1"], ["test_palette.ps1"], ["test_historique.ps1", "test_versions.ps1"], ["test_pannes.ps1", "test_ergonomie.ps1"]]
# Mesures de vitesse : un hub d'essai seul, quand tous les autres tests sont finis
PS_BUDGETS = ["test_budgets.ps1"]
# hub d'essai sur un autre PC : portable sans carte graphique, aucun modele installe
PETIT_PC = {"arch": "x64", "gpu": {"nom": "Intel(R) Iris(R) Xe Graphics", "fabricant": "intel", "vram": 0.1, "pilote": "31.0", "smi": False},
            "ram": 16, "processeur": "13th Gen Intel(R) Core(TM) i5-1335U", "coeurs": 10, "logiques": 12, "backend": "cpu"}

SYNTAXE = r"""
$ErrorActionPreference = 'Stop'; $n = 0; $ko = 0
foreach ($d in 'Qwen pour Claude', 'Labo LLM', 'Installateur', 'Tests') {
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $env:HUB_RACINE $d) -Recurse -Filter *.ps1 -File) {
        if ($f.FullName -match '\\(resultats|taches|communs)\\') { continue }
        $n++; $b = [IO.File]::ReadAllBytes($f.FullName)
        $bom = $b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191
        $accents = [Text.Encoding]::GetEncoding(28591).GetString($b) -match '[\x80-\xFF]'
        $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
        if (-not $bom -and $accents) { $ko++; "$($f.Name) : accents sans BOM UTF-8 (Windows PowerShell les lira de travers)" }
        foreach ($x in @($e | Select-Object -First 3)) { $ko++; "$($f.Name):$($x.Extent.StartLineNumber) : $($x.Message)" }
    }
}
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $env:HUB_RACINE 'Qwen pour Claude\hub') -Filter *.xaml -File) {
    $n++; $t = [IO.File]::ReadAllText($f.FullName).Replace('__STYLES__', '')
    $ns = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
    try { [void][xml]$t } catch { try { [void][xml]"<r $ns>$t</r>" } catch { $ko++; "$($f.Name) : $($_.Exception.Message)" } }
}
"$n scripts et pages verifies, $ko probleme(s)"
exit [int]($ko -gt 0)
"""


def node():
    """Node du hub ; dans une copie de travail git (worktree), celui du dossier principal."""
    bases = [RACINE]
    try:
        r = subprocess.run(["git", "-C", str(RACINE), "rev-parse", "--path-format=absolute", "--git-common-dir"], capture_output=True, text=True,
                           encoding="utf-8", creationflags=SANS_FENETRE)
        bases += [Path(r.stdout.strip()).parent] if r.returncode == 0 else []
    except OSError:
        pass
    trouve = [f for b in bases for f in sorted((b / "Données" / "GodotMCP").glob("node-v*/node.exe"), reverse=True)]
    return str(trouve[0]) if trouve else shutil.which("node")


def executer(nom, cmd, limite, env=None):
    t0 = time.time()
    propre = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}      # poses par git pendant un commit
    e = {**propre, "PYTHONIOENCODING": "utf-8", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONPATH": str(RACINE),
         "HUB_RACINE": str(RACINE), **(env or {})}
    try:
        r = subprocess.run(cmd, cwd=RACINE, env=e, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=limite, creationflags=SANS_FENETRE)
        code, sortie = r.returncode, r.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as x:
        code, sortie = "limite", (x.stdout or b"").decode("utf-8", "replace") + f"\narrete apres {limite} s"
    except OSError as x:
        code, sortie = "absent", str(x)
    return nom, code, time.time() - t0, sortie


def hub_essai(scripts, tmp):
    """Un hub d'essai ; il ecrit fini.txt a la fin, erreurs.txt en cas d'echec."""
    nom = " + ".join(scripts)
    d = Path(tmp) / Path(scripts[0]).stem
    d.mkdir(parents=True, exist_ok=True)
    suite = d / "suite.ps1"
    suite.write_text("\n".join(f". '{TESTS / s}'" for s in scripts), encoding="utf-8-sig")
    env = {}
    if scripts[0] == "test_petit_pc.ps1":
        (d / "modeles").mkdir(exist_ok=True)
        (d / "machine.json").write_text(json.dumps(PETIT_PC), encoding="utf-8")
        env = {"HUB_FAUSSE_MACHINE": str(d / "machine.json"), "HUB_FAUX_MODELES": str(d / "modeles")}
    nom, code, duree, sortie = executer(nom, [*POWERSHELL, "-STA", "-File", str(LANCEUR), "-Test", str(d), "-TestScript", str(suite)], 120, env)
    err = d / "erreurs.txt"
    if err.exists():
        code, sortie = 1, sortie + err.read_text(encoding="utf-8-sig", errors="replace")
    elif code == 2:
        sortie += "un hub d'essai utilise deja ce dossier"
    elif code == 0 and not (d / "fini.txt").exists():
        code, sortie = 1, sortie + "le hub d'essai s'est ferme avant la fin"
    return nom, code, duree, sortie


def plan(tmp, tout):
    seuls = [("syntaxe", [*POWERSHELL, "-Command", SYNTAXE], 90)]
    seuls += [(f.name, [sys.executable, "-B", str(f)], 100) for f in sorted(TESTS.glob("test_*.py"))
              if OUTILS.exists() or f.name not in AVEC_DONNEES]
    n = node()
    seuls += [(f.name, [n, str(f)], 60) for f in sorted(TESTS.glob("test_*.js")) if n]
    for s, a in {**PS_SEULS, **({**PS_VOIX, **PS_LONGS} if tout else {})}.items():
        if (TESTS / s).exists():
            seuls.append((s, [*POWERSHELL, "-File", str(TESTS / s), *[x.replace("{tmp}", str(Path(tmp) / Path(s).stem)) for x in a]], 220 if s in PS_LONGS else 100))
    connus = {*PS_SEULS, *PS_VOIX, *PS_LONGS, *(s for g in PS_HUB for s in g), *PS_BUDGETS}
    oublies = [f.name for f in TESTS.glob("test_*.ps1") if f.name not in connus]
    return seuls, (PS_HUB if tout else []), oublies


def main():
    a = argparse.ArgumentParser(description="Tests du HUB IA")
    a.add_argument("--tout", action="store_true", help="avec les tests d'interface (hub d'essai hors ecran)")
    a.add_argument("--liste", action="store_true")
    a = a.parse_args()
    for flux in (sys.stdout, sys.stderr):
        flux.reconfigure(encoding="utf-8", errors="replace")
    t0 = time.time()
    with tempfile.TemporaryDirectory(prefix="hub-tests-", ignore_cleanup_errors=True) as tmp:
        seuls, hub, oublies = plan(tmp, a.tout)
        if a.liste:
            print("\n".join([x[0] for x in seuls] + [" + ".join(g) for g in hub] + (PS_BUDGETS if a.tout else [])))
            return 0
        with cf.ThreadPoolExecutor(6) as ex, cf.ThreadPoolExecutor(3) as ex_hub:
            f = [ex.submit(executer, *x) for x in seuls] + [ex_hub.submit(hub_essai, g, tmp) for g in hub]
            res = [x.result() for x in f]
        if a.tout:
            res.append(hub_essai(PS_BUDGETS, tmp))
            mesures = Path(tmp) / "test_budgets" / "budgets.txt"
            if mesures.exists():
                print("Vitesse :\n" + "\n".join("  " + l for l in mesures.read_text(encoding="utf-8").splitlines()) + "\n")
    ko = [r for r in res if r[1] != 0]
    for nom, code, duree, sortie in sorted(res, key=lambda r: -r[2])[:3] if not ko else []:
        print(f"  {duree:5.1f} s  {nom}")
    for nom, code, duree, sortie in ko:
        print(f"\nECHEC {nom} (code {code}, {duree:.0f} s)\n" + "\n".join("    " + l for l in sortie.strip().splitlines()[-25:]))
    if not OUTILS.exists():
        print("\nNON LANCES, car cette copie n'a pas les outils de Données : " + ", ".join(sorted(AVEC_DONNEES)))
    if not node():
        print("\nNON LANCES, car Node.js est introuvable : " + ", ".join(sorted(f.name for f in TESTS.glob("test_*.js"))))
    if oublies:
        print("\nATTENTION : tests jamais lances, a ranger dans Tests/lancer.py : " + ", ".join(oublies))
    print(f"\n{len(res) - len(ko)}/{len(res)} tests passent en {time.time() - t0:.0f} s" + ("" if a.tout else " (interface : --tout)"))
    return 1 if ko or oublies else 0


if __name__ == "__main__":
    sys.exit(main())
