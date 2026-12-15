class_name RouteCargoDialog
extends PanelContainer
## The train setup screen: opens after the player picks a train's stops (BuildController.
## _pick_station) and shows EVERY stop of the route at once, one row per stop in route
## order: the stop letter and station, then "↑ Pick up" (a wrapping flow of CargoIconToggle,
## each with the units waiting at the station, 0 included) and "↓ Drop off" (a flow marked
## "(wanted)" where the town wants the good; every icon also has a small grey "(imported)" /
## "(exported)" when ANOTHER train drops it off / picks it up at the station, and goods with no
## role at the stop are dimmed until ticked: see Station.goods_roles). Pass-through stops show the same icons
## with a grey "passes through" under the station name (the train swaps cargo without stopping). Clicking an icon toggles it (Main.toggle_stop_resource) and stays here. At the bottom,
## "+ Add stop" (SetupAddStop) picks one more station and comes back here (Cancel too), and
## "Done ✓" (SetupDone) ends setup. Each stop's name has the town's flag and three small buttons:
## StopUp<i> / StopDown<i> (Main.move_stop) and StopRemove<i> (Main.remove_stop). Opening it
## pauses the game (Main.begin_setup); counts refresh live and include the town's shared stock.
## The Hud centres it and hides the train panel while setup runs (Main.setup_train).

const STATION_WIDTH := 190.0
const LABEL_WIDTH := 112.0
const PASS_COLOR := Color(0.6, 0.62, 0.66)
## For now: every STOP row lists every resource in both flows. false = only the
## route-relevant goods (pickup_goods / dropoff_goods).
const SHOW_ALL_GOODS := true

var main
var train: Train

var _rows: VBoxContainer
var _scroll: ScrollContainer
var _row_nodes := {}     # stop index -> PanelContainer
var _toggles := {}       # "<kind>_<stop>_<res>" -> CargoIconToggle
var _flows: Array = []   # every HFlowContainer (fit() sets their width)
var _key := ""
var _rebuild_queued := false
var _width := 900.0


## stops is accepted for compatibility and ignored: every stop is shown.
func _init(m, t: Train, _stops: Array = []) -> void:
	main = m
	train = t
	name = "RouteCargoDialog"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.96)
	sb.border_color = Color(UiKit.CARGO_COLOR, 0.9)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(12))
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(6))
	add_child(vb)
	vb.add_child(UiKit.title("Train #%d: what to carry" % t.number))
	var hint := UiKit.label("Click a good: green ↑ picks it up at that stop, orange ↓ drops it off there.", 14, UiKit.TEXT_2)
	vb.add_child(hint)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.name = "SetupRows"
	_rows.add_theme_constant_override("separation", UiKit.gap(4))
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", UiKit.gap(8))
	var add := UiKit.big_button("+ Add stop", UiKit.ADD_COLOR, func(): _add_stop.call_deferred())
	add.name = "SetupAddStop"
	add.tooltip_text = UiKit.tip("Add one more stop to this train: click a station on the map, then come back here.")
	bottom.add_child(add)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(spacer)
	var done := UiKit.big_button("Done ✓", UiKit.CARGO_COLOR, func(): finish.call_deferred())
	done.name = "SetupDone"
	done.tooltip_text = UiKit.tip("Finish setting up. You can change cargo later with each stop's Cargo button.")
	bottom.add_child(done)
	vb.add_child(bottom)
	_build()


# ---------------------------------------------------------------- what each row lists

## The goods row i shows for kind (Train.PICKUP / DROPOFF): every resource in index order
## while SHOW_ALL_GOODS, else pickup_goods / dropoff_goods. Pass-through stops list goods
## too: a passing train swaps cargo there without stopping.
static func row_goods(t: Train, i: int, kind: String) -> Array:
	if SHOW_ALL_GOODS:
		return range(GameData.res_count())
	return pickup_goods(t, i) if kind == Train.PICKUP else dropoff_goods(t, i)


