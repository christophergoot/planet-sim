extends CanvasLayer
## 2D views of the planet (F cycles globe -> side view -> world map -> globe,
## see main.gd).
##
## Side view: a slice through the planet along one line of latitude, drawn as
## a strip (longitude across, height up): sea floor, land, sea level and the
## life on each cell (the dominant species' colour, the band's height showing
## its biomass).
##
## World map: every cell drawn as its own polygon (the cells are the Voronoi
## regions of the life grid's vertices), coloured by terrain and life.
##
## Zoomed in far enough, a map cell turns into a pixel-art picture of itself:
## terrain pixels with the cell's creatures as individual coloured pixels (the
## more biomass, the more of them; each species' share follows its biomass).
##
## Both zoom with the mouse wheel and pan by dragging, down to single cells.

const ControlPanel = preload("res://scripts/control_panel.gd")
const LifePanel = preload("res://scripts/life/life_panel.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")

enum Mode { SIDE, MAP }
const MAX_ZOOM := 120.0
const PIXEL_CELL_PX := 110.0  ## Cells wider than this on screen are drawn in pixels
const GRID := 24              ## Pixels across a cell
const OUTLINE_ZOOM := 2.0  ## Cell outlines appear from this zoom
const COLUMNS := 360
const LAT_STEP := 5.0
const REFRESH_S := 0.5
const MAP_REFRESH_S := 1.0  ## Repainting every cell is slower
const SKY := Color("#10182b")
const SEA := Color(0.10, 0.32, 0.55, 0.85)
const ROCK := Color("#6b5a48")
const ROCK_DARK := Color("#4a3e32")
const SNOW := Color("#e8eef2")
const TOP := 90.0       ## Space above the plot for the title
const BOTTOM := 70.0    ## Space below it for labels and the readout

var lat_deg := 0.0
var mode := Mode.SIDE
var left_panel: CanvasLayer           ## Set by main.gd: its width is the left margin

var _canvas: Control                  ## The view itself (redrawn when something changes)
var _hover_clip: Control
var _hover_cell := -1
var _hover: Control                   ## Pointer readout on top (redrawn every frame)
var _biosphere
var _zoom := 1.0
var _centre := Vector2(0.5, 0.5)      ## Visible centre, 0..1 across the map / longitude
var _panning := false
var _margin_left := 0.0
var _tiles := PackedInt32Array()      ## Tile under each side-view column
var _dominant := PackedInt32Array()
var _biomass := PackedFloat32Array()
var _tile_color := PackedColorArray() ## Map colour of each cell (terrain + life)
var _terrain_color := PackedColorArray() ## Terrain only (the backdrop of the pixel view)
var _limbs_only := false
var _timer := 0.0
var _cell_poly: Array[PackedVector2Array] = []  ## Cell outlines, in map (u, v) coordinates
var _cell_box := PackedFloat32Array() ## umin, vmin, umax, vmax per cell
var _cell_mask := {}                  ## cell -> PackedByteArray (GRID x GRID, 1 = inside the cell)


func _init() -> void:
	layer = 0
	visible = false
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_view)
	_canvas.gui_input.connect(_on_gui_input)
	_canvas.resized.connect(_canvas.queue_redraw)
	add_child(_canvas)
	_hover = Control.new()
	_hover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hover.draw.connect(_draw_hover)
	add_child(_hover)
	_hover_clip = Control.new()  # Clips the highlighted cell to the map frame
	_hover_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_clip.clip_contents = true
	_hover_clip.draw.connect(_draw_hover_cell)
	add_child(_hover_clip)


func open(biosphere, limbs_only: bool, new_mode := Mode.SIDE) -> void:
	_biosphere = biosphere
	if new_mode != mode:
		_zoom = 1.0
		_centre = Vector2(0.5, 0.5)
	mode = new_mode
	if _cell_poly.is_empty():
		_build_cells()
	_limbs_only = limbs_only
	_panning = false
	visible = true
	_rebuild_tiles()
	_refresh()


func close() -> void:
	_hover_cell = -1
	visible = false
	_biosphere = null
	_panning = false


func set_limbs_only(v: bool) -> void:
	if v != _limbs_only:
		_limbs_only = v
		_timer = 0.0


func move_slice(delta_deg: float) -> void:
	lat_deg = clampf(lat_deg + delta_deg, -90.0, 90.0)
	_rebuild_tiles()
	_canvas.queue_redraw()


