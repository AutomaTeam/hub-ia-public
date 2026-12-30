# Relais entre le Labo (Python, page du telephone) et le suivi des modifications du hub (hub\suivi.cs) : meme moteur, memes copies.
# Une demande JSON par ligne sur l'entree, une reponse JSON par ligne sur la sortie, dans l'ordre. S'arrete quand l'entree se ferme.
$ErrorActionPreference = 'Stop'
$WarningPreference = 'SilentlyContinue'      # un avertissement s'ecrirait sur la sortie, au milieu des reponses
Add-Type -AssemblyName Microsoft.VisualBasic, System.Web.Extensions
$pont = @'
public static class Pont {
    static string Lire(System.Collections.Generic.Dictionary<string, string> d, string k) { string v; return d.TryGetValue(k, out v) ? v : null; }
    public static void Tourner() {
        var u = new System.Text.UTF8Encoding(false);
        var entree = new System.IO.StreamReader(System.Console.OpenStandardInput(), u); var sortie = new System.IO.StreamWriter(System.Console.OpenStandardOutput(), u) { AutoFlush = true };
        var js = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        var vues = new System.Collections.Generic.Dictionary<string, ComparaisonDossier>(); SuiviDossier s = null; string l;
        while ((l = entree.ReadLine()) != null) {
            var r = new System.Collections.Generic.Dictionary<string, object>();
            try {
                var d = js.Deserialize<System.Collections.Generic.Dictionary<string, string>>(l); string op = Lire(d, "op"), avant = Lire(d, "avant"), apres = Lire(d, "apres");
                if (op == "ouvrir") { s = new SuiviDossier(Lire(d, "dossier"), Lire(d, "magasins"), Lire(d, "git"), Lire(d, "python"), Lire(d, "lecteur")); r["vu"] = s.DejaVu; }
                else if (op == "photo") r["photo"] = s.Photo().Result;
                else if (op == "proposer") r["proposition"] = SuiviDossier.Proposer(Lire(d, "chemin"), Lire(d, "ecrire") == "1", Lire(d, "contenu"), js.Deserialize<string[]>(Lire(d, "avants")), js.Deserialize<string[]>(Lire(d, "apres")), js.Deserialize<bool[]>(Lire(d, "tout"))).Result;
                else {
                    ComparaisonDossier c;
                    if (apres == null) c = s.ComparerActuel(System.Threading.Tasks.Task.FromResult(avant)).Result;
                    else if (!vues.TryGetValue(avant + ">" + apres, out c)) c = s.ComparerPhotos(avant, apres).Result;
                    if (vues.Count > 40) vues.Clear();
                    vues[c.Avant + ">" + c.Apres] = c;
                    if (op == "comparer") r["comparaison"] = c;
                    else {
                        var f = c.Fichiers.Find(x => x.Chemin == Lire(d, "chemin")); if (f == null) throw new System.InvalidOperationException("Ce fichier n'est pas dans cette version.");
                        if (op == "voir") r["vue"] = s.Voir(c.Avant, c.Apres, f).Result;
                        else if (op == "etablir") r["photo"] = s.Etablir(Lire(d, "photo"), f).Result;
                        else throw new System.InvalidOperationException("Demande inconnue.");
                    }
                }
            } catch (System.Exception e) { r.Clear(); r["erreur"] = e.GetBaseException().Message; }
            sortie.WriteLine(js.Serialize(r));
        }
    }
}
'@
Add-Type -Namespace SuiviPont -Name Natif -MemberDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'hub\suivi.cs')) + $pont) -ReferencedAssemblies Microsoft.VisualBasic, System.Web.Extensions
[SuiviPont.Natif+Pont]::Tourner()
