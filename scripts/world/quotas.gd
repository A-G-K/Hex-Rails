class_name Quotas
extends RefCounted
## Contracts (must-have quotas): from year quota.start_year, each year start offers
## quota.choices contracts (roll_offers); the player accepts quota.picks_per_year of them
## (accept_offer), or with quota.choose false they are accepted at random (auto_pick). A contract town must have a number of its wants satisfied (Town.want_satisfied)
## before the year ends, or the game is lost (Main._end_year). Contracts never grow;
## quota.additive keeps last year's contracts and adds the new ones.

## The quota towns: {town: Town, need: int} (need = how many of its wants must be satisfied).
var active: Array[Dictionary] = []
## Set by roll_offers when quota.additive is off: the next accept_offer replaces the list.
var _replace_next := false


## True when no town has a quota.
func is_empty() -> bool:
	return active.is_empty()


func _entry(town: Town) -> Dictionary:
	for e in active:
		if e["town"] == town:
			return e
	return {}


## How many of the town's wants must be satisfied this year (0 = no quota). Clamped to the
## town's current number of wants (never more, never below 1 while it has any).
func need(town: Town) -> int:
	var e := _entry(town)
	if e.is_empty():
		return 0
	return clampi(int(e["need"]), 1, town.demand.size()) if town.demand.size() > 0 else 0


## How many of the town's wants are satisfied so far this year.
func met(town: Town) -> int:
	return town.wants_satisfied()


## Quota towns whose quota isn't met yet.
func unmet_towns() -> Array[Town]:
	var out: Array[Town] = []
	for e in active:
		var t: Town = e["town"]
		if met(t) < need(t):
			out.append(t)
	return out


## Year start: up to `n` contract offers {town, need} for the player to choose from (Main's choice
## panel), each a different town with at least one want and no active contract. Each rolls its
## need from quota.wants (clamped to its wants); with a `map`, an offer must be feasible together
## with the active contracts (see feasible; with quota.additive off, on its own): a town that
## doesn't fit is tried with a smaller need, then skipped. Fewer (or no) offers when fewer towns
## fit. map == null: no check. Also clamps the carried-over contracts to their towns' wants.
func roll_offers(towns: Array, map: WorldMap, n: int) -> Array[Dictionary]:
	var additive: bool = Config.value("quota.additive")
	_replace_next = not additive
	for e in active:
		e["need"] = need(e["town"])  # a town with fewer wants now keeps a reachable quota
	var base: Array = active.duplicate() if additive else []
	var pool: Array = towns.filter(func(t: Town) -> bool:
		return t.demand.size() > 0 and (not additive or _entry(t).is_empty()))
	pool.shuffle()
	var span: Array = Config.value("quota.wants")
	var land := _landmasses(map) if map != null else PackedInt32Array()
	var offers: Array[Dictionary] = []
	for t: Town in pool:
		if offers.size() >= n:
			break
		var rolled := clampi(randi_range(int(span[0]), int(span[1])), 1, t.demand.size())
		for k in range(rolled, 0, -1):
			var offer := {"town": t, "need": k}
			if map == null or feasible(base + [offer], map, land):
				offers.append(offer)
				break
	return offers


## The player accepted `offer` ({town, need}, from roll_offers): it joins the active contracts
## (the first accept after a roll replaces last year's list when quota.additive is off) and the
## town's quota_need mirrors it (Town.changed fires).
func accept_offer(offer: Dictionary) -> void:
	var list: Array = [] if _replace_next else active.duplicate()
	_replace_next = false
	list = list.filter(func(e: Dictionary) -> bool: return e["town"] != offer["town"])
	list.append({"town": offer["town"], "need": int(offer["need"])})
	_set_active(list)


## Automatic contracts (config quota.choose false): rolls the year's offers (roll_offers with
## quota.choices) and accepts `n` of them at random (accept_offer). Returns the accepted offers
## ({town, need}), [] if none.
func auto_pick(towns: Array, map: WorldMap, n: int) -> Array[Dictionary]:
	var picked: Array[Dictionary] = []
	if n <= 0:
		return picked
	var offers := roll_offers(towns, map, maxi(Config.integer("quota.choices"), n))
	offers.shuffle()
	for o: Dictionary in offers:
		if picked.size() >= n:
			break
		# Each offer was checked against last year's contracts; a second pick must also fit the first.
		if not picked.is_empty() and map != null and not feasible(active + [o], map):
			continue
		accept_offer(o)
		picked.append(o)
	return picked


## Hexes from `town`'s centre to the centre of the nearest OTHER town that makes r; -1 if none.
func nearest_producer_distance(town: Town, r: int, map: WorldMap) -> int:
	var best := -1
	if map == null:
		return best
	for t in map.towns:
		if t != town and t.production.has(r):
			var d := Hex.distance(town.center, t.center)
			if best < 0 or d < best:
				best = d
	return best


