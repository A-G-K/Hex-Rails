class_name Town
extends RefCounted
## A town: makes some resources, wants others and may process goods into others, the same amounts
## every year. Since v0.2.11 every town has an archetype (config town_archetypes: normal,
## agriculture, forester, mining, dense, trading, outpost, factory) that decides its start shape
## (config town.start_shapes: makes 2 / makes 1 / wants 1, or the archetype's own), which goods it
## may make, its want amounts and sale bonus. Every unit it buys from its wants or takes into a
## process (and, with town_level.fill_from_pickups, every unit trains pick up from its products)
## fills its level bar (level_progress, config town_level); a full bar lets the player level it up
## and pick one of a few upgrades (Upgrades.roll_level_offers / apply_level, config
## town_upgrades), whose effects live here as multipliers, processes and local produce.

signal changed
signal grew(step: Dictionary)
## The level bar just became full (can_level_up turned true). Main plays the "levelup" ding.
signal level_ready

var name: String
var center: Vector2i
var tiles: Array[Vector2i] = []
var level := 1
## Key of config town_archetypes (set by WorldGen before roll_makes). See archetype_name.
var archetype := "normal"
## The start shape rolled by roll_makes: "makes_2", "makes_1", "wants_1", "wants" (the archetype's
## want count) or "process" (a factory). Decides base_wants().
var shape := "wants_1"
var delivered := 0     # units of demanded goods received, all game (a stat; no longer drives growth)
var production := {}   # res -> whole units made per year (one batch)
var stock := {}        # res -> int units waiting for pickup (the batch, refilled at year end)
var demand := {}       # res -> int units still wanted this year
var demand_year := {}  # res -> int units wanted per year (the yearly quota)
var demand_cap := {}   # res -> int yearly quota (what refill_demand() refills the demand to)
var permanent := {}    # res -> true for demands gained by growing
## Processes (v0.2.11; the processing upgrade or a factory town): each {inputs: Array[int], output:
## int, per_year: int (input units taken per year), base: int (per_year before want_multiplier),
## left: {input res -> units still taken this year}, buffer: {input res -> units waiting for the
## other input (tier 3)}}. Goods dropped off here are sold into them (process_accept) and the output
## lands in `storage` for pick-up.
var processes: Array = []
## Shared inventory of every station of this town: cargo lots (see Cargo) that the town can't
## buy yet, capped per resource at trade.inventory_cap_per_resource. Town sells from it while
## it still wants the goods (Logistics.town_consume).
var storage: Array = []
## Money earned by selling the inventory to the town (Logistics.town_consume adds to it).
var inventory_earned := 0
## Yearly stats, reset at year end (Main._finish_year): units trains dropped into this town's
## stations, units they picked up from them, and income from selling goods to the town.
var year_imported := 0
var year_exported := 0
var year_profit := 0
## Flag look (pattern + colours), rolled in world generation. See TownFlag.
var flag := {}
## The map this town is on (set by WorldMap.add_town).
var map: WorldMap
## res -> units the town bought this year (Town.accept and local produce add; reset by
## refill_demand). Decides want_satisfied (must-have quotas).
var bought := {}
## res -> units the town bought all game (never reset; wanted_near fields with count "bought").
var bought_all := {}
## Units the town bought last year, all goods together (set by refill_demand before `bought` is
## cleared). A stat.
var last_year_bought_total := 0
## Must-have quota: how many of its wants must be satisfied this year (0 = none). Mirrors
## Main.quotas (set by Quotas) so the town label can show it.
var quota_need := 0
## Level bar: units of want filled toward the next level (carry over past a full bar). See
## level_needed / can_level_up.
var level_progress := 0
## Upgrade ids picked at level-ups, in pick order (config town_upgrades; streamline at most once).
var upgrades_taken: Array[String] = []
## The upgrade offers rolled for the pending level (Upgrades.roll_level_offers), kept until a pick.
var level_offers: Array = []
## res -> rolled yearly batch before multipliers (production = this × production_multiplier()).
var base_production := {}
## The good the last level-up added ({kind: "make" | "want", res}; {} for none). See add_level_good.
var last_level_gain := {}
var _local_acc := {}  # res -> fraction of a unit of local produce carried to the next frame


