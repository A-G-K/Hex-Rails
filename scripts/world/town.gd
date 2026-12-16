class_name Town
extends RefCounted
## A town: produces some resources, demands others, and grows as it is supplied.
## Growing unlocks tier 2 then tier 3 goods (see "town.growth" in config.json).

signal changed
signal grew(step: Dictionary)

enum Role { CONSUMER, PRODUCER }

var name: String
var center: Vector2i
var tiles: Array[Vector2i] = []
var level := 1
var role: int = Role.CONSUMER  # CONSUMER wants more than it makes, PRODUCER makes more than it wants
var delivered := 0     # units of demanded goods received, drives growth
var production := {}   # res -> whole units made per year (one batch)
var stock := {}        # res -> int units waiting for pickup (the batch, refilled at year end)
var demand := {}       # res -> int units still wanted this year
var demand_year := {}  # res -> int units wanted per year (the yearly quota)
var demand_cap := {}   # res -> int yearly quota (what refill_demand() refills the demand to)
var permanent := {}    # res -> true for demands gained by growing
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
## The map this town is on (set by WorldMap.add_town); used for the first-tier-2 rule.
var map: WorldMap
## Share of the current year still to run (1 at the start, 0 at year end). Main sets it every
## frame; a town that grows mid-year gets only this share of a new product's yearly batch.
static var year_fraction_left := 1.0


## Pass 1 of the town's economy: clears production, stock and demand (so it can be re-rolled),
## sets the role (`new_role` < 0 rolls it with town.producer_chance) and rolls the tier 1
## products. Wants come later, from roll_wants, once every town's products are known.
func roll_makes(new_role := -1) -> void:
	for d in [production, stock, demand, demand_year, demand_cap, permanent]:
		d.clear()
	if new_role < 0:
		role = Role.PRODUCER if randf() < Config.num("town.producer_chance") else Role.CONSUMER
	else:
		role = new_role
	var counts: Dictionary = Config.value("town.roles")[role_key()]
	for i in int(counts["products"]):
		var r := GameData.pick_weighted_resource(production.keys(), 1)
		if r >= 0:
			_add_production(r)


## Pass 2: rolls the role's number of wants, rarity-weighted, from `available` (the goods the
## world can supply; see WorldMap.wantable_goods) minus the town's own products. `forced_want`
## >= 0 is taken first if it is in `available` and not an own product. Stops early, with fewer
## wants, when the pool runs out. Call roll_makes first. `new_town` marks a town spawned after
## the start: a producer then wants nothing with chance town.new_producer_no_wants_chance
## (never when it has a forced want).
func roll_wants(available: Array, forced_want := -1, new_town := false) -> void:
	if new_town and role == Role.PRODUCER and forced_want < 0 \
			and randf() < Config.num("town.new_producer_no_wants_chance"):
		return
	var wants := int(Config.value("town.roles")[role_key()]["demands"])
	if forced_want >= 0 and wants > 0 and forced_want in available and not production.has(forced_want) \
			and not demand.has(forced_want):
		_add_demand(forced_want, true)
		wants -= 1
	for i in wants:
		var r := GameData.pick_weighted_from(available, production.keys() + demand.keys())
		if r < 0:
			break
		_add_demand(r)


## "consumer" or "producer" (the key in config town.roles).
func role_key() -> String:
	return "producer" if role == Role.PRODUCER else "consumer"


func role_name() -> String:
	return role_key().capitalize()


func _add_production(r: int, batch_fraction := 1.0) -> void:
	var span: Vector2 = GameData.res(r)["per_year"]
	production[r] = _roll_production(r)
	stock[r] = _to_step(production[r] * batch_fraction, 0)


## `v` rounded to a multiple of town.amount_step, at least `min_steps` steps.
static func _to_step(v: float, min_steps := 1) -> int:
	var step := maxi(1, Config.integer("town.amount_step"))
	return maxi(min_steps, roundi(v / step)) * step


## Rolls a yearly production batch for r (a multiple of town.amount_step, at least one step).
func _roll_production(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y))


