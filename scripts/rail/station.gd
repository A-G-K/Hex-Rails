class_name Station
extends Node2D
## A station (v0.2.10): a station BUILDING on one tile with no track (trains never enter it; Main.station_buildings)
## plus any number of PLATFORMS: track tiles next to the building or to another of its platforms
## (Main.place_platform). Platforms are the tiles trains stop, unload and load on; Main.stations maps each
## platform cell to this Station. Next to a town it trades with that town (a town may have several
## stations, all sharing the town's inventory, each named by its direction from the town: Main._rename_town_stations);
## elsewhere it is a "Depot" storing goods dropped off by trains (an interchange). One train per platform may
## stand in it at a time (Traffic.holder tells which). Platforms are drawn in code (concrete slabs with a
## yellow edge beside the rails) on a layer under the track (`platform_layer`, set by Main).

var display_name: String
## The station building's tile (no track). Also `cell` (Logistics uses it as the cargo origin).
var building: Vector2i
var cell: Vector2i
## Every platform tile of the station. Main.stations maps each of these cells to this Station.
var tiles: Array[Vector2i] = []
## Bumped whenever any station's tiles change (setup, add_tile, remove_tile), so route caches
## (TrainLine, LineOverlay) can tell cheaply that a station grew or shrank.
static var tiles_stamp := 0
var town: Town          # null when the station isn't near a town
## The TrackNetwork (platform drawing follows the rails' direction); set by Main before setup.
var network: TrackNetwork
## Node the platform drawing goes in (under the track tiles); set by Main before setup. Null = draw on self.
var platform_layer: Node2D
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
var _platform_draw: Node2D
var _drawn_version := -1

const MAX_SHOWN := 5
const TEXTURE := "res://assets/objects/station.png"
const SPRITE_SCALE := 0.92
const SPRITE_OFFSET := Vector2(0, -36)
const LABEL_Y := 30.0     # name label, under the sprite
const CONTENTS_Y := 60.0  # stored-goods row, under the name (name is UiKit.size(14) tall)
## Platform look: slab colours, the slabs' distance from the rail axis, their width and length.
const PLATFORM_FILL := Color(0.78, 0.77, 0.73)
const PLATFORM_SHADE := Color(0.52, 0.51, 0.48)
const PLATFORM_EDGE := Color(1.0, 0.82, 0.15)
const PLATFORM_INNER := 15.0
const PLATFORM_WIDTH := 15.0
const PLATFORM_LENGTH := 0.78   # × Hex.TILE_W
## Compass abbreviation (Hex.compass) -> the word used in station names.
const DIRECTION_NAMES := {"N": "North", "NE": "North-East", "E": "East", "SE": "South-East",
	"S": "South", "SW": "South-West", "W": "West", "NW": "North-West"}


## A new station whose building stands on `building_cell` (no platforms yet).
func setup(building_cell: Vector2i, near_town: Town, station_name: String) -> void:
	building = building_cell
	cell = building_cell
	tiles = []
	tiles_stamp += 1
	town = near_town
	display_name = station_name
	position = Hex.center(building_cell)
	_add_sprite(building_cell)
	_platform_draw = Node2D.new()
	_platform_draw.draw.connect(_draw_platforms)
	if platform_layer != null:
		platform_layer.add_child(_platform_draw)
	else:
		_platform_draw.position = -position
		_platform_draw.z_index = -1
		add_child(_platform_draw)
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


func _process(_delta: float) -> void:
	# Platforms follow their rails' direction: redraw when the track changed.
	if network != null and network.version != _drawn_version and _platform_draw != null:
		_drawn_version = network.version
		_platform_draw.queue_redraw()


func _exit_tree() -> void:
	if _platform_draw != null and is_instance_valid(_platform_draw) and _platform_draw.get_parent() != self:
		_platform_draw.queue_free()


func _add_sprite(c: Vector2i) -> void:
	var spr := Sprite2D.new()
	spr.texture = load(TEXTURE)
	spr.scale = Vector2.ONE * SPRITE_SCALE
	spr.position = Hex.center(c) - position + SPRITE_OFFSET
	add_child(spr)
	_sprites.append(spr)


func has_tile(c: Vector2i) -> bool:
	return tiles.has(c)