# ---------------------------------------------------------------- archetypes

## Every archetype id in config town_archetypes (file order; "_" notes skipped).
static func archetype_ids() -> Array[String]:
	var out: Array[String] = []
	for k: String in Config.value("town_archetypes"):
		if not k.begins_with("_"):
			out.append(k)
	return out


## Config town_archetypes.<id> ({} for an unknown id).
static func archetype_cfg(id: String) -> Dictionary:
	var all: Dictionary = Config.value("town_archetypes")
	var c: Variant = all.get(id, {})
	return c if c is Dictionary else {}


## One setting of this town's archetype, or `default` when it isn't set.
func arch(key: String, default: Variant) -> Variant:
	return archetype_cfg(archetype).get(key, default)


## "Mining", "Trading", ...: the archetype's label (shown on the town label and panel).
func archetype_name() -> String:
	return str(arch("label", archetype.capitalize()))


## Old name of archetype_name (towns had a Consumer / Producer role before v0.2.11).
func role_name() -> String:
	return archetype_name()


## Whether this town is a factory (archetype shape "process": no makes or wants of its own).
func is_factory() -> bool:
	return str(arch("shape", "any")) == "process"


# ---------------------------------------------------------------- rolling

## Pass 1 of the town's economy: clears production, stock, demand and processes (so it can be
## re-rolled), sets the archetype (`arch_id`; "" keeps the current one), rolls the start shape
## (_roll_shape) and, for a makes shape, its products from the archetype's makes pool (pick_make,
## weighted by the product gradient maps at the town). Wants come later, from roll_wants, once every
## town's products are known; a factory's process from roll_process.
func roll_makes(arch_id := "") -> void:
	for d in [production, stock, demand, demand_year, demand_cap, permanent, bought, bought_all, base_production]:
		d.clear()
	processes.clear()
	if arch_id != "":
		archetype = arch_id
	shape = _roll_shape()
	var n := 0
	match shape:
		"makes_2": n = 2
		"makes_1": n = 1
	for i in n:
		if not can_add_make():
			break
		var r := pick_make(production.keys())
		if r >= 0:
			_add_production(r)


## The start shape from the archetype's `shape`: "wants" and "process" as they are; "makes" draws
## among town.start_shapes' makes_* entries, "any" among all of them (by weight).
func _roll_shape() -> String:
	var s := str(arch("shape", "any"))
	if s == "wants" or s == "process":
		return s
	var shapes: Dictionary = Config.value("town.start_shapes")
	var keys: Array[String] = []
	var weights: Array[float] = []
	for k: String in shapes:
		if k.begins_with("_") or (s == "makes" and not k.begins_with("makes")):
			continue
		keys.append(k)
		weights.append(float(shapes[k]))
	if keys.is_empty():
		return "makes_1" if s == "makes" else "wants_1"
	return keys[Upgrades._pick(weights)]


## The goods this town may make: its archetype's makes_pool, or every tier 1 good when that is empty.
func makes_pool() -> Array[int]:
	var out: Array[int] = []
	for id in arch("makes_pool", []):
		var r := GameData.res_index(str(id))
		if r >= 0:
			out.append(r)
	if out.is_empty():
		out = GameData.resources_of_tier(1)
	return out


## A good from makes_pool() for this town, skipping `exclude`: weighted by rarity × the product
## gradient field at the town (GradientMaps.pick_product), or by rarity alone without gradients.
## -1 when nothing is left.
func pick_make(exclude: Array) -> int:
	var pool := makes_pool()
	if map != null and map.gradients != null:
		return map.gradients.pick_product(self, pool, exclude)
	return GameData.pick_weighted_from(pool, exclude)


## A product of the given tier for this town, skipping `exclude`: weighted by rarity × the
## product gradient field at the town (GradientMaps.pick_product), or by rarity alone when the
## map has no gradients. -1 when nothing is left. (Luxury upgrade.)
func pick_product(of_tier: int, exclude: Array) -> int:
	if map != null and map.gradients != null:
		return map.gradients.pick_product(self, GameData.resources_of_tier(of_tier), exclude)
	return GameData.pick_weighted_resource(exclude, of_tier)


