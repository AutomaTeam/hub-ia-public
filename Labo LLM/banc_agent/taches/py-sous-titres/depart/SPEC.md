# Conversion SRT -> WebVTT : comportement attendu

Le lecteur web de VIDEOTHEQUE ne lit que le WebVTT. Les fichiers SRT recuperes sur Internet sont souvent sales :
encodages varies, numeros manquants, balises de mise en forme, temps mal ecrits. La fonction
`convertir(octets, decalage_ms=0)` du module `soustitres/convert.py` doit les rendre lisibles, et renvoyer
`(texte_vtt, avertissements)` ou `avertissements` est une liste de phrases (une par probleme rencontre).

## 1. Lecture des octets
- BOM UTF-8 (EF BB BF) : UTF-8, BOM retire.
- BOM UTF-16 (FF FE ou FE FF) : UTF-16 dans le bon sens, BOM retire.
- Sinon : UTF-8 si c'est du UTF-8 valide, sinon Windows-1252 (cp1252).
- Fins de ligne CRLF, CR seul ou LF : toutes acceptees.

## 2. Decoupage en sous-titres ("cues")
- Un cue = une ligne de temps `debut --> fin`, puis ses lignes de texte, jusqu'a une ligne vide.
- Le numero avant la ligne de temps est facultatif (souvent absent ou faux) : il est ignore, et n'apparait pas dans la sortie.
- Plusieurs lignes vides d'affilee, ou des espaces en debut/fin de ligne, ne doivent rien casser.
- Format des temps accepte : `HH:MM:SS,mmm` ou `HH:MM:SS.mmm` ; heures sur 1 ou 2 chiffres ; millisecondes
  sur 1 a 3 chiffres (`,5` = 500 ms, `,05` = 50 ms) ou absentes (= 0) ; espaces quelconques autour de `-->`.
  Ce qui suit le temps de fin sur la ligne (ex. coordonnees `X1:...`) est ignore.

## 3. Cues ignores (avec un avertissement chacun)
- ligne de temps illisible ;
- fin avant ou egale au debut ;
- texte vide apres nettoyage.
Un avertissement contient le numero du cue dans l'ordre du fichier (1 pour le premier bloc), ex. `cue 3 : temps illisible`.

## 4. Decalage
`decalage_ms` (positif ou negatif) est ajoute au debut et a la fin. Un cue dont la fin devient <= 0 est supprime
(sans avertissement) ; un debut negatif devient 0.

## 5. Texte
- Balises gardees telles quelles : `<i>`, `</i>`, `<b>`, `</b>`, `<u>`, `</u>` (majuscules acceptees, ecrites en minuscules).
- `<font ...>` et `</font>` : retirees, le texte reste. Toute autre balise (`<` suivi d'une lettre ou de `/`, jusqu'au `>`) : retiree.
- Balises ASS entre accolades : `{\an7}`, `{\an8}`, `{\an9}` placent le cue en haut (voir 6) ; toute balise `{\...}` est retiree.
- Caracteres speciaux du WebVTT : `&` devient `&amp;`, un `<` ou `>` qui ne fait pas partie d'une balise gardee devient `&lt;` / `&gt;`.
- Lignes de texte qui deviennent vides apres ce nettoyage : supprimees.

## 6. Sortie
- Commence par `WEBVTT`, une ligne vide, puis les cues separes par une ligne vide ; fins de ligne LF ; se termine par
  un seul `\n` apres le dernier cue.
- Ligne de temps : `HH:MM:SS.mmm --> HH:MM:SS.mmm` (heures sur 2 chiffres). Si le cue doit etre en haut :
  ` line:0` apres le temps de fin.
- Cues tries par temps de debut (ordre du fichier garde en cas d'egalite).
- Fichier vide ou sans aucun cue valide : `WEBVTT\n` seul.

## 7. Ligne de commande
`python -m soustitres.convert entree.srt sortie.vtt [--decalage MS]` : ecrit la sortie en UTF-8 sans BOM, affiche
les avertissements sur la sortie d'erreur, code de retour 0 ; code 1 (et un message clair, pas de trace Python)
si l'entree est introuvable.
