class_name Cargo
## Helpers for cargo "lots": {res: int, n: int, origin: Vector2i}.
## `origin` is the station cell where the goods were first picked up from a town, so
## profit is based on the whole trip even when goods change trains at an interchange.


static func total(lots: Array, r: int = -1) -> int:
	var n := 0
	for lot in lots:
		if r < 0 or lot["res"] == r:
			n += lot["n"]
	return n


static func add(lots: Array, r: int, n: int, origin: Vector2i) -> void:
	if n <= 0:
		return
	for lot in lots:
		if lot["res"] == r and lot["origin"] == origin:
			lot["n"] += n
			return
	lots.append({"res": r, "n": n, "origin": origin})


static func add_lots(lots: Array, more: Array) -> void:
	for lot in more:
		add(lots, lot["res"], lot["n"], lot["origin"])


## Remove up to n units of resource r (oldest lots first) and return them as lots.
static func take(lots: Array, r: int, n: int) -> Array:
	var out := []
	var i := 0
	while i < lots.size() and n > 0:
		var lot: Dictionary = lots[i]
		if lot["res"] != r:
			i += 1
			continue
		var k := mini(n, lot["n"])
		out.append({"res": r, "n": k, "origin": lot["origin"]})
		lot["n"] -= k
		n -= k
		if lot["n"] <= 0:
			lots.remove_at(i)
		else:
			i += 1
	return out


## Units per resource, e.g. {0: 12, 4: 5}.
static func summary(lots: Array) -> Dictionary:
	var out := {}
	for lot in lots:
		out[lot["res"]] = out.get(lot["res"], 0) + lot["n"]
	return out


## "12 Grain, 5 Iron"
static func describe(by_res: Dictionary) -> String:
	var parts := []
	for r in by_res:
		parts.append("%d %s" % [by_res[r], GameData.res_name(r)])
	return ", ".join(parts)
