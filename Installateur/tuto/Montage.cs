// Tuto video, etape 4 : dessine chaque image (1920 x 1080, 60 par seconde) a partir de film.json et l'envoie a ffmpeg.
using System; using System.Collections.Generic; using System.Globalization; using System.IO; using System.Linq;
using System.Web.Script.Serialization; using System.Windows; using System.Windows.Media; using System.Windows.Media.Imaging;
public class Cle { public double T, X, Y, Z; public bool Clic; }
public class Cadre { public double T, Fin, X, Y, L, H; }
public class Plan { public double T; public string F; public bool Coupe; }
public class Phrase { public double T, Fin; public string Ecrit; }
public class Scene {
    public string Id, Chapitre, Titre, Entree; public double Debut, Duree;
    public List<Cle> Souris = new List<Cle>(), Camera = new List<Cle>(); public List<Phrase> Phrases = new List<Phrase>();
    public bool Noir { get { return Entree == "noir"; } } public bool Vive { get { return Entree == "vive"; } }
}
public class Montage {
    public const int W = 1920, H = 1080, Ips = 60;
    double cl, ch, temps, logo, final, pauseDe, pauseA; public double Duree; public List<Scene> Scenes = new List<Scene>();
    List<Plan> plans = new List<Plan>(); List<Cle> touches = new List<Cle>(); List<string> textesTouches = new List<string>(); List<Cadre> cadres = new List<Cadre>();
    string images; Dictionary<string, BitmapSource> cache = new Dictionary<string, BitmapSource>(); List<string> ordre = new List<string>();
    static readonly Rect Vue = new Rect(160, 34, 1600, 1600.0 * 790 / 1400);
    static readonly Color Vert = (Color)ColorConverter.ConvertFromString("#6FD6BB");
    static Brush B(string c) { var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(c)); b.Freeze(); return b; }
    static Brush Voile(byte a, Color c) { var b = new SolidColorBrush(Color.FromArgb(a, c.R, c.G, c.B)); b.Freeze(); return b; }
    static readonly Brush Clair = B("#F5F8FA"), Gris = B("#9AA6AF"), VertB = B("#6FD6BB"), VifB = B("#7FF0D0");
    static readonly Typeface Gras = new Typeface(new FontFamily("Segoe UI Variable Display, Segoe UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);
    static readonly Typeface Demi = new Typeface(new FontFamily("Segoe UI Variable Display, Segoe UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);
    static double D(object o) { return Convert.ToDouble(o, CultureInfo.InvariantCulture); }
    static double Borne(double x) { return Math.Max(0, Math.Min(1, x)); }
    static double Doux(double x) { x = Borne(x); return x * x * x * (x * (x * 6 - 15) + 10); }
    static double Vif(double x) { x = Borne(x); return x >= 1 ? 1 : 1 - Math.Pow(2, -10 * x); }            // part tres vite, se pose
    static double Zoom(double x) { return Doux(Math.Pow(Borne(x), 0.72)); }

    public Montage(string travail, string scenario) {
        images = Path.Combine(travail, "images");
        var js = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        Func<string, Dictionary<string, object>> lire = f => (Dictionary<string, object>)js.DeserializeObject(File.ReadAllText(f));
        var film = lire(Path.Combine(travail, "film.json")); var voix = lire(Path.Combine(travail, "voix.json")); var sce = lire(scenario); temps = D(sce["tempo"]);
        var textes = ((object[])sce["scenes"]).Cast<Dictionary<string, object>>().ToDictionary(s => (string)s["id"]);
        cl = D(film["largeur"]); ch = D(film["hauteur"]); double t0 = 0;
        foreach (Dictionary<string, object> s in (object[])film["scenes"]) {
            var sc = new Scene { Id = (string)s["id"], Debut = t0, Duree = D(s["duree"]) }; var x0 = textes[sc.Id];
            sc.Chapitre = (string)x0["chapitre"]; sc.Entree = (string)x0["entree"]; sc.Titre = x0.ContainsKey("titre") ? (string)x0["titre"] : "";
            var ph = (object[])((Dictionary<string, object>)voix[sc.Id])["phrases"]; var ec = (object[])x0["phrases"];
            for (int k = 0; k < ph.Length; k++) { var v = (Dictionary<string, object>)ph[k]; sc.Phrases.Add(new Phrase { T = D(v["t"]), Fin = D(v["fin"]), Ecrit = (string)((Dictionary<string, object>)ec[k])["ecrit"] }); }
            bool premier = true;
            foreach (Dictionary<string, object> x in (object[])s["images"]) { plans.Add(new Plan { T = t0 + D(x["t"]), F = (string)x["f"], Coupe = premier && sc.Entree != "" }); premier = false; }
            foreach (Dictionary<string, object> x in (object[])s["camera"]) sc.Camera.Add(new Cle { T = t0 + D(x["t"]), X = D(x["x"]), Y = D(x["y"]), Z = D(x["z"]) });
            foreach (Dictionary<string, object> x in (object[])s["souris"]) sc.Souris.Add(new Cle { T = t0 + D(x["t"]), X = D(x["x"]), Y = D(x["y"]), Clic = (bool)x["clic"] });
            foreach (Dictionary<string, object> x in (object[])s["touches"]) { touches.Add(new Cle { T = t0 + D(x["t"]) }); textesTouches.Add((string)x["texte"]); }
            foreach (Dictionary<string, object> x in (object[])s["cadres"]) cadres.Add(new Cadre { T = t0 + D(x["t"]), Fin = Math.Min(t0 + D(x["fin"]), t0 + sc.Duree), X = D(x["x"]), Y = D(x["y"]), L = D(x["l"]), H = D(x["h"]) });
            Scenes.Add(sc); t0 += sc.Duree;
        }
        Duree = t0; var a = Scenes[0]; logo = a.Debut + a.Phrases[a.Phrases.Count - 1].T; var z = Scenes[Scenes.Count - 1]; final = z.Debut + z.Phrases[z.Phrases.Count - 1].T;
        pauseDe = Scenes.First(s => s.Id == "autoriser").Debut; pauseA = Scenes.First(s => s.Id == "resultat").Debut;
    }
    BitmapSource Lire(string f) {
        BitmapSource b;
        if (cache.TryGetValue(f, out b)) return b;
        var bi = new BitmapImage(); bi.BeginInit(); bi.CacheOption = BitmapCacheOption.OnLoad; bi.UriSource = new Uri(Path.Combine(images, f)); bi.EndInit(); bi.Freeze();
        cache[f] = bi; ordre.Add(f); if (ordre.Count > 4) { cache.Remove(ordre[0]); ordre.RemoveAt(0); }
        return bi;
    }
    static FormattedText Texte(string s, Typeface p, double taille, Brush b) { return new FormattedText(s, CultureInfo.GetCultureInfo("fr-FR"), FlowDirection.LeftToRight, p, taille, b, null, TextFormattingMode.Ideal, 1.0); }
    static void Centre(DrawingContext dc, string s, Typeface p, double taille, Brush b, double y) { var f = Texte(s, p, taille, b); dc.DrawText(f, new Point(W / 2 - f.Width / 2, y)); }
    static Geometry fleche = Geometry.Parse("M0,0 L0,17 L4,13.4 L6.8,19.6 L9.6,18.4 L6.9,12.4 L12.2,12.2 Z");
    // une ligne centree, mot par mot ; *mot* = en couleur. quand(k, part) donne l'age du mot en secondes (negatif : pas encore dit)
    static void Mots(DrawingContext dc, string ligne, double taille, double y, double large, Func<double, double> age) {
        var mots = ligne.Split(' '); bool vert = false; var fs = new List<FormattedText>(); double total = 0, lettres = 0;
        foreach (var m in mots) {
            int et = m.Count(c => c == '*'); if (m.StartsWith("*")) vert = true; var f = Texte(m.Replace("*", ""), Gras, taille, vert ? VifB : Clair); if (et == 2 || (et == 1 && !m.StartsWith("*"))) vert = false;
            fs.Add(f); lettres += m.Replace("*", "").Length + 1;
        }
        double esp = taille * 0.27; foreach (var f in fs) total += f.WidthIncludingTrailingWhitespace; total += esp * (fs.Count - 1);
        double r = Math.Min(1, large / total), x = W / 2 - total * r / 2, dits = 0;
        for (int k = 0; k < fs.Count; k++) {
            double q = age(dits / lettres), l = fs[k].WidthIncludingTrailingWhitespace; dits += mots[k].Replace("*", "").Length + 1;
            if (q > 0) {
                double v = Vif(q / 0.26), e = r * (1.35 - 0.35 * v); double cx = x + l * r / 2, cy = y + fs[k].Height / 2;
                dc.PushOpacity(Borne(q / 0.07)); dc.PushTransform(new MatrixTransform(e, 0, 0, e, cx, cy + 16 * (1 - v)));
                dc.DrawText(fs[k], new Point(-l / 2, -fs[k].Height / 2)); dc.Pop(); dc.Pop();
            }
            x += (l + esp) * r;
        }
    }
    static void Eclats(DrawingContext dc, Point c, double q, int nb, double rayon, double duree) {
        if (q < 0 || q > duree) return; var h = new Random(5); double v = Vif(q / duree * 0.8), o = Math.Pow(1 - q / duree, 1.4);
        for (int k = 0; k < nb; k++) {
            double an = (k + h.NextDouble()) * 2 * Math.PI / nb, d = rayon * (0.35 + 0.65 * h.NextDouble()) * v, g = rayon / 110 * (0.5 + h.NextDouble());
            dc.PushOpacity(o * (0.35 + 0.65 * h.NextDouble())); dc.DrawEllipse(k % 4 == 0 ? Clair : VifB, null, new Point(c.X + d * Math.Cos(an), c.Y + d * Math.Sin(an)), Math.Max(1.5, g), Math.Max(1.5, g)); dc.Pop();
        }
    }
    bool Rythme(double t) { return t >= logo && t < Scenes[Scenes.Count - 1].Debut && !(t >= pauseDe && t < pauseA); }
    double Battement(double t) { double p = (t % temps) / temps; return Rythme(t) ? Math.Exp(-4.5 * p) : 0; }

    void Camera(Scene sc, double t, out double x, out double y, out double z) {
        Cle a = sc.Camera[0], b = a; foreach (var k in sc.Camera) { if (k.T <= t + 1e-6) { a = k; b = k; } else { b = k; break; } }
        double p = b.T > a.T ? Zoom((t - a.T) / Math.Min(0.85, b.T - a.T)) : 1;
        x = a.X + (b.X - a.X) * p; y = a.Y + (b.Y - a.Y) * p; z = (a.Z + (b.Z - a.Z) * p) * (1 + 0.012 * (t - sc.Debut) / sc.Duree);   // jamais tout a fait immobile
        double dx = cl / z / 2, dy = ch / z / 2; x = Math.Max(dx, Math.Min(cl - dx, x)); y = Math.Max(dy, Math.Min(ch - dy, y));
    }
    // la fenetre filmee, avec souris, cadres et touches
    void Fenetre(DrawingContext dc, double t, Scene sc) {
        double ts = t - sc.Debut, x, y, z; Camera(sc, t, out x, out y, out z); double e = Vue.Width / cl * z;
        Func<double, double, Point> P = (px, py) => new Point(Vue.X + Vue.Width / 2 + (px - x) * e, Vue.Y + Vue.Height / 2 + (py - y) * e);
        dc.PushClip(new RectangleGeometry(Vue, 16, 16));
        int i = Math.Max(0, plans.FindLastIndex(q => q.T <= t + 1e-6)); var place = new Rect(P(0, 0), P(cl, ch)); double fondu = plans[i].Coupe || i == 0 ? 1 : Borne((t - plans[i].T) / 0.10);
        if (fondu < 1) dc.DrawImage(Lire(plans[i - 1].F), place);
        dc.PushOpacity(fondu); dc.DrawImage(Lire(plans[i].F), place); dc.Pop();
        foreach (var c in cadres) {
            if (t < c.T || t >= c.Fin) continue; double v = Vif((t - c.T) / 0.35), a = Math.Min(Borne((t - c.T) / 0.08), Borne((c.Fin - t) / 0.12));
            var r = new Rect(P(c.X, c.Y), P(c.X + c.L, c.Y + c.H)); r.Inflate(6 + 34 * (1 - v), 6 + 34 * (1 - v)); double halo = 60 + 60 * Battement(t);
            dc.PushOpacity(a); dc.DrawRoundedRectangle(null, new Pen(Voile((byte)halo, Vert), 14), r, 14, 14); dc.DrawRoundedRectangle(null, new Pen(VifB, 4), r, 12, 12); dc.Pop();
        }
        if (sc.Souris.Count > 0) {   // la souris attend, puis file vers le repere suivant
            Cle a = sc.Souris[0], b = a; foreach (var k in sc.Souris) { if (k.T <= t) { a = k; b = k; } else { b = k; break; } }
            double d = Math.Min(0.5, b.T - a.T), p = d > 0 ? Doux((t - (b.T - d)) / d) : 1; var pt = P(a.X + (b.X - a.X) * p, a.Y + (b.Y - a.Y) * p); double enfonce = 1;
            foreach (var k in sc.Souris) if (k.Clic && t >= k.T - 0.06 && t < k.T + 0.6) {
                double q = t - k.T; if (q < 0.12) enfonce = 0.82; if (q < 0) continue; double u = q / 0.6, v = Vif(u); var c = P(k.X, k.Y);
                dc.PushOpacity(1 - u); dc.DrawEllipse(Voile(50, Vert), new Pen(VifB, 6 * (1 - u) + 1), c, 8 + 74 * v, 8 + 74 * v); dc.Pop(); Eclats(dc, c, q, 12, 120, 0.6);
            }
            dc.PushOpacity(Borne((t - sc.Souris[0].T) / 0.2 + (sc.Entree == "" ? 1 : 0))); dc.PushTransform(new MatrixTransform(2.5 * enfonce, 0, 0, 2.5 * enfonce, pt.X, pt.Y));
            dc.DrawGeometry(Voile(90, Colors.Black), null, Geometry.Combine(fleche, Geometry.Empty, GeometryCombineMode.Union, new TranslateTransform(1.2, 1.8)));
            dc.DrawGeometry(Brushes.White, new Pen(B("#101316"), 1.3), fleche); dc.Pop(); dc.Pop();
        }
        for (int k = 0; k < touches.Count; k++) {
            double q = t - touches[k].T; if (q < 0 || q > 0.95) continue;
            double v = Vif(q / 0.22), a = Math.Min(Borne(q / 0.06), Borne((0.95 - q) / 0.18)), appui = q > 0.12 && q < 0.30 ? 9 : 0; var f = Texte(textesTouches[k], Gras, 66, Clair); double l = f.Width + 120;
            dc.PushOpacity(a); dc.PushTransform(new ScaleTransform(1.5 - 0.5 * v, 1.5 - 0.5 * v, W / 2, 470)); var r = new Rect(W / 2 - l / 2, 400 + appui, l, 136);
            dc.DrawRoundedRectangle(B("#07090A"), null, new Rect(r.X, 418, l, 136), 26, 26); dc.DrawRoundedRectangle(B("#263038"), new Pen(VifB, 4), r, 26, 26); dc.DrawText(f, new Point(W / 2 - f.Width / 2, r.Y + 24)); dc.Pop(); dc.Pop();
        }
        if (sc.Vive && ts < 0.95) {   // le nom du chapitre, en grand
            double a = Math.Min(1, Borne((0.95 - ts) / 0.22)); dc.PushOpacity(0.72 * a); dc.DrawRectangle(B("#070A0B"), null, Vue); dc.Pop();
            dc.PushOpacity(a); dc.PushTransform(new ScaleTransform(1 + 0.05 * ts, 1 + 0.05 * ts, W / 2, 480)); Mots(dc, sc.Titre, 168, 372, 1450, part => ts - 0.10 - 0.12 * part); dc.Pop();
            double tr = Vif((ts - 0.22) / 0.4); dc.DrawRoundedRectangle(VifB, null, new Rect(W / 2 - 150 * tr, 612, 300 * tr, 9), 4.5, 4.5); dc.Pop();
        }
        dc.Pop(); dc.DrawRoundedRectangle(null, new Pen(B("#33404A"), 1.5), Vue, 16, 16);
    }
    void Ombre(DrawingContext dc, double t) {
        for (int k = 10; k > 0; k--) { var r = Vue; r.Inflate(k * 3, k * 3); r.Offset(0, 8); dc.DrawRoundedRectangle(Voile(13, Colors.Black), null, r, 16 + k * 3, 16 + k * 3); }
        double b = Battement(t); if (b > 0.03) for (int k = 4; k > 0; k--) { var r = Vue; r.Inflate(k * 4, k * 4); dc.DrawRoundedRectangle(null, new Pen(Voile((byte)(26 * b), Vert), 6), r, 16 + k * 4, 16 + k * 4); }
    }
    static void Logo(DrawingContext dc, double cx, double cy, double e) {
        var pen = new Pen(VifB, 13) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
        dc.PushTransform(new MatrixTransform(e, 0, 0, e, cx, cy)); dc.DrawGeometry(null, pen, Geometry.Parse("M-58,-46 L-12,0 L-58,46 M6,46 H62")); dc.Pop();
    }
    void Noir(DrawingContext dc, double t, Scene sc) {   // plein ecran : l'accroche et la fin
        double ts = t - sc.Debut; int k = sc.Phrases.FindLastIndex(p => p.T <= ts + 1e-6); if (k < 0) return; var ph = sc.Phrases[k]; double q = ts - ph.T; bool der = k == sc.Phrases.Count - 1, debut = sc.Id == "accroche";
        double choc = Vif(q / 0.30), e = (1.9 - 0.9 * choc) * (1 + 0.018 * q), sx = 12 * Math.Exp(-13 * q) * Math.Sin(95 * q), sy = 9 * Math.Exp(-13 * q) * Math.Cos(80 * q), sortie = 1;
        if (debut && der) { double u = Borne((ts - (sc.Duree - 0.26)) / 0.26); e *= 1 + 1.2 * u * u; sortie = 1 - u; }
        if (der) { double u = q / 0.9; if (u < 1) { double v = Vif(u); dc.PushOpacity(0.8 * (1 - u)); dc.DrawEllipse(null, new Pen(VifB, 16 * (1 - u) + 1), new Point(W / 2, 500), 120 + 900 * v, 120 + 900 * v); dc.Pop(); } Eclats(dc, new Point(W / 2, 500), q, 90, 1050, 1.6); }
        dc.PushOpacity(Borne(q / 0.05) * sortie); dc.PushTransform(new MatrixTransform(e, 0, 0, e, W / 2 * (1 - e) + sx, 520 * (1 - e) + sy));
        if (debut && der) { Logo(dc, W / 2, 330, 1.35); Centre(dc, "Hub IA", Gras, 250, Clair, 380); }
        else {
            var l = ph.Ecrit.Split('|'); double taille = der ? 210 : 190, h = taille * 1.22, y = 520 - h * l.Length / 2 - 10;
            for (int j = 0; j < l.Length; j++) { int jj = j; Mots(dc, l[j], taille, y + j * h, 1640, part => l.Length == 1 ? 1 : q - (ph.Fin - ph.T) * (jj + part) / l.Length * 0.85 + 0.02); }
        }
        dc.Pop(); dc.Pop();
        if (der) {
            string bas = debut ? "Une IA qui travaille sur ton PC" : "Revoir ce tuto : Réglages, ou Ctrl + K puis « tuto »"; double u = q - (debut ? 0.55 : 1.0);
            if (u > 0) { double v = Vif(u / 0.5); dc.PushOpacity(Borne(u / 0.2) * sortie); Centre(dc, bas, Demi, debut ? 52 : 40, Gris, (debut ? 745 : 740) + 40 * (1 - v)); dc.Pop(); }
            if (!debut) { dc.PushOpacity(Borne(q / 0.2)); Logo(dc, W / 2, 262, 0.9); dc.Pop(); }
        }
    }
    void Dessiner(DrawingContext dc, double t, BitmapSource decor) {
        int n = Scenes.FindLastIndex(s => s.Debut <= t + 1e-6); var sc = Scenes[n]; double ts = t - sc.Debut, reste = sc.Debut + sc.Duree - t; var suite = n + 1 < Scenes.Count ? Scenes[n + 1] : null; double b = Battement(t);
        dc.DrawImage(decor, new Rect(0, 0, W, H));
        for (int k = 0; k < 2; k++) {   // lumieres qui derivent et respirent avec la musique
            double an = t * (k == 0 ? 0.23 : -0.17) + k * 2.6; var g = new RadialGradientBrush(k == 0 ? Color.FromArgb((byte)(74 + 60 * b), 47, 168, 140) : Color.FromArgb((byte)(58 + 34 * b), 52, 96, 190), Color.FromArgb(0, 10, 20, 24));
            dc.DrawEllipse(g, null, new Point(W * (0.5 + 0.44 * Math.Cos(an)), H * (0.5 + 0.42 * Math.Sin(an * 1.3))), 860 + 50 * b, 700 + 50 * b);
        }
        if (!sc.Noir) {
            double dx = 0, vit = 0, e = 1 + 0.0035 * b, o = 1, inc = 0, dy = 0;
            foreach (var k in sc.Souris) if (k.Clic && t >= k.T) e += 0.020 * Math.Exp(-9 * (t - k.T));
            if (suite != null && suite.Vive && reste < 0.20) { double u = 1 - reste / 0.20; dx = -2000 * u * u * u; vit = -2000 * 3 * u * u / 0.20; }
            if (sc.Vive && ts < 0.42) { double v = Vif(ts / 0.42); dx = 1900 * (1 - v); vit = -1900 * Math.Pow(2, -10 * ts / 0.42) * 6.9 / 0.42; }
            if (sc.Entree == "ouverture" && ts < 0.8) { double v = Vif(ts / 0.8); e *= 0.72 + 0.28 * v; dy = 420 * (1 - v); inc = -7 * (1 - v); o = Borne(ts / 0.12); }
            int cop = Math.Abs(vit) > 1500 ? 5 : 1;   // flou de vitesse
            for (int k = 0; k < cop; k++) {
                double d = dx + (cop == 1 ? 0 : vit / Ips * 1.1 * (k - (cop - 1) / 2.0) / cop); var m = new Matrix(); m.ScaleAt(e, e, W / 2, 490); if (inc != 0) { m.Translate(-W / 2, -490); m.Skew(0, inc); m.Translate(W / 2, 490); } m.Translate(d, dy);
                dc.PushOpacity(o * (cop == 1 ? 1 : 1.0 / (k + 1))); dc.PushTransform(new MatrixTransform(m)); if (k == 0) Ombre(dc, t); Fenetre(dc, t, sc); dc.Pop(); dc.Pop();
            }
            // sous-titre mot par mot
            int p = sc.Phrases.FindLastIndex(x => x.T <= ts + 0.04);
            if (p >= 0) { var ph = sc.Phrases[p]; dc.PushOpacity(suite != null && suite.Entree != "" ? Borne(reste / 0.12) : 1); Mots(dc, ph.Ecrit, 58, 957, 1720, part => ts - ph.T + 0.04 - (ph.Fin - ph.T) * part * 0.9); dc.Pop(); }
            // chapitres
            double de = Scenes[1].Debut, fin = Scenes[Scenes.Count - 1].Debut, xx = 160, total = 1600; dc.PushOpacity(Math.Min(Borne((t - de - 0.4) / 0.3), Borne((fin - t) / 0.2)));
            foreach (var s in Scenes) {
                if (s.Noir) continue; double l = total * s.Duree / (fin - de) - 7, fait = Borne((t - s.Debut) / s.Duree);
                dc.DrawRoundedRectangle(B("#26303A"), null, new Rect(xx, 1052, l, 7), 3.5, 3.5); if (fait > 0) dc.DrawRoundedRectangle(s == sc ? VifB : VertB, null, new Rect(xx, 1052, Math.Max(7, l * fait), 7), 3.5, 3.5); xx += l + 7;
            }
            dc.Pop();
        } else {
            if (n > 0 && ts < 0.35) { var av = Scenes[n - 1]; double u = Doux(ts / 0.35), t1 = sc.Debut - 0.001, e = 1 - 0.25 * u; dc.PushOpacity(1 - u); dc.PushTransform(new ScaleTransform(e, e, W / 2, 490)); Ombre(dc, t); Fenetre(dc, t1, av); dc.Pop(); dc.Pop(); }
            Noir(dc, t, sc);
        }
        double eclair = 0; foreach (var x in new[] { new[] { logo, 0.85 }, new[] { final, 0.65 }, new[] { pauseA, 0.22 } }) if (t >= x[0]) eclair = Math.Max(eclair, x[1] * Math.Exp(-11 * (t - x[0])));
        if (eclair > 0.01) { dc.PushOpacity(eclair); dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, W, H)); dc.Pop(); }
        double noir = Math.Max(1 - Borne(t / 0.25), 1 - Borne((Duree - t) / 0.6)); if (noir > 0) { dc.PushOpacity(noir); dc.DrawRectangle(Brushes.Black, null, new Rect(0, 0, W, H)); dc.Pop(); }
    }
    static BitmapSource Rendre(Action<DrawingContext> dessin) {
        var dv = new DrawingVisual(); RenderOptions.SetBitmapScalingMode(dv, BitmapScalingMode.HighQuality);
        using (var dc = dv.RenderOpen()) dessin(dc);
        var r = new RenderTargetBitmap(W, H, 96, 96, PixelFormats.Pbgra32); r.Render(dv); r.Freeze(); return r;
    }
    static BitmapSource Decor() {
        return Rendre(dc => {
            var g = new RadialGradientBrush((Color)ColorConverter.ConvertFromString("#111B1C"), (Color)ColorConverter.ConvertFromString("#050708")) { RadiusX = 0.85, RadiusY = 0.95, Center = new Point(0.5, 0.45), GradientOrigin = new Point(0.5, 0.45) };
            dc.DrawRectangle(g, null, new Rect(0, 0, W, H)); var p = new Pen(Voile(9, Colors.White), 1);
            for (int x = 0; x <= W; x += 80) dc.DrawLine(p, new Point(x + 0.5, 0), new Point(x + 0.5, H)); for (int y = 20; y <= H; y += 80) dc.DrawLine(p, new Point(0, y + 0.5), new Point(W, y + 0.5));
        });
    }
    // une image seule, pour verifier
    public void Vignette(double t, string fichier) {
        var d = Decor(); var enc = new PngBitmapEncoder(); enc.Frames.Add(BitmapFrame.Create(Rendre(dc => Dessiner(dc, t, d)))); using (var f = File.Create(fichier)) enc.Save(f);
    }
    public int NbImages { get { return (int)Math.Round(Duree * Ips); } }
    public void Envoyer(int de, int a, Stream flux) {
        var decor = Decor(); var octets = new byte[W * H * 4];
        for (int k = de; k < a; k++) {
            Rendre(dc => Dessiner(dc, k / (double)Ips, decor)).CopyPixels(octets, W * 4, 0); flux.Write(octets, 0, octets.Length);
            if (k % 60 == 0) { GC.Collect(); GC.WaitForPendingFinalizers(); }
        }
    }
}