## Rolls a yearly demand quota for r (a multiple of town.amount_step, at least one step).
func _roll_demand(r: int) -> int:
	var span: Vector2 = GameData.res(r)["per_year"]
	return _to_step(randf_range(span.x, span.y) * randf_range(0.6, 1.1))


func _add_demand(r: int, is_permanent := false) -> void:
	demand_year[r] = _roll_demand(r)
	demand_cap[r] = _quota(r)
	demand[r] = demand_cap[r]
	if is_permanent:
		permanent[r] = true


## Makes the town want r (permanently if `is_permanent`). Used by WorldMap.ensure_makes_wanted.
func add_demand(r: int, is_permanent := false) -> void:
	_add_demand(r, is_permanent)
	changed.emit()


## How many more wants the town's role has room for: the role's demand count minus its
## non-permanent demands (never below 0).
func want_slots_free() -> int:
	var counts: Dictionary = Config.value("town.roles")[role_key()]
	return maxi(0, int(counts["demands"]) - (demand.size() - permanent.size()))


## Whole units of r the town wants per year.
func _quota(r: int) -> int:
	return _to_step(int(demand_year[r]))


## "12/yr": a whole yearly count as text (never a float).
static func per_year_text(n: int) -> String:
	return "%d/yr" % n


## Per-frame hook. Nothing accrues continuously any more: produced stock is a yearly batch
## (refill_demand) and demand is refilled once a year too.
func tick(_delta: float) -> void:
	pass


## Year end (called by Main._finish_year): full reset. Every product re-rolls its yearly batch
## and the stock is replaced by it (leftover stock dropped); every demand (permanent wants
## included) re-rolls its yearly quota and is refilled to it. The inventory (`storage`) is
## NOT touched and carries into the new year.
func refill_demand() -> void:
	for r in production:
		production[r] = _roll_production(r)
		stock[r] = production[r]
	for r in demand:
		demand_year[r] = _roll_demand(r)
		demand_cap[r] = _quota(r)
		demand[r] = demand_cap[r]
	changed.emit()


## Units of r in the shared inventory.
func storage_count(r: int) -> int:
	return Cargo.total(storage, r)


## Free room for r in the shared inventory (trade.inventory_cap_per_resource per resource).
func storage_space(r: int) -> int:
	return maxi(0, Config.integer("trade.inventory_cap_per_resource") - storage_count(r))


## Take up to `amount` whole units of a produced resource.
func take(r: int, amount: int) -> int:
	if not stock.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(stock[r]))
	stock[r] -= n
	return n


## Deliver up to `amount` units; returns how many the town accepted.
func accept(r: int, amount: int) -> int:
	if not demand.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(demand[r]))
	demand[r] -= n
	delivered += n
	_check_growth()
	return n


func wanted(r: int) -> int:
	return int(demand.get(r, 0))


## The next growth step from config, or {} at max level.
func next_growth() -> Dictionary:
	for step: Dictionary in Config.value("town.growth"):
		if int(step["level"]) == level + 1:
			return step
	return {}


func _check_growth() -> void:
	var step := next_growth()
	while not step.is_empty() and delivered >= int(step["deliveries_needed"]):
		_grow(step)
		step = next_growth()


func _grow(step: Dictionary) -> void:
	level = int(step["level"])
	var t := int(step["unlocks_tier"])
	var first := t == 2 and map != null and map.claim_first_tier2()
	var own := production.keys() + demand.keys()
	var r := GameData.pick_weighted_resource(own, t)
	if first or randf() < float(step.get("produce_chance", 0.5)):
		if r >= 0:
			_add_production(r, year_fraction_left)
			if first:
				map.pending_want = r  # the next new town must want this new product
	else:
		# Only a good some town already makes can be wanted; if there is none, make something instead.
		var pool: Array = map.wantable_goods(t) if map != null else []
		var w := GameData.pick_weighted_from(pool, own)
		if w >= 0:
			_add_demand(w, true)
		elif r >= 0:
			_add_production(r, year_fraction_left)
	grew.emit(step)
	changed.emit()