func _process(delta: float) -> void:
	if not visible or _biosphere == null:
		return
	var left := _left_margin()
	if not is_equal_approx(left, _margin_left):
		_canvas.queue_redraw()
	_timer -= delta
	if _timer <= 0.0:
		_refresh()
	_hover.queue_redraw()


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var r := _view_rect()
		if event.button_index == MOUSE_BUTTON_LEFT:
			_panning = event.pressed
		elif event.pressed and r.has_point(event.position) and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var f := 1.25 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 0.8
			# Zoom about the pointer: the point under it stays put.
			var before := _uv_at(event.position, r)
			_zoom = clampf(_zoom * f, 1.0, MAX_ZOOM)
			var after := _uv_at(event.position, r)
			_centre += before - after
			_clamp_centre()
			_canvas.queue_redraw()
	elif event is InputEventMouseMotion and _panning:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_panning = false
			return
		var r := _view_rect()
		_centre -= Vector2(event.relative.x / r.size.x, event.relative.y / r.size.y) / _zoom
		_clamp_centre()
		_canvas.queue_redraw()


func _clamp_centre() -> void:
	var h := 0.5 / _zoom
	_centre.x = clampf(_centre.x, h, 1.0 - h)
	_centre.y = clampf(_centre.y, h, 1.0 - h) if mode == Mode.MAP else 0.5


# --- Layout -------------------------------------------------------------------

func _left_margin() -> float:
	var w := ControlPanel.PANEL_WIDTH
	if left_panel != null:
		for c in left_panel.get_children():
			if c is Control and c.visible and not c.is_queued_for_deletion():
				w = maxf(w, (c as Control).size.x)
	return w + 24.0


func _plot_rect() -> Rect2:
	var s := _canvas.size
	_margin_left = _left_margin()
	var right := LifePanel.PANEL_WIDTH + 24.0
	return Rect2(_margin_left, TOP, maxf(s.x - _margin_left - right, 100.0), maxf(s.y - TOP - BOTTOM, 100.0))


## The rectangle the map (or side-view plot) occupies.
func _view_rect() -> Rect2:
	var r := _plot_rect()
	if mode == Mode.MAP:
		var w := minf(r.size.x, r.size.y * 2.0)
		return Rect2(r.position.x + (r.size.x - w) * 0.5, r.position.y + (r.size.y - w * 0.5) * 0.5, w, w * 0.5)
	return r


## Map / longitude coordinates (0..1) under a screen point.
func _uv_at(p: Vector2, r: Rect2) -> Vector2:
	var f := Vector2((p.x - r.position.x) / r.size.x, (p.y - r.position.y) / r.size.y)
	return _centre + (f - Vector2(0.5, 0.5)) / _zoom


func _screen_of(uv: Vector2, r: Rect2) -> Vector2:
	return r.position + (uv - _centre + Vector2(0.5, 0.5) / _zoom) * _zoom * r.size


## Unit vector for map coordinates.
static func _dir_of(uv: Vector2) -> Vector3:
	var lat := (0.5 - clampf(uv.y, 0.0, 1.0)) * PI
	var lon := (uv.x - 0.5) * TAU
	return Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))


static func _uv_of(d: Vector3) -> Vector2:
	return Vector2(atan2(d.z, d.x) / TAU + 0.5, 0.5 - asin(clampf(d.y, -1.0, 1.0)) / PI)


# --- Data ---------------------------------------------------------------------

func _rebuild_tiles() -> void:
	if _biosphere == null:
		return
	var grid = _biosphere.grid
	var lat := deg_to_rad(lat_deg)
	_tiles.resize(COLUMNS)
	var prev := -1
	for x in COLUMNS:
		var lon := ((float(x) + 0.5) / COLUMNS - 0.5) * TAU
		prev = grid.nearest(Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)), prev)
		_tiles[x] = prev


func _refresh() -> void:
	_timer = MAP_REFRESH_S if mode == Mode.MAP else REFRESH_S
	if _biosphere == null:
		return
	_dominant = _biosphere.tile_dominant(_limbs_only)
	_biomass = _biosphere.tile_biomass(_limbs_only)
	if mode == Mode.MAP:
		_paint_cells()
	_canvas.queue_redraw()


