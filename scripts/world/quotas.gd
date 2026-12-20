class_name Quotas
extends RefCounted
## Must-have quotas: from year quota.start_year, each year start picks a few towns that must have
## a number of their wants satisfied (Town.want_satisfied) before the year ends, or the game is
## lost (Main._end_year). Quotas never grow; quota.additive keeps last year's towns and adds new ones.

## The quota towns: {town: Town, need: int} (need = how many of its wants must be satisfied).
var active: Array[Dictionary] = []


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


## Year start: pick randi_range(quota.towns_min, quota.towns_max) new quota towns among `towns`
## with at least one want (and no quota yet, when quota.additive keeps the old ones; otherwise
## the old list is replaced). Each rolls its need from quota.wants, clamped to its wants.
## With a `map`, the new quotas must keep the whole list feasible (see feasible): a town that
## doesn't fit is tried with a smaller need, then skipped for another town; if none fits, fewer
## (or no) new quotas are set. Carried-over quotas are kept as they are. map == null: no check.
func roll_year(towns: Array, map: WorldMap = null) -> void:
	if not Config.value("quota.additive"):
		_set_active([])
	for e in active:
		e["need"] = need(e["town"])  # a town with fewer wants now keeps a reachable quota
	var pool: Array = towns.filter(func(t: Town) -> bool: return t.demand.size() > 0 and _entry(t).is_empty())
	pool.shuffle()
	var count := randi_range(Config.integer("quota.towns_min"), Config.integer("quota.towns_max"))
	var span: Array = Config.value("quota.wants")
	var list := active.duplicate()
	var rolled := {}  # Town -> its rolled need
	for t: Town in pool:
		rolled[t] = clampi(randi_range(int(span[0]), int(span[1])), 1, t.demand.size())
	if map == null:
		for t: Town in pool.slice(0, count):
			list.append({"town": t, "need": rolled[t]})
		_set_active(list)
		return
	var land := _landmasses(map)
	var added := 0
	# Pass 0: each town at its rolled need (other towns are tried before smaller needs);
	# pass k: towns not taken yet, with their need lowered by k.
	var taken := {}
	var max_need := 1
	for t: Town in pool:
		max_need = maxi(max_need, rolled[t])
	for lower in max_need:
		for t: Town in pool:
			if added >= count:
				break
			var n: int = rolled[t] - lower
			if taken.has(t) or n < 1:
				continue
			var trial := list.duplicate()
			trial.append({"town": t, "need": n})
			if feasible(trial, map, land):
				list = trial
				taken[t] = true
				added += 1
	if added < mini(count, pool.size()):
		push_warning("Quotas: only %d of %d new must-have quotas are feasible this year" % [added, count])
	_set_active(list)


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