## Goods stop i can pick up that matter on this route: its pick-up options (Train.
## pickup_options) that another stop's station makes, wants or stores, plus anything
## already ticked. Pass-through stops count too (they swap cargo without stopping).
static func pickup_goods(t: Train, i: int) -> Array:
	var others := _other_goods(t, i)
	var ticked: Array = t.stop_resources(i, Train.PICKUP)
	return t.pickup_options(i).filter(func(r): return others.has(r) or r in ticked)


## Goods the train can drop off at stop i: what it picks up elsewhere or carries (Train.
## dropoff_options), plus goods this stop's town wants that another stop makes or stores.
## Pass-through stops count too.
static func dropoff_goods(t: Train, i: int) -> Array:
	var out := {}
	for r in t.dropoff_options(i):
		out[r] = true
	var st: Station = t.stops[i]["station"]
	if st.town:
		var supply := {}
		for j in t.stops.size():
			var other: Station = t.stops[j]["station"]
			if other == st:
				continue
			if other.town:
				for r in other.town.production:
					supply[r] = true
			for lot in other.storage:
				supply[lot["res"]] = true
		for r in st.town.demand:
			if supply.has(r):
				out[r] = true
	var k := out.keys()
	k.sort()
	return k


## Units of r waiting at stop i's station for pick-up: its town's stock plus what the
## station stores.
static func pickup_count(t: Train, i: int, r: int) -> int:
	var st: Station = t.stops[i]["station"]
	var n := Cargo.total(st.storage, r)
	if st.town:
		n += int(st.town.stock.get(r, 0.0))
	return n


## Whether stop i's town wants r right now.
static func is_wanted(t: Train, i: int, r: int) -> bool:
	var st: Station = t.stops[i]["station"]
	return st.town != null and st.town.wanted(r) > 0


static func _other_goods(t: Train, i: int) -> Dictionary:
	var here: Station = t.stops[i]["station"]
	var out := {}
	for j in t.stops.size():
		if t.stops[j]["station"] != here:
			out.merge(Train.station_goods(t.stops[j]["station"]))
	return out


# ---------------------------------------------------------------- building

## Whether there is anything to set up (false only for a route with no stops; pass-through
## stops swap cargo too).
func has_steps() -> bool:
	return is_instance_valid(train) and not train.stops.is_empty()


func row_count() -> int:
	return _row_nodes.size()


## The row for stop i, or null.
func row(i: int) -> PanelContainer:
	return _row_nodes.get(i)


## The toggle for kind, stop and resource, or null.
func toggle(kind: String, i: int, r: int) -> CargoIconToggle:
	return _toggles.get("%s_%d_%d" % [kind, i, r])


func _layout_key() -> String:
	var parts := PackedStringArray()
	for i in train.stops.size():
		parts.append("%d:%d:%s:%s" % [train.stops[i]["station"].get_instance_id(), train.stops[i]["mode"],
			str(row_goods(train, i, Train.PICKUP)), str(row_goods(train, i, Train.DROPOFF))])
	return "|".join(parts)


func _build() -> void:
	UiKit.clear(_rows)
	_row_nodes.clear()
	_toggles.clear()
	_flows.clear()
	if not is_instance_valid(train):
		return
	_key = _layout_key()
	for i in train.stops.size():
		var r := _row(i)
		_rows.add_child(r)
		_row_nodes[i] = r
	_apply_width()
	refresh()


