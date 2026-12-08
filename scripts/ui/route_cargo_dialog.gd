class_name RouteCargoDialog
extends PanelContainer
## Opens after the player picks a train's new route stops (BuildController._pick_station):
## walks through those stops one at a time ("Step 1 of 2 · Stop A: Townville") with the
## stop's CargoList, then Next / Done. If a later stop now picks up goods an earlier one
## could drop off, it adds one more step back at that earlier stop. Back and Skip too.
## Pass-through stops are skipped. Doesn't pause the game; the Hud places it on the left
## (below the money panel) and caps its height above the toolbar.

var main
var train: Train

var _steps: Array = []      # stop indices, in order (may repeat an earlier stop at the end)
var _revisit := {}          # step number -> true for an added "come back to drop off" step
var _seen := {}             # stop -> its dropoff_options when last shown
var _step := 0
var _step_label: Label
var _stop_label: Label
var _hint: Label
var _scroll: ScrollContainer
var _list: CargoList
var _back: Button
var _next: Button


func _init(m, t: Train, stops: Array) -> void:
	main = m
	train = t
	for i in stops:
		if i < t.stops.size() and t.stops[i]["mode"] == Train.StopMode.STOP:
			_steps.append(i)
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
	_step_label = UiKit.label("", 14, UiKit.TEXT_2)
	vb.add_child(_step_label)
	_stop_label = UiKit.label("", 20)
	vb.add_child(_stop_label)
	_hint = UiKit.label("", 14, UiKit.TEXT_2)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size.x = TrainPanel.WIDTH - 40
	vb.add_child(_hint)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	var row := HBoxContainer.new()
	_back = UiKit.button("← Back", func(): go(_step - 1))
	_back.name = "SetupBack"
	row.add_child(_back)
	var skip := UiKit.button("Skip", func(): main.hud.close_cargo_setup())
	skip.name = "SetupSkip"
	skip.tooltip_text = UiKit.tip("Close this; you can still choose cargo later with each stop's Cargo button.")
	row.add_child(skip)
	_next = UiKit.big_button("Next →", UiKit.ADD_COLOR, func(): go(_step + 1))
	_next.name = "SetupNext"
	_next.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_next)
	vb.add_child(row)


## Whether there is anything to set up (false when every new stop passes through).
func has_steps() -> bool:
	return not _steps.is_empty()


## The stop index shown now.
func current_stop() -> int:
	return _steps[_step] if _step < _steps.size() else -1


func list() -> CargoList:
	return _list


func _ready() -> void:
	go(0)


## Show step n; past the last step it adds a drop-off revisit if needed, else closes.
func go(n: int) -> void:
	if _step < _steps.size():
		_seen[_steps[_step]] = train.dropoff_options(_steps[_step])
	if n >= _steps.size() and not _add_revisit():
		_finish()
		return
	_step = clampi(n, 0, _steps.size() - 1)
	var i: int = _steps[_step]
	var col: Color = TrainPanel.STOP_COLORS[i % TrainPanel.STOP_COLORS.size()]
	_step_label.text = "Step %d of %d" % [_step + 1, _steps.size()]
	_stop_label.text = "Stop %s: %s" % [TrainPanel._letter(i), train.stops[i]["station"].display_name]
	_stop_label.add_theme_color_override("font_color", col)
	_hint.text = ("Back at stop %s: the train now carries more. Choose what to drop off here (orange)." % TrainPanel._letter(i)) if _revisit.has(_step) \
		else "Choose what the train picks up here (green ↑) and drops off here (orange ↓)."
	UiKit.clear(_scroll)
	_list = CargoList.new(main, train, i)
	_list.name = "setup_list_%d" % i
	_scroll.add_child(_list)
	_back.disabled = _step == 0
	var last := _step == _steps.size() - 1
	_next.text = "Done ✓" if last else "Next: stop %s →" % TrainPanel._letter(_steps[_step + 1])
	main.sfx.play("select")
	main.hud.relayout_cargo_setup()


## After the last step: if an earlier stop can now drop off goods it couldn't when it
## was shown (a later stop picks them up), add one step back there. Once per stop.
func _add_revisit() -> bool:
	for s in range(_steps.size() - 1):
		var i: int = _steps[s]
		if i >= train.stops.size() or _revisit.values().has(i):
			continue
		var before: Array = _seen.get(i, [])
		var now := train.dropoff_options(i)
		if now.any(func(r): return r not in before):
			_steps.append(i)
			_revisit[_steps.size() - 1] = i
			return true
	return false


func _finish() -> void:
	if train.picks_up_nothing():
		main.hud.toast("Nothing is picked up yet: the train will run empty. Use the Cargo buttons to change that.", 4.0)
	else:
		main.hud.toast("Route ready! Train #%d is on its way." % train.number, 3.0)
	main.sfx.play("close")
	main.hud.close_cargo_setup()


## Height for the list so the dialog fits in max_h (set by the Hud).
func fit(max_h: float) -> void:
	if not _list:
		return
	var chrome := get_combined_minimum_size().y - _scroll.custom_minimum_size.y
	_scroll.custom_minimum_size = Vector2(_list.get_combined_minimum_size().x + 14,
		maxf(80.0, minf(_list.get_combined_minimum_size().y, max_h - chrome)))


func refresh() -> bool:
	if not is_instance_valid(train) or current_stop() < 0 or current_stop() >= train.stops.size():
		return false
	return _list.refresh() if _list else true
