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
func roll_year(towns: Array) -> void:
	if not Config.value("quota.additive"):
		_set_active([])
	for e in active:
		e["need"] = need(e["town"])  # a town with fewer wants now keeps a reachable quota
	var pool: Array = towns.filter(func(t: Town) -> bool: return t.demand.size() > 0 and _entry(t).is_empty())
	pool.shuffle()
	var count := randi_range(Config.integer("quota.towns_min"), Config.integer("quota.towns_max"))
	var span: Array = Config.value("quota.wants")
	var list := active.duplicate()
	for t: Town in pool.slice(0, count):
		var n := clampi(randi_range(int(span[0]), int(span[1])), 1, t.demand.size())
		list.append({"town": t, "need": n})
	_set_active(list)


func _set_active(list: Array) -> void:
	for e in active:
		(e["town"] as Town).quota_need = 0
	active.clear()
	for e: Dictionary in list:
		active.append(e)
		var t: Town = e["town"]
		t.quota_need = int(e["need"])
		t.changed.emit()