## How many wants the start shape gives: 1 for wants_1, the archetype's `wants` for "wants", else 0.
func base_wants() -> int:
	match shape:
		"wants_1": return 1
		"wants": return maxi(0, int(arch("wants", 1)))
	return 0


## Every good the town deals in: products, wants, process inputs and outputs.
func own_goods() -> Array:
	return production.keys() + demand.keys() + process_inputs() + process_outputs()


## Pass 2: rolls base_wants() wants from `available` (the goods that may be wanted; see
## WorldMap.wantable_goods) minus the town's own goods, rarity-weighted with tier 2+ goods ×
## the archetype's tier2_want_bias. `forced_want` >= 0 is taken first if it is in `available` and
## not an own good. Stops early, with fewer wants, when the pool runs out or the town is full
## (can_add_want). Call roll_makes first. (`new_town` is unused since v0.2.11.)
func roll_wants(available: Array, forced_want := -1, _new_town := false) -> void:
	var wants := base_wants()
	if forced_want >= 0 and wants > 0 and forced_want in available and forced_want not in own_goods() \
			and can_add_want():
		_add_demand(forced_want, true)
		wants -= 1
	for i in wants:
		if not can_add_want():
			break
		var r := GameData.pick_weighted_from(available, own_goods(), float(arch("tier2_want_bias", 1.0)))
		if r < 0:
			break
		_add_demand(r)


## Adds r as a product with a fresh yearly batch. False if the town already makes it or has no room
## (can_add_make).
func add_product(r: int) -> bool:
	if production.has(r) or not can_add_make():
		return false
	_add_production(r)
	changed.emit()
	return true


func _add_production(r: int) -> void:
	base_production[r] = _roll_production(r)
	production[r] = _to_step(int(base_production[r]) * production_multiplier())
	stock[r] = production[r]


## `v` rounded to a multiple of town.amount_step, at least `min_steps` steps.
static func _to_step(v: float, min_steps := 1) -> int:
	var step := maxi(1, Config.integer("town.amount_step"))
	return maxi(min_steps, roundi(v / step)) * step


## Rolls a yearly production batch for r (a multiple of town.amount_step, at least one step).
func _roll_production(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y))


## Rolls a yearly demand quota for r (a multiple of town.amount_step, at least one step), times the
## archetype's want_amount_factor.
func _roll_demand(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y) * randf_range(0.6, 1.1) * float(arch("want_amount_factor", 1.0)))


func _add_demand(r: int, is_permanent := false) -> void:
	demand_year[r] = _roll_demand(r)
	demand_cap[r] = _quota(r)
	demand[r] = demand_cap[r]
	if is_permanent:
		permanent[r] = true


## Makes the town want r (permanently if `is_permanent`). Used by WorldMap.ensure_makes_wanted
## and add_far_want. Returns false (and changes nothing) when the town is full (can_add_want), is a
## factory, or already deals in r.
func add_demand(r: int, is_permanent := false) -> bool:
	if not can_add_want() or r in own_goods():
		return false
	_add_demand(r, is_permanent)
	changed.emit()
	return true


## Whether the town has room for another product: not a factory, fewer than town.max_makes
## products and fewer than town.max_goods goods (products + wants + processes) in all.
func can_add_make() -> bool:
	return not is_factory() and production.size() < Config.integer("town.max_makes") \
			and _goods_count() < Config.integer("town.max_goods")


## Whether the town has room for another want: not a factory, fewer than town.max_wants wants
## and fewer than town.max_goods goods (products + wants + processes) in all.
func can_add_want() -> bool:
	return not is_factory() and demand.size() < Config.integer("town.max_wants") \
			and _goods_count() < Config.integer("town.max_goods")


func _goods_count() -> int:
	return production.size() + demand.size() + processes.size()


## How many more wants the town's start shape has room for: base_wants() minus its
## non-permanent demands (never below 0).
func want_slots_free() -> int:
	return maxi(0, base_wants() - (demand.size() - permanent.size()))


