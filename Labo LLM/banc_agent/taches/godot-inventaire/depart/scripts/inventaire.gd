extends RefCounted
## Inventaire du joueur : des cases, chacune vide (null) ou {"id": String, "n": int}.
## Utilisation : var inv = preload("res://scripts/inventaire.gd").new(20)

signal change

const DEFINITIONS := {
	"potion": {"pile": 99},
	"fleche": {"pile": 999},
	"epee": {"pile": 1},
	"pomme": {"pile": 20},
}

var cases: Array = []


func _init(nb_cases: int = 20) -> void:
	cases.resize(nb_cases)


func max_pile(id: String) -> int:
	return DEFINITIONS[id]["pile"]


## Ajoute des objets ; renvoie la quantite qui n'a pas pu etre rangee (inventaire plein).
func ajouter(id: String, quantite: int) -> int:
	for c in cases:
		if c != null and c["id"] == id:
			c["n"] += quantite
			change.emit()
			return 0
	for i in cases.size():
		if cases[i] == null:
			cases[i] = {"id": id, "n": quantite}
			change.emit()
			return 0
	return quantite


## Retire des objets ; renvoie false (et ne retire rien) s'il n'y en a pas assez.
func retirer(id: String, quantite: int) -> bool:
	for i in cases.size():
		var c = cases[i]
		if c != null and c["id"] == id:
			c["n"] -= quantite
			if c["n"] <= 0:
				cases[i] = null
			change.emit()
			return true
	return false


func compter(id: String) -> int:
	var total := 0
	for c in cases:
		if c != null and c["id"] == id:
			total += c["n"]
	return total


func sauver() -> Dictionary:
	return {"version": 2, "cases": cases.duplicate(true)}


func charger(donnees) -> bool:
	cases = donnees["cases"].duplicate(true)
	for c in cases:
		if c != null:
			max_pile(c["id"])
	return true