func _paint_cells() -> void:
	var env = _biosphere.env
	_tile_color.resize(env.count)
	_terrain_color.resize(env.count)
	for t in env.count:
		var e: float = env.elev_km[t]
		var c: Color
		if e < 0.0:
			c = Color("#1c4f86").lerp(Color("#07162e"), clampf(-e / 6.0, 0.0, 1.0))
		else:
			c = Color("#5f8a4a").lerp(Color("#8a7458"), clampf(e / 2.5, 0.0, 1.0)).lerp(SNOW, clampf((e - 3.0) / 3.0, 0.0, 1.0))
		if env.ice[t] > 0.3:
			c = c.lerp(SNOW, 0.85)
		_terrain_color[t] = c
		if t < _dominant.size() and _dominant[t] >= 0:
			c = c.lerp(_biosphere.reg.color(_dominant[t]), clampf(0.6 + _biomass[t], 0.6, 0.95))
		_tile_color[t] = c


## Builds each cell's outline: the cell around a grid vertex is bounded by the
## centres of the triangles that meet there.
func _build_cells() -> void:
	var ico := PlanetGenerator.icosphere(_biosphere.grid.SUBDIV)
	var verts: PackedVector3Array = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]
	var centres := PackedVector3Array()
	var around: Array[PackedInt32Array] = []
	around.resize(verts.size())
	for i in verts.size():
		around[i] = PackedInt32Array()
	for i in range(0, tris.size(), 3):
		centres.append((verts[tris[i]] + verts[tris[i + 1]] + verts[tris[i + 2]]).normalized())
		for e in 3:
			around[tris[i + e]].append(i / 3)
	_cell_poly.clear()
	_cell_box.resize(verts.size() * 4)
	for t in verts.size():
		var n := verts[t]
		var e1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
		var e2 := n.cross(e1)
		var ring := []
		for k in around[t]:
			ring.append([atan2(centres[k].dot(e2), centres[k].dot(e1)), centres[k]])
		ring.sort_custom(func(a, b) -> bool: return a[0] < b[0])
		var uvs := PackedVector2Array()
		for item in ring:
			uvs.append(_uv_of(item[1]))
		var u0 := _uv_of(n).x
		var pts := PackedVector2Array()
		var span_u := 0.0
		var lo_u := 9.0
		var hi_u := -9.0
		for p in uvs:
			var u := p.x
			while u - u0 > 0.5:
				u -= 1.0
			while u - u0 < -0.5:
				u += 1.0
			lo_u = minf(lo_u, u)
			hi_u = maxf(hi_u, u)
			pts.append(Vector2(u, p.y))
		span_u = hi_u - lo_u
		if absf(n.y) > 0.99 and span_u > 0.5 or absf(n.y) > 0.9999:
			# A pole: the cell wraps all the way round, so close it along the map edge.
			var sorted := Array(uvs)
			sorted.sort_custom(func(a, b) -> bool: return a.x < b.x)
			var pv := 0.0 if n.y > 0.0 else 1.0
			# Where the ring crosses the map's side edges (the edge from the last
			# point round to the first one runs across the seam).
			var first: Vector2 = sorted[0]
			var last: Vector2 = sorted[sorted.size() - 1]
			var f := (1.0 - last.x) / (first.x + 1.0 - last.x)
			var v_edge := last.y + (first.y - last.y) * f
			pts = PackedVector2Array([Vector2(0.0, pv), Vector2(0.0, v_edge)])
			for p in sorted:
				pts.append(p)
			pts.append(Vector2(1.0, v_edge))
			pts.append(Vector2(1.0, pv))
		_cell_poly.append(pts)
		var mn := Vector2(9.0, 9.0)
		var mx := Vector2(-9.0, -9.0)
		for p in pts:
			mn = mn.min(p)
			mx = mx.max(p)
		_cell_box[t * 4] = mn.x
		_cell_box[t * 4 + 1] = mn.y
		_cell_box[t * 4 + 2] = mx.x
		_cell_box[t * 4 + 3] = mx.y


# --- Drawing ------------------------------------------------------------------

func _draw_view() -> void:
	_canvas.draw_rect(Rect2(Vector2.ZERO, _canvas.size), SKY)
	if _biosphere == null:
		return
	if mode == Mode.MAP:
		_draw_map()
	else:
		_draw_side()


