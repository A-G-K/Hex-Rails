class_name Config
## Reads the config files in data/config/ (FILES: economy, towns, upgrades, resources, trains, ui,
## audio), which together hold every tunable number and the resource list. They are merged into one
## dictionary; a top-level key may appear in only one file (keys starting with "_" are notes and skipped).
## Look values up by dotted path: Config.num("costs.track"), Config.integer("train.capacity").
## data/mapgen.json (map generation: terrain, rivers, product gradient maps) is loaded alongside
## and read under the "mapgen" prefix: Config.num("mapgen.rivers.count").

## The config folder. load_from() also takes a single .json file holding the whole config (tests).
const PATH := "res://data/config/"
## The files of PATH, merged in this order.
const FILES := ["economy.json", "towns.json", "upgrades.json", "resources.json", "trains.json",
		"ui.json", "audio.json"]
const MAPGEN_PATH := "res://data/mapgen.json"
const DIFFICULTY_PATH := "res://data/difficulty.json"

static var data: Dictionary = {}
## Parsed resources: {id, name, tier, rarity, price, per_year: Vector2, icon, tint: Color,
## inputs: Array[int] (recipe: the goods a tier 2/3 good is processed from; empty for tier 1)}
static var resources: Array[Dictionary] = []
## The chosen difficulty preset (a key of difficulty.json's "presets"); "" = the config files as they are.
static var difficulty := ""
static var _overridden := {}  # dotted key -> the config value it replaced


static func ensure_loaded() -> void:
	if data.is_empty():
		load_from(PATH)


## Parse one JSON file into a dictionary ({} plus an error when it can't).
static func _parse_file(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Config: could not parse %s" % path)
		return {}
	return parsed


## Load the config folder (path ending in "/": every file of FILES, merged) or one whole-config file.
static func load_from(path: String) -> void:
	var merged := {}
	if path.ends_with("/"):
		for f: String in FILES:
			var part := _parse_file(path + f)
			for key: String in part:
				if key.begins_with("_"):
					continue
				if merged.has(key):
					push_error("Config: key '%s' is in more than one file (%s)" % [key, f])
					continue
				merged[key] = part[key]
	else:
		merged = _parse_file(path)
	if merged.is_empty():
		return
	data = merged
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
			"inputs": [] as Array[int],
		})
	# Recipes: "inputs" lists resource ids; stored as resource indices.
	var raw: Array = data["resources"]
	for i in raw.size():
		for id: String in raw[i].get("inputs", []):
			var j := -1
			for k in raw.size():
				if raw[k]["id"] == id:
					j = k
			if j < 0:
				push_error("Config: resource '%s' has unknown input '%s'" % [raw[i]["id"], id])
			else:
				resources[i]["inputs"].append(j)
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


## Apply a difficulty preset: the values it names replace those loaded from the config files (the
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
