extends RefCounted

const Inventaire = preload("res://scripts/inventaire.gd")


func test_ajout_simple(v) -> bool:
	var inv = Inventaire.new(5)
	v.egal(inv.ajouter("potion", 3), 0, "reste")
	v.egal(inv.compter("potion"), 3, "compte")
	return true


func test_retrait_simple(v) -> bool:
	var inv = Inventaire.new(5)
	inv.ajouter("pomme", 5)
	v.vrai(inv.retirer("pomme", 2), "retrait possible")
	v.egal(inv.compter("pomme"), 3, "compte")
	return true
