class_name Logistics
extends RefCounted
## What happens when a train reaches one of its stations. A STOP stop runs this on
## arrival and then waits; a PASS stop runs it instantly as the train rolls through.
##
## 1. Drop off: cargo on this stop's drop-off list goes into the station's storage (the
##    town's shared inventory, or the station's own when townless), up to
##    trade.inventory_cap_per_resource for each resource (a hard cap). When several stops drop the same resource before
##    the next stop picks it up, each takes an even share (ceil(aboard / stops left), see
##    drop_chain); the last takes the rest. Anything over that stays aboard. Nothing is
##    paid on arrival: towns buy only in town_consume, from their inventory.
## 2. Stash: cargo that no stop on the route drops off is left here (back into the
##    town's stock if it came from here, otherwise into storage) so it can't clog.
## 3. Pick up: resources on this stop's pick-up list are loaded if a later stop will
##    take them, from station storage first (at a town only what exceeds the town's
##    remaining demand and process room (Town.takes), reserved for selling), then the town's production.
## Towns buy from their inventory in town_consume: wants via Town.accept, process inputs via
## Town.process_accept (the output good then waits in the inventory for pick-up).
## Profit uses the distance from where goods were first picked up (lot origin).

## A town's inventory changed (drop-off or sale); Main refreshes its label.
signal town_storage_changed(town: Town)

var economy: Economy
var fx: FxLayer
var sfx: Sfx
## Town -> world point just above its TownLabel (set by Main), where sale bubbles start.
var label_top: Callable

var _consume_clock := {}  # Town -> seconds since its last batch sale from its inventory
var _sales := {}  # Town -> {base: int, bonus: int, age: float}: sales waiting for their one bubble


## Both phases at once (unload, then load). Trains run them apart: unload_cargo on arrival,
## load_cargo after train.unload_seconds.
func handle_stop(t: Train, idx: int) -> void:
	unload_cargo(t, idx)
	load_cargo(t, idx)


## The unload phase of a stop: drop off the stop's list, then stash goods nobody on the line wants.
## `only` >= 0 limits it to that one resource (one carriage: Train unloads carriage by carriage).
## Returns whether anything moved.
func unload_cargo(t: Train, idx: int, only := -1) -> bool:
	var st: Station = t.line.station_at(idx)
	if st == null:
		return false
	var sold := _drop_off(t, st, idx, only)
	var stashed := _stash_unwanted(t, st, only)
	_finish_phase(t, st, sold or stashed)
	return sold or stashed


## The load phase of a stop: pick up the stop's list (`only` >= 0: just that resource, one
## carriage). Returns whether anything was loaded.
func load_cargo(t: Train, idx: int, only := -1) -> bool:
	var st: Station = t.line.station_at(idx)
	if st == null:
		return false
	var moved := _pick_up(t, st, idx, only)
	_finish_phase(t, st, moved)
	return moved


func _finish_phase(t: Train, st: Station, moved: bool) -> void:
	if moved:
		st.bob()
		t.bob()
	st.refresh_label()
	if st.town and moved:
		town_storage_changed.emit(st.town)


## Sell goods from the town's shared inventory (Town.storage) to the town while it still has
## demand, earning via Economy.earn with the distance bonus and an fx bubble "+$X" at the town.
## Called by Main every sim tick (delta > 0) for every town, and after handle_stop (delta 0,
## which only sells if the town is already due). Paced: every town.consume_batch_seconds of sim
## time the town buys, best-paid resource first, consume_amount units of EACH stored resource
## it still wants. The clock only runs while the inventory holds something the town wants, so
## the first batch is sold one full interval after goods arrive and idle time never banks extra
## batches. What it doesn't buy stays in storage for other trains to pick up. The ONLY place
## towns buy.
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
	var kinds: Array[int] = []
	for lot in town.storage:
		var r: int = lot["res"]
		if r not in kinds and town.takes(r) > 0:
			kinds.append(r)
	kinds.sort_custom(func(a: int, b: int) -> bool: return GameData.price(a) > GameData.price(b))
	var sold := 0
	for r in kinds:
		for i in consume_amount(town.storage_count(r), town.takes(r)):
			if not _sell_unit(town, r):
				break
			sold += 1
	_consume_clock[town] = clampf(clock - interval, 0.0, interval)
	if sold > 0:
		if sfx:
			sfx.play("coin")
		town_storage_changed.emit(town)


## The best-paid resource in the town's storage that the town still takes (wants, or a process
## input with room left this year), or -1.
func _best_sellable(town: Town) -> int:
	var best := -1
	for lot in town.storage:
		var r: int = lot["res"]
		if town.takes(r) > 0 and (best < 0 or GameData.price(r) > GameData.price(best)):
			best = r
	return best