func _row(i: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "SetupRow%d" % i
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.05)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(4))
	card.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(10))
	card.add_child(hb)
	var stop: Dictionary = train.stops[i]
	var st: Station = stop["station"]
	var col: Color = UiKit.stop_color(i)
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 0)
	who.custom_minimum_size.x = STATION_WIDTH
	who.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# Stop letter, the town's flag and the station name.
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", UiKit.gap(6))
	var letter_l := UiKit.label(UiKit.stop_letter(i), 18, col)
	letter_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_row.add_child(letter_l)
	var name_box := UiKit.town_name(st.town, 18, col, st.display_name)
	name_box.name = "StationName%d" % i
	var name_l: Label = name_box.get_node("Name")
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_l.custom_minimum_size.x = STATION_WIDTH - 60.0
	title_row.add_child(name_box)
	title_row.custom_minimum_size.x = STATION_WIDTH
	who.add_child(title_row)
	if stop["mode"] == Train.StopMode.PASS:
		var pass_l := UiKit.label("passes through", 15, PASS_COLOR)
		pass_l.name = "PassLabel%d" % i
		pass_l.tooltip_text = UiKit.tip("The train swaps cargo here without stopping.")
		pass_l.mouse_filter = Control.MOUSE_FILTER_PASS
		who.add_child(pass_l)
		sb.bg_color = Color(1, 1, 1, 0.025)
	who.add_child(_stop_buttons(i))
	hb.add_child(who)
	hb.add_child(_section(i, Train.PICKUP, row_goods(train, i, Train.PICKUP)))
	hb.add_child(_section(i, Train.DROPOFF, row_goods(train, i, Train.DROPOFF)))
	return card


## Small buttons under a stop's name: move it earlier (StopUp<i>) or later (StopDown<i>) in
## the loop, or remove it (StopRemove<i>). The first can't go up and the last can't go down.
func _stop_buttons(i: int) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.name = "StopButtons%d" % i
	hb.add_theme_constant_override("separation", UiKit.gap(2))
	var last := train.stops.size() - 1
	var specs := [
		["StopUp%d" % i, "▲", "Move this stop earlier in the route.", i > 0, func(): _move_stop(i, -1)],
		["StopDown%d" % i, "▼", "Move this stop later in the route.", i < last, func(): _move_stop(i, 1)],
		["StopRemove%d" % i, "✕", "Remove this stop from the route.", true, func(): _remove_stop(i)],
	]
	for sp in specs:
		var b := UiKit.button(sp[1], sp[4], 40)
		b.name = sp[0]
		b.tooltip_text = UiKit.tip(sp[2])
		b.disabled = not sp[3]
		b.add_theme_font_size_override("font_size", UiKit.size(13))
		hb.add_child(b)
	return hb


## Stop buttons act through Main; the rebuild is deferred because the button being pressed
## lives in the row the change replaces.
func _move_stop(i: int, dir: int) -> void:
	if is_instance_valid(train) and i < train.stops.size():
		main.move_stop(train, i, dir)
		refresh.call_deferred()


## Asks first ("Remove stop X?"); Yes removes it through Main.
func _remove_stop(i: int) -> void:
	if not is_instance_valid(train) or i >= train.stops.size():
		return
	var st: Station = train.stops[i]["station"]
	var t := train
	main.hud.show_confirm("Remove stop %s (%s)?" % [UiKit.stop_letter(i), st.display_name], func():
		if is_instance_valid(t) and i < t.stops.size() and t.stops[i]["station"] == st:
			main.remove_stop(t, i)
			refresh.call_deferred(), "Remove")


## "↑ Pick up" / "↓ Drop off" label and its flow of icon toggles.
func _section(i: int, kind: String, goods: Array) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(4))
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := UiKit.kind_color(kind)
	var head := UiKit.label(("↑ Pick up" if kind == Train.PICKUP else "↓ Drop off"), 15, col)
	head.custom_minimum_size.x = LABEL_WIDTH
	head.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(head)
	var flow := HFlowContainer.new()
	flow.name = "%s_flow_%d" % [kind, i]
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", UiKit.gap(2))
	flow.add_theme_constant_override("v_separation", UiKit.gap(2))
	hb.add_child(flow)
	_flows.append(flow)
	if goods.is_empty():
		var none := UiKit.label("nothing yet" if kind == Train.DROPOFF else "nothing to load", 14, PASS_COLOR)
		none.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flow.add_child(none)
	for r in goods:
		var b := CargoIconToggle.new(r, kind, i, func(): _toggle(kind, i, r))
		flow.add_child(b)
		_toggles[b.name] = b
	return hb


