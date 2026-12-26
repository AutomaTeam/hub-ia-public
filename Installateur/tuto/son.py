"""Tuto video, etape 3 : la bande-son. Musique et bruitages calcules ici (aucun droit d'auteur), cales sur le tempo et sur l'image.

  python son.py --travail T        lit film.json et voix.json, ecrit son.wav (48 kHz, stereo)
"""
import argparse, json
from pathlib import Path
import numpy as np
import soundfile as sf
from scipy.ndimage import maximum_filter1d, uniform_filter1d
from scipy.signal import butter, fftconvolve, resample_poly, sosfilt

SR = 48000
ICI = Path(__file__).resolve().parent
hasard = np.random.default_rng(7)
ACCORDS = [(55.00, (220.00, 261.63, 329.63, 440.00)), (43.65, (174.61, 220.00, 261.63, 440.00)),          # la mineur, fa
           (65.41, (196.00, 261.63, 329.63, 392.00)), (49.00, (196.00, 246.94, 293.66, 392.00))]          # do, sol


def filtre(x, f, genre="low", ordre=2):
    return sosfilt(butter(ordre, f, genre, fs=SR, output="sos"), x, axis=0)


def temps(d):
    return np.arange(int(d * SR)) / SR


def bruit(d):
    return hasard.standard_normal(int(d * SR))


def poser(piste, x, t, vol=1.0, pan=0.0):
    i = int(round(t * SR))
    if i < 0 or i >= len(piste):
        return
    if x.ndim == 1:
        x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.414
    n = min(len(x), len(piste) - i); piste[i:i + n] += vol * x[:n]


def reverbe(x, d=1.6, clair=5500):
    t = temps(d); ir = np.stack([bruit(d), bruit(d)], 1) * np.exp(-t * 4.2 / d * 1.6)[:, None]
    ir = filtre(filtre(ir, clair), 250, "high"); ir /= np.sqrt((ir ** 2).sum(0)); return fftconvolve(x, ir, axes=0)[:len(x)]


# ---------- instruments ----------
def grosse_caisse():
    t = temps(0.34); f = 47 + 130 * np.exp(-t * 38); x = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 9.5)
    return np.tanh(1.7 * x) * 0.8 + filtre(bruit(0.34), 3000, "high") * np.exp(-t * 300) * 0.12


def clap():
    t = temps(0.28); e = sum(np.where(t >= d, np.exp(-(t - d) * (170 if d < 0.02 else 24)), 0) for d in (0, 0.010, 0.021))
    return filtre(filtre(bruit(0.28), 1100, "high"), 7500) * e * 0.36


def charley(d=0.05, k=75):
    t = temps(d); return filtre(bruit(d), 7800, "high") * np.exp(-t * k) * 0.35


def basse(f, d):
    t = temps(d); x = 0.75 * np.sin(2 * np.pi * f * t) + 0.32 * filtre(np.sign(np.sin(2 * np.pi * f * 2 * t)) * 0.6, 520)
    return np.tanh(1.3 * x) * np.minimum(1, t / 0.006) * np.minimum(1, (d - t) / 0.03)


def note(f, d=0.42):
    t = temps(d); m = np.sin(2 * np.pi * 2 * f * t) * np.exp(-t * 16) * 1.6
    return np.sin(2 * np.pi * f * t + m) * np.exp(-t * 10.5) * np.minimum(1, t / 0.002)


def nappe(fs, d):
    t = temps(d); g = np.zeros((len(t), 2))
    for f in fs:
        for k, dt in enumerate((-9, -5, 0, 4, 8)):
            ph = (f * 2 ** (dt / 1200) * t + hasard.random()) % 1; p = (k - 2) / 2.6
            g[:, 0] += (2 * ph - 1) * (1 - p) / 2; g[:, 1] += (2 * ph - 1) * (1 + p) / 2
    return g * (np.minimum(1, t / 0.25) * np.minimum(1, (d - t) / 0.12))[:, None] / 11


def impact(d=2.2):
    t = temps(d); f = 34 + 75 * np.exp(-t * 11); x = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 2.6)
    return np.tanh(1.6 * x) * 0.9 + filtre(bruit(d), 2600) * np.exp(-t * 7) * 0.30


def montee(d):
    t = temps(d); k = t / d; x = bruit(d)
    r = filtre(filtre(x, 500, "high"), 1800) * (1 - k) + filtre(filtre(x, 2200, "high"), 9000) * k
    return (r * 0.34 + 0.12 * np.sin(2 * np.pi * np.cumsum(180 * 2 ** (2 * k)) / SR)) * k ** 2.2


