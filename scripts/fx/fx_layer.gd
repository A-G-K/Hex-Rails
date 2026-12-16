class_name FxLayer
extends Node2D
## Floating text bubbles in the world ("+$120", "Loaded 12 Grain", "Hillford grew!").


## `sub` is an optional smaller second line under `text`.
func bubble(where: Vector2, text: String, col: Color, size: int = 26, sub := "") -> void:
	var l: Control
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.1, 0.85 * col.a)  # a see-through colour makes a see-through bubble
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(UiKit.gap(6))
	sb.content_margin_left = UiKit.gap(12)
	sb.content_margin_right = UiKit.gap(12)
	sb.border_color = col
	sb.set_border_width_all(2)
	if sub == "":
		var lab := Label.new()
		lab.text = text
		lab.add_theme_font_size_override("font_size", UiKit.size(size))
		lab.add_theme_color_override("font_color", col)
		lab.add_theme_stylebox_override("normal", sb)
		l = lab
	else:
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", sb)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 0)
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(vb)
		for line in [[text, size, col], [sub, maxi(int(size * 0.4), 9), col.lerp(Color.WHITE, 0.4)]]:
			var lab := Label.new()
			lab.text = line[0]
			lab.add_theme_font_size_override("font_size", UiKit.size(line[1]))
			lab.add_theme_color_override("font_color", line[2])
			lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vb.add_child(lab)
		l = panel
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	l.reset_size()
	l.position = where + Vector2(-l.size.x * 0.5, -70)
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", l.position.y - 90, 1.8).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(l, "modulate:a", 0.0, 0.6).set_delay(1.2)
	tw.chain().tween_callback(l.queue_free)
