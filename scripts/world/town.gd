class_name Town
extends RefCounted
## A town: produces some resources and demands others, the same amounts every year. It levels up
## only through the year-start upgrade choice (Upgrades.apply), which unlocks a tier 2 then a
## tier 3 product (see "town.growth" and "upgrade" in config.json).

signal changed
signal grew(step: Dictionary)

enum Role { CONSUMER, PRODUCER }

var name: String
var center: Vector2i
var tiles: Array[Vector2i] = []
var level := 1
var role: int = Role.CONSUMER  # CONSUMER wants more than it makes, PRODUCER makes more than it wants
var delivered := 0     # units of demanded goods received, all game (a stat; no longer drives growth)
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
## res -> units the town bought this year (Town.accept adds; reset by refill_demand). Decides
## want_satisfied (must-have quotas).
var bought := {}
## res -> units the town bought all game (never reset; wanted_near fields with count "bought").
var bought_all := {}
## Units the town bought last year, all goods together (set by refill_demand before `bought` is
## cleared). Weights the year-start upgrade offers (Upgrades.roll_offers).
var last_year_bought_total := 0
## Must-have quota: how many of its wants must be satisfied this year (0 = none). Mirrors
## Main.quotas (set by Quotas) so the town label can show it.
var quota_need := 0


## Pass 1 of the town's economy: clears production, stock and demand (so it can be re-rolled),
## sets the role (`new_role` < 0 rolls it with town.producer_chance) and rolls the tier 1
## products (weighted by the product gradient maps at the town, see pick_product). Wants come later, from roll_wants, once every town's products are known.
func roll_makes(new_role := -1) -> void:
	for d in [production, stock, demand, demand_year, demand_cap, permanent, bought, bought_all]:
		d.clear()
	if new_role < 0:
		role = Role.PRODUCER if randf() < Config.num("town.producer_chance") else Role.CONSUMER
	else:
		role = new_role
	var counts: Dictionary = Config.value("town.roles")[role_key()]
	for i in int(counts["products"]):
		if not can_add_make():
			break
		var r := pick_product(1, production.keys())
		if r >= 0:
			_add_production(r)


## A product of the given tier for this town, skipping `exclude`: weighted by rarity × the
## product gradient field at the town (GradientMaps.pick_product), or by rarity alone when the
## map has no gradients. -1 when nothing is left.
func pick_product(of_tier: int, exclude: Array) -> int:
	if map != null and map.gradients != null:
		return map.gradients.pick_product(self, GameData.resources_of_tier(of_tier), exclude)
	return GameData.pick_weighted_resource(exclude, of_tier)


## Pass 2: rolls the role's number of wants, rarity-weighted, from `available` (the goods the
## world can supply; see WorldMap.wantable_goods) minus the town's own products. `forced_want`
## >= 0 is taken first if it is in `available` and not an own product. Stops early, with fewer
## wants, when the pool runs out or the town is full (can_add_want). Call roll_makes first. `new_town` marks a town spawned after
## the start: a producer then wants nothing with chance town.new_producer_no_wants_chance
## (never when it has a forced want).
func roll_wants(available: Array, forced_want := -1, new_town := false) -> void:
	if new_town and role == Role.PRODUCER and forced_want < 0 \
			and randf() < Config.num("town.new_producer_no_wants_chance"):
		return
	var wants := int(Config.value("town.roles")[role_key()]["demands"])
	if forced_want >= 0 and wants > 0 and forced_want in available and not production.has(forced_want) \
			and not demand.has(forced_want) and can_add_want():
		_add_demand(forced_want, true)
		wants -= 1
	for i in wants:
		if not can_add_want():
			break
		var r := GameData.pick_weighted_from(available, production.keys() + demand.keys())
		if r < 0:
			break
		_add_demand(r)


## "consumer" or "producer" (the key in config town.roles).
func role_key() -> String:
	return "producer" if role == Role.PRODUCER else "consumer"


func role_name() -> String:
	return role_key().capitalize()


## Adds r as a product with a fresh yearly batch (Upgrades.apply). False if the town already makes
## it or has no room (can_add_make).
func add_product(r: int) -> bool:
	if production.has(r) or not can_add_make():
		return false
	_add_production(r)
	changed.emit()
	return true


func _add_production(r: int) -> void:
	production[r] = _roll_production(r)
	stock[r] = production[r]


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


## Makes the town want r (permanently if `is_permanent`). Used by WorldMap.ensure_makes_wanted
## and add_far_want. Returns false (and changes nothing) when the town is full (can_add_want).
func add_demand(r: int, is_permanent := false) -> bool:
	if not can_add_want():
		return false
	_add_demand(r, is_permanent)
	changed.emit()
	return true


## Whether the town has room for another product: fewer than town.max_makes products and fewer
## than town.max_goods goods (products + wants) in all.
func can_add_make() -> bool:
	return production.size() < Config.integer("town.max_makes") \
			and production.size() + demand.size() < Config.integer("town.max_goods")


## Whether the town has room for another want: fewer than town.max_wants wants and fewer than
## town.max_goods goods (products + wants) in all.
func can_add_want() -> bool:
	return demand.size() < Config.integer("town.max_wants") \
			and production.size() + demand.size() < Config.integer("town.max_goods")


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


## Year end (called by Main._finish_year): towns stay constant. Every product's stock is
## replaced by the same yearly batch (leftover dropped) and every want refilled to the same
## yearly amount. last_year_bought_total records what the town bought this year, then `bought`
## is cleared. The inventory (`storage`) is NOT touched and carries into the new year.
func refill_demand() -> void:
	for r in production:
		stock[r] = production[r]
	for r in demand:
		demand_cap[r] = _quota(r)
		demand[r] = demand_cap[r]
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


## Take up to `amount` whole units of a produced resource.
func take(r: int, amount: int) -> int:
	if not stock.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(stock[r]))
	stock[r] -= n
	return n


## Deliver up to `amount` units; returns how many the town accepted (counted in bought,
## bought_all and delivered).
func accept(r: int, amount: int) -> int:
	if not demand.has(r) or amount <= 0:
		return 0
	var n := mini(amount, int(demand[r]))
	demand[r] -= n
	delivered += n
	bought[r] = int(bought.get(r, 0)) + n
	bought_all[r] = int(bought_all.get(r, 0)) + n
	return n


func wanted(r: int) -> int:
	return int(demand.get(r, 0))


## The next level's step from config town.growth ({level, new_buildings, unlocks_tier}), or {}
## at max level.
func next_growth() -> Dictionary:
	for step: Dictionary in Config.value("town.growth"):
		if int(step["level"]) == level + 1:
			return step
	return {}
