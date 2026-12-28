class_name Config
## Reads data/config.json, which holds every tunable number and the resource list.
## Look values up by dotted path: Config.num("costs.track"), Config.integer("train.capacity").
## data/mapgen.json (map generation: terrain, rivers, product gradient maps) is loaded alongside
## and read under the "mapgen" prefix: Config.num("mapgen.rivers.count").

const PATH := "res://data/config.json"
const MAPGEN_PATH := "res://data/mapgen.json"
const DIFFICULTY_PATH := "res://data/difficulty.json"

static var data: Dictionary = {}
## Parsed resources: {id, name, tier, rarity, price, per_year: Vector2, icon, tint: Color}
static var resources: Array[Dictionary] = []
## The chosen difficulty preset (a key of difficulty.json's "presets"); "" = config.json as it is.
static var difficulty := ""
static var _overridden := {}  # dotted key -> the config.json value it replaced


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
	var mapgen: Variant = JSON.parse_string(FileAccess.get_file_as_string(MAPGEN_PATH))
	if typeof(mapgen) == TYPE_DICTIONARY:
		data["mapgen"] = mapgen
	else:
		push_error("Config: could not parse %s" % MAPGEN_PATH)
	_overridden = {}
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
	if difficulty != "":
		set_difficulty(difficulty)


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


## Difficulty presets from data/difficulty.json: {"default": name, "presets": {name: {label, description,
## overrides: {"dotted.config.key": value}}}}. Empty when the file is missing.
static func difficulty_data() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DIFFICULTY_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Config: could not parse %s" % DIFFICULTY_PATH)
		return {}
	return parsed


## Preset names in file order.
static func difficulty_names() -> Array:
	return difficulty_data().get("presets", {}).keys()


## Apply a difficulty preset: the values it names replace those loaded from config.json (the
## replaced ones are restored first, so presets never stack), so every Config.num/integer/value
## call sees them. Returns false for an unknown name.
static func set_difficulty(preset: String) -> bool:
	ensure_loaded()
	var presets: Dictionary = difficulty_data().get("presets", {})
	if not presets.has(preset):
		push_error("Config: unknown difficulty '%s'" % preset)
		return false
	for key in _overridden:
		_set_path(key, _overridden[key])
	_overridden = {}
	var overrides: Dictionary = presets[preset].get("overrides", {})
	for key in overrides:
		var old: Variant = value(key)
		if old == null:
			continue
		_overridden[key] = old
		_set_path(key, overrides[key])
	difficulty = preset
	return true


static func _set_path(path: String, v: Variant) -> void:
	var keys := path.split(".")
	var node: Dictionary = data
	for i in keys.size() - 1:
		node = node[keys[i]]
	node[keys[-1]] = v
