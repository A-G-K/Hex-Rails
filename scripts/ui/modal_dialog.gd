class_name ModalDialog
extends Control
## The one reusable dialog: a dim backdrop, a centred panel with a title, an optional message
## and/or custom content, and a row of big buttons. It runs while the tree is paused
## (PROCESS_MODE_ALWAYS) and, while open, pauses the game speed (Main.push_modal_pause /
## pop_modal_pause, nested openings are counted; the speed comes back when the last closes).
## YearDialog, WinDialog and the quota dialogs extend it; confirm questions are built by
## Hud.show_confirm.

const DEFAULT_WIDTH := 560.0

var main
var buttons: Dictionary = {}   # button name -> Button
var _pushed := false


## Build the dialog. buttons: Array of {name, text, color, callback (Callable), tooltip (optional)}.
## Callbacks close the dialog themselves. opts: title_color, title_size, subtitle, message_color,
## width.
func open(m, title: String, message: String, button_specs: Array, content: Control = null, opts := {}) -> void:
	main = m
	process_mode = Node.PROCESS_MODE_ALWAYS
	_fit()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var width: float = opts.get("width", DEFAULT_WIDTH)
	var p := UiKit.panel(0.97)
	p.custom_minimum_size.x = width
	center.add_child(p)
	var vb := VBoxContainer.new()
	vb.name = "ModalBox"
	vb.add_theme_constant_override("separation", UiKit.gap(8))
	p.add_child(vb)
	if title != "":
		var t := UiKit.label(title, int(opts.get("title_size", 32)), opts.get("title_color", UiKit.TEXT))
		t.name = "ModalTitle"
		t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(t)
	if opts.get("subtitle", "") != "":
		var sub := UiKit.label(opts["subtitle"], 16, Color(0.7, 0.75, 0.85))
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(sub)
	if content != null:
		vb.add_child(HSeparator.new())
		vb.add_child(content)
		vb.add_child(HSeparator.new())
	if message != "":
		var msg := UiKit.label(message, 20, opts.get("message_color", UiKit.TEXT))
		msg.name = "ModalMessage"
		msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		msg.custom_minimum_size.x = width - 60.0
		vb.add_child(msg)
	var row := HBoxContainer.new()
	row.name = "ModalButtons"
	row.add_theme_constant_override("separation", UiKit.gap(8))
	vb.add_child(row)
	for spec in button_specs:
		var b := UiKit.big_button(spec["text"], spec["color"], spec["callback"])
		b.name = spec["name"]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if spec.has("tooltip"):
			b.tooltip_text = UiKit.tip(spec["tooltip"])
		row.add_child(b)
		buttons[spec["name"]] = b
	if is_inside_tree() and not get_viewport().size_changed.is_connected(_fit):
		get_viewport().size_changed.connect(_fit)
	main.push_modal_pause()
	_pushed = true
	tree_exiting.connect(_release_pause)


## Fill the viewport (anchors and offsets, so the panel is centred even when added late).
func _fit() -> void:
	if not is_inside_tree():
		return  # _enter_tree fits it
	# The Hud layer is scaled (ui.scale): cover the screen in Hud units.
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = UiKit.ui_size(self)


func _enter_tree() -> void:
	_fit()
	if not get_viewport().size_changed.is_connected(_fit):
		get_viewport().size_changed.connect(_fit)


func _release_pause() -> void:
	if _pushed:
		_pushed = false
		if is_instance_valid(main):
			main.pop_modal_pause()
