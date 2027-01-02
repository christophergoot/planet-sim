extends Control
## The family tree of the living species, drawn as a tree: time runs upward, and
## every species branches off its closest living ancestor at the moment it
## appeared, curving out to its own column. Dead species are left out (they have
## their own page, extinct_view.gd); a species whose ancestors are all dead
## stands alone.
##
## Layout: each species owns one column. A species' descendants sit on both
## sides of it (balanced by size), with the newest daughters closest to the
## parent and the oldest furthest out, so branches never cross. Line width
## grows with the number of descendants, so the trunk and the big limbs read
## thicker than the twigs. A species that dies out fades until the next refresh()
## drops it. Names are written along the branches where they fit, the most
## abundant first.
##
## Mouse wheel zooms across (around the pointer), dragging pans, hovering shows
## a species' details and clicking a branch selects it (species_clicked).
## Double-clicking a branch opens the species in the 2D view; the little
## pictures at the branch tips are shaded as 3D cells, and double-clicking one
## opens it big, to turn around with the mouse.

signal species_clicked(id: int, at: Vector2)
signal species_opened(id: int)          ## Double click on a branch: go and see it
signal picture_opened(id: int)          ## Double click on a picture: the big 3D view

const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")
const CreatureArt = preload("res://scripts/life/creature_art.gd")

const TEXT := Color(0.85, 0.88, 0.95)
const TEXT_DIM := Color(0.61, 0.63, 0.68)
const GRID := Color(1, 1, 1, 0.07)
const GROUND := Color(0.45, 0.36, 0.26, 0.9)
const MARGIN_L := 64.0                  ## Time axis labels
const MARGIN_R := 16.0
const MARGIN_T := 14.0
const MARGIN_B := 30.0                  ## Ground and "origin of life"
const EXTINCT_ALPHA := 0.25
const LABEL_FONT := 11
const MAX_LABELS := 80                  ## Names drawn per frame, at most
const ICON_R := 34.0                    ## Radius of the largest creature picture at a branch tip (see CreatureArt.PICTURE_SHARE)
const ICON_MIN_R := 7.0
const PORTRAIT_R := 60.0                ## Radius of the largest picture in the tooltip
const CLICK_SLOP := 4.0                 ## Pixels a press may move and still be a click

var selected := -1                      ## Highlighted species (e.g. being renamed)

var _b                                  ## Biosphere
var _col := PackedFloat32Array()        ## Species id -> column (centre), -1 if it is not in the tree
var _par := PackedInt32Array()          ## Species id -> closest living ancestor, -1 if none
var _size := PackedInt32Array()         ## Species id -> living species in its clade (itself included)
var _ncols := 1
var _roots := PackedInt32Array()
var _label_order := PackedInt32Array()  ## Label candidates, most important first
var _x0 := 0.0                          ## Oldest year shown (bottom)
var _x1 := 1.0                          ## Newest year shown (top: now)
var _zoom := 1.0                        ## Columns are stretched by this
var _scroll := 0.0                      ## First visible column (fractional)
var _hover := -1
var _press_pos := Vector2.ZERO
var _pressed := false
var _dragged := false
var _icons: Array = []                  ## [centre, radius, id] of the pictures drawn last frame
var _swallow := false                   ## The release after a double click is not a click


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	clip_contents = true