## Units of one stored resource a town buys in one batch: min(stored, wanted, max(consume_min,
## round(stored × share))), where share rises from 0 at town.consume_want_low still wanted to
## town.consume_max_share at town.consume_want_high (64 stored, 128+ wanted → 32; low want → 4).
static func consume_amount(stored: int, wanted: int) -> int:
	if stored <= 0 or wanted <= 0:
		return 0
	var low := Config.num("town.consume_want_low")
	var high := Config.num("town.consume_want_high")
	var k := clampf((wanted - low) / maxf(high - low, 0.001), 0.0, 1.0)
	var share := lerpf(0.0, Config.num("town.consume_max_share"), k)
	return mini(mini(stored, wanted), maxi(Config.integer("town.consume_min"), roundi(stored * share)))


## Units of r the station's storage can still take: trade.inventory_cap_per_resource minus what
## it holds (a hard cap, for town inventories and depots alike).
func storage_room(st: Station, r: int) -> int:
	return maxi(Config.integer("trade.inventory_cap_per_resource") - Cargo.total(st.storage, r), 0)


## Sells one unit of r from the town's storage, if the town still takes it: a want (Town.accept)
## first, else one of its processes (Town.process_accept turns it into the output good in the town's
## inventory). Paid the same either way. False if none sold.
func _sell_unit(town: Town, best: int) -> bool:
	var as_want := town.wanted(best) > 0
	if not as_want and town.process_room(best) <= 0:
		return false
	var lots := Cargo.take(town.storage, best, 1)
	if lots.is_empty():
		return false
	var n: int = town.accept(best, 1) if as_want else town.process_accept(best, 1)
	if n <= 0:
		Cargo.add_lots(town.storage, lots)
		return false
	var lot: Dictionary = lots[0]
	# Taxation policies (town level upgrade) raise everything the town pays; the extra over the base
	# price shows as bonus in the sale bubble.
	var earned := int(round(GameData.price(best) * GameData.distance_bonus(lot["origin"], town.center) \
			* town.income_multiplier()))
	economy.earn(earned, 1)
	town.inventory_earned += earned
	town.year_profit += earned
	var line = lot.get("line")  # the line whose train delivered this lot
	if line != null:
		line.year_units += 1
		line.year_profit += earned
		var by: Dictionary = line.year_by_res.get(best, {"units": 0, "profit": 0})
		by["units"] += 1
		by["profit"] += earned
		line.year_by_res[best] = by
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
	var at: Vector2 = label_top.call(town) if label_top.is_valid() else Hex.center(town.center) + Vector2(0, -30)
	fx.bubble(at, "+" + GameData.format_money(sale["base"] + sale["bonus"]), Color(0.45, 1.0, 0.45), 26,
		"%s + distance bonus %s" % [GameData.format_money(sale["base"]), GameData.format_money(sale["bonus"])])


## The stops that share the train's r between them, starting at stop idx (included when
## `include_self`, and then even if it also picks r up): every later stop that drops r off, in
## loop order, until the next stop that picks r up (at most one lap). Stops at the station of stop
## idx itself are skipped when not included.
func drop_chain(t: Train, idx: int, r: int, include_self: bool) -> Array[int]:
	var out: Array[int] = []
	var n := t.stops.size()
	var here: Station = t.stops[idx]["station"] if idx < n else null
	for k in range(0 if include_self else 1, n):
		var j := (idx + k) % n
		if k > 0 and r in t.stop_resources(j, Train.PICKUP):
			break
		var st: Station = t.stops[j]["station"]
		if st == null or r not in t.stop_resources(j, Train.DROPOFF):
			continue
		if k > 0 and st == here:
			continue
		out.append(j)
	return out


## How many units of r the stops after idx will take off the train, with the load split evenly
## between them (see _drop_off): the largest load that every stop's share fits into (a stop's
## room is its storage_room, the same cap at towns and depots).
func downstream_want(t: Train, idx: int, r: int) -> int:
	var rooms: Array[int] = []
	for j in drop_chain(t, idx, r, false):
		var st: Station = t.stops[j]["station"]
		rooms.append(storage_room(st, r))
	var amount := 0
	for room in rooms:
		amount += room
	amount = mini(amount, t.capacity_per_carriage())  # one carriage of r at most
	# Shrink the load until splitting it evenly leaves nothing aboard.
	for guard in 256:
		var dropped := _split_dropped(amount, rooms)
		if dropped >= amount:
			break
		amount = dropped
	return amount


