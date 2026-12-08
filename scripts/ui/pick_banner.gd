class_name PickBanner
extends PanelContainer
## Stays at the top of the screen while a train's route stops are being picked
## (BuildController.pick_train): "Click a station for stop A", the train and how many
## are left, and a big red Cancel button (CancelPickBanner). Right-click and Esc don't
## cancel picking, so this button (or the train panel's Cancel adding) is the way out.

var main

var _title: Label
var _sub: Label


func _init(m) -> void:
	main = m
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.09, 0.03, 0.94)
	sb.border_color = Color(1, 0.88, 0.3)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(10))
	sb.content_margin_left = UiKit.gap(16)
	add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(16))
	add_child(hb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(0))
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = UiKit.label("", 22, Color(1, 0.92, 0.35))
	vb.add_child(_title)
	_sub = UiKit.label("", 15, UiKit.TEXT_2)
	vb.add_child(_sub)
	hb.add_child(vb)
	var cancel := UiKit.big_button("Cancel", UiKit.CANCEL_COLOR, func(): main.controller.cancel_pick())
	cancel.name = "CancelPickBanner"
	cancel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cancel.tooltip_text = UiKit.tip("Stop choosing stations for this train.")
	hb.add_child(cancel)
	visible = false


## Show or hide for the controller's current pick. Returns whether it is shown.
func refresh() -> bool:
	var c = main.controller
	var t: Train = c.pick_train
	visible = t != null and is_instance_valid(t)
	if not visible:
		return false
	var letter := TrainPanel._letter(t.stops.size())
	_title.text = "Click a station for stop %s" % letter
	var done: int = c.picks_total - c.picks_left
	_sub.text = "Train #%d · %d of %d · stations outlined in yellow" % [t.number, done + 1, c.picks_total] if c.picks_total > 1 \
		else "Train #%d · stations outlined in yellow" % t.number
	return true


func title_text() -> String:
	return _title.text if visible else ""