## Whether every quota in `entries` ({town, need}) can be met in one year: some choice of `need`
## wants per town works when, for each good and each landmass, the sum of
## ceil(quota.want_fill_share × demand_cap) over the chosen wants is at most the yearly production
## of that good by the other towns on that landmass, and each amount is at most what a town can
## buy in a year at the slowest pace (year_seconds / town.consume_batch_seconds × town.consume_min).
## `land` is a cache from _landmasses (computed when empty).
func feasible(entries: Array, map: WorldMap, land := PackedInt32Array()) -> bool:
	if entries.is_empty():
		return true
	if land.is_empty():
		land = _landmasses(map)
	var share := Config.num("quota.want_fill_share")
	var pace := floori(Config.num("year_seconds") / maxf(Config.num("town.consume_batch_seconds"), 0.001)) \
		* Config.integer("town.consume_min")
	# Per entry: its options, each an Array of wanted resources (every `need`-sized subset of its wants).
	var options: Array = []
	for e: Dictionary in entries:
		var t: Town = e["town"]
		var wants: Array = t.demand.keys().filter(func(r: int) -> bool:
			return ceili(share * int(t.demand_cap.get(r, 0))) <= pace)
		var k := clampi(int(e["need"]), 1, maxi(t.demand.size(), 1))
		var subsets := _subsets(wants, k)
		if subsets.is_empty():
			return false
		options.append(subsets)
	return _search(entries, options, 0, [], map, land, share)


## Depth-first over every entry's options; checks the supply once all are chosen.
func _search(entries: Array, options: Array, i: int, chosen: Array, map: WorldMap, land: PackedInt32Array,
		share: float) -> bool:
	if i == entries.size():
		return _supply_ok(entries, chosen, map, land, share)
	for opt: Array in options[i]:
		if _search(entries, options, i + 1, chosen + [opt], map, land, share):
			return true
	return false


## For each (good, landmass): the chosen wants' fill amounts fit the production of the towns on
## that landmass that aren't among the towns wanting that good.
func _supply_ok(entries: Array, chosen: Array, map: WorldMap, land: PackedInt32Array, share: float) -> bool:
	var need_by := {}     # Vector2i(res, landmass) -> units
	var wanters := {}     # Vector2i(res, landmass) -> [Town]
	for i in entries.size():
		var t: Town = entries[i]["town"]
		var lm := _town_land(t, land)
		for r: int in chosen[i]:
			var key := Vector2i(r, lm)
			need_by[key] = int(need_by.get(key, 0)) + ceili(share * int(t.demand_cap.get(r, 0)))
			if not wanters.has(key):
				wanters[key] = []
			wanters[key].append(t)
	for key: Vector2i in need_by:
		var supply := 0
		for t: Town in map.towns:
			if t in wanters[key] or _town_land(t, land) != key.y:
				continue
			supply += int(t.production.get(key.x, 0))
		if int(need_by[key]) > supply:
			return false
	return true


## Every k-sized subset of `items` ([] when it has fewer than k items).
static func _subsets(items: Array, k: int) -> Array:
	var out: Array = []
	if k <= 0:
		return [[]]
	if items.size() < k:
		return out
	for i in items.size():
		for rest: Array in _subsets(items.slice(i + 1), k - 1):
			out.append([items[i]] + rest)
	return out


## Landmass id per cell (Hex.id): connected cells that are not water or mountain (towns
## included, rivers bridged); -1 for water and mountains.
static func _landmasses(map: WorldMap) -> PackedInt32Array:
	var ids := PackedInt32Array()
	ids.resize(Hex.W * Hex.H)
	ids.fill(-1)
	var next := 0
	for i in ids.size():
		if ids[i] >= 0 or not _passable(map, Hex.cell(i)):
			continue
		ids[i] = next
		var queue: Array[Vector2i] = [Hex.cell(i)]
		while not queue.is_empty():
			var c: Vector2i = queue.pop_back()
			for n in Hex.neighbors(c):
				if Hex.in_bounds(n) and ids[Hex.id(n)] < 0 and _passable(map, n):
					ids[Hex.id(n)] = next
					queue.append(n)
		next += 1
	return ids


static func _passable(map: WorldMap, c: Vector2i) -> bool:
	var t := map.terrain_at(c)
	return t != GameData.Terrain.WATER and (map.can_hold_track(c) or t == GameData.Terrain.TOWN)


static func _town_land(t: Town, land: PackedInt32Array) -> int:
	return land[Hex.id(t.center)]


func _set_active(list: Array) -> void:
	for e in active:
		(e["town"] as Town).quota_need = 0
	active.clear()
	for e: Dictionary in list:
		active.append(e)
		var t: Town = e["town"]
		t.quota_need = int(e["need"])
		t.changed.emit()
