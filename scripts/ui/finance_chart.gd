class_name FinanceChart
extends Control
## Line + bar chart of money over time, one bucket per "finance_graph.sample_seconds".
## Income and expenses are lines; net (income - expenses) is a bar per bucket, above
## the zero line for a profit and below it for a loss. One y axis (dollars).
## Hovering shows a crosshair and the bucket's values.

# Categorical slots 1-3 of the dark palette, validated against the panel surface.
const INCOME := Color("#3987e5")
const EXPENSE := Color("#d95926")
const NET := Color("#199e70")
const TEXT := Color(1, 1, 1)
const TEXT_2 := Color("#c3c2b7")
const GRID := Color(1, 1, 1, 0.08)
const ZERO := Color(1, 1, 1, 0.35)
const MAX_BUCKETS := 60
const PAD_L := 108.0  # fits the money axis labels at UiKit.size(13), plus UiKit.PAD
const PAD_R := 128.0  # fits the "Expenses" end label, plus UiKit.PAD
const PAD_T := 16.0
const PAD_B := 46.0
## Inner padding of the hover box (left/right; top/bottom is half).
const TIP_PAD := 20.0

var buckets: Array = []   # [{start, income, expense}]
var bucket_seconds := 30.0
var year_seconds := 240.0
var hover_index := -1
## The last hover box drawn and its widest text line (tests check the padding).
var hover_box := Rect2()
var hover_text_width := 0.0


func _init() -> void:
	custom_minimum_size = Vector2(760, 330)
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_data(data: Array, sample_s: float, year_s: float) -> void:
	buckets = data.slice(maxi(0, data.size() - MAX_BUCKETS))
	bucket_seconds = sample_s
	year_seconds = year_s
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var i := _index_at(event.position.x)
		if i != hover_index:
			hover_index = i
			queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and hover_index != -1:
		hover_index = -1
		queue_redraw()


func _plot() -> Rect2:
	return Rect2(PAD_L, PAD_T, size.x - PAD_L - PAD_R, size.y - PAD_T - PAD_B)


func _index_at(x: float) -> int:
	if buckets.is_empty():
		return -1
	var p := _plot()
	if x < p.position.x:
		return -1
	# Hovering the end labels in the right margin shows the latest bucket.
	return clampi(int((x - p.position.x) / p.size.x * buckets.size()), 0, buckets.size() - 1)


func _range() -> Vector2:
	var lo := 0.0
	var hi := 100.0
	for b in buckets:
		var net: float = b["income"] - b["expense"]
		hi = maxf(hi, maxf(b["income"], maxf(b["expense"], net)))
		lo = minf(lo, minf(net, minf(b["expense"], 0.0)))
	var step := _nice_step((hi - lo) / 4.0)
	return Vector2(floorf(lo / step) * step, ceilf(hi / step) * step)


static func _nice_step(raw: float) -> float:
	var mag := pow(10.0, floorf(log(maxf(raw, 1.0)) / log(10.0)))
	for m in [1.0, 2.0, 2.5, 5.0, 10.0]:
		if raw <= m * mag:
			return m * mag
	return 10.0 * mag


func _y(v: float, p: Rect2, r: Vector2) -> float:
	return p.end.y - (v - r.x) / (r.y - r.x) * p.size.y


func _x(i: int, p: Rect2) -> float:
	return p.position.x + (i + 0.5) * p.size.x / maxf(buckets.size(), 1.0)


