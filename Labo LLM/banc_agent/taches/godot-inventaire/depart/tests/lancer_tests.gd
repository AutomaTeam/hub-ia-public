extends SceneTree
## Lance tous les tests de res://tests/ (fichiers test_*.gd, methodes test_*).
## godot --headless --path . -s res://tests/lancer_tests.gd
## Chaque methode de test recoit un objet "v" : v.egal(a, b, msg), v.vrai(cond, msg). Elle doit finir par "return true"
## (une erreur d'execution au milieu du test est ainsi detectee).

class Verif:
	var erreurs: Array = []
	func egal(a, b, msg := "") -> void:
		if typeof(a) != typeof(b) or a != b:
			erreurs.append("%s : obtenu %s, attendu %s" % [msg, var_to_str(a), var_to_str(b)])
	func vrai(cond, msg := "") -> void:
		if not cond:
			erreurs.append("%s : faux" % msg)


func _init() -> void:
	var total := 0
	var echecs := 0
	var dir := DirAccess.open("res://tests")
	var fichiers := Array(dir.get_files())
	fichiers.sort()
	for f in fichiers:
		if not (f.begins_with("test_") and f.ends_with(".gd")):
			continue
		var script = load("res://tests/" + f)
		if script == null:
			print("BANC KO %s.chargement :: le script ne se charge pas" % f.get_basename())
			echecs += 1
			continue
		var obj = script.new()
		for m in obj.get_method_list():
			var nom: String = m["name"]
			if not nom.begins_with("test_"):
				continue
			total += 1
			var v := Verif.new()
			var r = obj.call(nom, v)
			var id := "%s.%s" % [f.get_basename(), nom]
			if r != true:
				v.erreurs.append("le test s'est arrete avant la fin (erreur d'execution ?)")
			if v.erreurs.is_empty():
				print("BANC OK " + id)
			else:
				echecs += 1
				print("BANC KO %s :: %s" % [id, " | ".join(v.erreurs)])
	print("BANC FIN %d tests, %d echecs" % [total, echecs])
	quit(1 if echecs else 0)