## Whole units of r the town wants per year (the rolled amount × want_multiplier()).
func _quota(r: int) -> int:
	return _to_step(int(demand_year[r]) * want_multiplier())


## "12/yr": a whole yearly count as text (never a float).
static func per_year_text(n: int) -> String:
	return "%d/yr" % n


# ---------------------------------------------------------------- level-up goods

## Level-ups add a good (v0.2.11, called by Upgrades.apply_level): a make with chance
## town.level_up_make_chance (pick_make; never for a streamlined town), else a permanent want (from
## map.wantable_goods(), tier 2+ weighted by tier2_want_bias); the other kind when the first has
## no room or no good left. Factories gain nothing. Returns and stores (last_level_gain)
## {kind: "make" | "want", res}, or {}.
func add_level_good() -> Dictionary:
	last_level_gain = {}
	if is_factory():
		return last_level_gain
	var kinds := ["make", "want"] if randf() < Config.num("town.level_up_make_chance") else ["want", "make"]
	for kind: String in kinds:
		var r := -1
		if kind == "make":
			if not can_add_make() or upgrade_count("streamline") > 0:
				continue
			r = pick_make(own_goods())
			if r >= 0:
				_add_production(r)
		else:
			if not can_add_want() or map == null:
				continue
			r = GameData.pick_weighted_from(map.wantable_goods(), own_goods(), float(arch("tier2_want_bias", 1.0)))
			if r >= 0:
				_add_demand(r, true)
		if r >= 0:
			last_level_gain = {"kind": kind, "res": r}
			break
	return last_level_gain


# ---------------------------------------------------------------- processes

## Recipes a factory could run on `map` ({inputs, output}): every tier 2/3 good whose inputs are all
## supplied (made or processed) by some town (WorldMap.supplied_goods).
static func factory_options(on_map: WorldMap) -> Array:
	var supplied: Array = on_map.supplied_goods() if on_map != null else []
	var out := []
	for g in GameData.res_count():
		var ins := GameData.inputs(g)
		if not ins.is_empty() and ins.all(func(i: int) -> bool: return i in supplied):
			out.append({"inputs": ins, "output": g})
	return out


## A factory's process: one of `options` (factory_options) drawn by the output's rarity, with a
## yearly input amount rolled from the first input's range (× want_amount_factor). False when
## `options` is empty.
func roll_process(options: Array) -> bool:
	if options.is_empty():
		return false
	var outs: Array = options.map(func(o: Dictionary) -> int: return int(o["output"]))
	var g := GameData.pick_weighted_from(outs)
	if g < 0:
		g = outs[0]
	var opt: Dictionary = options[outs.find(g)]
	var ins: Array[int] = []
	ins.assign(opt["inputs"])
	add_process(ins, g, _roll_demand(ins[0]))
	return true


## Adds a process turning `ins` into `output`, taking base × want_multiplier() units of each input
## per year; `left_now` >= 0 sets this year's remaining amount (else the full yearly amount).
func add_process(ins: Array[int], output: int, base: int, left_now := -1) -> void:
	var per_year := _to_step(base * want_multiplier())
	var p := {"inputs": ins, "output": output, "base": base, "per_year": per_year, "left": {}, "buffer": {}}
	for r in ins:
		p["left"][r] = per_year if left_now < 0 else mini(left_now, per_year)
		p["buffer"][r] = 0
	processes.append(p)


## The processing upgrade's choices for this town: every tier 2/3 good it doesn't make or process
## yet whose recipe inputs it all wants ({inputs, output}, by resource order).
func processing_options() -> Array:
	var out := []
	var outs := process_outputs()
	for g in GameData.res_count():
		var ins := GameData.inputs(g)
		if ins.is_empty() or g in outs or production.has(g):
			continue
		if ins.all(func(i: int) -> bool: return demand.has(i)):
			out.append({"inputs": ins, "output": g})
	return out


