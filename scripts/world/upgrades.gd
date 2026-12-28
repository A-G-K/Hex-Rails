class_name Upgrades
extends RefCounted
## Town upgrades: from year upgrade.start_year, each year start offers up to upgrade.choices towns
## to level up (Main shows them in the choice panel; the player picks one). A town qualifies when
## it is below the max level (town.growth), has room for a product (Town.can_add_make), and at
## least one product of the tier its next level unlocks (level 2 -> tier 2, level 3 -> tier 3)
## that it doesn't make or want has a product map value above 0 at the town (GradientMaps;
## tier 2+ maps are live, built from which goods nearby towns want). Main holds one
## (`Main.upgrades`).


## Up to `n` offers {town: Town, level: int (the level it reaches), res: int (the product it
## gains), buyer: Town or null (the town that will need it, WorldMap.pick_buyer; shown on the card)},
## each a different town. Towns are drawn without replacement, weighted by
## Town.last_year_bought_total + 1; each offer's product is drawn from the town's qualifying
## products, weighted by product map value × rarity. Fewer (or no) offers when fewer towns
## qualify. Refreshes the live gradient fields first.
func roll_offers(map: WorldMap, n: int) -> Array[Dictionary]:
	var offers: Array[Dictionary] = []
	if map == null or map.gradients == null or n <= 0:
		return offers
	map.gradients.refresh_demand_fields(map)
	var pool: Array[Town] = []
	var cands := {}  # Town -> [[res, weight], ...]
	for t in map.towns:
		var opts := candidates(t, map)
		if not opts.is_empty():
			pool.append(t)
			cands[t] = opts
	while offers.size() < n and not pool.is_empty():
		var weights: Array[float] = []
		for t in pool:
			weights.append(float(t.last_year_bought_total + 1))
		var i := _pick(weights)
		var town: Town = pool[i]
		pool.remove_at(i)
		var opts: Array = cands[town]
		var ow: Array[float] = []
		for o: Array in opts:
			ow.append(float(o[1]))
		var res: int = opts[_pick(ow)][0]
		offers.append({"town": town, "level": int(town.next_growth()["level"]), "res": res,
			"buyer": map.pick_buyer(res, town)})
	return offers


## The products `town` could gain from its next upgrade: [[res, weight]] with weight = product
## map value at the town × rarity (only values above 0), or [] when the town doesn't qualify.
## Reads the gradient fields as they are (roll_offers refreshes the live ones first).
func candidates(town: Town, map: WorldMap) -> Array:
	var out: Array = []
	var step := town.next_growth()
	if step.is_empty() or not town.can_add_make() or map.gradients == null:
		return out
	for r in GameData.resources_of_tier(int(step["unlocks_tier"])):
		if town.production.has(r) or town.demand.has(r):
			continue
		var v := map.gradients.town_value(GameData.res(r)["id"], town)
		if v > 0.0:
			out.append([r, v * float(GameData.res(r)["rarity"])])
	return out


## Applies an accepted offer: the town reaches offer.level and gains offer.res as a product (a
## normal yearly batch), and offer.buyer (the town named on the card) gets a permanent want for it
## unless it already wants it. Without a buyer (no town could take the want when the offer was
## rolled) the old fallback runs: the map's first tier 2 product must be wanted by the next new town
## (WorldMap.pending_want); otherwise ensure_makes_wanted picks the nearest town. Then
## town.grew(step) fires (WorldMap builds houses and runs ensure_makes_wanted; Main toasts) and
## town.changed.
func apply(offer: Dictionary) -> void:
	var town: Town = offer.get("town")
	if town == null:
		return
	var level := int(offer.get("level", town.level + 1))
	var step := {}
	for s: Dictionary in Config.value("town.growth"):
		if int(s["level"]) == level:
			step = s
	if step.is_empty():
		push_warning("Upgrades: no town.growth step for level %d" % level)
		return
	town.level = level
	var r := int(offer.get("res", -1))
	var map := town.map
	var buyer: Town = offer.get("buyer")
	if buyer != null and not is_instance_valid(buyer):
		buyer = null
	if r >= 0 and town.add_product(r):
		if map != null:
			var first := GameData.tier(r) == 2 and map.claim_first_tier2()  # keep the flag consistent
			if buyer != null:
				if not buyer.demand.has(r) and not buyer.add_demand(r, true):
					buyer = null  # full since the roll: fall back below
			if buyer == null and first:
				map.pending_want = r  # the next new town must want the map's first tier 2 product
			# Otherwise ensure_makes_wanted (on grew) gives it the nearest buyer if none wants it yet.
	elif r >= 0:
		push_warning("Upgrades: %s could not take product %d" % [town.name, r])
	town.grew.emit(step)
	town.changed.emit()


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
