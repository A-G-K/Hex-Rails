class_name FxLayer
extends Node2D
## Floating text bubbles in the world ("+$120", "Loaded 12 Grain", "Hillford grew!").


func bubble(where: Vector2, text: String, col: Color, size: int = 26) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UiKit.size(size))
	l.add_theme_color_override("font_color", col)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.1, 0.85)
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(UiKit.gap(6))
	sb.content_margin_left = UiKit.gap(12)
	sb.content_margin_right = UiKit.gap(12)
	sb.border_color = col
	sb.set_border_width_all(2)
	l.add_theme_stylebox_override("normal", sb)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	l.reset_size()
	l.position = where + Vector2(-l.size.x * 0.5, -70)
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", l.position.y - 90, 1.8).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(l, "modulate:a", 0.0, 0.6).set_delay(1.2)
	tw.chain().tween_callback(l.queue_free)
