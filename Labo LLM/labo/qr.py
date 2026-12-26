"""QR code (norme ISO 18004), sans bibliotheque : mode octets, versions 1 a 10, correction M (ou L, Q, H).
Sert a l'acces depuis le telephone : l'iPhone scanne l'adresse du Labo avec le code d'acces.

    qr.matrice("http://...")  -> liste de lignes de booleens (True = module noir), sans marge
    qr.svg("http://...")      -> image SVG (marge de 4 modules)
"""

# blocs de correction d'erreur : [niveau][version] (index 0 inutilise)
_ECC = {
    "L": [-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18],
    "M": [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26],
    "Q": [-1, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24],
    "H": [-1, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28],
}
_BLOCS = {
    "L": [-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4],
    "M": [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5],
    "Q": [-1, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8],
    "H": [-1, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8],
}
_FORMAT = {"L": 1, "M": 0, "Q": 3, "H": 2}
VERSION_MAX = 10


def _modules_bruts(v):
    r = (16 * v + 128) * v + 64
    if v >= 2:
        n = v // 7 + 2
        r -= (25 * n - 10) * n - 55
        if v >= 7:
            r -= 36
    return r


def _octets_donnees(v, niv):
    return _modules_bruts(v) // 8 - _ECC[niv][v] * _BLOCS[niv][v]


def _mul(x, y):
    z = 0
    for i in reversed(range(8)):
        z = (z << 1) ^ ((z >> 7) * 0x11D)
        z ^= ((y >> i) & 1) * x
    return z


def _diviseur(degre):
    r = [0] * (degre - 1) + [1]
    racine = 1
    for _ in range(degre):
        for j in range(degre):
            r[j] = _mul(r[j], racine)
            if j + 1 < degre:
                r[j] ^= r[j + 1]
        racine = _mul(racine, 0x02)
    return r


def _reste(donnees, div):
    r = [0] * len(div)
    for b in donnees:
        f = b ^ r.pop(0)
        r.append(0)
        for i, c in enumerate(div):
            r[i] ^= _mul(c, f)
    return r


def _bit(x, i):
    return (x >> i) & 1 != 0


