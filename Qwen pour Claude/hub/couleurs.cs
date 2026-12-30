// Membres de QwenUi.Natif : le jeu de couleurs commun (couleurs.json). Partout ailleurs, une couleur s'ecrit par son nom : #Menthe.
private static readonly System.Collections.Generic.Dictionary<string, string> couleurs = new System.Collections.Generic.Dictionary<string, string>();
public static void ChargerCouleurs(string json) {
    foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(json, "\"(\\w+)\"\\s*:\\s*\"(#[0-9A-Fa-f]{6})\"")) couleurs["#" + m.Groups[1].Value] = m.Groups[2].Value;
}
// "#Menthe" -> "#6FD6BB" ; une valeur deja en chiffres est rendue telle quelle
public static string Couleur(string nom) { string v; return couleurs.TryGetValue(nom, out v) ? v : nom; }
// XAML : remplace les noms entre guillemets ; un nom inconnu est laisse et fait echouer la lecture du XAML
public static string EnCouleurs(string xaml) { return System.Text.RegularExpressions.Regex.Replace(xaml, "(?<=\")#[A-Z][A-Za-z]+(?=\")", m => Couleur(m.Value)); }