func _screen_poly(t: int, shift: float, r: Rect2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in _cell_poly[t]:
		out.append(_screen_of(Vector2(p.x + shift, p.y), r))
	return out


func _draw_map() -> void:
	var font := ThemeDB.fallback_font
	var r := _view_rect()
	var half := Vector2(0.5, 0.5) / _zoom
	var vis := Rect2(_centre - half, half * 2.0)
	var outline := _zoom >= OUTLINE_ZOOM
	var line_c := Color(0, 0, 0, 0.5)
	# A typical cell is about 0.0126 of the map wide.
	var pixel_mode := 0.0126 * _zoom * r.size.x >= PIXEL_CELL_PX
	for t in _cell_poly.size():
		var b := t * 4
		for shift in [-1.0, 0.0, 1.0]:
			if _cell_box[b + 2] + shift < vis.position.x or _cell_box[b] + shift > vis.end.x \
					or _cell_box[b + 3] < vis.position.y or _cell_box[b + 1] > vis.end.y:
				continue
			var poly := _screen_poly(t, shift, r)
			_canvas.draw_colored_polygon(poly, _terrain_color[t] if pixel_mode else _tile_color[t])
			if pixel_mode:
				_draw_cell_pixels(t, shift, r)
			if outline:
				poly.append(poly[0])
				_canvas.draw_polyline(poly, line_c, 1.0)
	# The map was drawn without clipping: cover what spills past its frame.
	var s := _canvas.size
	_canvas.draw_rect(Rect2(0, 0, s.x, r.position.y), SKY)
	_canvas.draw_rect(Rect2(0, r.end.y, s.x, s.y - r.end.y), SKY)
	_canvas.draw_rect(Rect2(0, 0, r.position.x, s.y), SKY)
	_canvas.draw_rect(Rect2(r.end.x, 0, s.x - r.end.x, s.y), SKY)
	_canvas.draw_rect(r, Color(1, 1, 1, 0.35), false, 1.0)
	var ly := _screen_of(Vector2(0.5, (90.0 - lat_deg) / 180.0), r).y
	if ly >= r.position.y and ly <= r.end.y:
		_canvas.draw_line(Vector2(r.position.x, ly), Vector2(r.end.x, ly), Color(1, 1, 1, 0.5), 1.0)
	_canvas.draw_string(font, Vector2(r.position.x, 36), "World map", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(r.position.x, 56), "Wheel zooms (%.1fx; cell outlines from %.0fx), drag pans. F returns to the globe." % [_zoom, OUTLINE_ZOOM], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))
	if pixel_mode:
		_canvas.draw_string(font, Vector2(r.end.x - 260, r.end.y - 8), "Pixel view: each coloured pixel is a creature", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.8))
	_canvas.draw_string(font, Vector2(r.position.x, 74), "Colour = dominant species; blue = sea, white = ice and peaks. The line marks the side-view slice.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))


static func _hash(a: int, b: int, c: int) -> int:
	var h := (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	return (h ^ (h >> 16)) & 0x7fffffff


## Which pixels of a cell's GRID x GRID picture lie inside the cell (cached).
func _mask_of(t: int) -> PackedByteArray:
	if _cell_mask.has(t):
		return _cell_mask[t]
	var b := t * 4
	var pu := (_cell_box[b + 2] - _cell_box[b]) / GRID
	var pv := (_cell_box[b + 3] - _cell_box[b + 1]) / GRID
	var mask := PackedByteArray()
	mask.resize(GRID * GRID)
	for gy in GRID:
		for gx in GRID:
			var c := Vector2(_cell_box[b] + (gx + 0.5) * pu, _cell_box[b + 1] + (gy + 0.5) * pv)
			mask[gy * GRID + gx] = 1 if Geometry2D.is_point_in_polygon(c, _cell_poly[t]) else 0
	_cell_mask[t] = mask
	return mask


## Pixel-art picture of one cell: speckled terrain, creatures as bright pixels.
func _draw_cell_pixels(t: int, shift: float, r: Rect2) -> void:
	var b := t * 4
	var pu := (_cell_box[b + 2] - _cell_box[b]) / GRID
	var pv := (_cell_box[b + 3] - _cell_box[b + 1]) / GRID
	var mask := _mask_of(t)
	var origin := _screen_of(Vector2(_cell_box[b] + shift, _cell_box[b + 1]), r)
	var px := Vector2(pu, pv) * _zoom * r.size
	var base := _terrain_color[t]
	var inside := PackedInt32Array()
	for i in GRID * GRID:
		if mask[i] == 1:
			inside.append(i)
		var gx := i % GRID
		var gy := i / GRID
		if mask[i] == 0:
			continue
		var n := _hash(t, i, 1) % 100
		var shade := 1.0 + (float(n) - 50.0) / 700.0  # +-7% speckle
		_canvas.draw_rect(Rect2(origin + Vector2(gx, gy) * px, px + Vector2(0.6, 0.6)),
				Color(base.r * shade, base.g * shade, base.b * shade))
	if inside.is_empty():
		return
	# Creatures: individuals per species follow biomass.
	var bio = _biosphere
	var ids := []
	var amounts := []
	var total := 0.0
	for k in bio.slots:
		var si: int = t * bio.slots + k
		var sp: int = bio.slot_species[si]
		if sp >= 0 and bio.slot_biomass[si] > 0.0 and (not _limbs_only or bio.slot_is_limbed_or_plant(si)):
			ids.append(sp)
			amounts.append(bio.slot_biomass[si])
			total += bio.slot_biomass[si]
	if total <= 0.0:
		return
	var density := clampf(log(maxf(total, 0.003) / 0.003) / log(1.0 / 0.003), 0.04, 1.0)
	var crowd := int(float(inside.size()) * 0.55 * density) + 1
	for j in ids.size():
		var cnt := maxi(1, int(round(crowd * amounts[j] / total)))
		var col: Color = bio.reg.color(ids[j])
		for q in cnt:
			var h := _hash(t, ids[j] * 977 + q, 2)
			var i := inside[h % inside.size()]
			var tone := 0.88 + float(_hash(t, q, ids[j]) % 24) / 100.0
			var c := Color(minf(col.r * tone, 1.0), minf(col.g * tone, 1.0), minf(col.b * tone, 1.0))
			var gx := i % GRID
			var gy := i / GRID
			var rc := Rect2(origin + Vector2(gx, gy) * px, px + Vector2(0.6, 0.6))
			_canvas.draw_rect(rc, Color(0, 0, 0, 0.4))
			_canvas.draw_rect(rc.grow(-px.x * 0.12), c)


func _draw_side() -> void:
	if _tiles.size() != COLUMNS:
		return
	var env = _biosphere.env
	var font := ThemeDB.fallback_font
	var r := _plot_rect()

	# Vertical range: cover the deepest sea floor and highest peak on the slice.
	var lo := -1.0
	var hi := 1.0
	for x in COLUMNS:
		var e: float = env.elev_km[_tiles[x]]
		lo = minf(lo, e)
		hi = maxf(hi, e)
	lo -= 0.5
	hi += 1.5
	var y_of := func(km: float) -> float: return r.position.y + r.size.y * (hi - km) / (hi - lo)
	var sea_y: float = y_of.call(0.0)
	var cw := r.size.x / COLUMNS * _zoom
	var first := clampi(int(floorf((_centre.x - 0.5 / _zoom) * COLUMNS)), 0, COLUMNS - 1)
	var last := clampi(int(ceilf((_centre.x + 0.5 / _zoom) * COLUMNS)), 0, COLUMNS - 1)
	var x_of := func(col: int) -> float: return r.position.x + (float(col) / COLUMNS - _centre.x + 0.5 / _zoom) * _zoom * r.size.x

	for x in range(first, last + 1):
		var t := _tiles[x]
		var e: float = env.elev_km[t]
		var x0: float = x_of.call(x)
		var x1 := minf(x0 + cw + 0.5, r.end.x)
		x0 = maxf(x0, r.position.x)
		if x1 <= x0:
			continue
		var top: float = y_of.call(e)
		if e < 0.0:
			_canvas.draw_rect(Rect2(x0, sea_y, x1 - x0, top - sea_y), SEA)
		var rock := ROCK.lerp(SNOW, clampf(e / 6.0, 0.0, 1.0)) if e > 0.0 else ROCK_DARK
		if env.ice[t] > 0.3 and e >= 0.0:
			rock = SNOW
		_canvas.draw_rect(Rect2(x0, top, x1 - x0, r.end.y - top), rock)
		# Life: a band of the dominant species' colour, taller with more biomass.
		var sp := _dominant[t] if t < _dominant.size() else -1
		if sp >= 0:
			var v := clampf(log(maxf(_biomass[t], 0.003) / 0.003) / log(1.0 / 0.003), 0.0, 1.0)
			var h := 4.0 + 26.0 * v
			_canvas.draw_rect(Rect2(x0, top - h, x1 - x0, h), _biosphere.reg.color(sp))
	if _zoom >= OUTLINE_ZOOM:  # Cell boundaries: where the slice passes into the next cell
		for x in range(first + 1, last + 1):
			if _tiles[x] != _tiles[x - 1]:
				var bx: float = x_of.call(x)
				if bx > r.position.x and bx < r.end.x:
					_canvas.draw_line(Vector2(bx, r.position.y), Vector2(bx, r.end.y), Color(1, 1, 1, 0.35), 1.0)
	_canvas.draw_line(Vector2(r.position.x, sea_y), Vector2(r.end.x, sea_y), Color(0.6, 0.8, 1.0, 0.8), 1.0)
	_canvas.draw_rect(r, Color(1, 1, 1, 0.35), false, 1.0)
	_canvas.draw_string(font, Vector2(r.end.x - 70, sea_y - 4), "sea level", HORIZONTAL_ALIGNMENT_RIGHT, 66, 11, Color(0.6, 0.8, 1.0))
	var step := 2.0 if hi - lo > 12.0 else 1.0
	var k := ceilf(lo / step) * step
	while k <= hi:
		var yy: float = y_of.call(k)
		_canvas.draw_string(font, Vector2(r.position.x + 4, yy - 3), "%+.0f km" % k, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.55))
		k += step
	for lon_mark in [-180, -90, 0, 90, 180]:
		var xx: float = x_of.call(0) + (float(lon_mark) + 180.0) / 360.0 * r.size.x * _zoom
		if xx < r.position.x - 1.0 or xx > r.end.x + 1.0:
			continue
		_canvas.draw_string(font, Vector2(xx - 20, r.end.y + 16), "%d°" % lon_mark, HORIZONTAL_ALIGNMENT_CENTER, 40, 11, Color(1, 1, 1, 0.6))
	_canvas.draw_string(font, Vector2(r.position.x, 36), "Side view: slice at latitude %.0f°" % lat_deg, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(r.position.x, 58), "Wheel zooms (%.1fx; cell boundaries from %.0fx), drag pans, Up/Down moves the slice. F returns to the globe." % [_zoom, OUTLINE_ZOOM], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))


