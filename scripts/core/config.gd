class_name Config
## Reads data/config.json, which holds every tunable number and the resource list.
## Look values up by dotted path: Config.num("costs.track"), Config.integer("train.capacity").

const PATH := "res://data/config.json"

static var data: Dictionary = {}
## Parsed resources: {id, name, tier, rarity, price, per_year: Vector2, icon, tint: Color}
static var resources: Array[Dictionary] = []


static func ensure_loaded() -> void:
	if data.is_empty():
		load_from(PATH)


static func load_from(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Config: could not parse %s" % path)
		return
	data = parsed
	resources.clear()
	for r: Dictionary in data["resources"]:
		var per_year: Array = r["production_per_year"]
		resources.append({
			"id": r["id"],
			"name": r["name"],
			"tier": int(r["tier"]),
			"rarity": float(r["rarity"]),
			"price": float(r["price"]),
			"per_year": Vector2(per_year[0], per_year[1]),
			"icon": r["icon"],
			"tint": Color.html(r.get("tint", "#ffffff")),
		})


static func value(path: String) -> Variant:
	ensure_loaded()
	var node: Variant = data
	for key in path.split("."):
		if typeof(node) != TYPE_DICTIONARY or not node.has(key):
			push_error("Config: missing key '%s'" % path)
			return null
		node = node[key]
	return node


static func num(path: String) -> float:
	return float(value(path))


static func integer(path: String) -> int:
	return int(value(path))
