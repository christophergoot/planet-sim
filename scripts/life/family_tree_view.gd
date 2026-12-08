extends Control
## The family tree of life: every species that ever lived, branching over time.
##
## x = time (from the first origin of life to now), y = one row per species,
## ordered depth-first so every lineage (clade) is a contiguous band. Each
## species is a horizontal line from its origin to its extinction (or now), joined
## to its parent by a short vertical connector. Living species are drawn in
## their colour; extinct ones faded; species that ended by merging (species
## cap) end in a dotted link to the species they joined.
##
## Mouse wheel zooms the rows (around the pointer), dragging pans, hovering
## shows a species' details.

const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")

const TEXT := Color(0.85, 0.88, 0.95)
const TEXT_DIM := Color(0.61, 0.63, 0.68)
const GRID := Color(1, 1, 1, 0.08)
const MARGIN_L := 16.0
const MARGIN_R := 16.0
const MARGIN_T := 8.0
const MARGIN_B := 24.0
const EXTINCT_ALPHA := 0.22

var _b                                  ## Biosphere
var _row := PackedInt32Array()          ## Species id -> row
var _order := PackedInt32Array()        ## Row -> species id
var _x0 := 0.0
var _x1 := 1.0
var _zoom := 1.0                        ## Rows are stretched by this
var _scroll := 0.0                      ## First visible row (fractional)
var _hover := -1
var _dragging := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


## Rebuilds the layout from the biosphere's species registry.
func refresh(biosphere) -> void:
	_b = biosphere
	var reg: SpeciesRegistry = _b.reg
	var n := reg.count
	_row.resize(n)
	_order.resize(0)
	# Children lists, oldest first (ids grow with time).
	var kids: Array[PackedInt32Array] = []
	kids.resize(n)
	for id in n:
		kids[id] = PackedInt32Array()
	var roots := PackedInt32Array()
	for id in n:
		var p := reg.parent[id]
		if p < 0:
			roots.append(id)
		else:
			kids[p].append(id)
	# Depth-first, iterative: each clade gets a contiguous band of rows.
	var stack := PackedInt32Array()
	for k in range(roots.size() - 1, -1, -1):
		stack.append(roots[k])
	while not stack.is_empty():
		var id := stack[stack.size() - 1]
		stack.remove_at(stack.size() - 1)
		_row[id] = _order.size()
		_order.append(id)
		var c := kids[id]
		for k in range(c.size() - 1, -1, -1):
			stack.append(c[k])
	_x0 = reg.origin_year[0] if n > 0 else 0.0
	_x1 = maxf(_b.year, _x0 + 1.0)
	_clamp_scroll()
	queue_redraw()


func _plot() -> Rect2:
	return Rect2(MARGIN_L, MARGIN_T, size.x - MARGIN_L - MARGIN_R, size.y - MARGIN_T - MARGIN_B)


## Pixels per row.
func _row_h() -> float:
	return _plot().size.y / maxf(float(maxi(_order.size(), 1)), 1.0) * _zoom


func _row_y(row: float) -> float:
	var p := _plot()
	return p.position.y + (row - _scroll + 0.5) * _row_h()


func _time_x(year: float) -> float:
	var p := _plot()
	return p.position.x + p.size.x * (year - _x0) / (_x1 - _x0)


func _clamp_scroll() -> void:
	var visible_rows := float(_order.size()) / _zoom
	_scroll = clampf(_scroll, 0.0, maxf(float(_order.size()) - visible_rows, 0.0))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			var p := _plot()
			var at: float = _scroll + (event.position.y - p.position.y) / _row_h()
			_zoom = clampf(_zoom * (1.25 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 0.8),
					1.0, maxf(float(_order.size()) / 4.0, 1.0))
			_scroll = at - (event.position.y - p.position.y) / _row_h()
			_clamp_scroll()
			queue_redraw()
			accept_event()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = true
	elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = false
	elif event is InputEventMouseMotion:
		if _dragging:
			_scroll -= event.relative.y / _row_h()
			_clamp_scroll()
		_hover = _pick(event.position)
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		_hover = -1
		_dragging = false
		queue_redraw()


