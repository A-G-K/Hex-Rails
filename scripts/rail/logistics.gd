class_name Logistics
extends RefCounted
## What happens when a train reaches one of its stations. A STOP stop runs this on
## arrival and then waits; a PASS stop runs it instantly as the train rolls through.
##
## 1. Drop off: cargo on this stop's drop-off list goes into the station's storage (the
##    town's shared inventory, or the station's own when townless), up to
##    trade.inventory_cap_per_resource for each resource; at a town the cap stretches to
##    what the town still wants (Town.wanted). Anything over that stays aboard. Nothing is
##    paid on arrival: towns buy only in town_consume, from their inventory.
## 2. Stash: cargo that no stop on the route drops off is left here (back into the
##    town's stock if it came from here, otherwise into storage) so it can't clog.
## 3. Pick up: resources on this stop's pick-up list are loaded if a later stop will
##    take them, from station storage first (at a town only what exceeds the town's
##    remaining demand, which is reserved for selling), then the town's production.
## Profit uses the distance from where goods were first picked up (lot origin).

## A town's inventory changed (drop-off or sale); Main refreshes its label.
signal town_storage_changed(town: Town)

var economy: Economy
var fx: FxLayer
var sfx: Sfx

var _consume_clock := {}  # Town -> seconds since its last batch sale from its inventory
var _sales := {}  # Town -> {base: int, bonus: int, age: float}: sales waiting for their one bubble


func handle_stop(t: Train, idx: int) -> void:
	var st: Station = t.stops[idx]["station"]
	var sold := _drop_off(t, st, idx)
	var stashed := _stash_unwanted(t, st)
	var loaded := _pick_up(t, st, idx)
	if sold or stashed or loaded:
		st.bob()
		t.bob()
	st.refresh_label()
	if st.town and (sold or stashed or loaded):
		town_storage_changed.emit(st.town)


## Sell goods from the town's shared inventory (Town.storage) to the town while it still has
## demand, earning via Economy.earn with the distance bonus and an fx bubble "+$X" at the town.
## Called by Main every sim tick (delta > 0) for every town, and after handle_stop (delta 0,
## which only sells if the town is already due). Paced: every town.consume_batch_seconds of sim
## time the town buys up to town.consume_batch units (best-paid wanted resource first). The
## clock only runs while the inventory holds something the town wants, so the first batch is
## sold one full interval after goods arrive and idle time never banks extra batches. What it
## doesn't buy stays in storage for other trains to pick up. The ONLY place towns buy.
func town_consume(town: Town, delta := 0.0) -> void:
	_flush_sales(town, delta)
	var interval := Config.num("town.consume_batch_seconds")
	if _best_sellable(town) < 0:
		_consume_clock[town] = 0.0
		return
	var clock: float = _consume_clock.get(town, 0.0) + delta
	if clock < interval:
		_consume_clock[town] = clock
		return
	var sold := 0
	for i in Config.integer("town.consume_batch"):
		if not _sell_one(town):
			break
		sold += 1
	_consume_clock[town] = clampf(clock - interval, 0.0, interval)
	if sold > 0:
		if sfx:
			sfx.play("coin")
		town_storage_changed.emit(town)


## The best-paid resource in the town's storage that the town still wants, or -1.
func _best_sellable(town: Town) -> int:
	var best := -1
	for lot in town.storage:
		var r: int = lot["res"]
		if town.wanted(r) > 0 and (best < 0 or GameData.price(r) > GameData.price(best)):
			best = r
	return best


## Units of r the station's storage can still take: the per-resource cap, which at a town
## stretches to the town's remaining demand for r (a full delivery of wanted goods unloads).
func storage_room(st: Station, r: int) -> int:
	var cap := Config.integer("trade.inventory_cap_per_resource")
	if st.town:
		cap = maxi(cap, st.town.wanted(r))
	return maxi(cap - Cargo.total(st.storage, r), 0)