def souffle(d=0.55):   # passage rapide de la fenetre
    t = temps(d); k = t / d; e = np.sin(np.pi * k ** 0.8) ** 2; x = bruit(d)
    g = filtre(filtre(x, 350, "high"), 2400) * (1 - k) + filtre(filtre(x, 900, "high"), 7000) * k; p = 1.4 * k - 0.7
    return np.stack([g * e * (1 - p) / 1.5, g * e * (1 + p) / 1.5], 1) * 0.55


def clic():
    t = temps(0.045); return (np.sin(2 * np.pi * 2300 * t) * np.exp(-t * 190) * 0.5 + filtre(bruit(0.045), 3500, "high") * np.exp(-t * 420) * 0.6)


def touche():
    t = temps(0.05); return filtre(filtre(bruit(0.05), 900, "high"), 5200) * np.exp(-t * (150 + 60 * hasard.random())) * 0.5 + np.sin(2 * np.pi * (190 + 40 * hasard.random()) * t) * np.exp(-t * 110) * 0.25


def carillon(fs=(659.25, 987.77)):   # c'est fait
    x = np.zeros(int(0.9 * SR))
    for k, f in enumerate(fs):
        t = temps(0.9 - 0.11 * k); x[int(0.11 * k * SR):][:len(t)] += (np.sin(2 * np.pi * f * t) + 0.3 * np.sin(4 * np.pi * f * t)) * np.exp(-t * 6)
    return x * 0.4


def cuivres(d=1.25, f=55.0):   # le grand « braam » des bandes-annonces
    t = temps(d); x = sum(((f * m * 2 ** (c / 1200) * t + hasard.random()) % 1) * 2 - 1 for m in (1, 1.5, 2) for c in (-11, -4, 5, 12)) / 6
    k = np.exp(-t * 3.2); x = filtre(x, 420) * (1 - k) + filtre(x, 2600) * k
    return np.tanh(2.6 * x) * np.minimum(1, t / 0.012) * np.exp(-t * 2.3)


def aspiration(d=0.55):   # tout est avale par le logo
    t = temps(d); k = t / d; x = bruit(d); return (filtre(filtre(x, 300, "high"), 2200) * (1 - k) + filtre(filtre(x, 1500, "high"), 10000) * k) * k ** 3 * 0.8