## Rebuilds the layout from the biosphere's species registry.
func refresh(biosphere) -> void:
	_b = biosphere
	var reg: SpeciesRegistry = _b.reg
	var n := reg.count
	_col.resize(n)
	_col.fill(-1.0)
	_par.resize(n)
	_size.resize(n)
	_roots.resize(0)
	# Children lists, oldest first (ids grow with time).
	var kids: Array[PackedInt32Array] = []
	kids.resize(n)
	for id in n:
		kids[id] = PackedInt32Array()
	for id in n:
		# Parents have smaller ids, so a dead parent's own closest is known by now.
		var p := reg.parent[id]
		if p >= 0 and not reg.is_alive(p):
			p = _par[p]
		_par[id] = p
		if not reg.is_alive(id):
			continue
		if p < 0:
			_roots.append(id)
		else:
			kids[p].append(id)
	# Clade sizes: daughters always have larger ids than their parent.
	_size.fill(1)
	for id in range(n - 1, -1, -1):
		var p := _par[id]
		if p >= 0 and reg.is_alive(id):
			_size[p] += _size[id]
	# Place clades: [left daughters' clades][self][right daughters' clades].
	var stack := PackedInt32Array()     # Pairs: species id, first column of its clade
	var start := 0
	for r in _roots:
		stack.append(r)
		stack.append(start)
		start += _size[r]
	_ncols = maxi(start, 1)
	while not stack.is_empty():
		var at := stack[stack.size() - 1]
		var id := stack[stack.size() - 2]
		stack.resize(stack.size() - 2)
		var c := kids[id]
		# Deal daughters to the lighter side, oldest first, so both sides grow
		# evenly; within a side the oldest ends up outermost.
		var left := PackedInt32Array()
		var right := PackedInt32Array()
		var lw := 0
		var rw := 0
		for k in c.size():
			if lw <= rw:
				left.append(c[k])
				lw += _size[c[k]]
			else:
				right.append(c[k])
				rw += _size[c[k]]
		var x := at
		for k in left.size():           # Oldest (outermost) first
			stack.append(left[k])
			stack.append(x)
			x += _size[left[k]]
		_col[id] = float(x) + 0.5
		x += 1
		for k in range(right.size() - 1, -1, -1):  # Newest (innermost) first
			stack.append(right[k])
			stack.append(x)
			x += _size[right[k]]
	# Names and pictures: by biomass.
	var alive := Array(reg.living)
	alive.sort_custom(func(a: int, b: int) -> bool: return reg.biomass[a] > reg.biomass[b])
	_label_order = PackedInt32Array(alive)
	_x0 = reg.origin_year[_roots[0]] if not _roots.is_empty() else 0.0   # The oldest: ids grow with time
	_x1 = maxf(_b.year, _x0 + 1.0)
	if not _in_tree(_hover):
		_hover = -1
	_clamp_scroll()
	queue_redraw()


func _in_tree(id: int) -> bool:
	return id >= 0 and id < _col.size() and _col[id] >= 0.0


func _plot() -> Rect2:
	return Rect2(MARGIN_L, MARGIN_T, size.x - MARGIN_L - MARGIN_R, size.y - MARGIN_T - MARGIN_B)


## Pixels per column.
func _col_w() -> float:
	return _plot().size.x / float(_ncols) * _zoom


func _col_x(col: float) -> float:
	return _plot().position.x + (col - _scroll) * _col_w()


func _time_y(year: float) -> float:
	var p := _plot()
	return p.end.y - p.size.y * (year - _x0) / (_x1 - _x0)


func _end_year(id: int) -> float:
	var e: float = _b.reg.extinct_year[id]
	return e if e >= 0.0 else _b.year


## Line width: thicker for bigger clades (the trunk is thickest), never much
## wider than a column so neighbouring twigs stay apart.
func _width(id: int) -> float:
	var w := 1.0 + 1.5 * log(float(_size[id])) / log(2.0)
	var room := maxf(_col_w() * 0.7, 1.0) * sqrt(float(_size[id]))
	return clampf(minf(w, room), 1.0, 12.0)


## How far (pixels) a branch rises while it curves out from its parent.
func _bend(id: int) -> float:
	var reg: SpeciesRegistry = _b.reg
	var dx := absf(_col_x(_col[id]) - _col_x(_col[_par[id]]))
	var life := _time_y(reg.origin_year[id]) - _time_y(_end_year(id))
	return clampf(minf(dx * 0.5, 36.0), 2.0, maxf(life, 2.0))


