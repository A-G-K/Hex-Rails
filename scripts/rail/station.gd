class_name Station
extends Node2D
## A station on a track tile. Near a town it trades with that town; anywhere it can
## also store goods dropped off by trains (an interchange) or just be a waypoint.

var display_name: String
var cell: Vector2i
var town: Town          # null when the station isn't near a town
## Cargo lots waiting here (see Cargo). A station at a town shares the town's inventory
## (Town.storage), so all of a town's stations see the same goods; a townless station
## keeps its own.
var storage: Array:
	get:
		return town.storage if town else _own_storage
## The train that holds this station right now (heading in, loading, or just leaving), or
## null. Only one train at a time may enter; see Train._pick_next.
var occupant: Train

var _own_storage: Array = []
var _sprite: Sprite2D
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
	town = near_town
	display_name = station_name
	position = Hex.center(c)
	_sprite = Sprite2D.new()
	_sprite.texture = load(TEXTURE)
	_sprite.scale = Vector2.ONE * SPRITE_SCALE
	_sprite.position = SPRITE_OFFSET
	add_child(_sprite)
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


func storage_total() -> int:
	return Cargo.total(storage)


## Free room for resource r in storage (each resource has its own cap).
func storage_space(r: int) -> int:
	return Config.integer("trade.inventory_cap_per_resource") - Cargo.total(storage, r)


func refresh_label() -> void:
	_label.text = display_name
	_label.reset_size()
	_label.position = Vector2(-_label.size.x * 0.5, LABEL_Y)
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
	_contents.position = Vector2(-_contents.size.x * 0.5, CONTENTS_Y)


## Stored goods shown on the map (townless stations only; a town's are on its TownLabel), {res: units}.
func shown_contents() -> Dictionary:
	return Cargo.summary(storage) if _contents.visible else {}


## What every good does at this station, for the train setup screen: {res: {made, wanted,
## imported, exported}} (booleans, one entry per resource). made / wanted: the station's town
## makes / wants it. imported: some OTHER train than `exclude_train` drops it off here;
## exported: some other train picks it up here. `main` is Main (it knows the trains).
func goods_roles(main, exclude_train: Train = null) -> Dictionary:
	var out := {}
	for r in GameData.res_count():
		out[r] = {"made": town != null and town.production.has(r), "wanted": town != null and town.demand.has(r),
			"imported": false, "exported": false}
	for t: Train in main.trains:
		if t == exclude_train:
			continue
		for i in t.stops.size():
			if t.stops[i]["station"] != self:
				continue
			for r in t.stop_resources(i, Train.DROPOFF):
				out[r]["imported"] = true
			for r in t.stop_resources(i, Train.PICKUP):
				out[r]["exported"] = true
	return out


## Squash-and-stretch when a train loads or unloads here.
func bob() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	var k := SPRITE_SCALE
	_sprite.scale = Vector2(k, k)
	_tween = create_tween()
	_tween.tween_property(_sprite, "scale", Vector2(k * 1.17, k * 0.83), 0.08)
	_tween.tween_property(_sprite, "scale", Vector2(k * 0.92, k * 1.11), 0.1)
	_tween.tween_property(_sprite, "scale", Vector2(k, k), 0.14)


func is_bobbing() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()