## Units dropped in all when a train carrying `amount` stops at stops with these rooms in turn,
## each taking ceil(left / stops left) up to its room (the last one takes the rest up to its room).
static func _split_dropped(amount: int, rooms: Array[int]) -> int:
	var left := amount
	for i in rooms.size():
		left -= mini(_share(left, rooms.size() - i), rooms[i])
	return amount - left


## ceil(units / stops): one stop's even share of what is aboard.
static func _share(units: int, stops: int) -> int:
	return units if stops <= 1 else int(ceil(float(units) / stops))


## Whether any stop on the route drops off resource r.
func _route_drops(t: Train, r: int) -> bool:
	for j in t.stops.size():
		if r in t.stop_resources(j, Train.DROPOFF):
			return true
	return false


func _drop_off(t: Train, st: Station, idx: int, only := -1) -> bool:
	var drop := t.stop_resources(idx, Train.DROPOFF)
	if drop.is_empty():
		return false
	var stored := {}
	# Even split: this stop takes at most ceil(aboard / k) of r, k = the stops from here that drop
	# r off before the next stop that picks it up (drop_chain); the last of them takes the rest.
	var limit := {}
	for r in drop:
		if only < 0 or r == only:
			limit[r] = _share(Cargo.total(t.cargo, r), maxi(drop_chain(t, idx, r, true).size(), 1))
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if r not in drop or (only >= 0 and r != only):
			continue
		var k := mini(mini(lot["n"], storage_room(st, r)), limit[r])
		limit[r] -= maxi(k, 0)
		if k > 0:
			Cargo.add(st.storage, r, k, lot["origin"], t.line)  # a later sale is credited to this line
			lot["n"] -= k
			stored[r] = stored.get(r, 0) + k
			if st.town:
				st.town.year_imported += k
		if lot["n"] <= 0:
			t.cargo.erase(lot)
	if not stored.is_empty():
		fx.bubble(st.position + Vector2(0, 40), "Dropped " + Cargo.describe(stored), Color(1.0, 0.85, 0.55, 0.6), 12)
		if sfx:
			sfx.play("dropoff")
	return not stored.is_empty()


func _stash_unwanted(t: Train, st: Station, only := -1) -> bool:
	var moved := false
	for lot in t.cargo.duplicate():
		var r: int = lot["res"]
		if _route_drops(t, r) or (only >= 0 and r != only):
			continue
		t.cargo.erase(lot)
		if st.town and st.town.stock.has(r) and lot["origin"] == st.cell:
			st.town.stock[r] += lot["n"]  # its own goods going back to the town stock
			if Config.value("town_level.fill_from_pickups") == true:
				# Town.take filled the level bar when these were picked up: undo it, they never left.
				st.town.level_progress = maxi(0, st.town.level_progress - int(lot["n"]))
		else:
			Cargo.add(st.storage, r, mini(lot["n"], maxi(st.storage_space(r), 0)), lot["origin"], t.line)
		moved = true
	return moved


func _pick_up(t: Train, st: Station, idx: int, only := -1) -> bool:
	var loaded := {}
	var order := t.stop_resources(idx, Train.PICKUP)
	order.sort_custom(func(a, b): return GameData.price(a) > GameData.price(b))
	for r: int in order:
		if only >= 0 and r != only:
			continue
		var space := t.space_for(r)  # 0 when max_cargo_types other kinds are aboard, else what's left of r's carriage
		if space <= 0:
			continue
		var want := mini(downstream_want(t, idx, r) - Cargo.total(t.cargo, r), space)
		if want <= 0:
			continue
		# Goods waiting in storage keep their original pickup point.
		# At a town, goods it still takes (wants or process inputs) are reserved for selling; only the
		# excess is loadable.
		var avail := Cargo.total(st.storage, r)
		if st.town:
			avail = maxi(avail - st.town.takes(r), 0)
		var from_storage := Cargo.take(st.storage, r, mini(want, avail))
		Cargo.add_lots(t.cargo, from_storage)
		var n := Cargo.total(from_storage)
		if st.town and n < want:
			var fresh := st.town.take(r, want - n)
			Cargo.add(t.cargo, r, fresh, st.cell)
			n += fresh
		if n > 0:
			loaded[r] = n
			if st.town:
				st.town.year_exported += n
	if loaded.is_empty():
		return false
	fx.bubble(st.position + Vector2(0, 70), "Loaded " + Cargo.describe(loaded), Color(0.75, 0.88, 1.0, 0.6), 12)
	if sfx:
		sfx.play("pickup")
	return true