## The building, then every platform: the tiles the station stands on.
func all_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = [building]
	out.append_array(tiles)
	return out


## Add platform c (the caller checked Main.platform_targets and paid).
func add_tile(c: Vector2i) -> void:
	if tiles.has(c):
		return
	tiles.append(c)
	tiles_stamp += 1
	_set_lone_axis(c, lone_axis_for(c))
	if _platform_draw != null:
		_platform_draw.queue_redraw()
	refresh_label()


## Drop platform c from the station (bulldozed; Main tells Traffic to forget the tile).
func remove_tile(c: Vector2i) -> void:
	var i := tiles.find(c)
	if i < 0:
		return
	tiles.remove_at(i)
	tiles_stamp += 1
	_set_lone_axis(c, 0)  # plain track again: the default east-west stub
	if _platform_draw != null:
		_platform_draw.queue_redraw()
	refresh_label()


## The straight hex axis (TrackTile.lone_axis: 0 = E-W, 1 = NE-SW, 2 = NW-SE) closest to square to
## the line from the building to platform c: its rails and slabs lie along it while it has no links.
func lone_axis_for(c: Vector2i) -> int:
	var v := Hex.center(c) - Hex.center(building)
	if v.length() < 0.1:
		return 0
	var square := Vector2(-v.y, v.x).normalized()
	var best := 0
	var best_dot := -1.0
	for a in 3:
		var dt := absf(square.dot(TrackTile.lone_vector(a)))
		if dt > best_dot + 0.001:
			best_dot = dt
			best = a
	return best


func _set_lone_axis(c: Vector2i, a: int) -> void:
	if network != null and network.tile(c) != null:
		network.tile(c).lone_axis = a


## The platform of this station nearest to `from` (Hex.distance; ties: the earlier platform), or the
## building when it has none.
func nearest_tile(from: Vector2i) -> Vector2i:
	if tiles.is_empty():
		return building
	var best := tiles[0]
	for t in tiles:
		if Hex.distance(from, t) < Hex.distance(from, best):
			best = t
	return best


## Whether `cells` (platforms) all stay joined to `root` (the building) through each other
## (Main.bulldoze refuses removing a platform that would cut others off).
static func _connected_to(root: Vector2i, cells: Array[Vector2i]) -> bool:
	var seen := {root: true}
	var queue: Array[Vector2i] = [root]
	var reached := 0
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d in 6:
			var n := Hex.neighbor(c, d)
			if cells.has(n) and not seen.has(n):
				seen[n] = true
				reached += 1
				queue.append(n)
	return reached == cells.size()


## Every building and platform of every station (cell -> true): the concrete ground WorldMap draws
## (WorldMap.set_paved). `stations` is a list of Stations (Main.station_list()).
static func paved_cells(stations: Array) -> Dictionary:
	var out := {}
	for st: Station in stations:
		if st == null or not is_instance_valid(st):
			continue
		out[st.building] = true
		for c in st.tiles:
			out[c] = true
	return out


## The 8-way direction word (North-East, ...) from the town centre to `building_cell` (Hex.compass).
static func direction8(t: Town, building_cell: Vector2i) -> String:
	return DIRECTION_NAMES.get(Hex.compass(t.center, building_cell), "")


## The 4-way direction word (East / North / West / South: the nearest to the angle) from the town
## centre to `building_cell`.
static func direction4(t: Town, building_cell: Vector2i) -> String:
	var v := Hex.center(building_cell) - Hex.center(t.center)
	var i := posmod(int(round(atan2(-v.y, v.x) / (PI / 2.0))), 4)
	return ["East", "North", "West", "South"][i]


## Turn this station into town `t`'s (or into a depot, null): a depot joining a town moves its own
## goods into the town's inventory, up to trade.inventory_cap_per_resource per good (the rest is
## lost); a station leaving a town starts with empty depot storage (the town keeps its stock).
## The caller (Main._update_station_town) renames it.
func set_town(t: Town) -> void:
	if t == town:
		return
	if town == null and t != null:
		var cap := Config.integer("trade.inventory_cap_per_resource")
		for lot in _own_storage:
			var r: int = lot["res"]
			var room := cap - Cargo.total(t.storage, r)
			var n := mini(int(lot["n"]), room)
			if n > 0:
				Cargo.add(t.storage, r, n, lot["origin"], lot.get("line"))
	_own_storage = []
	town = t
	if _platform_draw != null:
		_platform_draw.queue_redraw()
	refresh_label()