func _clamp_scroll() -> void:
	var visible_cols := float(_ncols) / _zoom
	_scroll = clampf(_scroll, 0.0, maxf(float(_ncols) - visible_cols, 0.0))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			var p := _plot()
			var at: float = _scroll + (event.position.x - p.position.x) / _col_w()
			_zoom = clampf(_zoom * (1.25 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 0.8),
					1.0, maxf(float(_ncols) / 4.0, 1.0))
			_scroll = at - (event.position.x - p.position.x) / _col_w()
			_clamp_scroll()
			queue_redraw()
			accept_event()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_pressed = true
			_dragged = false
			_press_pos = event.position
			if event.double_click:
				_swallow = true
				var pic := _icon_at(event.position)
				if pic >= 0:
					picture_opened.emit(pic)
				else:
					var sp := _pick(event.position)
					if sp >= 0:
						species_opened.emit(sp)
				accept_event()
	elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _pressed and not _dragged and not _swallow:
			var id := _pick(event.position)
			if id >= 0:
				species_clicked.emit(id, get_global_transform_with_canvas() * event.position)
				accept_event()
		_pressed = false
		_swallow = false
	elif event is InputEventMouseMotion:
		if _pressed:
			if not _dragged and event.position.distance_to(_press_pos) > CLICK_SLOP:
				_dragged = true
			if _dragged:
				_scroll -= event.relative.x / _col_w()
				_clamp_scroll()
		_hover = _pick(event.position)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if _hover >= 0 else Control.CURSOR_ARROW
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		_hover = -1
		_pressed = false
		queue_redraw()


## The species whose picture is under the pointer, or -1.
func _icon_at(pos: Vector2) -> int:
	for k in range(_icons.size() - 1, -1, -1):
		var ic: Array = _icons[k]
		if pos.distance_to(ic[0]) <= float(ic[1]):
			return int(ic[2])
	return -1


## Species under the pointer: the nearest column (within a few pixels) whose
## branch exists at the pointer's height (time).
func _pick(pos: Vector2) -> int:
	if _b == null or _col.is_empty():
		return -1
	var reg: SpeciesRegistry = _b.reg
	var p := _plot()
	var cw := _col_w()
	var t := _x0 + (_x1 - _x0) * (p.end.y - pos.y) / p.size.y
	var slack := 6.0 * (_x1 - _x0) / p.size.y      # Years per 6 px
	var center := _scroll + (pos.x - p.position.x) / cw
	var reach := maxf(8.0 / cw, 0.6)
	var best := -1
	var best_d := INF
	for id in _col.size():   # Species newer than the last refresh() have no column yet
		if _col[id] < 0.0:
			continue
		var d := absf(_col[id] - center)
		if d > reach or d >= best_d:
			continue
		if t < reg.origin_year[id] - slack or t > _end_year(id) + slack:
			continue
		best_d = d
		best = id
	return best


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.05, 0.08, 1.0))
	var font := get_theme_default_font()
	var p := _plot()
	if _b == null or _col.is_empty():
		draw_string(font, p.position + Vector2(8, 24), "No life yet: the tree grows from the origin of life.",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, TEXT_DIM)
		return
	if _roots.is_empty():
		draw_string(font, p.position + Vector2(8, 24), "Nothing is alive any more. See the dead creatures instead.",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, TEXT_DIM)
		return
	var reg: SpeciesRegistry = _b.reg
	# Time axis on the left: five ticks, now at the top.
	for k in 5:
		var year := _x0 + (_x1 - _x0) * k / 4.0
		var y := _time_y(year)
		draw_line(Vector2(p.position.x, y), Vector2(p.end.x, y), GRID, 1.0)
		var label := "now" if k == 4 else HistoryGraph.fmt_years(year)
		draw_string(font, Vector2(4, y + 4), label, HORIZONTAL_ALIGNMENT_RIGHT, MARGIN_L - 10, 11, TEXT_DIM)
	# Ground under the oldest species.
	var gy := _time_y(_x0) + 2.0
	var root_x := _col_x(_col[_roots[0]])
	if root_x >= p.position.x and root_x <= p.end.x:
		draw_line(Vector2(maxf(root_x - 40.0, p.position.x), gy), Vector2(minf(root_x + 40.0, p.end.x), gy), GROUND, 2.0)
		draw_string(font, Vector2(clampf(root_x - 80.0, 0.0, maxf(size.x - 160.0, 0.0)), gy + 16.0),
				"Origin of life" if reg.parent[_roots[0]] < 0 else "Oldest still alive", HORIZONTAL_ALIGNMENT_CENTER, 160, 11, TEXT_DIM)

	var cw := _col_w()
	var c_lo := _scroll - 2.0
	var c_hi := _scroll + p.size.x / cw + 2.0
	# Those that died since the last refresh() first (faded, underneath), then the living.
	for pass_living in [false, true]:
		for id in _col.size():   # Species newer than the last refresh() have no column yet
			if _col[id] < 0.0 or reg.is_alive(id) != pass_living:
				continue
			var par := _par[id]
			var cx := _col[id]
			var visible := cx >= c_lo and cx <= c_hi
			if par >= 0:
				var pc := _col[par]
				visible = visible or (pc >= c_lo and pc <= c_hi) or (pc < c_lo and cx > c_hi) or (cx < c_lo and pc > c_hi)
			if not visible:
				continue
			_draw_branch(id, reg.color(id, 1.0 if pass_living else EXTINCT_ALPHA), _width(id))
	# Highlights: selected and hovered species, outlined in white.
	for id in [selected, _hover]:
		if _in_tree(id):
			_draw_branch(id, Color.WHITE, _width(id) + 3.0)
			_draw_branch(id, reg.color(id), _width(id))
	_draw_icons()
	_draw_labels(font)
	if _hover >= 0:
		_tooltip(font, _hover)


