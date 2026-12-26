"""Tuto video, etape 1 : la voix (Qwen3-TTS VoiceDesign, licence Apache 2.0, dans Données/Voix).

  python voix.py essais   --travail T [--qui homme,femme] [--prises 3] [--graine 1]   plusieurs lectures completes du texte
  python voix.py decouper --travail T --prise homme-2                         une phrase = un fichier, posee sur le tempo

Tout le texte est lu d'une traite (la voix reste la meme), puis coupe aux silences. Ecrit voix.json : durees et phrases.
"""
import argparse, json, math, sys, time
from pathlib import Path
import numpy as np
import soundfile as sf

ICI = Path(__file__).resolve().parent
MODELE = ICI.parent.parent / "Données" / "Voix" / "modele"
COMMUN = ("Native French speaker from Paris, perfect standard French pronunciation, no foreign accent. Sounds like a real human actor in a studio, close to "
          "the microphone: natural conversational delivery, subtle breaths, varied rhythm, meaningful emphasis on key words, a hint of a smile. "
          "Never shouting, never exaggerated, never monotone. Fluid, fairly brisk pace with short pauses between sentences. Clean dry recording, no noise, no music.")
VOIX = {"homme": "A French man in his late thirties with a deep, low-pitched, warm baritone voice, slightly husky. Calm confidence, like a well-known actor narrating a premium product film. " + COMMUN,
        "bande": "A French male movie-trailer narrator with a deep, resonant, low-pitched voice. Intimate and powerful, controlled intensity, cinematic, yet warm and human. " + COMMUN,
        "annonce": "A French male movie-trailer narrator in his forties with a very deep, resonant, low-pitched, slightly gravelly voice. Controlled power and tension, short "
                   "punchy sentences, each one landing with weight, a clear pause after every sentence, cinematic and confident. " + COMMUN,
        "femme": "A French woman in her thirties with a warm, velvety, low to medium-pitched voice. Confident and elegant, like an actress narrating a premium product film. " + COMMUN}


def scenes():
    return json.loads((ICI / f"{a.scenario}.json").read_text("utf-8"))


def niveau(x, sr, pas=0.01):
    n = int(sr * pas); m = len(x) // n
    return 20 * np.log10(np.sqrt((x[:m * n].reshape(m, n) ** 2).mean(1)) + 1e-6)


def silences(x, sr):
    """Creux de la voix : (debut, fin) en secondes."""
    d = niveau(x, sr); seuil = np.percentile(d, 95) - 34; calme = d < seuil; r, i = [], 0
    while i < len(calme):
        if calme[i]:
            j = i
            while j < len(calme) and calme[j]:
                j += 1
            if j - i >= 7:
                r.append((i * 0.01, j * 0.01))
            i = j
        else:
            i += 1
    return r


def couper(x, sr, textes):
    """Associe chaque phrase a un passage : durees attendues d'apres le nombre de lettres, coupes dans les silences les plus longs."""
    s = silences(x, sr); debut = s[0][1] if s and s[0][0] < 0.02 else 0.0
    fin = s[-1][0] if s and s[-1][1] > len(x) / sr - 0.05 else len(x) / sr
    trous = [t for t in s if t[0] > debut + 0.05 and t[1] < fin - 0.05]
    poids = np.array([len(t) + 5.0 for t in textes]); n = len(textes)
    if len(trous) < n - 1:
        return None, 1e9
    parole = lambda a, b: (b - a) - sum(max(0, min(b, q) - max(a, p)) for p, q in trous)
    vitesse = parole(debut, fin) / poids.sum()
    bords = [(debut, debut)] + trous + [(fin, fin)]; m = len(bords); inf = 1e18
    cout = np.full((n + 1, m), inf); ou = np.zeros((n + 1, m), int); cout[0][0] = 0
    for k in range(1, n + 1):
        for j in range(k, m if k == n else m - 1):
            if k == n and j != m - 1:
                continue
            for i in range(k - 1, j):
                if cout[k - 1][i] >= inf:
                    continue
                att = poids[k - 1] * vitesse; ecart = (parole(bords[i][1], bords[j][0]) - att) / math.sqrt(att)
                trou = 0 if j == m - 1 else 0.25 / (bords[j][1] - bords[j][0])
                c = cout[k - 1][i] + 6 * ecart ** 2 + 0.25 * trou
                if c < cout[k][j]:
                    cout[k][j], ou[k][j] = c, i
    j = m - 1; r = []
    for k in range(n, 0, -1):
        i = ou[k][j]; r.append((bords[i][1], bords[j][0])); j = i
    return r[::-1], float(cout[n][m - 1])


def resserrer(y, sr, garde=0.20):
    """Raccourcit les silences au milieu d'une phrase, sans toucher a la voix (fondu de 10 ms a chaque raccord)."""
    r, i, f = y[:0].copy(), 0, int(0.010 * sr); pente = np.linspace(0, 1, f, dtype=y.dtype)
    for p, q in silences(y, sr):
        if p < 0.1 or q > len(y) / sr - 0.15 or q - p <= garde:
            continue
        a, c = int((p + garde / 2) * sr), int((q - garde / 2) * sr); bout = y[i:a + f].copy(); bout[-f:] = bout[-f:] * (1 - pente) + y[c - f:c] * pente
        r = np.concatenate([r, bout]); i = c
    return np.concatenate([r, y[i:]])