## Processing upgrade: the wants `ins` become a process making `output` (same yearly amount, this
## year's remaining want carries over). False (nothing changes) unless the town wants every input.
func convert_to_process(ins: Array, output: int) -> bool:
	if ins.is_empty() or not ins.all(func(i: int) -> bool: return demand.has(i)):
		return false
	var base := 1 << 30
	var left := 1 << 30
	for r: int in ins:
		base = mini(base, int(demand_year[r]))
		left = mini(left, int(demand[r]))
	for r: int in ins:
		demand.erase(r)
		demand_year.erase(r)
		demand_cap.erase(r)
		permanent.erase(r)
		_local_acc.erase(r)
	var typed: Array[int] = []
	typed.assign(ins)
	add_process(typed, output, base, left)
	changed.emit()
	return true


## Every good some process of this town takes (each once).
func process_inputs() -> Array[int]:
	var out: Array[int] = []
	for p: Dictionary in processes:
		for r: int in p["inputs"]:
			if r not in out:
				out.append(r)
	return out


## Every good some process of this town makes (each once).
func process_outputs() -> Array[int]:
	var out: Array[int] = []
	for p: Dictionary in processes:
		if int(p["output"]) not in out:
			out.append(int(p["output"]))
	return out


func has_process_input(r: int) -> bool:
	for p: Dictionary in processes:
		if r in p["inputs"]:
			return true
	return false


## Units of r the town can still take this year through its processes: 0 if r isn't an input, the
## year's amount is used up, or the output's inventory slot is full.
func process_room(r: int) -> int:
	var total := 0
	for p: Dictionary in processes:
		if r in p["inputs"]:
			total += _room_in(p, r)
	return total


func _room_in(p: Dictionary, r: int) -> int:
	var space := storage_space(int(p["output"]))
	if space <= 0:
		return 0
	var ratio := maxi(1, Config.integer("town_upgrades.processing.ratio"))
	# Units already waiting in the buffer will each become an output too.
	var fits := ceili(float(space) / ratio) - int(p["buffer"].get(r, 0))
	return maxi(0, mini(int(p["left"].get(r, 0)), fits))


## Takes up to n units of input r into the town's processes (≤ process_room(r)): each unit is taken
## off the year's amount; once every input of a process has a unit waiting, one set becomes
## town_upgrades.processing.ratio units of the output in `storage` (a cargo lot from the town
## centre). Fills the level bar like a want (fill_multiplier per unit; level_ready when it becomes
## full) and adds to delivered and bought_all, but not to `bought` (no must-have quota). Returns the
## units taken.
func process_accept(r: int, n: int) -> int:
	if n <= 0:
		return 0
	var ratio := maxi(1, Config.integer("town_upgrades.processing.ratio"))
	var taken := 0
	for p: Dictionary in processes:
		if taken >= n:
			break
		if r not in p["inputs"]:
			continue
		var k := mini(n - taken, _room_in(p, r))
		if k <= 0:
			continue
		p["left"][r] = int(p["left"][r]) - k
		p["buffer"][r] = int(p["buffer"].get(r, 0)) + k
		taken += k
		var sets := 1 << 30
		for i: int in p["inputs"]:
			sets = mini(sets, int(p["buffer"].get(i, 0)))
		if sets > 0:
			for i: int in p["inputs"]:
				p["buffer"][i] = int(p["buffer"][i]) - sets
			Cargo.add(storage, int(p["output"]), sets * ratio, center)
	if taken <= 0:
		return 0
	delivered += taken
	bought_all[r] = int(bought_all.get(r, 0)) + taken
	_fill_level(taken * fill_multiplier())
	return taken


## What a drop-off at this town can still sell of r: wanted(r) + process_room(r).
func takes(r: int) -> int:
	return wanted(r) + process_room(r)


# ---------------------------------------------------------------- yearly cycle

