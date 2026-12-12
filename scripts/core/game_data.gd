class_name GameData
## Shared game rules built on top of Config: terrain types, resource lookups,
## tax/upkeep formulas and small formatting helpers.

enum Terrain { GRASS, SAND, FOREST, MOUNTAIN, WATER, TOWN, RIVER }


static func res(r: int) -> Dictionary:
	return Config.resources[r]


static func res_count() -> int:
	Config.ensure_loaded()
	return Config.resources.size()


static func res_name(r: int) -> String:
	return Config.resources[r]["name"]


static func price(r: int) -> float:
	return Config.resources[r]["price"]


static func tier(r: int) -> int:
	return Config.resources[r]["tier"]


static func resources_of_tier(t: int) -> Array[int]:
	var out: Array[int] = []
	for i in res_count():
		if tier(i) == t:
			out.append(i)
	return out


## Random resource of the given tier, weighted by rarity, skipping `exclude`.
static func pick_weighted_resource(exclude: Array, of_tier: int = 1) -> int:
	var total := 0.0
	for i in res_count():
		if tier(i) == of_tier and i not in exclude:
			total += Config.resources[i]["rarity"]
	if total <= 0.0:
		return -1
	var roll := randf() * total
	for i in res_count():
		if tier(i) != of_tier or i in exclude:
			continue
		roll -= Config.resources[i]["rarity"]
		if roll < 0.0:
			return i
	return -1


static func tax_for_year(year: int) -> int:
	return int(round(Config.num("tax.base") * pow(Config.num("tax.growth_per_year"), year - 1) / 10.0)) * 10


## How many towns appear at a year end: one per towns.income_per_town of all-time delivery
## income, minus the towns already added, held to [towns.min_per_year, towns.max_per_year]
## and to the map.town_count cap (current = towns on the map now).
static func towns_due(total_income: int, added: int, current: int) -> int:
	var by_income := int(floor(total_income / Config.num("towns.income_per_town"))) - added
	var n := clampi(by_income, Config.integer("towns.min_per_year"), Config.integer("towns.max_per_year"))
	return clampi(n, 0, maxi(0, Config.integer("map.town_count") - current))


## Distance (hexes) from its nearest town at which a new town should appear, for a roll u
## in [0, 1): skewed toward towns.min_distance by towns.near_bias.
static func town_distance(u: float) -> int:
	var lo := Config.num("towns.min_distance")
	var hi := Config.num("towns.max_distance")
	return int(round(lo + (hi - lo) * pow(clampf(u, 0.0, 1.0), Config.num("towns.near_bias"))))


static func upkeep_multiplier(year: int) -> float:
	return pow(Config.num("upkeep.growth_per_year"), year - 1)


## Upkeep for a network of the given size in the given year.
static func upkeep_for(year: int, trains: int, stations: int, track_tiles: int, signs: int) -> int:
	var base := trains * Config.num("upkeep.train") + stations * Config.num("upkeep.station") \
		+ track_tiles * Config.num("upkeep.track_tile") + signs * Config.num("upkeep.sign")
	return int(round(base * upkeep_multiplier(year)))


## Profit multiplier for carrying goods from `origin` to `dest` (cells).
static func distance_bonus(origin: Vector2i, dest: Vector2i) -> float:
	return 1.0 + Hex.distance(origin, dest) / Config.num("trade.distance_bonus_per_tiles")


static func make_icon(r: int, size: int = 22) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = load(Config.resources[r]["icon"])
	tr.modulate = Config.resources[r]["tint"]
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(size, size)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


static func format_money(v: int) -> String:
	var s := str(absi(v))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-$" if v < 0 else "$") + s + out