## Species under the pointer: nearest row (within a few pixels) that was
## alive at the pointer's time.
func _pick(pos: Vector2) -> int:
	if _b == null or _order.is_empty():
		return -1
	var reg: SpeciesRegistry = _b.reg
	var p := _plot()
	var t := _x0 + (_x1 - _x0) * (pos.x - p.position.x) / p.size.x
	var rh := _row_h()
	var center := _scroll + (pos.y - p.position.y) / rh - 0.5
	var reach := maxi(int(6.0 / rh), 1)
	var best := -1
	var best_d := INF
	for r in range(maxi(int(center) - reach, 0), mini(int(center) + reach + 2, _order.size())):
		var id := _order[r]
		var end: float = reg.extinct_year[id] if reg.extinct_year[id] >= 0.0 else _b.year
		if t < reg.origin_year[id] or t > end:
			continue
		var d := absf(float(r) - center)
		if d < best_d:
			best_d = d
			best = id
	if best >= 0 and best_d * rh > 8.0:
		return -1
	return best


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.05, 0.08, 1.0))
	var font := get_theme_default_font()
	var p := _plot()
	if _b == null or _order.is_empty():
		draw_string(font, p.position + Vector2(8, 24), "No life yet: the tree starts with the origin of life.",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, TEXT_DIM)
		return
	var reg: SpeciesRegistry = _b.reg
	# Time grid: five ticks.
	for k in 5:
		var year := _x0 + (_x1 - _x0) * k / 4.0
		var x := _time_x(year)
		draw_line(Vector2(x, p.position.y), Vector2(x, p.end.y), GRID, 1.0)
		var align := HORIZONTAL_ALIGNMENT_CENTER
		var lx := x - 50.0
		if k == 0:
			align = HORIZONTAL_ALIGNMENT_LEFT
			lx = x
		elif k == 4:
			align = HORIZONTAL_ALIGNMENT_RIGHT
			lx = x - 100.0
		draw_string(font, Vector2(lx, size.y - 6), HistoryGraph.fmt_years(year), align, 100, 11, TEXT_DIM)
	var rh := _row_h()
	var width := clampf(rh * 0.6, 1.0, 3.0)
	var first := maxi(int(_scroll) - 1, 0)
	var last := mini(int(_scroll + p.size.y / rh) + 2, _order.size())
	# Extinct first (faded, underneath), then living on top.
	for pass_living in [false, true]:
		for r in range(first, last):
			var id := _order[r]
			var alive := reg.extinct_year[id] < 0.0
			if alive != pass_living:
				continue
			var y := _row_y(r)
			var xa := _time_x(reg.origin_year[id])
			var xb := _time_x(reg.extinct_year[id] if not alive else _b.year)
			var col := reg.color(id, 1.0 if alive else EXTINCT_ALPHA)
			draw_line(Vector2(xa, y), Vector2(maxf(xb, xa + 1.0), y), col, width)
			var par := reg.parent[id]
			if par >= 0:
				var link := col
				link.a *= 0.45
				draw_line(Vector2(xa, _row_y(_row[par])), Vector2(xa, y), link, 1.0)
			var into := reg.merged_into[id]
			if into >= 0:
				draw_dashed_line(Vector2(xb, y), Vector2(xb, _row_y(_row[into])), col, 1.0, 3.0)
	# Hover: highlight and details.
	if _hover >= 0:
		var id := _hover
		var y := _row_y(_row[id])
		var alive := reg.extinct_year[id] < 0.0
		var xb := _time_x(reg.extinct_year[id] if not alive else _b.year)
		draw_line(Vector2(_time_x(reg.origin_year[id]), y), Vector2(xb, y), Color.WHITE, width + 2.0)
		draw_line(Vector2(_time_x(reg.origin_year[id]), y), Vector2(xb, y), reg.color(id), width)
		_tooltip(font, id, y)


func _tooltip(font: Font, id: int, y: float) -> void:
	var reg: SpeciesRegistry = _b.reg
	var lines := PackedStringArray()
	var head := SpeciesRegistry.name_of(id)
	if reg.parent[id] >= 0:
		head += " (from %s)" % SpeciesRegistry.name_of(reg.parent[id])
	else:
		head += " (origin of life)"
	lines.append(head)
	var span := "Appeared %s" % HistoryGraph.fmt_years(reg.origin_year[id])
	if reg.extinct_year[id] >= 0.0:
		if reg.merged_into[id] >= 0:
			span += ", merged into %s at %s" % [SpeciesRegistry.name_of(reg.merged_into[id]),
					HistoryGraph.fmt_years(reg.extinct_year[id])]
		else:
			span += ", extinct %s" % HistoryGraph.fmt_years(reg.extinct_year[id])
	else:
		span += ", alive: %.0f%% of biomass" % (100.0 * reg.biomass[id] / maxf(_b.total_biomass, 1.0e-9))
	lines.append(span)
	lines.append("Peak biomass %.2f" % reg.peak_biomass[id])
	lines.append(Genome.describe(reg.mean_genome, id * Genome.SIZE))
	var fs := 12
	var w := 0.0
	for l in lines:
		w = maxf(w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	w += 16.0
	var h := lines.size() * 16.0 + 10.0
	var mouse := get_local_mouse_position()
	var bx := clampf(mouse.x + 14.0, 0.0, size.x - w)
	var by := clampf(y + 10.0, 0.0, size.y - h)
	draw_rect(Rect2(bx, by, w, h), Color(0.12, 0.14, 0.2, 0.96))
	draw_rect(Rect2(bx, by, 4, h), reg.color(id))
	for k in lines.size():
		draw_string(font, Vector2(bx + 10, by + 18 + k * 16), lines[k], HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				TEXT if k == 0 else TEXT_DIM)