func _toggle(kind: String, i: int, r: int) -> void:
	if not is_instance_valid(train) or i >= train.stops.size():
		return
	main.toggle_stop_resource(train, i, kind, r)
	refresh()


func _add_stop() -> void:
	if is_instance_valid(train):
		main.controller.begin_stop_pick(train, 1, true)


## Done: say how the route looks and close (setup ends, the train panel returns).
func finish() -> void:
	if not is_instance_valid(train):
		main.hud.close_cargo_setup()
		return
	if train.picks_up_nothing():
		main.hud.toast("Nothing is picked up yet: the train will run empty. Use the Cargo buttons to change that.", 4.0)
	else:
		main.hud.toast("Route ready! Train #%d is on its way." % train.number, 3.0)
	main.sfx.play("close")
	main.hud.close_cargo_setup()


# ---------------------------------------------------------------- layout and refresh

## Size to max_w × max_h (set by the Hud): the flows get a fixed width so their icons wrap,
## and the rows scroll when they don't fit.
func fit(max_w: float, max_h: float) -> void:
	_width = maxf(600.0, max_w)
	_apply_width()
	var rows_h := _rows.get_combined_minimum_size().y
	var chrome := get_combined_minimum_size().y - _scroll.custom_minimum_size.y
	_scroll.custom_minimum_size = Vector2(_width, maxf(80.0, minf(rows_h, max_h - chrome)))


func _apply_width() -> void:
	# Panel margins and the row's own margins/separations, then two equal flow columns.
	var inner := _width - UiKit.gap(12) * 2 - 16.0
	var flow_w := (inner - STATION_WIDTH - UiKit.gap(10) * 2 - UiKit.gap(4) * 2 - (LABEL_WIDTH + UiKit.gap(4)) * 2) * 0.5
	for f in _flows:
		if is_instance_valid(f):
			f.custom_minimum_size.x = maxf(120.0, flow_w)
	_rows.custom_minimum_size.x = inner


## Live update: toggle states and the count / "wanted" badges. Rebuilds (deferred) when
## the stops or the goods they list changed. False once the train is gone.
func refresh() -> bool:
	if not is_instance_valid(train):
		return false
	if _layout_key() != _key:
		if not _rebuild_queued:
			_rebuild_queued = true
			(func():
				_rebuild_queued = false
				if is_instance_valid(train):
					_build()
					main.hud.relayout_cargo_setup()).call_deferred()
		return true
	var roles := {}  # stop index -> Station.goods_roles
	for key in _toggles:
		var b: CargoIconToggle = _toggles[key]
		var i := int(key.get_slice("_", 1))
		if i >= train.stops.size():
			continue
		if not roles.has(i):
			roles[i] = train.stops[i]["station"].goods_roles(main, train)
		var role: Dictionary = roles[i][b.res]
		b.set_pressed_no_signal(b.res in train.stop_resources(i, b.kind))
		var notes := PackedStringArray()
		if role["imported"]:
			notes.append("(imported)")
		if role["exported"]:
			notes.append("(exported)")
		b.set_note(" ".join(notes))
		b.set_relevant(role["made"] or role["wanted"] or role["imported"] or role["exported"])
		if b.kind == Train.PICKUP:
			var n := pickup_count(train, i, b.res)
			var town: Town = train.stops[i]["station"].town
			var makes: bool = town != null and town.production.has(b.res)
			b.set_badge("%d (makes)" % n if makes else str(n))
			b.tooltip_text = UiKit.tip("%s: %d waiting here. Click to pick it up at this stop.%s" % [GameData.res_name(b.res), n,
				(" This town makes %s." % Town.per_year_text(town.production[b.res])) if makes else ""])
		else:
			var w := is_wanted(train, i, b.res)
			b.set_badge("(wanted)" if w else "")
			b.tooltip_text = UiKit.tip("%s%s. Click to drop it off at this stop." % [GameData.res_name(b.res),
				(": the town wants %d" % train.stops[i]["station"].town.wanted(b.res)) if w else ""])
	return true