## Sells one unit of the best-paid wanted resource in the town's storage. False if none sold.
func _sell_one(town: Town) -> bool:
	var best := _best_sellable(town)
	if best < 0:
		return false
	var lots := Cargo.take(town.storage, best, 1)
	if lots.is_empty():
		return false
	var n := town.accept(best, 1)
	if n <= 0:
		Cargo.add_lots(town.storage, lots)
		return false
	var lot: Dictionary = lots[0]
	var earned := int(round(GameData.price(best) * GameData.distance_bonus(lot["origin"], town.center)))
	economy.earn(earned, 1)
	town.inventory_earned += earned
	var base := int(round(GameData.price(best)))
	var sale: Dictionary = _sales.get(town, {"base": 0, "bonus": 0, "age": 0.0})
	sale["base"] += base
	sale["bonus"] += earned - base
	_sales[town] = sale
	return true


## Sales are one unit at a time, so each town's are gathered for trade.sale_bubble_seconds of
## sim time and shown as ONE bubble: the total, with the base price and the distance bonus
## (the sum of every unit's, so the bonus is averaged over the different origins).
func _flush_sales(town: Town, delta: float) -> void:
	if not _sales.has(town):
		return
	var sale: Dictionary = _sales[town]
	sale["age"] += delta
	if sale["age"] < Config.num("trade.sale_bubble_seconds"):
		return
	_sales.erase(town)
	fx.bubble(Hex.center(town.center) + Vector2(0, -30), "+" + GameData.format_money(sale["base"] + sale["bonus"]), Color(0.45, 1.0, 0.45), 26,
		"%s + distance bonus %s" % [GameData.format_money(sale["base"]), GameData.format_money(sale["bonus"])])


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
			return t.capacity_per_carriage()  # a depot stores whatever we bring
		# Everything dropped goes into the town's inventory (up to the cap, or what the town wants).
		total += storage_room(s["station"], r)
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
	var stored := {}
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if r not in drop:
			continue
		var k := mini(lot["n"], storage_room(st, r))
		if k > 0:
			Cargo.add(st.storage, r, k, lot["origin"])
			lot["n"] -= k
			stored[r] = stored.get(r, 0) + k
		if lot["n"] <= 0:
			t.cargo.erase(lot)
	if not stored.is_empty():
		fx.bubble(st.position + Vector2(0, 40), "Dropped " + Cargo.describe(stored), Color(1.0, 0.85, 0.55), 15)
		if sfx:
			sfx.play("dropoff")
	return not stored.is_empty()


func _stash_unwanted(t: Train, st: Station) -> bool:
	var moved := false
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if _route_drops(t, r):
			continue
		t.cargo.erase(lot)
		if st.town and st.town.stock.has(r) and lot["origin"] == st.cell:
			st.town.stock[r] += lot["n"]  # its own goods going back to the town stock
		else:
			Cargo.add(st.storage, r, mini(lot["n"], maxi(st.storage_space(r), 0)), lot["origin"])
		moved = true
	return moved


func _pick_up(t: Train, st: Station, idx: int) -> bool:
	var loaded := {}
	var order := t.stop_resources(idx, Train.PICKUP)
	order.sort_custom(func(a, b): return GameData.price(a) > GameData.price(b))
	for r: int in order:
		var space := t.space_for(r)  # 0 when 4 other kinds are aboard, else what's left of r's carriage
		if space <= 0:
			continue
		var want := mini(downstream_want(t, idx, r) - Cargo.total(t.cargo, r), space)
		if want <= 0:
			continue
		# Goods waiting in storage keep their original pickup point.
		# At a town, goods it still wants are reserved for selling; only the excess is loadable.
		var avail := Cargo.total(st.storage, r)
		if st.town:
			avail = maxi(avail - st.town.wanted(r), 0)
		var from_storage := Cargo.take(st.storage, r, mini(want, avail))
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
	if sfx:
		sfx.play("pickup")
	return true
