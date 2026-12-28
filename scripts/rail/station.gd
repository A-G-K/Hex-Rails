class_name Station
extends Node2D
## A station on one or more hex tiles (no cap). A town has at most ONE station: every station tile
## serving that town (Main.station_town_at) belongs to it, and its tiles need not touch each other.
## A townless "Depot" grows by adjacency and its tiles stay connected (Main.place_station /
## Main.station_extend_target / Main.bulldoze). Near a town it trades with that town; anywhere it
## can also store goods dropped off by trains (an interchange). One train per tile may stand in it
## at a time (Traffic.holder tells which).

var display_name: String
var cell: Vector2i        # the first tile (tiles[0])
## Every tile of the station. Main.stations maps each of these cells to this Station.
var tiles: Array[Vector2i] = []
## Bumped whenever any station's tiles change (setup, add_tile, remove_tile), so route caches
## (TrainLine, LineOverlay) can tell cheaply that a station grew or shrank.
static var tiles_stamp := 0
var town: Town          # null when the station isn't near a town
## Cargo lots waiting here (see Cargo). A station at a town shares the town's inventory
## (Town.storage), so all of a town's stations see the same goods; a townless station
## keeps its own.
var storage: Array:
	get:
		return town.storage if town else _own_storage

var _own_storage: Array = []
var _sprites: Array[Sprite2D] = []
var _label: Label
var _contents: PanelContainer   # icons + counts of stored goods, under the name
var _contents_row: HBoxContainer
var _tween: Tween

const MAX_SHOWN := 5
const TEXTURE := "res://assets/objects/station.png"
const SPRITE_SCALE := 0.92
const SPRITE_OFFSET := Vector2(0, -36)
const LABEL_Y := 30.0     # name label, under the sprite
const CONTENTS_Y := 60.0  # stored-goods row, under the name (name is UiKit.size(14) tall)


func setup(c: Vector2i, near_town: Town, station_name: String) -> void:
	cell = c
	tiles = [c]
	tiles_stamp += 1
	town = near_town
	display_name = station_name
	position = Hex.center(c)
	_add_sprite(c)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", UiKit.size(14))
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 5)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.z_index = 3  # above town labels, which often sit right next to a station
	add_child(_label)
	_contents = PanelContainer.new()
	_contents.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_contents.z_index = 3
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.8)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(3))
	_contents.add_theme_stylebox_override("panel", sb)
	_contents_row = HBoxContainer.new()
	_contents_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_contents_row.add_theme_constant_override("separation", UiKit.gap(2))
	_contents.add_child(_contents_row)
	add_child(_contents)
	refresh_label()


func _add_sprite(c: Vector2i) -> void:
	var spr := Sprite2D.new()
	spr.texture = load(TEXTURE)
	spr.scale = Vector2.ONE * SPRITE_SCALE
	spr.position = Hex.center(c) - position + SPRITE_OFFSET
	add_child(spr)
	_sprites.append(spr)


func has_tile(c: Vector2i) -> bool:
	return tiles.has(c)


## Whether tile c could join this station. `town_at_c` is the town a station on c would serve
## (Main.station_town_at, null away from towns). A tile serving this station's town always joins it
## (a town has one station; its tiles need not touch). A tile serving no town joins by touching one
## of this station's tiles (a depot stays connected that way). A tile serving another town never
## joins (that town gets its own station). No tile cap.
func can_extend_with(c: Vector2i, town_at_c: Town = null) -> bool:
	if tiles.has(c):
		return false
	if town_at_c != null:
		return town_at_c == town
	for t in tiles:
		if Hex.distance(c, t) == 1:
			return true
	return false


## Add tile c (the caller checked can_extend_with and paid).
func add_tile(c: Vector2i) -> void:
	tiles.append(c)
	tiles_stamp += 1
	_add_sprite(c)
	refresh_label()


## Drop tile c from the station (bulldozed; Main tells Traffic to forget the tile); the caller
## frees the node when no tile is left.
func remove_tile(c: Vector2i) -> void:
	var i := tiles.find(c)
	if i < 0:
		return
	tiles.remove_at(i)
	tiles_stamp += 1
	_sprites[i].queue_free()
	_sprites.remove_at(i)
	if not tiles.is_empty():
		cell = tiles[0]
		refresh_label()


## The tile of this station that the world position/centre `p` is nearest to.
func nearest_tile(from: Vector2i) -> Vector2i:
	var best := tiles[0]
	for t in tiles:
		if Hex.distance(from, t) < Hex.distance(from, best):
			best = t
	return best