def essais(a):
    import torch
    from qwen_tts import Qwen3TTSModel
    d = Path(a.travail) / "prises"; d.mkdir(parents=True, exist_ok=True)
    ph = [p["dit"] for s in scenes()["scenes"] for p in s["phrases"]]
    texte = "\n".join(" ".join(p["dit"] for p in s["phrases"]) for s in scenes()["scenes"])
    m = Qwen3TTSModel.from_pretrained(str(MODELE), device_map="cuda:0", dtype=torch.bfloat16, attn_implementation="sdpa")
    noms = [f"{q}-{g}" for q in a.qui.split(",") for g in range(1, a.prises + 1)]; pas = [0]; t0 = time.time()

    def suivi(*_):
        pas[0] += 1
        if pas[0] % 100 == 0:
            print(f"  {pas[0] / 12.5:.0f} s de voix en {time.time() - t0:.0f} s", flush=True)
    m.model.talker.model.register_forward_hook(suivi)
    entier = m.model.speech_tokenizer.decode

    def une_par_une(codes):   # la conversion en son d'un lot entier deborde des 8 Go de la carte
        r = []
        for n, c in zip(noms, codes):
            torch.cuda.empty_cache(); (x,), sr = entier([c]); sf.write(d / f"{n}.wav", np.asarray(x, dtype=np.float32), sr); r.append(x)
        return r, sr
    m.model.speech_tokenizer.decode = une_par_une
    torch.manual_seed(a.graine); torch.cuda.manual_seed_all(a.graine)                        # en un seul lot : la carte travaille a plein
    w, sr = m.generate_voice_design(text=[texte] * len(noms), language=["French"] * len(noms), instruct=[VOIX[n.split("-")[0]] for n in noms], max_new_tokens=1050)
    for n, x in zip(noms, w):
        x = np.asarray(x, dtype=np.float32); _, c = couper(x, sr, ph)
        print(f"{n} : {len(x) / sr:.1f} s, {sr} Hz, decoupe {c:.1f}, memoire {torch.cuda.max_memory_allocated() / 2**30:.1f} Gio", flush=True)


def decouper(a):
    sc = scenes(); T = Path(a.travail); x, sr = sf.read(T / "prises" / f"{a.prise}.wav", dtype="float32"); demi = sc["tempo"] / 2
    ph = [p["dit"] for s in sc["scenes"] for p in s["phrases"]]; morceaux, c = couper(x, sr, ph)
    if morceaux is None:
        sys.exit("Decoupe impossible : trop peu de silences")
    d = T / "voix"; d.mkdir(exist_ok=True); sortie, k = {}, 0
    for s in sc["scenes"]:
        noir = s["entree"] == "noir" and "signature" not in sc   # la bande-annonce va plus vite
        grille = sc["tempo"] if noir else demi
        t = sc["tempo"] if noir else 2 * sc["tempo"] if s.get("titre") else demi; liste = []
        for i, p in enumerate(s["phrases"]):
            u, v = morceaux[k]; k += 1; u, v = max(0, u - 0.05), v + 0.09
            if p.get("saute"):
                continue
            y = resserrer(x[int(u * sr):int(v * sr)], sr); f = int(0.012 * sr); y[:f] *= np.linspace(0, 1, f); y[-f:] *= np.linspace(1, 0, f)
            if s["id"] == "accroche" and i == len(s["phrases"]) - 1:
                t = math.ceil(t / (4 * sc["tempo"]) - 1e-6) * 4 * sc["tempo"]                # le logo tombe sur une mesure
            if s["id"] == "fin" and i == len(s["phrases"]) - 1:
                t = math.ceil(t / sc["tempo"] - 1e-6) * sc["tempo"]
            nom = f"{s['id']}-{len(liste) + 1}.wav"; sf.write(d / nom, y, sr); duree = len(y) / sr
            liste.append({"f": nom, "t": round(t, 3), "fin": round(t + duree, 3), "dit": p["dit"]})
            t = math.ceil((t + duree + 0.06) / grille - 1e-6) * grille
        sortie[s["id"]] = {"duree": liste[-1]["fin"], "phrases": liste}
    (T / "voix.json").write_text(json.dumps(sortie, ensure_ascii=False, indent=1), "utf-8")
    print(f"Voix {a.prise} : {k} phrases, {sum(v['duree'] for v in sortie.values()):.1f} s, decoupe {c:.1f}")
    for s in sortie.values():
        for p in s["phrases"]:
            print(f"  {p['f']:16} {p['fin'] - p['t']:5.2f} s  {len(p['dit']) / (p['fin'] - p['t']):5.1f} lettres/s  {p['dit']}")


if __name__ == "__main__":
    a = argparse.ArgumentParser(); a.add_argument("quoi", choices=["essais", "decouper"]); a.add_argument("--travail", required=True)
    a.add_argument("--qui", default="homme,bande,femme"); a.add_argument("--prises", type=int, default=2); a.add_argument("--graine", type=int, default=1); a.add_argument("--prise", default="homme-1"); a.add_argument("--scenario", default="scenario")
    a = a.parse_args(); sys.stdout.reconfigure(encoding="utf-8"); globals()[a.quoi](a)