func storage_total() -> int:
	return Cargo.total(storage)


## Free room for resource r in storage (each resource has its own cap).
func storage_space(r: int) -> int:
	return Config.integer("trade.inventory_cap_per_resource") - Cargo.total(storage, r)


## Rename the station (Main._rename_town_stations).
func set_display_name(n: String) -> void:
	if n == display_name:
		return
	display_name = n
	refresh_label()


func refresh_label() -> void:
	if _label == null:
		return
	_label.text = display_name
	_label.reset_size()
	# One name per station, under its building.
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


## The tile the name label hangs under: the building.
func label_tile() -> Vector2i:
	return building


## Stored goods shown on the map (townless stations only; a town's are on its TownLabel), {res: units}.
func shown_contents() -> Dictionary:
	return Cargo.summary(storage) if _contents.visible else {}


## What every good does at this station, for the train setup screen: {res: {made, wanted,
## imported, exported}} (booleans, one entry per resource). made / wanted: the station's town
## makes / wants it (a process output counts as made, a process input as wanted). imported: some line other than `exclude_line` drops it off here;
## exported: some other line picks it up here. `main` is Main (it knows the lines).
func goods_roles(main, exclude_line: TrainLine = null) -> Dictionary:
	var out := {}
	for r in GameData.res_count():
		out[r] = {"made": town != null and (town.production.has(r) or r in town.process_outputs()),
			"wanted": town != null and (town.demand_cap.has(r) or town.demand_year.has(r) or town.has_process_input(r)),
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


# ---------------------------------------------------------------- platform drawing

## Each platform: a light concrete slab on both sides of its rail axis (through the rails' anchor,
## along the tile's links; toward the building's side when unlinked) with a yellow safety line on
## the edge nearest the rails. Drawn under the track tiles, in world coordinates.
func _draw_platforms() -> void:
	var cv := _platform_draw
	var off := Vector2.ZERO if platform_layer != null else -position
	for c in tiles:
		var axis := _platform_axis(c)
		var side := Vector2(-axis.y, axis.x)
		var mid := (network.anchor(c) if network != null and network.has(c) else Hex.center(c))
		var half := axis * Hex.TILE_W * PLATFORM_LENGTH * 0.5
		for s: float in [-1.0, 1.0]:
			var inner := mid + side * s * PLATFORM_INNER
			var outer := mid + side * s * (PLATFORM_INNER + PLATFORM_WIDTH)
			var poly := PackedVector2Array([inner - half - off, inner + half - off, outer + half - off, outer - half - off])
			# A thin shadow under the slab, then the slab, then the yellow edge.
			var shadow := PackedVector2Array()
			for p in poly:
				shadow.append(p + Vector2(0, 3))
			cv.draw_colored_polygon(shadow, PLATFORM_SHADE)
			cv.draw_colored_polygon(poly, PLATFORM_FILL)
			var outline := poly.duplicate()
			outline.append(poly[0])
			cv.draw_polyline(outline, PLATFORM_SHADE, 1.5, true)
			var e := side * s * 2.5
			cv.draw_line(inner - half + e - off, inner + half + e - off, PLATFORM_EDGE, 3.0, true)


## Unit direction of the rails on platform c: between its first two links' edge midpoints, along
## its only link, or (no links) square to the line from the building.
func _platform_axis(c: Vector2i) -> Vector2:
	var dirs: Array[int] = network.connected_dirs(c) if network != null else ([] as Array[int])
	if dirs.size() >= 2:
		var a := TrackNetwork.edge_mid(c, Hex.neighbor(c, dirs[0]))
		var b := TrackNetwork.edge_mid(c, Hex.neighbor(c, dirs[1]))
		if a.distance_to(b) > 1.0:
			return (b - a).normalized()
	if dirs.size() >= 1:
		return (Hex.center(Hex.neighbor(c, dirs[0])) - Hex.center(c)).normalized()
	return TrackTile.lone_vector(lone_axis_for(c))  # the same axis as the lone rails


# ---------------------------------------------------------------- bob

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
