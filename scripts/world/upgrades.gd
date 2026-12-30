class_name Upgrades
extends RefCounted
## Town level-up upgrades (v0.2.9). When a town's level bar is full (Town.can_level_up), the
## player levels it up and picks one of `town_upgrades.choices` different upgrades drawn from the
## pool in config `town_upgrades` (weighted, each with enabled / repeatable / min_level / value):
## factories, growth, taxation, efficient_transport, stock_exchange, streamline, luxury. The effects
## are multipliers on Town (production / want / income / fill) plus, for luxury, a new tier 2 (or
## tier 3) product for the town itself (nearby towns then want it, WorldMap.ensure_makes_wanted).
## Main holds one (`Main.upgrades`).

const IDS: Array[String] = ["factories", "growth", "taxation", "efficient_transport", "stock_exchange", "streamline", "luxury"]


## The offers for `town`'s pending level: town.level_offers when already rolled (so reopening the
## panel shows the same ones), else up to `n` different eligible upgrades drawn by weight, stored
## in town.level_offers and returned. Offer: {id, town, title, text} plus {res} (the good it will
## make) for luxury and {makes: Array[int]} (the goods the player may keep) for streamline. [] when the town can't
## level up or nothing is eligible.
func roll_level_offers(town: Town, map: WorldMap, n: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if town == null:
		return out
	if not town.level_offers.is_empty():
		for o: Dictionary in town.level_offers:
			out.append(o)
		return out
	if not town.can_level_up() or n <= 0:
		return out
	if map == null:
		map = town.map
	var pool: Array[Dictionary] = []
	var weights: Array[float] = []
	for id in IDS:
		var o := _make_offer(id, town, map)
		if o.is_empty():
			continue
		pool.append(o)
		weights.append(Config.num("town_upgrades.%s.weight" % id))
	while out.size() < n and not pool.is_empty():
		var i := _pick(weights)
		out.append(pool[i])
		pool.remove_at(i)
		weights.remove_at(i)
	town.level_offers = out.duplicate()
	return out


## The offer for upgrade `id` at `town`, or {} when it isn't eligible (disabled, the town below
## town_upgrades.<id>.min_level, already taken and not repeatable, or nothing for it to act on).
func _make_offer(id: String, town: Town, map: WorldMap) -> Dictionary:
	if not bool(Config.value("town_upgrades.%s.enabled" % id)):
		return {}
	if town.level < Config.integer("town_upgrades.%s.min_level" % id):
		return {}
	if not bool(Config.value("town_upgrades.%s.repeatable" % id)) and town.upgrade_count(id) > 0:
		return {}
	var o := {"id": id, "town": town}
	match id:
		"factories":
			if town.production.is_empty():
				return {}
		"growth", "efficient_transport":
			if town.demand.is_empty():
				return {}
		"taxation", "stock_exchange":
			pass
		"streamline":
			if town.upgrade_count("streamline") > 0 \
					or town.production.size() < Config.integer("town_upgrades.streamline.min_makes"):
				return {}
			var makes: Array[int] = []
			for r: int in town.production:
				makes.append(r)
			makes.sort()
			o["makes"] = makes
		"luxury":
			var r := _pick_luxury(town, map)
			if r < 0:
				return {}
			o["res"] = r
		_:
			return {}
	o["title"] = title(id)
	o["text"] = describe(o)
	return o


## Applies a picked level-up offer: false (nothing changes) if the town can't level up or the
## offer is invalid (streamline needs `keep_res` in offer.makes; luxury needs room for the product
## and a good the town doesn't make or want yet). Else the bar pays for the level
## (level_progress −= level_needed()), the level rises, the effect applies, the id joins
## upgrades_taken, level_offers clears, and town.grew(step) (houses, ensure_makes_wanted) and
## town.changed fire.
func apply_level(offer: Dictionary, keep_res := -1) -> bool:
	var town: Town = offer.get("town")
	if town == null or not is_instance_valid(town) or not town.can_level_up():
		return false
	var id := String(offer.get("id", ""))
	if id not in IDS:
		return false
	var map: WorldMap = town.map
	var lux_res := -1
	match id:
		"streamline":
			if keep_res not in offer.get("makes", []) or not town.production.has(keep_res):
				return false
		"luxury":
			lux_res = int(offer.get("res", -1))
			if lux_res < 0 or not _can_make_luxury(town) or town.demand.has(lux_res) \
					or town.production.has(lux_res):
				return false
	town.level_progress -= town.level_needed()
	town.level += 1
	town.upgrades_taken.append(id)
	match id:
		"factories":
			town.rescale_production()
		"growth":
			town.rescale_wants()
		"streamline":
			town.keep_only_product(keep_res)
			town.rescale_production()
		"luxury":
			town.add_product(lux_res)
			if map != null and GameData.tier(lux_res) == 2:
				map.claim_first_tier2()  # keep the flag consistent
			# town.grew below runs WorldMap.ensure_makes_wanted: nearby towns start wanting it.
	town.level_offers.clear()
	town.grew.emit(_growth_step(town.level))
	town.changed.emit()
	return true


## The config town.growth step for `level` ({level, new_buildings}); no houses when it's missing.
static func _growth_step(level: int) -> Dictionary:
	for s: Dictionary in Config.value("town.growth"):
		if int(s["level"]) == level:
			return s
	return {"level": level, "new_buildings": 0}


## The card title for upgrade `id`.
static func title(id: String) -> String:
	match id:
		"factories": return "More factories"
		"growth": return "Growth"
		"taxation": return "Taxation policies"
		"efficient_transport": return "Efficient transport"
		"stock_exchange": return "Stock exchange"
		"streamline": return "Streamline production"
		"luxury": return "Luxury products"
	return id.capitalize()


## The card text for an offer (one or two short sentences, values from config).
static func describe(offer: Dictionary) -> String:
	var id := String(offer.get("id", ""))
	match id:
		"factories":
			return "+%d%% of every good this town makes." % roundi(Config.num("town_upgrades.factories.value") * 100)
		"growth":
			return "+%d%% wants: the town buys more of every good it wants." % roundi(Config.num("town_upgrades.growth.value") * 100)
		"taxation":
			return "Sales in this town earn +%d%%." % roundi(Config.num("town_upgrades.taxation.value") * 100)
		"efficient_transport":
			return "Each delivered unit fills %d units of want (and of the level bar)." % Config.integer("town_upgrades.efficient_transport.value")
		"stock_exchange":
			var secs := Config.num("town_upgrades.stock_exchange.seconds")
			var per := "minute" if is_equal_approx(secs, 60.0) else "%ds" % roundi(secs)
			return "Earns %s every %s." % [GameData.format_money(Config.integer("town_upgrades.stock_exchange.value")), per]
		"streamline":
			return "Makes only one of its goods (you pick), at x%s." % _num_text(Config.num("town_upgrades.streamline.value"))
		"luxury":
			var r := int(offer.get("res", -1))
			if r < 0:
				return "Starts making a new rare good. Nearby towns will want it."
			return "Starts making %s (tier %d). Nearby towns will want it." % [GameData.res_name(r), GameData.tier(r)]
	return ""


static func _num_text(v: float) -> String:
	return str(roundi(v)) if is_equal_approx(v, roundf(v)) else str(v)


# ---------------------------------------------------------------- luxury

## The luxury good's tier for `town`: town_upgrades.luxury.tier, or tier_after when the town already
## makes or wants a good of that tier.
static func luxury_tier(town: Town) -> int:
	var t := Config.integer("town_upgrades.luxury.tier")
	for r: int in town.production.keys() + town.demand.keys():
		if GameData.tier(r) == t:
			return Config.integer("town_upgrades.luxury.tier_after")
	return t


## Whether `town` can take a luxury product: room for a product (Town.can_add_make) and not
## streamlined (a streamlined town makes only one good).
static func _can_make_luxury(town: Town) -> bool:
	return town.can_add_make() and town.upgrade_count("streamline") == 0


## The luxury good `town` would start making, or -1 when it can't take one (_can_make_luxury) or
## no good of its luxury tier is left. Drawn from the goods of luxury_tier(town) it neither makes
## nor wants, weighted by rarity × the good's product field at the town (Town.pick_product, after
## refreshing the live fields).
func _pick_luxury(town: Town, map: WorldMap) -> int:
	if not _can_make_luxury(town):
		return -1
	if map != null and map.gradients != null:
		map.gradients.refresh_demand_fields(map)
	return town.pick_product(luxury_tier(town), town.production.keys() + town.demand.keys())


## A weighted random index into `weights` (all equal when they sum to 0).
static func _pick(weights: Array[float]) -> int:
	var total := 0.0
	for w in weights:
		total += maxf(w, 0.0)
	if total <= 0.0:
		return randi() % weights.size()
	var roll := randf() * total
	for i in weights.size():
		roll -= maxf(weights[i], 0.0)
		if roll < 0.0:
			return i
	return weights.size() - 1