## Pointer readout and the highlighted cell (cheap, redrawn every frame).
func _draw_hover() -> void:
	if _biosphere == null:
		return
	var font := ThemeDB.fallback_font
	var env = _biosphere.env
	var r := _view_rect()
	var m := _hover.get_local_mouse_position()
	if not r.has_point(m):
		if _hover_cell >= 0:
			_hover_cell = -1
			_hover_clip.queue_redraw()
		return
	var uv := _uv_at(m, r)
	var t: int
	var place: String
	if mode == Mode.MAP:
		t = _biosphere.grid.nearest(_dir_of(Vector2(fposmod(uv.x, 1.0), uv.y)))
		place = "Lat %.0f° Lon %.0f°" % [90.0 - uv.y * 180.0, uv.x * 360.0 - 180.0]
		_hover_cell = t
		_hover_clip.position = r.position
		_hover_clip.size = r.size
		_hover_clip.queue_redraw()
	else:
		var x := clampi(int(uv.x * COLUMNS), 0, COLUMNS - 1)
		if _tiles.size() != COLUMNS:
			return
		t = _tiles[x]
		place = "Lon %.0f°" % ((float(x) + 0.5) / COLUMNS * 360.0 - 180.0)
		_hover.draw_line(Vector2(m.x, r.position.y), Vector2(m.x, r.end.y), Color(1, 1, 1, 0.3), 1.0)
	var e: float = env.elev_km[t]
	var line := "Cell %d  %s  %s %.1f km" % [t, place, "depth" if e < 0.0 else "elevation", absf(e)]
	var top_sp: Vector2 = _biosphere.tile_top(t, _limbs_only)
	if top_sp.x >= 0:
		line += "  |  %s (%d%% of the biomass here)" % [_biosphere.reg.name_of(int(top_sp.x)), int(top_sp.y * 100.0)]
	else:
		line += "  |  no life"
	_hover.draw_string(font, Vector2(r.position.x, r.end.y + 40), line, HORIZONTAL_ALIGNMENT_LEFT, r.size.x, 14, Color.WHITE)


func _draw_hover_cell() -> void:
	if _hover_cell < 0 or _biosphere == null or mode != Mode.MAP:
		return
	var r := _view_rect()
	for shift in [-1.0, 0.0, 1.0]:
		var poly := _screen_poly(_hover_cell, shift, r)
		if poly.size() > 2:
			for i in poly.size():
				poly[i] -= r.position
			poly.append(poly[0])
			_hover_clip.draw_polyline(poly, Color(1, 1, 1, 0.9), 2.0)