func _draw() -> void:
	var font := get_theme_default_font()
	var p := _plot()
	var r := _range()
	var step := (r.y - r.x) / 4.0
	# Grid and y labels
	for k in 5:
		var v := r.x + step * k
		var y := _y(v, p, r)
		draw_line(Vector2(p.position.x, y), Vector2(p.end.x, y), ZERO if is_zero_approx(v) else GRID, 1.0)
		draw_string(font, Vector2(4, y + 7), GameData.format_money(int(v)), HORIZONTAL_ALIGNMENT_RIGHT, PAD_L - 12, UiKit.size(13), TEXT_2)
	if buckets.is_empty():
		draw_string(font, p.get_center() - Vector2(130, 0), "No data yet - keep playing", HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(15), TEXT_2)
		return
	# Year ticks on the x axis
	for i in buckets.size():
		var t: float = buckets[i]["start"]
		if fmod(t, year_seconds) < 0.001:
			var x := p.position.x + i * p.size.x / buckets.size()
			draw_line(Vector2(x, p.end.y), Vector2(x, p.end.y + 5), TEXT_2, 1.0)
			draw_string(font, Vector2(x + 3, p.end.y + 30), "Year %d" % (int(t / year_seconds) + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(13), TEXT_2)
	# Net bars: 2px gaps between bars, rounded data end away from the zero line.
	var bw := p.size.x / buckets.size()
	var zero_y := _y(0.0, p, r)
	for i in buckets.size():
		var net: float = buckets[i]["income"] - buckets[i]["expense"]
		if is_zero_approx(net):
			continue
		var y := _y(net, p, r)
		var rect := Rect2(p.position.x + i * bw + 1.0, minf(y, zero_y), maxf(bw - 2.0, 1.0), absf(zero_y - y))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(NET, 0.75 if i != hover_index else 1.0)
		var rad := int(minf(4.0, bw * 0.3))
		if net > 0:
			sb.corner_radius_top_left = rad
			sb.corner_radius_top_right = rad
		else:
			sb.corner_radius_bottom_left = rad
			sb.corner_radius_bottom_right = rad
		draw_style_box(sb, rect)
	# Lines
	for series in [["income", INCOME], ["expense", EXPENSE]]:
		var pts := PackedVector2Array()
		for i in buckets.size():
			pts.append(Vector2(_x(i, p), _y(buckets[i][series[0]], p, r)))
		if pts.size() > 1:
			draw_polyline(pts, series[1], 2.0, true)
		else:
			draw_circle(pts[0], 4.0, series[1])
	# Direct labels at the line ends (neutral text, coloured key mark).
	var last: Dictionary = buckets[-1]
	var ends := [["Income", _y(last["income"], p, r), INCOME], ["Expenses", _y(last["expense"], p, r), EXPENSE]]
	if absf(ends[0][1] - ends[1][1]) < 22.0:
		ends[0][1] -= 11.0
		ends[1][1] += 11.0
	for e in ends:
		draw_line(Vector2(p.end.x + 6, e[1]), Vector2(p.end.x + 16, e[1]), e[2], 2.0)
		draw_string(font, Vector2(p.end.x + 24, e[1] + 7), e[0], HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(13), TEXT)
	_draw_hover(font, p, r)


func _draw_hover(font: Font, p: Rect2, r: Vector2) -> void:
	if hover_index < 0 or hover_index >= buckets.size():
		return
	var b: Dictionary = buckets[hover_index]
	var x := _x(hover_index, p)
	draw_line(Vector2(x, p.position.y), Vector2(x, p.end.y), Color(1, 1, 1, 0.4), 1.0)
	for s in [["income", INCOME], ["expense", EXPENSE]]:
		var y := _y(b[s[0]], p, r)
		draw_circle(Vector2(x, y), 6.0, Color("#141a24"))
		draw_circle(Vector2(x, y), 4.0, s[1])
	var t0: float = b["start"]
	var yr := int(t0 / year_seconds) + 1
	var in_year := fmod(t0, year_seconds)
	var net: int = b["income"] - b["expense"]
	var lines := [
		"Year %d  %d:%02d-%d:%02d" % [yr, int(in_year) / 60, int(in_year) % 60, int(in_year + bucket_seconds) / 60, int(in_year + bucket_seconds) % 60],
		"Income    " + GameData.format_money(b["income"]),
		"Expenses  " + GameData.format_money(b["expense"]),
		("Net profit " if net >= 0 else "Net loss   ") + GameData.format_money(absi(net)),
	]
	var line_h := UiKit.size(14) + 9.0
	var text_w := 0.0
	for l in lines:
		text_w = maxf(text_w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(14)).x)
	var w := text_w + TIP_PAD * 2.0
	var h := line_h * lines.size() + TIP_PAD
	var bx := x + 12.0 if x + 12.0 + w < size.x else x - 12.0 - w
	var box := Rect2(bx, p.position.y + 4, w, h)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.09, 0.95)
	sb.border_color = Color(1, 1, 1, 0.25)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	draw_style_box(sb, box)
	hover_box = box
	hover_text_width = text_w
	for i in lines.size():
		draw_string(font, box.position + Vector2(TIP_PAD, TIP_PAD * 0.5 + line_h * (i + 1) - 6.0), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(14), TEXT if i > 0 else TEXT_2)