## Per-frame hook (sim delta): local produce. Each local_produce pick fills
## town_upgrades.local_produce.value of every want's yearly amount per `seconds` of game time, spread
## evenly (whole units; fractions carry over), like a purchase without money: the want drops, and
## `bought`, bought_all and the level bar grow.
func tick(delta: float) -> void:
	var picks := upgrade_count("local_produce")
	if picks <= 0 or delta <= 0.0:
		return
	var rate := picks * Config.num("town_upgrades.local_produce.value") \
			/ maxf(1.0, Config.num("town_upgrades.local_produce.seconds"))
	var filled := 0
	for r in demand.keys():
		if int(demand[r]) <= 0:
			_local_acc.erase(r)
			continue
		var acc := float(_local_acc.get(r, 0.0)) + rate * int(demand_cap.get(r, 0)) * delta
		var n := mini(int(acc), int(demand[r]))
		_local_acc[r] = acc - int(acc)
		if n <= 0:
			continue
		demand[r] = int(demand[r]) - n
		bought[r] = int(bought.get(r, 0)) + n
		bought_all[r] = int(bought_all.get(r, 0)) + n
		filled += n
	if filled > 0:
		_fill_level(filled)


## Year end (called by Main._finish_year): towns stay constant. Every product's stock is
## replaced by the same yearly batch (leftover dropped), every want refilled to the same
## yearly amount and every process's input amount too (its buffer carries over).
## last_year_bought_total records what the town bought this year, then `bought` is cleared.
## The inventory (`storage`) is NOT touched and carries into the new year.
func refill_demand() -> void:
	for r in production:
		stock[r] = production[r]
	for r in demand:
		demand_cap[r] = _quota(r)
		demand[r] = demand_cap[r]
	for p: Dictionary in processes:
		for r: int in p["inputs"]:
			p["left"][r] = int(p["per_year"])
	var total := 0
	for r in bought:
		total += int(bought[r])
	last_year_bought_total = total
	bought.clear()
	changed.emit()


## Whether the town has bought at least quota.want_fill_share of its yearly amount of r this
## year (rounded up): what a must-have quota counts as a satisfied want.
func want_satisfied(r: int) -> bool:
	if not demand_cap.has(r):
		return false
	var needed := ceili(Config.num("quota.want_fill_share") * int(demand_cap[r]))
	return int(bought.get(r, 0)) >= needed


## How many of the town's wants are satisfied this year (see want_satisfied).
func wants_satisfied() -> int:
	var n := 0
	for r in demand:
		if want_satisfied(r):
			n += 1
	return n


## Units of r in the shared inventory.
func storage_count(r: int) -> int:
	return Cargo.total(storage, r)


## Free room for r in the shared inventory (trade.inventory_cap_per_resource per resource, a hard cap).
func storage_space(r: int) -> int:
	return maxi(0, Config.integer("trade.inventory_cap_per_resource") - storage_count(r))


## Take up to `amount` whole units of a produced resource (a train picking up). With
## town_level.fill_from_pickups the units taken also fill the level bar.
func take(r: int, amount: int) -> int:
	if not stock.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(stock[r]))
	stock[r] -= n
	if n > 0 and bool(Config.value("town_level.fill_from_pickups")):
		_fill_level(n)
	return n


## Deliver up to `amount` units; returns how many PHYSICAL units the town accepted (counted in
## delivered). Each unit fills fill_multiplier() units of want (efficient transport; clamped to what is still
## wanted), and the filled amount is added to bought, bought_all and the level bar. Emits `changed`
## and `level_ready` once when the bar becomes full (can_level_up turns true).
func accept(r: int, amount: int) -> int:
	if not demand.has(r) or amount <= 0 or int(demand[r]) <= 0:
		return 0
	var fm := fill_multiplier()
	var want := int(demand[r])
	var n := mini(amount, ceili(float(want) / fm))
	var fill := mini(n * fm, want)
	demand[r] = want - fill
	delivered += n
	bought[r] = int(bought.get(r, 0)) + fill
	bought_all[r] = int(bought_all.get(r, 0)) + fill
	_fill_level(fill)
	return n


## Adds `units` to the level bar (while there is a next level); emits `changed` and `level_ready`
## once when the bar becomes full.
func _fill_level(units: int) -> void:
	if units <= 0 or level_needed() <= 0:
		return
	var was_ready := can_level_up()
	level_progress += units
	if not was_ready and can_level_up():
		changed.emit()
		level_ready.emit()


func wanted(r: int) -> int:
	return int(demand.get(r, 0))


