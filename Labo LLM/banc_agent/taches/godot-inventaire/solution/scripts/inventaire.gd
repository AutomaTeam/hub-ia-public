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
	return DEFINITIONS[id]["pile"] if DEFINITIONS.has(id) else 0


## Ajoute des objets ; renvoie la quantite qui n'a pas pu etre rangee (inventaire plein).
func ajouter(id: String, quantite: int) -> int:
	if quantite <= 0:
		return 0
	var reste := _ranger(id, quantite)
	if reste != quantite:
		change.emit()
	return reste


func _ranger(id: String, quantite: int) -> int:
	var pile := max_pile(id)
	if pile <= 0:
		return quantite
	var reste := quantite
	for c in cases:
		if reste == 0:
			break
		if c != null and c["id"] == id and c["n"] < pile:
			var mis: int = min(pile - c["n"], reste)
			c["n"] += mis
			reste -= mis
	for i in cases.size():
		if reste == 0:
			break
		if cases[i] == null:
			var mis: int = min(pile, reste)
			cases[i] = {"id": id, "n": mis}
			reste -= mis
	return reste


## Retire des objets ; renvoie false (et ne retire rien) s'il n'y en a pas assez.
func retirer(id: String, quantite: int) -> bool:
	if quantite <= 0 or compter(id) < quantite:
		return false
	var reste := quantite
	for i in range(cases.size() - 1, -1, -1):
		var c = cases[i]
		if reste == 0:
			break
		if c != null and c["id"] == id:
			var pris: int = min(c["n"], reste)
			c["n"] -= pris
			reste -= pris
			if c["n"] == 0:
				cases[i] = null
	change.emit()
	return true


func compter(id: String) -> int:
	var total := 0
	for c in cases:
		if c != null and c["id"] == id:
			total += c["n"]
	return total


func _totaux() -> Dictionary:
	var t := {}
	for c in cases:
		if c != null:
			t[c["id"]] = t.get(c["id"], 0) + c["n"]
	return t


func _remplir(totaux: Dictionary) -> void:
	var ids := totaux.keys()
	ids.sort()
	var n := cases.size()
	cases = []
	cases.resize(n)
	for id in ids:
		_ranger(id, totaux[id])


func trier() -> void:
	_remplir(_totaux())
	change.emit()


func sauver() -> Dictionary:
	return {"version": 2, "cases": cases.duplicate(true)}


func charger(donnees) -> bool:
	if typeof(donnees) != TYPE_DICTIONARY:
		return false
	var version = donnees.get("version", 0)
	if typeof(version) == TYPE_FLOAT:
		version = int(version)
	var avant := cases.duplicate(true)
	if version == 1:
		var objets = donnees.get("objets")
		if typeof(objets) != TYPE_DICTIONARY:
			return false
		var totaux := {}
		for id in objets:
			var n = objets[id]
			if typeof(id) == TYPE_STRING and DEFINITIONS.has(id) and typeof(n) in [TYPE_INT, TYPE_FLOAT] and n >= 1:
				totaux[id] = int(n)
		_remplir(totaux)
	elif version == 2:
		var liste = donnees.get("cases")
		if typeof(liste) != TYPE_ARRAY:
			return false
		var n := cases.size()
		cases = []
		cases.resize(n)
		var i := 0
		for c in liste:
			if typeof(c) != TYPE_DICTIONARY:
				continue
			var id = c.get("id")
			var q = c.get("n")
			if typeof(id) != TYPE_STRING or not DEFINITIONS.has(id) or not (typeof(q) in [TYPE_INT, TYPE_FLOAT]) or q < 1:
				continue
			var reste := int(q)
			while reste > 0 and i < n:
				var mis: int = min(reste, max_pile(id))
				cases[i] = {"id": id, "n": mis}
				reste -= mis
				i += 1
	else:
		cases = avant
		return false
	change.emit()
	return true