def main():
    a = argparse.ArgumentParser(); a.add_argument("--travail", required=True); a.add_argument("--scenario", default="scenario"); a = a.parse_args(); T = Path(a.travail)
    lire = lambda f: json.loads(Path(f).read_text("utf-8-sig"))
    film, voix, sc = lire(T / "film.json"), lire(T / "voix.json"), lire(ICI / f"{a.scenario}.json"); infos = {s["id"]: s for s in sc["scenes"]}
    annonce = "signature" in sc; b = sc["tempo"]; mesure = 4 * b; debut, t = {}, 0.0
    for s in film["scenes"]:
        debut[s["id"]] = t; t += s["duree"]
    total = t; N = int(total * SR); logo = debut["accroche"] + voix["accroche"]["phrases"][-1]["t"]
    final = debut["fin"] + voix["fin"]["phrases"][-1]["t"]; ids = [s["id"] for s in film["scenes"]]; pause = (debut["autoriser"], debut[ids[ids.index("autoriser") + 1]])   # la musique retient son souffle
    rythme = lambda t: logo - 1e-6 <= t < debut["fin"] - 1e-6 and not pause[0] - 1e-6 <= t < pause[1] - 1e-6

    voie = np.zeros((N, 2)); parole = np.zeros(N)
    for s in film["scenes"]:
        for p in voix[s["id"]]["phrases"]:
            x, sr = sf.read(T / "voix" / p["f"], dtype="float64"); x = resample_poly(x, SR, sr); i = int((debut[s["id"]] + p["t"]) * SR)
            poser(voie, x, debut[s["id"]] + p["t"]); parole[max(0, i - int(0.08 * SR)):i + len(x)] = 1
    voie = filtre(voie, 75, "high")
    pres = filtre(filtre(voie, 2500, "high"), 9000); voie = voie + 0.18 * pres                             # un peu de presence
    env = np.sqrt(np.maximum(filtre(voie[:, 0] ** 2, 12, ordre=1), 1e-9)); ref = np.sqrt((voie[parole > 0] ** 2).mean())
    gain = np.minimum(2.0, (np.maximum(env, 0.12 * ref) / ref) ** -0.38); voie *= gain[:, None]             # compression douce
    voie *= 0.137 / np.sqrt((voie[parole > 0] ** 2).mean())
    voie = voie + 0.05 * reverbe(voie, 0.7, 6500)

    # ---------- musique ----------
    bat, bas, har, mel = (np.zeros((N, 2)) for _ in range(4)); coups = []
    gc, cl = grosse_caisse(), clap(); m0 = int(round(logo / mesure)); nb = int(total / b) + 1
    for k in range(nb):
        t = k * b
        if rythme(t):
            coups.append(t); poser(bat, gc, t, 0.85)
            if k % 2 == 1:
                poser(bat, cl, t, 0.55)
            poser(bat, charley(0.11, 32), t + b / 2, 0.42, 0.25)
            for q in (0.25, 0.75):
                poser(bat, charley(), t + q * b, 0.20 + 0.06 * hasard.random(), -0.3)
        elif t < logo or pause[0] <= t < pause[1]:
            poser(bat, charley(), t, 0.16, 0.3); poser(bat, charley(), t + b / 2, 0.09, -0.3)
    for m in range(int(total / mesure) + 1):
        t = m * mesure; f, acc = ACCORDS[(m - m0) % 4]
        if t >= final - 1e-6:
            break
        d = min(mesure, final - t); poser(har, nappe(acc, d + 0.1), t, 0.55)
        for q in range(8):
            u = t + q * b / 2
            if u < final and rythme(u) and q % 8 not in (0,):
                poser(bas, basse(f * (2 if q in (3, 6) else 1), b / 2 * 0.92), u, 0.50)
        for q in range(16):
            u = t + q * b / 4
            if u < final and (u >= logo or q % 4 == 0):
                fq = acc[(q * 3 + (q // 4)) % 4] * (2 if q % 16 in (6, 11, 14) else 1)
                poser(mel, note(fq), u, 0.17 if rythme(u) else 0.11, 0.5 * np.sin(q * 1.7))
    d = total - final; t = temps(d); poser(har, nappe(ACCORDS[0][1], d) * np.exp(-t * 0.75)[:, None], final, 1.1)       # accord final, qui resonne
    poser(bas, basse(ACCORDS[0][0], d) * np.exp(-t * 1.1), final, 0.7)
    for k, fq in enumerate((440.0, 523.25, 659.25, 880.0, 1046.5)):
        poser(mel, note(fq, 0.9), final + k * b / 4, 0.24, 0.5 * (-1) ** k)
    retard = int(0.75 * b * SR); echo = np.zeros_like(mel)
    for k in range(1, 5):
        echo[k * retard:] += mel[:-k * retard][:, ::(-1 if k % 2 else 1)] * 0.42 ** k
    mel = mel + filtre(echo, 4200); mel = mel + 0.35 * reverbe(mel, 1.8)
    axe = np.arange(N) / SR; ouvert = np.interp(axe, [0, logo - 0.05, logo, pause[0], pause[0] + 0.4, pause[1] - 0.05, pause[1], final], [0.1, 0.55, 1, 1, 0.12, 0.6, 1, 1])[:, None]
    har = filtre(har, 480) * (1 - ouvert) + filtre(har, 5200) * ouvert; har = filtre(har, 140, "high"); har = har + 0.4 * reverbe(har, 2.0)
    pompe = np.ones(N)
    for t in coups:
        i = int(t * SR); n = min(int(0.34 * SR), N - i); pompe[i:i + n] = np.minimum(pompe[i:i + n], 0.25 + 0.75 * (np.arange(n) / (0.34 * SR)) ** 0.8)
    aigu = filtre(bat, 2000, "high")
    musique = bat * 0.62 + aigu * 1.5 + (bas * 0.50 + har * 1.25 + mel * 1.7) * pompe[:, None]
    musique = musique + 0.5 * filtre(musique, 3500, "high")                                                # de l'eclat, meme sur un portable

    # ---------- bruitages ----------
    fx = np.zeros((N, 2)); mont = min(logo, 2 * mesure); poser(fx, montee(mont), logo - mont, 0.55); poser(fx, montee(pause[1] - max(pause[0], pause[1] - mesure)), max(pause[0], pause[1] - mesure), 0.40)
    for p in voix["accroche"]["phrases"][:-1]:
        poser(fx, impact(1.3), debut["accroche"] + p["t"], 0.42)
    for t, v in ((logo, 0.85), (pause[1], 0.45), (final, 0.80)):
        poser(fx, impact(), t, v)
    for p in voix["fin"]["phrases"][:-1]:
        poser(fx, impact(1.0), debut["fin"] + p["t"], 0.38)
    if annonce:
        for k, p in enumerate(voix["accroche"]["phrases"][:-1]):
            poser(fx, cuivres(1.2, (55.0, 55.0, 65.41)[k]), debut["accroche"] + p["t"], 0.62)
        poser(fx, aspiration(), logo - 0.56, 0.9); poser(fx, cuivres(1.9), logo, 0.75); poser(fx, cuivres(1.6), pause[1], 0.45); poser(fx, cuivres(2.4), final, 0.75)
        for k in range(8):   # roulement avant chaque chute
            poser(fx, clap(), pause[1] - (8 - k) * b / 4, 0.10 + 0.05 * k)
        for k in range(24):   # les papiers se rangent un par un
            poser(fx, note((440.0, 523.25, 659.25, 783.99, 880.0)[k % 5] * (1 + k // 12), 0.16), debut["rangement"] + 0.22 + 0.026 * k, 0.16, k / 12 - 1); poser(fx, clic(), debut["rangement"] + 0.22 + 0.026 * k, 0.16, k / 12 - 1)
        p = debut["resultat"] + voix["resultat"]["phrases"][0]["t"] + 1.05; poser(fx, impact(1.2), p + 0.02, 0.6); poser(fx, cuivres(1.3), p + 0.02, 0.4); poser(fx, carillon(), p + 0.42, 0.24)
        p = debut["prive"] + voix["prive"]["phrases"][0]["t"]; poser(fx, impact(1.4), p, 0.6); poser(fx, clic(), p + 0.36, 0.9); poser(fx, touche(), p + 0.37, 1.2)
    poser(fx, carillon(), pause[1] + 0.02, 0.30); poser(fx, carillon((880.0, 1318.5)), final + 0.02, 0.22)
    for s in film["scenes"]:
        t0 = debut[s["id"]]
        if infos[s["id"]]["entree"] in ("vive", "ouverture"):
            poser(fx, souffle(), t0 - 0.24, 0.75)
        for k in s["souris"]:
            if k["clic"]:
                poser(fx, clic(), t0 + k["t"], 0.42)
        for k in s["touches"]:
            poser(fx, touche(), t0 + k["t"] + 0.12, 0.9); poser(fx, clic(), t0 + k["t"] + 0.12, 0.25)
        for t in s.get("frappes", []):
            poser(fx, touche(), t0 + t, 0.22 + 0.10 * hasard.random(), 0.3 * hasard.random() - 0.15)
    fx = fx + 0.22 * reverbe(fx, 1.5)

    lisse = filtre(np.concatenate([parole, np.zeros(SR)]), 3.0, ordre=1)[:N]; baisse = 10 ** ((-6.0 if annonce else -7.5) * np.clip(lisse, 0, 1) / 20)
    if annonce:   # un quart de seconde de vide, puis la chute
        musique *= (1 - ((np.arange(N) / SR > logo - 0.30) & (np.arange(N) / SR < logo)))[:, None]
    fondu = np.interp(axe, [0, 0.02, total - 0.9, total], [0, 1, 1, 0])
    mix = voie + (musique * 0.36 * baisse[:, None] + fx * 0.36 * (0.55 + 0.45 * baisse)[:, None]) * fondu[:, None]
    parle = parole > 0; r = lambda x: 20 * np.log10(np.sqrt((x[parle] ** 2).mean()) + 1e-9)
    print(f"Son : {total:.1f} s, logo a {logo:.1f} s ; pendant la voix, voix {r(voie):.1f} dB, musique {r(musique * 0.36 * baisse[:, None]):.1f} dB ; crete {np.abs(mix).max():.2f}")
    crete = maximum_filter1d(np.abs(mix).max(1), int(0.012 * SR)); lim = uniform_filter1d(np.minimum(1, 0.80 / np.maximum(crete, 1e-6)), int(0.010 * SR))
    mix = np.clip(mix * lim[:, None], -0.84, 0.84); sf.write(T / "son.wav", mix.astype(np.float32), SR, subtype="PCM_24")


if __name__ == "__main__":
    main()