## The next level's step from config town.growth ({level, new_buildings}), or {} past the last step.
func next_growth() -> Dictionary:
	for step: Dictionary in Config.value("town.growth"):
		if int(step["level"]) == level + 1:
			return step
	return {}


# ---------------------------------------------------------------- level bar and upgrades

## Units the level bar from `level` to level + 1 needs: round(town_level.goods_base ×
## town_level.goods_growth^(level − 1)); 0 at town_level.max_level (no further levels).
func level_needed() -> int:
	if level >= Config.integer("town_level.max_level"):
		return 0
	return maxi(1, roundi(Config.num("town_level.goods_base") * pow(Config.num("town_level.goods_growth"), level - 1)))


## True when the level bar is full and the player can level the town up.
func can_level_up() -> bool:
	var need := level_needed()
	return need > 0 and level_progress >= need


## How many times upgrade `id` was picked.
func upgrade_count(id: String) -> int:
	return upgrades_taken.count(id)


## Sales in this town earn this much times the price: (1 + taxation picks ×
## town_upgrades.taxation.value) × the archetype's sell_multiplier (trading 1.5).
func income_multiplier() -> float:
	return (1.0 + upgrade_count("taxation") * Config.num("town_upgrades.taxation.value")) \
			* float(arch("sell_multiplier", 1.0))


## Factor on train load and unload times at this town's stations: 1 / (1 + all_tracks picks ×
## town_upgrades.all_tracks.value) ("All tracks lead to here": 0.8 = 80% faster per pick).
func load_multiplier() -> float:
	return 1.0 / (1.0 + upgrade_count("all_tracks") * Config.num("town_upgrades.all_tracks.value"))


## Units of want one delivered unit fills: 1 + efficient transport picks ×
## (town_upgrades.efficient_transport.value − 1).
func fill_multiplier() -> int:
	return maxi(1, 1 + upgrade_count("efficient_transport") * (Config.integer("town_upgrades.efficient_transport.value") - 1))


## How many stock exchanges the town has (Main earns town_upgrades.stock_exchange.value each per period).
func stock_exchange_count() -> int:
	return upgrade_count("stock_exchange")


## Production factor: (1 + factories picks × value) × streamline value once streamlined.
func production_multiplier() -> float:
	var m := 1.0 + upgrade_count("factories") * Config.num("town_upgrades.factories.value")
	if upgrade_count("streamline") > 0:
		m *= Config.num("town_upgrades.streamline.value")
	return m


## Want factor: 1 + growth picks × town_upgrades.growth.value (wants and process amounts).
func want_multiplier() -> float:
	return 1.0 + upgrade_count("growth") * Config.num("town_upgrades.growth.value")


## Re-applies production_multiplier() to every product (after an upgrade): the yearly batch is
## recomputed from base_production and this year's remaining stock grows by the same amount.
func rescale_production() -> void:
	for r in production.keys():
		var old := int(production[r])
		production[r] = _to_step(int(base_production.get(r, old)) * production_multiplier())
		stock[r] = maxi(0, int(stock.get(r, 0)) + int(production[r]) - old)
	changed.emit()


## Re-applies want_multiplier() to every want and process (after an upgrade): the yearly amount is
## recomputed and this year's remaining amount grows by the same amount.
func rescale_wants() -> void:
	for r in demand.keys():
		var old := int(demand_cap.get(r, 0))
		demand_cap[r] = _quota(r)
		demand[r] = maxi(0, int(demand[r]) + int(demand_cap[r]) - old)
	for p: Dictionary in processes:
		var old := int(p["per_year"])
		p["per_year"] = _to_step(int(p["base"]) * want_multiplier())
		for r: int in p["inputs"]:
			p["left"][r] = maxi(0, int(p["left"][r]) + int(p["per_year"]) - old)
	changed.emit()


## Streamline: drops every product except `keep` (its stock too). Call rescale_production after
## recording the upgrade so `keep` gets the streamline factor. False if the town doesn't make `keep`.
func keep_only_product(keep: int) -> bool:
	if not production.has(keep):
		return false
	for r in production.keys():
		if r != keep:
			production.erase(r)
			stock.erase(r)
			base_production.erase(r)
	return true
