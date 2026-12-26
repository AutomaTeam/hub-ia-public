extends RefCounted
## Tests caches du banc.

const Inventaire = preload("res://scripts/inventaire.gd")


class Compteur:
	var n := 0
	func ecouter() -> void:
		n += 1


func _cases(inv) -> Array:
	var out := []
	for c in inv.cases:
		out.append(null if c == null else [c["id"], int(c["n"])])
	return out


func test_piles_limitees(v) -> bool:
	var inv = Inventaire.new(4)
	v.egal(inv.ajouter("potion", 150), 0, "reste")
	v.egal(_cases(inv), [["potion", 99], ["potion", 51], null, null], "cases")
	return true


func test_remplit_d_abord_les_piles_existantes(v) -> bool:
	var inv = Inventaire.new(4)
	inv.ajouter("pomme", 15)
	inv.ajouter("epee", 1)
	inv.ajouter("pomme", 10)
	v.egal(_cases(inv), [["pomme", 20], ["epee", 1], ["pomme", 5], null], "cases")
	return true


func test_inventaire_plein_renvoie_le_reste(v) -> bool:
	var inv = Inventaire.new(2)
	v.egal(inv.ajouter("pomme", 55), 15, "reste")
	v.egal(inv.compter("pomme"), 40, "compte")
	v.egal(inv.ajouter("epee", 1), 1, "plus de place")
	return true


func test_objets_non_empilables(v) -> bool:
	var inv = Inventaire.new(5)
	v.egal(inv.ajouter("epee", 3), 0, "reste")
	v.egal(_cases(inv), [["epee", 1], ["epee", 1], ["epee", 1], null, null], "cases")
	return true


func test_objet_inconnu_refuse(v) -> bool:
	var inv = Inventaire.new(3)
	var c := Compteur.new()
	inv.change.connect(c.ecouter)
	v.egal(inv.ajouter("bouclier_magique", 2), 2, "reste")
	v.egal(_cases(inv), [null, null, null], "cases")
	v.egal(c.n, 0, "signal")
	return true


func test_quantite_nulle_ou_negative(v) -> bool:
	var inv = Inventaire.new(3)
	v.egal(inv.ajouter("potion", 0), 0, "ajout 0")
	v.egal(inv.ajouter("potion", -5), 0, "ajout negatif")
	v.egal(inv.compter("potion"), 0, "rien ajoute")
	inv.ajouter("potion", 5)
	v.egal(inv.retirer("potion", -2), false, "retrait negatif")
	v.egal(inv.compter("potion"), 5, "rien retire")
	return true


func test_retrait_sur_plusieurs_piles_en_partant_de_la_fin(v) -> bool:
	var inv = Inventaire.new(4)
	inv.ajouter("pomme", 50)
	v.vrai(inv.retirer("pomme", 25), "retrait")
	v.egal(_cases(inv), [["pomme", 20], ["pomme", 5], null, null], "cases")
	return true


func test_retrait_impossible_ne_touche_a_rien(v) -> bool:
	var inv = Inventaire.new(4)
	inv.ajouter("pomme", 30)
	var c := Compteur.new()
	inv.change.connect(c.ecouter)
	v.egal(inv.retirer("pomme", 31), false, "pas assez")
	v.egal(inv.compter("pomme"), 30, "compte")
	v.egal(c.n, 0, "signal")
	return true


func test_signal_une_fois_par_action(v) -> bool:
	var inv = Inventaire.new(5)
	var c := Compteur.new()
	inv.change.connect(c.ecouter)
	inv.ajouter("potion", 250)
	v.egal(c.n, 1, "ajout sur 3 piles")
	inv.retirer("potion", 200)
	v.egal(c.n, 2, "retrait sur 2 piles")
	return true


func test_tri(v) -> bool:
	var inv = Inventaire.new(6)
	inv.ajouter("pomme", 5)
	inv.ajouter("epee", 1)
	inv.cases[3] = {"id": "pomme", "n": 18}
	inv.cases[5] = {"id": "fleche", "n": 3}
	var c := Compteur.new()
	inv.change.connect(c.ecouter)
	inv.trier()
	v.egal(_cases(inv), [["epee", 1], ["fleche", 3], ["pomme", 20], ["pomme", 3], null, null], "cases")
	v.egal(c.n, 1, "signal")
	return true


func test_sauvegarde_rechargee(v) -> bool:
	var inv = Inventaire.new(5)
	inv.ajouter("potion", 120)
	inv.ajouter("epee", 2)
	var d = inv.sauver()
	var autre = Inventaire.new(5)
	v.vrai(autre.charger(d), "charge")
	v.egal(_cases(autre), _cases(inv), "cases")
	return true


func test_sauvegarde_independante(v) -> bool:
	var inv = Inventaire.new(3)
	inv.ajouter("pomme", 3)
	var d = inv.sauver()
	d["cases"][0]["n"] = 999
	v.egal(inv.compter("pomme"), 3, "inventaire inchange")
	return true


func test_charger_objet_qui_n_existe_plus(v) -> bool:
	var inv = Inventaire.new(4)
	var d := {"version": 2, "cases": [{"id": "potion", "n": 3}, {"id": "vieille_cle", "n": 1}, null, {"id": "pomme", "n": 2}]}
	v.vrai(inv.charger(d), "charge")
	v.egal(inv.compter("potion"), 3, "potions")
	v.egal(inv.compter("pomme"), 2, "pommes")
	v.egal(inv.compter("vieille_cle"), 0, "objet disparu ignore")
	v.egal(inv.cases.size(), 4, "taille")
	return true


func test_charger_ancien_format_v1(v) -> bool:
	var inv = Inventaire.new(5)
	v.vrai(inv.charger({"version": 1, "objets": {"potion": 150, "epee": 2, "inconnu": 4}}), "charge")
	v.egal(_cases(inv), [["epee", 1], ["epee", 1], ["potion", 99], ["potion", 51], null], "cases")
	return true


func test_charger_donnees_abimees(v) -> bool:
	var inv = Inventaire.new(3)
	inv.ajouter("pomme", 4)
	v.egal(inv.charger("pas un dictionnaire"), false, "texte")
	v.egal(inv.charger({"version": 7}), false, "version inconnue")
	v.egal(inv.charger(null), false, "null")
	v.egal(inv.compter("pomme"), 4, "inventaire inchange")
	v.vrai(inv.charger({"version": 2, "cases": [{"id": "pomme"}, {"id": "pomme", "n": -3}, {"n": 2}, 5, {"id": "pomme", "n": 2}]}), "entrees invalides ignorees")
	v.egal(inv.compter("pomme"), 2, "seule l'entree valide")
	return true


func test_charger_pile_trop_grosse(v) -> bool:
	var inv = Inventaire.new(3)
	v.vrai(inv.charger({"version": 2, "cases": [{"id": "pomme", "n": 45}]}), "charge")
	v.egal(_cases(inv), [["pomme", 20], ["pomme", 20], ["pomme", 5]], "decoupee")
	return true
