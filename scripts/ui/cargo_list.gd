class_name CargoList
extends VBoxContainer
## The cargo choices for one stop of a train, as a vertical list: one row per good the
## stop can load or the train can unload there (Train.cargo_options), each with its icon,
## name, what the town makes / wants / the station stores, how many are aboard now, and
## two toggles: green "↑ Pick up" and orange "↓ Drop off" (named pickup_<stop>_<res> and
## dropoff_<stop>_<res>). A toggle that doesn't apply to a good is greyed out.
## Used by the TrainPanel's Cargo section and by RouteCargoDialog.

const ICON_SIZE := 34
const NAME_WIDTH := 150.0

var main
var train: Train
var stop := 0

var _rows_key := ""
var _rebuild_queued := false
var _pick := {}    # res -> Button
var _drop := {}    # res -> Button
var _info := {}    # res -> Label
var _empty: Label


func _init(m, t: Train, i: int) -> void:
	main = m
	train = t
	stop = i
	add_theme_constant_override("separation", UiKit.gap(4))
	_build()


func _build() -> void:
	UiKit.clear(self)
	_pick.clear()
	_drop.clear()
	_info.clear()
	if not is_instance_valid(train) or stop >= train.stops.size():
		return
	var opts := train.cargo_options(stop)
	_rows_key = str(opts)
	_empty = UiKit.label("Nothing to load or unload here yet. Goods appear once the town makes them, they are stored here, or the train picks them up at another stop.", 14, UiKit.TEXT_2)
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.custom_minimum_size.x = NAME_WIDTH + 200
	_empty.visible = opts.is_empty()
	add_child(_empty)
	for r in opts:
		add_child(_row(r))
	refresh()


func _row(r: int) -> PanelContainer:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.04)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(2))
	card.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	card.add_child(hb)
	var icon := GameData.make_icon(r, ICON_SIZE)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(icon)
	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", 0)
	text.custom_minimum_size.x = NAME_WIDTH
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tier := GameData.tier(r)
	text.add_child(UiKit.label(GameData.res_name(r) + ("" if tier == 1 else " (T%d)" % tier), 16))
	var info := UiKit.label("", 13, UiKit.TEXT_2)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(info)
	_info[r] = info
	hb.add_child(text)
	var pick := UiKit.colored_toggle("↑ Pick up", UiKit.PICKUP_COLOR, false, func(): main.toggle_stop_resource(train, stop, Train.PICKUP, r))
	pick.name = "%s_%d_%d" % [Train.PICKUP, stop, r]
	pick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(pick)
	_pick[r] = pick
	var drop := UiKit.colored_toggle("↓ Drop off", UiKit.DROPOFF_COLOR, false, func(): main.toggle_stop_resource(train, stop, Train.DROPOFF, r))
	drop.name = "%s_%d_%d" % [Train.DROPOFF, stop, r]
	drop.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(drop)
	_drop[r] = drop
	return card


## Live update: toggle states, greyed-out toggles and the per-good info (aboard count).
## Rebuilds (deferred, since its own buttons trigger it) when the set of goods changed.
func refresh() -> bool:
	if not is_instance_valid(train) or stop >= train.stops.size():
		return false
	if str(train.cargo_options(stop)) != _rows_key:
		if not _rebuild_queued:
			_rebuild_queued = true
			(func():
				_rebuild_queued = false
				_build()).call_deferred()
		return true
	var picks := train.pickup_options(stop)
	var drops := train.dropoff_options(stop)
	var picked := train.stop_resources(stop, Train.PICKUP)
	var dropped := train.stop_resources(stop, Train.DROPOFF)
	var st: Station = train.stops[stop]["station"]
	for r in _pick:
		_pick[r].set_pressed_no_signal(r in picked)
		_pick[r].disabled = r not in picks and r not in picked
		_pick[r].tooltip_text = UiKit.tip("Load %s here for a later stop that drops it off." % GameData.res_name(r)) if not _pick[r].disabled \
			else UiKit.tip("%s isn't available at %s." % [GameData.res_name(r), st.display_name])
		_drop[r].set_pressed_no_signal(r in dropped)
		_drop[r].disabled = r not in drops and r not in dropped
		_drop[r].tooltip_text = UiKit.tip("Unload %s here: the town buys what it wants, a station away from towns stores it." % GameData.res_name(r)) if not _drop[r].disabled \
			else UiKit.tip("This train doesn't carry %s: pick it up at another stop first." % GameData.res_name(r))
		_info[r].text = info_text(r)
	return true


## "makes 4/min · 12 ready · aboard ×3": what this stop offers or wants, and the load.
func info_text(r: int) -> String:
	var st: Station = train.stops[stop]["station"]
	var parts := PackedStringArray()
	if st.town:
		if st.town.production.has(r):
			parts.append("makes %d/min · %d ready" % [int(round(st.town.production[r])), int(st.town.stock.get(r, 0.0))])
		if st.town.demand.has(r):
			parts.append("wants %d" % st.town.wanted(r))
	var stored := Cargo.total(st.storage, r)
	if stored > 0:
		parts.append("stored %d" % stored)
	parts.append("aboard ×%d" % Cargo.total(train.cargo, r))
	return " · ".join(parts)


func aboard_text(r: int) -> String:
	return _info[r].text if _info.has(r) else ""