## One species: the curve out of its closest living ancestor, then its line up to its end.
func _draw_branch(id: int, col: Color, width: float) -> void:
	var reg: SpeciesRegistry = _b.reg
	var x := _col_x(_col[id])
	var y0 := _time_y(reg.origin_year[id])
	var y1 := _time_y(_end_year(id))
	var par := _par[id]
	var rise := 0.0
	if par >= 0:
		rise = _bend(id)
		var px := _col_x(_col[par])
		# Quadratic curve: leaves the parent sideways, turns upward into the column.
		var pts := PackedVector2Array()
		var a := Vector2(px, y0)
		var ctrl := Vector2(x, y0)
		var b := Vector2(x, y0 - rise)
		for k in 9:
			var s := k / 8.0
			pts.append(a.lerp(ctrl, s).lerp(ctrl.lerp(b, s), s))
		draw_polyline(pts, col, maxf(width * 0.8, 1.0), true)
	draw_line(Vector2(x, y0 - rise), Vector2(x, minf(y1, y0 - rise - 1.0)), col, width)


## A small picture of each species at the tip of its branch, when columns are wide enough that they don't
## overlap: zoom in to see more. Highest biomass first so crowded
## pictures favour the abundant.
func _draw_icons() -> void:
	var reg: SpeciesRegistry = _b.reg
	var p := _plot()
	var cw := _col_w()
	_icons.clear()
	if cw < ICON_MIN_R * 2.0:
		return
	var taken: Array[Rect2] = []
	var ids := PackedInt32Array()
	var order := PackedInt32Array()
	for id in [selected, _hover]:
		if _in_tree(id):
			order.append(id)
	order.append_array(_label_order)
	# Every picture first gets a size that fits its column, cells smaller than bodies ...
	for id in order:
		var share := CreatureArt.picture_share(reg, id)
		var r := minf(ICON_R * share, maxf(cw * 0.5 * share, ICON_MIN_R))
		var x := _col_x(_col[id])
		if x < p.position.x - r or x > p.end.x + r:
			continue
		var box := _icon_box(id, r)
		if id != selected and id != _hover and _clashes(box, taken):
			continue
		taken.append(box)
		ids.append(id)
	# ... then grows to its full size where its neighbours leave room: the biggest
	# bodies first, then the oldest species, so that sizes don't jump as the biomass
	# changes or the pointer moves.
	var turns := range(ids.size())
	turns.sort_custom(func(a: int, b: int) -> bool:
		var sa := CreatureArt.picture_share(reg, ids[a])
		var sb := CreatureArt.picture_share(reg, ids[b])
		return sa > sb if sa != sb else ids[a] < ids[b])
	for k in turns:
		var full := ICON_R * CreatureArt.picture_share(reg, ids[k])
		var r := taken[k].size.x * 0.5
		while r < full:
			r = minf(r + 2.0, full)
			var box := _icon_box(ids[k], r)
			if _clashes(box, taken, k):
				break
			taken[k] = box
	for k in ids.size():
		var id := ids[k]
		var c := taken[k].get_center()
		var r := taken[k].size.x * 0.5
		var important: bool = id == selected or id == _hover
		var alive := reg.is_alive(id)
		draw_circle(c, r, Color(0.07, 0.09, 0.14, 0.85))
		draw_arc(c, r, 0.0, TAU, 32, Color(1, 1, 1, 0.9) if important else Color(reg.color(id, 1.0 if alive else 0.4)), 1.5, true)
		CreatureArt.draw(self, reg, id, c, r * 0.8, 1.0 if alive else 0.45)
		_shade_sphere(c, r, 1.0 if alive else 0.45)
		_icons.append([c, r, id])