## Whether `cells` form one connected group (depots must stay connected; Main.bulldoze checks).
static func _connected(cells: Array[Vector2i]) -> bool:
	if cells.size() <= 1:
		return true
	var seen := {cells[0]: true}
	var queue: Array[Vector2i] = [cells[0]]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d in 6:
			var n := Hex.neighbor(c, d)
			if cells.has(n) and not seen.has(n):
				seen[n] = true
				queue.append(n)
	return seen.size() == cells.size()


## Every tile of every station that serves a town (cell -> true): the concrete ground WorldMap draws
## under town stations (WorldMap.set_paved). `stations` is Main.stations (cell -> Station).
static func paved_cells(stations: Dictionary) -> Dictionary:
	var out := {}
	for c in stations:
		var st: Station = stations[c]
		if st != null and is_instance_valid(st) and st.town != null:
			out[c] = true
	return out


func storage_total() -> int:
	return Cargo.total(storage)


## Free room for resource r in storage (each resource has its own cap).
func storage_space(r: int) -> int:
	return Config.integer("trade.inventory_cap_per_resource") - Cargo.total(storage, r)


func refresh_label() -> void:
	_label.text = display_name
	_label.reset_size()
	# One name per station, under its label tile (the tile nearest the town centre; a depot's first).
	var off := Hex.center(label_tile()) - position
	var mid := off.x
	var low := off.y
	_label.position = Vector2(mid - _label.size.x * 0.5, low + LABEL_Y)
	# Stored goods: icon + count for the biggest piles.
	for ch in _contents_row.get_children():
		_contents_row.remove_child(ch)
		ch.queue_free()
	# A town station shows nothing here: the shared inventory is on the town's label.
	var by_res := {} if town else Cargo.summary(storage)
	_contents.visible = not by_res.is_empty()
	if by_res.is_empty():
		return
	var order := by_res.keys()
	order.sort_custom(func(a, b): return by_res[a] > by_res[b])
	for r in order.slice(0, MAX_SHOWN):
		_contents_row.add_child(GameData.make_icon(r, 20))
		var n := Label.new()
		n.text = str(by_res[r])
		n.add_theme_font_size_override("font_size", UiKit.size(13))
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_contents_row.add_child(n)
	if order.size() > MAX_SHOWN:
		var more := Label.new()
		more.text = "+%d" % (order.size() - MAX_SHOWN)
		more.add_theme_font_size_override("font_size", UiKit.size(13))
		_contents_row.add_child(more)
	_contents.reset_size()
	_contents.position = Vector2(mid - _contents.size.x * 0.5, low + CONTENTS_Y)


## The tile the name label hangs under: the one nearest the town's centre (ties: the earlier
## tile), or tiles[0] for a depot.
func label_tile() -> Vector2i:
	if tiles.is_empty():
		return cell
	if town == null:
		return tiles[0]
	var best := tiles[0]
	for t in tiles:
		if Hex.distance(t, town.center) < Hex.distance(best, town.center):
			best = t
	return best


## Stored goods shown on the map (townless stations only; a town's are on its TownLabel), {res: units}.
func shown_contents() -> Dictionary:
	return Cargo.summary(storage) if _contents.visible else {}


## What every good does at this station, for the train setup screen: {res: {made, wanted,
## imported, exported}} (booleans, one entry per resource). made / wanted: the station's town
## makes / wants it. imported: some line other than `exclude_line` drops it off here;
## exported: some other line picks it up here. `main` is Main (it knows the lines).
func goods_roles(main, exclude_line: TrainLine = null) -> Dictionary:
	var out := {}
	for r in GameData.res_count():
		out[r] = {"made": town != null and town.production.has(r), "wanted": town != null and (town.demand_cap.has(r) or town.demand_year.has(r)),
			"imported": false, "exported": false}
	for line: TrainLine in main.lines:
		if line == exclude_line:
			continue
		for i in line.stops.size():
			if line.stops[i]["station"] != self:
				continue
			for r in line.stop_resources(i, TrainLine.DROPOFF):
				out[r]["imported"] = true
			for r in line.stop_resources(i, TrainLine.PICKUP):
				out[r]["exported"] = true
	return out


## Squash-and-stretch when a train loads or unloads here.
func bob() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	var k := SPRITE_SCALE
	_set_squash(Vector2(k, k))
	_tween = create_tween()
	_tween.tween_method(_set_squash, Vector2(k, k), Vector2(k * 1.17, k * 0.83), 0.08)
	_tween.tween_method(_set_squash, Vector2(k * 1.17, k * 0.83), Vector2(k * 0.92, k * 1.11), 0.1)
	_tween.tween_method(_set_squash, Vector2(k * 0.92, k * 1.11), Vector2(k, k), 0.14)


func _set_squash(s: Vector2) -> void:
	for spr in _sprites:
		spr.scale = s


func is_bobbing() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()
