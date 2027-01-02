class_name GameData
## Shared game rules built on top of Config: terrain types, resource lookups,
## tax/upkeep formulas and small formatting helpers.

## MARSH and JUNGLE come last so the older values keep their numbers.
enum Terrain { GRASS, SAND, FOREST, MOUNTAIN, WATER, TOWN, RIVER, MARSH, JUNGLE }


static func res(r: int) -> Dictionary:
	return Config.resources[r]


static func res_count() -> int:
	Config.ensure_loaded()
	return Config.resources.size()


static func res_name(r: int) -> String:
	return Config.resources[r]["name"]


## A good's price per unit: its config price times the difficulty's trade.price_multiplier.
static func price(r: int) -> float:
	return Config.resources[r]["price"] * Config.num("trade.price_multiplier")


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
	return pick_weighted_from(resources_of_tier(of_tier), exclude)


## Random resource out of `pool` (resource indices), weighted by rarity, skipping `exclude`.
## `high_tier_bias` multiplies the weight of tier 2 and 3 goods (a trading town's tier2_want_bias).
## Returns -1 when nothing is left to pick (an empty pool is empty, not "any resource").
static func pick_weighted_from(pool: Array, exclude: Array = [], high_tier_bias := 1.0) -> int:
	var total := 0.0
	for i: int in pool:
		if i not in exclude:
			total += _pick_weight(i, high_tier_bias)
	if total <= 0.0:
		return -1
	var roll := randf() * total
	for i: int in pool:
		if i in exclude:
			continue
		roll -= _pick_weight(i, high_tier_bias)
		if roll < 0.0:
			return i
	return -1


static func _pick_weight(r: int, high_tier_bias: float) -> float:
	return float(Config.resources[r]["rarity"]) * (high_tier_bias if tier(r) >= 2 else 1.0)


## The resource index of id ("grain"), or -1.
static func res_index(id: String) -> int:
	for i in res_count():
		if Config.resources[i]["id"] == id:
			return i
	return -1


## Recipe (v0.2.11, config resources[].inputs): the goods r is processed from (one tier 1 good for a
## tier 2 good, two different tier 2 goods for a tier 3 good); [] for tier 1.
static func inputs(r: int) -> Array[int]:
	var out: Array[int] = []
	out.assign(Config.resources[r].get("inputs", []))
	return out


## The goods whose recipe uses r as an input (e.g. grain -> [bread]).
static func outputs_from(r: int) -> Array[int]:
	var out: Array[int] = []
	for i in res_count():
		if r in Config.resources[i].get("inputs", []):
			out.append(i)
	return out


static func tax_for_year(year: int) -> int:
	return int(round(Config.num("tax.base") * pow(Config.num("tax.growth_per_year"), year - 1) / 10.0)) * 10


## Cumulative goods (units sold to towns, all game) needed for the n-th new town (n >= 1):
## base * (growth^n - 1) / (growth - 1), so 100, 250, 475, 813, ... for base 100, growth 1.5.
static func goods_threshold(n: int) -> int:
	var base := Config.num("towns.goods_threshold_base")
	var g := Config.num("towns.goods_threshold_growth")
	if n <= 0:
		return 0
	if is_equal_approx(g, 1.0):
		return int(round(base * n))
	return int(round(base * (pow(g, n) - 1.0) / (g - 1.0)))


## How many new towns the goods sold so far have earned (their thresholds are passed).
static func towns_earned(goods_sold: int) -> int:
	var n := 0
	while n < 1000 and goods_threshold(n + 1) <= goods_sold:
		n += 1
	return n


## How many towns appear at a year end: the towns earned by goods sold so far
## (towns_earned) minus the towns already added, held to towns.max_per_year and to the
## map.town_count cap (current = towns on the map now).
static func towns_due(goods_sold: int, added: int, current: int) -> int:
	var n := clampi(towns_earned(goods_sold) - added, 0, Config.integer("towns.max_per_year"))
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
static func upkeep_for(year: int, trains: int, stations: int, track_tiles: int) -> int:
	var base := trains * Config.num("upkeep.train") + stations * Config.num("upkeep.station") \
		+ track_tiles * Config.num("upkeep.track_tile")
	return int(round(base * upkeep_multiplier(year)))


## Profit multiplier for carrying goods from `origin` to `dest` (cells).
static func distance_bonus(origin: Vector2i, dest: Vector2i) -> float:
	return 1.0 + Hex.distance(origin, dest) / Config.num("trade.distance_bonus_per_tiles")


## A good's icon, tinted (on self_modulate, so callers may still set modulate, and the tier glow
## child keeps its own colour), with its tier glow (TierGlow.apply: tier 2 blue, tier 3 purple) and a
## tooltip naming it ("Planks\nTier 2 · rare"; shown where the caller lets the mouse through).
static func make_icon(r: int, size: int = 22) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = load(Config.resources[r]["icon"])
	tr.self_modulate = Config.resources[r]["tint"]
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(size, size)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tier_note := TierGlow.tier_text(r)
	tr.tooltip_text = UiKit.tip(res_name(r) + ("\n" + tier_note if tier_note != "" else ""))
	TierGlow.apply(tr, r)
	return tr


static func format_money(v: int) -> String:
	var s := str(absi(v))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-$" if v < 0 else "$") + s + out