class _QR:
    def __init__(self, v, niv, octets, impose=None):
        self.v, self.niv = v, niv
        self.n = v * 4 + 17
        self.m = [[False] * self.n for _ in range(self.n)]
        self.fonction = [[False] * self.n for _ in range(self.n)]
        self._motifs()
        self._placer(self._entrelacer(octets))
        meilleur, pen = 0, None
        for masque in (range(8) if impose is None else ()):
            self._masque(masque)
            self._format(masque)
            p = self._penalite()
            if pen is None or p < pen:
                meilleur, pen = masque, p
            self._masque(masque)          # XOR : remet comme avant
        if impose is not None:
            meilleur = impose
        self._masque(meilleur)
        self._format(meilleur)
        self.masque = meilleur

    def _poser(self, x, y, noir):
        self.m[y][x] = noir
        self.fonction[y][x] = True

    def _motifs(self):
        n = self.n
        for i in range(n):
            self._poser(6, i, i % 2 == 0)
            self._poser(i, 6, i % 2 == 0)
        for cx, cy in ((3, 3), (n - 4, 3), (3, n - 4)):
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    x, y = cx + dx, cy + dy
                    if 0 <= x < n and 0 <= y < n:
                        self._poser(x, y, max(abs(dx), abs(dy)) not in (2, 4))
        pos = self._alignements()
        k = len(pos)
        for i in range(k):
            for j in range(k):
                if (i == 0 and j == 0) or (i == 0 and j == k - 1) or (i == k - 1 and j == 0):
                    continue
                for dy in range(-2, 3):
                    for dx in range(-2, 3):
                        self._poser(pos[i] + dx, pos[j] + dy, max(abs(dx), abs(dy)) != 1)
        self._format(0)                   # reserve les emplacements
        if self.v >= 7:
            r = self.v
            for _ in range(12):
                r = (r << 1) ^ ((r >> 11) * 0x1F25)
            bits = self.v << 12 | r
            for i in range(18):
                b = _bit(bits, i)
                a, c = n - 11 + i % 3, i // 3
                self._poser(a, c, b)
                self._poser(c, a, b)

    def _alignements(self):
        if self.v == 1:
            return []
        k = self.v // 7 + 2
        pas = (self.v * 8 + k * 3 + 5) // (k * 4 - 4) * 2
        r = [self.n - 7 - i * pas for i in range(k - 1)] + [6]
        return list(reversed(r))

    def _format(self, masque):
        d = _FORMAT[self.niv] << 3 | masque
        r = d
        for _ in range(10):
            r = (r << 1) ^ ((r >> 9) * 0x537)
        bits = (d << 10 | r) ^ 0x5412
        n = self.n
        for i in range(6):
            self._poser(8, i, _bit(bits, i))
        self._poser(8, 7, _bit(bits, 6))
        self._poser(8, 8, _bit(bits, 7))
        self._poser(7, 8, _bit(bits, 8))
        for i in range(9, 15):
            self._poser(14 - i, 8, _bit(bits, i))
        for i in range(8):
            self._poser(n - 1 - i, 8, _bit(bits, i))
        for i in range(8, 15):
            self._poser(8, n - 15 + i, _bit(bits, i))
        self._poser(8, n - 8, True)

    def _entrelacer(self, donnees):
        nb, lecc = _BLOCS[self.niv][self.v], _ECC[self.niv][self.v]
        brut = _modules_bruts(self.v) // 8
        courts = nb - brut % nb
        lcourt = brut // nb
        div = _diviseur(lecc)
        blocs, k = [], 0
        for i in range(nb):
            d = donnees[k:k + lcourt - lecc + (0 if i < courts else 1)]
            k += len(d)
            e = _reste(d, div)
            if i < courts:
                d = d + [0]
            blocs.append(d + e)
        r = []
        for i in range(len(blocs[0])):
            for j, b in enumerate(blocs):
                if i != lcourt - lecc or j >= courts:
                    r.append(b[i])
        return r

    def _placer(self, octets):
        n, i = self.n, 0
        droite = n - 1
        while droite >= 1:
            if droite == 6:
                droite = 5
            for vert in range(n):
                for j in range(2):
                    x = droite - j
                    monte = ((droite + 1) & 2) == 0
                    y = n - 1 - vert if monte else vert
                    if not self.fonction[y][x] and i < len(octets) * 8:
                        self.m[y][x] = _bit(octets[i >> 3], 7 - (i & 7))
                        i += 1
            droite -= 2

    def _masque(self, k):
        f = [lambda x, y: (x + y) % 2 == 0, lambda x, y: y % 2 == 0, lambda x, y: x % 3 == 0,
             lambda x, y: (x + y) % 3 == 0, lambda x, y: (x // 3 + y // 2) % 2 == 0,
             lambda x, y: x * y % 2 + x * y % 3 == 0, lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0,
             lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0][k]
        for y in range(self.n):
            for x in range(self.n):
                if not self.fonction[y][x] and f(x, y):
                    self.m[y][x] = not self.m[y][x]

    def _penalite(self):
        n, m, p = self.n, self.m, 0
        lignes = [m[y] for y in range(n)] + [[m[y][x] for y in range(n)] for x in range(n)]
        motif1 = [True, False, True, True, True, False, True, False, False, False, False]
        motif2 = motif1[::-1]
        for l in lignes:
            suite, c = 1, l[0]
            for i in range(1, n):
                if l[i] == c:
                    suite += 1
                else:
                    if suite >= 5:
                        p += suite - 2
                    suite, c = 1, l[i]
            if suite >= 5:
                p += suite - 2
            for i in range(n - 10):
                s = l[i:i + 11]
                if s == motif1 or s == motif2:
                    p += 40
        for y in range(n - 1):
            for x in range(n - 1):
                c = m[y][x]
                if c == m[y][x + 1] == m[y + 1][x] == m[y + 1][x + 1]:
                    p += 3
        noirs = sum(sum(1 for c in l if c) for l in m)
        total = n * n
        k = (abs(noirs * 20 - total * 10) + total - 1) // total - 1
        p += max(0, k) * 10
        return p


def matrice(texte, niveau="M", masque=None):
    """Plus petite version (1 a 10) qui contient le texte en mode octets."""
    data = texte.encode("utf-8")
    for v in range(1, VERSION_MAX + 1):
        nbits = 8 if v <= 9 else 16
        cap = _octets_donnees(v, niveau) * 8
        if 4 + nbits + len(data) * 8 <= cap:
            break
    else:
        raise ValueError("texte trop long pour un QR code (version 10 au plus)")
    bits = []

    def ajouter(val, n):
        for i in reversed(range(n)):
            bits.append((val >> i) & 1)
    ajouter(0b0100, 4)
    ajouter(len(data), nbits)
    for b in data:
        ajouter(b, 8)
    ajouter(0, min(4, cap - len(bits)))
    ajouter(0, (8 - len(bits) % 8) % 8)
    octets = [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)]
    pad = 0xEC
    while len(octets) < cap // 8:
        octets.append(pad)
        pad ^= 0xEC ^ 0x11
    q = _QR(v, niveau, octets, masque)
    return q.m


def svg(texte, niveau="M", marge=4, couleur="#000", fond="#fff"):
    m = matrice(texte, niveau)
    n = len(m) + 2 * marge
    chemin = "".join(f"M{x + marge},{y + marge}h1v1h-1z" for y, l in enumerate(m) for x, c in enumerate(l) if c)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {n} {n}" shape-rendering="crispEdges">'
            f'<rect width="{n}" height="{n}" fill="{fond}"/><path d="{chemin}" fill="{couleur}"/></svg>')
