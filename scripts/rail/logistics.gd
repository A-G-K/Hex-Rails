class_name Logistics
extends RefCounted
## What happens when a train reaches one of its stations. A STOP stop runs this on
## arrival and then waits; a PASS stop runs it instantly as the train rolls through.
##
## 1. Drop off: cargo on this stop's drop-off list is sold to the local town as far
##    as it wants it; the rest is put into the station's storage, up to its cap (an
##    interchange). Anything over the cap stays aboard. Townless stations store it all.
## 2. Stash: cargo that no stop on the route drops off is left here (back into the
##    town's stock if it came from here, otherwise into storage) so it can't clog.
## 3. Pick up: resources on this stop's pick-up list are loaded if a later stop will
##    take them, from station storage first, then the town's production.
## Profit uses the distance from where goods were first picked up (lot origin).

var economy: Economy
var fx: FxLayer
var sfx: Sfx


func handle_stop(t: Train, idx: int) -> void:
	var st: Station = t.stops[idx]["station"]
	var sold := _drop_off(t, st, idx)
	var stashed := _stash_unwanted(t, st)
	var loaded := _pick_up(t, st, idx)
	if sold or stashed or loaded:
		st.bob()
	st.refresh_label()


## How many units of r the stops after idx (in loop order) will take off the train.
func downstream_want(t: Train, idx: int, r: int) -> int:
	var here: Station = t.stops[idx]["station"]
	var total := 0
	for k in range(1, t.stops.size()):
		var j := (idx + k) % t.stops.size()
		var s: Dictionary = t.stops[j]
		if s["station"] == here or r not in t.stop_resources(j, Train.DROPOFF):
			continue
		var town: Town = s["station"].town
		if town == null:
			return t.capacity  # a depot stores whatever we bring
		# The town buys what it wants; the rest can go into the station's free storage.
		total += town.wanted(r) + maxi(s["station"].storage_space(), 0)
	return total


## Whether any stop on the route drops off resource r.
func _route_drops(t: Train, r: int) -> bool:
	for j in t.stops.size():
		if r in t.stop_resources(j, Train.DROPOFF):
			return true
	return false


func _drop_off(t: Train, st: Station, idx: int) -> bool:
	var drop := t.stop_resources(idx, Train.DROPOFF)
	if drop.is_empty():
		return false
	var store_rest := true  # unsold goods go into storage at any station
	var earned := 0
	var units := 0
	var stored := {}
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if r not in drop:
			continue
		if st.town:
			var n := st.town.accept(r, lot["n"])
			if n > 0:
				earned += int(round(n * GameData.price(r) * GameData.distance_bonus(lot["origin"], st.cell)))
				units += n
				lot["n"] -= n
		if store_rest and lot["n"] > 0:
			var k := mini(lot["n"], maxi(st.storage_space(), 0))
			Cargo.add(st.storage, r, k, lot["origin"])
			lot["n"] -= k
			if k > 0:
				stored[r] = stored.get(r, 0) + k
		if lot["n"] <= 0:
			t.cargo.erase(lot)
	if earned > 0:
		economy.earn(earned, units)
		fx.bubble(st.position, "+" + GameData.format_money(earned), Color(0.45, 1.0, 0.45))
		sfx.play("cash")
	if not stored.is_empty():
		fx.bubble(st.position + Vector2(0, 40), "Dropped " + Cargo.describe(stored), Color(1.0, 0.85, 0.55), 15)
	return earned > 0 or not stored.is_empty()


func _stash_unwanted(t: Train, st: Station) -> bool:
	var moved := false
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if _route_drops(t, r):
			continue
		t.cargo.erase(lot)
		if st.town and st.town.stock.has(r) and lot["origin"] == st.cell:
			st.town.stock[r] = minf(Config.num("town.stock_cap"), st.town.stock[r] + lot["n"])
		else:
			Cargo.add(st.storage, r, mini(lot["n"], maxi(st.storage_space(), 0)), lot["origin"])
		moved = true
	return moved


func _pick_up(t: Train, st: Station, idx: int) -> bool:
	var loaded := {}
	var order := t.stop_resources(idx, Train.PICKUP)
	order.sort_custom(func(a, b): return GameData.price(a) > GameData.price(b))
	for r: int in order:
		var space := t.capacity - t.cargo_count()
		if space <= 0:
			break
		var want := mini(downstream_want(t, idx, r) - Cargo.total(t.cargo, r), space)
		if want <= 0:
			continue
		# Goods waiting in storage keep their original pickup point.
		var from_storage := Cargo.take(st.storage, r, want)
		Cargo.add_lots(t.cargo, from_storage)
		var n := Cargo.total(from_storage)
		if st.town and n < want:
			var fresh := st.town.take(r, want - n)
			Cargo.add(t.cargo, r, fresh, st.cell)
			n += fresh
		if n > 0:
			loaded[r] = n
	if loaded.is_empty():
		return false
	fx.bubble(st.position + Vector2(0, 70), "Loaded " + Cargo.describe(loaded), Color(0.75, 0.88, 1.0), 15)
	return true
