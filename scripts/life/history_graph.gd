extends Control
## A small single-series line chart of a value over evolution time, with a
## hover crosshair and readout. One chart per measure (no dual axes).

const LINE := Color("#338ced")             ## Series colour (blue, dark-surface step)
const TEXT := Color(0.85, 0.88, 0.95)
const TEXT_DIM := Color(0.61, 0.63, 0.68)
const GRID := Color(1, 1, 1, 0.08)
const MARGIN_L := 40.0
const MARGIN_R := 8.0
const MARGIN_T := 28.0
const MARGIN_B := 18.0

var title := ""
var value_format := "%.0f"      ## Format for the hover readout and axis labels
var value_unit := ""
var _x := PackedFloat64Array()
var _y := PackedFloat64Array()
var _hover_x := -1.0


func _init() -> void:
	custom_minimum_size = Vector2(0, 128)
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_data(x: PackedFloat64Array, y: Array) -> void:
	_x = x
	_y = PackedFloat64Array(y)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_hover_x = event.position.x
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		_hover_x = -1.0
		queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	var fs := 12
	draw_string(font, Vector2(0, 13), title, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, TEXT_DIM)
	var plot := Rect2(MARGIN_L, MARGIN_T, size.x - MARGIN_L - MARGIN_R, size.y - MARGIN_T - MARGIN_B)
	if plot.size.x <= 10.0 or plot.size.y <= 10.0:
		return
	var n := mini(_x.size(), _y.size())
	var ymax := 0.0
	for i in n:
		ymax = maxf(ymax, _y[i])
	ymax = _nice_ceiling(ymax)
	# Recessive grid: baseline, middle and top, labelled on the left.
	for k in 3:
		var v := ymax * k / 2.0
		var py := plot.end.y - plot.size.y * k / 2.0
		draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), GRID, 1.0)
		var lbl := _fmt_axis(v)
		draw_string(font, Vector2(0, py + 4), lbl, HORIZONTAL_ALIGNMENT_RIGHT, MARGIN_L - 6, 10, TEXT_DIM)
	if n < 2:
		draw_string(font, plot.position + Vector2(4, plot.size.y * 0.5), "Not enough history yet",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, TEXT_DIM)
		return
	var x0 := _x[0]
	var x1 := maxf(_x[n - 1], x0 + 1.0)
	var pts := PackedVector2Array()
	pts.resize(n)
	for i in n:
		pts[i] = Vector2(plot.position.x + plot.size.x * (_x[i] - x0) / (x1 - x0),
				plot.end.y - plot.size.y * (_y[i] / ymax))
	draw_polyline(pts, LINE, 2.0, true)
	# Time axis: start and end.
	draw_string(font, Vector2(plot.position.x, size.y - 3), fmt_years(x0), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TEXT_DIM)
	draw_string(font, Vector2(plot.position.x, size.y - 3), fmt_years(x1), HORIZONTAL_ALIGNMENT_RIGHT, plot.size.x, 10, TEXT_DIM)
	# Hover: crosshair, marker and readout.
	if _hover_x >= plot.position.x and _hover_x <= plot.end.x:
		var tx := x0 + (x1 - x0) * (_hover_x - plot.position.x) / plot.size.x
		var best := 0
		for i in n:
			if absf(_x[i] - tx) < absf(_x[best] - tx):
				best = i
		var p := pts[best]
		draw_line(Vector2(p.x, plot.position.y), Vector2(p.x, plot.end.y), Color(1, 1, 1, 0.35), 1.0)
		draw_circle(p, 5.0, Color(0.05, 0.07, 0.11))
		draw_circle(p, 4.0, LINE)
		var txt := "%s: %s%s" % [fmt_years(_x[best]), value_format % _y[best], value_unit]
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 10.0
		var bx := clampf(p.x - w * 0.5, 0.0, size.x - w)
		draw_rect(Rect2(bx, 1, w, 17), Color(0.12, 0.14, 0.2, 0.95))
		draw_string(font, Vector2(bx + 5, 14), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, TEXT)


func _fmt_axis(v: float) -> String:
	if v >= 1000.0:
		return "%.0fk" % (v / 1000.0)
	if v == floorf(v):
		return "%d" % int(v)
	return "%.1f" % v


static func _nice_ceiling(v: float) -> float:
	if v <= 0.0:
		return 1.0
	var p := pow(10.0, floorf(log(v) / log(10.0)))
	for m in [1.0, 2.0, 5.0, 10.0]:
		if v <= m * p:
			return m * p
	return 10.0 * p


static func fmt_years(y: float) -> String:
	if y >= 1.0e9:
		return "%.2f Gyr" % (y / 1.0e9)
	if y >= 1.0e6:
		return "%.0f Myr" % (y / 1.0e6)
	if y >= 1.0e3:
		return "%.0f kyr" % (y / 1.0e3)
	return "%.0f yr" % y
