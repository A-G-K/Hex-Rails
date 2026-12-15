class_name FinancePanel
extends PanelContainer
## Window with the finance chart, a legend, and this year's / all-time totals.

var economy: Economy
var chart: FinanceChart
var _summary: Label


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#141a24")
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(14))
	sb.border_color = Color(1, 1, 1, 0.15)
	sb.set_border_width_all(1)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(8))
	add_child(vb)
	var head := HBoxContainer.new()
	var t := UiKit.title("Finances")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var close := UiKit.button("Close", func(): visible = false)
	close.name = "CloseFinances"
	head.add_child(close)
	vb.add_child(head)
	var legend := HBoxContainer.new()
	legend.add_theme_constant_override("separation", UiKit.gap(18))
	legend.add_child(_key(FinanceChart.INCOME, "Income (profit from deliveries)", false))
	legend.add_child(_key(FinanceChart.EXPENSE, "Expenses (building, tax, upkeep)", false))
	legend.add_child(_key(FinanceChart.NET, "Net profit / loss", true))
	vb.add_child(legend)
	chart = FinanceChart.new()
	vb.add_child(chart)
	_summary = UiKit.label("", 14, UiKit.TEXT_2)
	vb.add_child(_summary)
	anchors_preset = Control.PRESET_CENTER
	center_on_screen.call_deferred()


func _key(col: Color, text: String, bar: bool) -> HBoxContainer:
	var hb := HBoxContainer.new()
	var sw := ColorRect.new()
	sw.color = col
	sw.custom_minimum_size = Vector2(14, 14) if bar else Vector2(18, 3)
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(sw)
	hb.add_child(UiKit.label(text, 14))
	return hb


## Centre on the screen (in Hud units); Hud calls it again when the screen or UI scale changes.
func center_on_screen() -> void:
	reset_size()
	var vp := UiKit.ui_size(self)
	position = (vp - size) * 0.5 + Vector2(0, -20)


func refresh() -> void:
	if economy == null:
		return
	chart.set_data(economy.history_with_current(), Config.num("finance_graph.sample_seconds"), economy.year_seconds())
	var s := economy.year_stats
	var tot := economy.totals
	_summary.text = "This year: income %s · construction %s · refunds %s     All time: income %s · spent %s · profit %s" % [
		GameData.format_money(s["income"]), GameData.format_money(s["construction"]), GameData.format_money(s["refunds"]),
		GameData.format_money(tot["income"]), GameData.format_money(tot["spent"]),
		GameData.format_money(tot["income"] - tot["spent"])]