## Where a picture of radius r goes: sitting on its branch's tip, inside the plot.
func _icon_box(id: int, r: float) -> Rect2:
	var y := maxf(_time_y(_end_year(id)) - r - 2.0, _plot().position.y + r)
	return Rect2(_col_x(_col[id]) - r, y - r, r * 2.0, r * 2.0)


static func _clashes(box: Rect2, taken: Array[Rect2], but := -1) -> bool:
	for k in taken.size():
		if k != but and taken[k].intersects(box):
			return true
	return false


## Makes a flat picture badge look like a lit glass ball: a darkened rim, a soft
## highlight up and to the left.
func _shade_sphere(c: Vector2, r: float, alpha: float) -> void:
	for k in 5:
		var f := 1.0 - 0.1 * k
		draw_arc(c, r * f - 1.0, 0.0, TAU, 24, Color(0, 0, 0, 0.07 * alpha), r * 0.2, true)
	var hl := c + Vector2(-0.35, -0.38) * r
	for k in 4:
		draw_circle(hl, r * (0.42 - 0.1 * k), Color(1, 1, 1, 0.07 * alpha))


## Names along the branches, reading upward and ending below the picture (or at the
## tip, if the branch is too short), wherever they don't overlap a name already drawn.
func _draw_labels(font: Font) -> void:
	var reg: SpeciesRegistry = _b.reg
	var p := _plot()
	var taken: Array[Rect2] = []
	var lh := font.get_height(LABEL_FONT)
	var drawn := 0
	var below := {}   # Species id -> bottom edge of its picture
	for ic in _icons:
		below[ic[2]] = ic[0].y + ic[1] + 3.0
	var order := PackedInt32Array()
	for id in [selected, _hover]:
		if _in_tree(id):
			order.append(id)
	order.append_array(_label_order)
	for id in order:
		if drawn >= MAX_LABELS:
			break
		if id >= reg.count:
			continue
		var x := _col_x(_col[id])
		if x < p.position.x or x > p.end.x:
			continue
		var text := reg.name_of(id)
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT).x
		var y_tip := _time_y(_end_year(id))
		var y_base := _time_y(reg.origin_year[id])
		if below.has(id) and below[id] + tw + 4.0 <= y_base:
			y_tip = maxf(y_tip, below[id])
		var lx := x + _width(id) * 0.5 + 2.0
		var r := Rect2(lx, y_tip, lh, tw + 4.0)
		var important: bool = id == selected or id == _hover
		if not important:
			# Only where the branch is long enough to carry the name.
			if r.end.y > y_base or r.end.x > p.end.x + 4.0:
				continue
			var clash := false
			for q in taken:
				if q.intersects(r.grow(1.0)):
					clash = true
					break
			if clash:
				continue
		taken.append(r)
		drawn += 1
		var alive := reg.is_alive(id)
		var col := TEXT if alive else Color(TEXT_DIM, 0.75)
		if important:
			col = Color.WHITE
		draw_rect(r, Color(0.04, 0.05, 0.08, 0.7 if not important else 0.9))
		# Rotated -90°: the string runs upward and ends at the tip.
		draw_set_transform(Vector2(lx, y_tip + tw + 2.0), -PI * 0.5)
		draw_string(font, Vector2(0, font.get_ascent(LABEL_FONT)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT, col)
		draw_set_transform(Vector2.ZERO)


## Word-wraps text to lines no wider than max_w pixels.
static func _wrap(font: Font, text: String, fs: int, max_w: float) -> PackedStringArray:
	var out := PackedStringArray()
	var line := ""
	for word in text.split(" "):
		var trial := word if line == "" else line + " " + word
		if line != "" and font.get_string_size(trial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w:
			out.append(line)
			line = word
		else:
			line = trial
	if line != "":
		out.append(line)
	return out


func _tooltip(font: Font, id: int) -> void:
	var reg: SpeciesRegistry = _b.reg
	var lines := PackedStringArray()
	var head := reg.name_of(id)
	if reg.parent[id] >= 0:
		head += " (from %s)" % reg.name_of(reg.parent[id])
	else:
		head += " (origin of life)"
	lines.append(head)
	var span := "Appeared %s" % HistoryGraph.fmt_years(reg.origin_year[id])
	if reg.extinct_year[id] >= 0.0:
		if reg.merged_into[id] >= 0:
			span += ", merged into %s at %s" % [reg.name_of(reg.merged_into[id]),
					HistoryGraph.fmt_years(reg.extinct_year[id])]
		else:
			span += ", extinct %s" % HistoryGraph.fmt_years(reg.extinct_year[id])
	else:
		span += ", alive: %.0f%% of biomass" % (100.0 * reg.biomass[id] / maxf(_b.total_biomass, 1.0e-9))
	lines.append(span)
	lines.append("Peak biomass %.2f · %d living descendant species" % [reg.peak_biomass[id], _size[id] - 1])
	var fs := 12
	var wrap_w := 360.0
	var news := PackedStringArray()   # Lines drawn highlighted
	for l in _wrap(font, SpeciesTraits.summary(reg, id), fs, wrap_w):
		lines.append(l)
	var inn := SpeciesTraits.innovation_line(reg, id)
	if inn != "":
		for l in _wrap(font, inn, fs, wrap_w):
			news.append(l)
			lines.append(l)
	lines.append("Click: details and rename · double-click: see it in 2D · double-click its picture: 3D")
	var pr := PORTRAIT_R * CreatureArt.picture_share(reg, id)
	var w := 0.0
	for l in lines:
		w = maxf(w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	w += 16.0
	w = maxf(w, pr * 2.0 + 24.0)
	var h := lines.size() * 16.0 + 10.0 + pr * 2.0 + 10.0
	var mouse := get_local_mouse_position()
	var bx := clampf(mouse.x + 16.0, 0.0, size.x - w)
	var by := clampf(mouse.y + 16.0, 0.0, size.y - h)
	if mouse.x + 16.0 + w > size.x:
		bx = clampf(mouse.x - 16.0 - w, 0.0, size.x - w)
	draw_rect(Rect2(bx, by, w, h), Color(0.12, 0.14, 0.2, 0.96))
	draw_rect(Rect2(bx, by, 4, h), reg.color(id))
	draw_circle(Vector2(bx + w * 0.5, by + 8.0 + pr), pr, Color(0.07, 0.09, 0.14, 1.0))
	CreatureArt.draw_cell(self, reg, id, Vector2(bx + w * 0.5, by + 8.0 + pr), pr * 0.85,
			1.0 if reg.is_alive(id) else 0.6)
	by += pr * 2.0 + 10.0
	for k in lines.size():
		var c := TEXT if k == 0 else TEXT_DIM
		if lines[k] in news:
			c = Color(0.7, 0.92, 0.72)
		if k == lines.size() - 1:
			c = Color(0.55, 0.78, 1.0)
		draw_string(font, Vector2(bx + 10, by + 18 + k * 16), lines[k], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
