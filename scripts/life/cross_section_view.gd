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
## Double-click a map cell (or press Enter over it) to step inside: a side-on
## pixel-art scene of that cell's environment - sea floor or land, hydrothermal
## vents with glowing lava veins, rising bubbles, drifting marine snow - with
## its creatures swimming about (one pixel-art sprite stands for many; more of them
## with more biomass, species in proportion to their biomass). Single-celled species
## are round cells; once a lineage has evolved a body it is drawn as the animal or
## plant it has become (AnimalArt). Cells that live by eating are seen feeding
## (Feeding). Click a creature for a big labelled cutaway.
##
## Both zoom with the mouse wheel and pan by dragging, down to single cells.

const CreatureArt = preload("res://scripts/life/creature_art.gd")
const CellTypes = preload("res://scripts/life/cell_types.gd")
const AnimalArt = preload("res://scripts/life/animal_art.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const ControlPanel = preload("res://scripts/control_panel.gd")
const LifePanel = preload("res://scripts/life/life_panel.gd")
const SoftCell = preload("res://scripts/life/soft_cell.gd")
const Feeding = preload("res://scripts/life/feeding.gd")
const SteadyLife = preload("res://scripts/life/steady_life.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")

signal creatures_seen(ids: Array)     ## Species in plain sight in the cell scene (sent at every refresh)

enum Mode { SIDE, MAP, CELL }
const MAX_ZOOM := 120.0
const SW := 320               ## Cell scene resolution (virtual pixels)
const SH := 180
const POOL_SHOWN := 0.05         ## Tide pool strength from which a sea cell's scene shows its shore
const SHORE_X := 116.0           ## The shore's rock reaches this far into the scene
const SHORE_SEA_Y := 62.0        ## Sea surface beside the shore
const POOL_BOX := Rect2(12, 64, 88, 36)  ## The tide pool in the rock
const THREAD_LEN := 11           ## Molecules in the thread
const THREAD_S := 32.0           ## Seconds for one round of drying, joining and copying
const THREAD_COLORS := ["#ffcf5c", "#6fe0c0", "#ff8f8f", "#9db4ff"]  ## Pairs: 0 with 1, 2 with 3
const MAX_ORGS := 60
const MAX_SOFT := 6              ## Most predator cells of one species: they are big
const MAX_BY_SCALE := [60, 10, 4, 3, 2, 2]  ## Most sprites of one species, by body-scale tier
const FINE := 2.0                ## Creature pictures have this many pixels per scene pixel
const FRAMES := 8                ## Animation frames per animal
const MAX_CACHED := 40           ## Species whose frames are kept
const CLOSE_UP_ROOM := Vector2(580, 235)  ## Largest cutaway, in animal-picture pixels
const MAX_LABELS := 10
const GLOW := Color("#00e04a")   ## Outline of the creature in the close-up
const OUTLINE_ZOOM := 2.0  ## Cell outlines appear from this zoom
const COLUMNS := 360
## Fields of a creature in `_orgs`. LEN is the scene length its path is laid out for,
## LEFT_AT when it stopped being wanted (-1: wanted), LOOK a cell's last picture and its type.
enum Org { ID, SEED, COLOR, TYPE, FORM, LEN, ALPHA, LEFT_AT, LOOK }
const LAT_STEP := 5.0
const REFRESH_S := 0.5
const MAP_REFRESH_S := 1.0  ## Repainting every cell is slower
const HOLD_S := 8.0       ## A creature must be unwanted this long before it leaves the cell scene
const CROWD_FALL := 0.06  ## Share of a fall in biomass the cell scene's crowd follows per refresh (of a rise: CROWD_RISE)
const CROWD_RISE := 0.3
const MAT_FALL_S := 10.0  ## The vent mat shown withers this slowly (it grows in about a second)
const FADE_S := 1.5       ## Creatures fade in and out over this long
const SKY := Color("#10182b")
const SEA := Color(0.10, 0.32, 0.55, 0.85)
const ROCK := Color("#6b5a48")
const ROCK_DARK := Color("#4a3e32")
const SNOW := Color("#e8eef2")
const TOP := 90.0       ## Space above the plot for the title
const BOTTOM := 70.0    ## Space below it for labels and the readout

var lat_deg := 0.0
var mode := Mode.SIDE
var left_panel: ControlPanel          ## Set by main.gd: its width is the left margin

var _canvas: Control                  ## The view itself (redrawn when something changes)
var _hover_clip: Control
var _soft: Control                    ## The predator cells of the cell scene, over the rest (see SoftCell)
var _front: Control                   ## What lies in front of them
var _hover_cell := -1
var _hover: Control                   ## Pointer readout on top (redrawn every frame)
var _biosphere
var _zoom := 1.0
var _centre := Vector2(0.5, 0.5)      ## Visible centre, 0..1 across the map / longitude
var _panning := false
var _margin_left := 0.0
var _tiles := PackedInt32Array()      ## Tile under each side-view column
var _dominant := PackedInt32Array()   ## Dominant species shown on each cell (steadied, see SteadyLife)
var _biomass := PackedFloat32Array()  ## Biomass shown on each cell (eased)
var _steady := SteadyLife.new()
var _mat_shown := PackedFloat32Array() ## Vent mat shown on each map cell: grows at once, withers slowly
var _clock := 0.0                     ## Seconds the view has been open
var _snap := true                     ## Show the next data as it is, without holding or easing
var _tile_color := PackedColorArray() ## Map colour of each cell (terrain + life)
var _terrain_color := PackedColorArray() ## Terrain only (the backdrop of the pixel view)
var _limbs_only := false
var _timer := 0.0
var _cell_poly: Array[PackedVector2Array] = []  ## Cell outlines, in map (u, v) coordinates
var _cell_box := PackedFloat32Array() ## umin, vmin, umax, vmax per cell
var _cell := -1                       ## Cell shown in the cell scene
var _scene_tex: ImageTexture          ## Static backdrop of the cell scene
var _scene_cell := -1
var _vent_tops: Array[Vector2] = []   ## Where bubbles rise from (scene pixels)
var _vent_shape: Array[Vector3] = []   ## Per chimney: height, top half width, wobble phase
var _vent_feet: Array[Vector3] = []   ## Foot of each chimney: x, floor y, half width (scene pixels)
var _sea_left := 0.0                  ## Left edge and surface of the open water (0 unless the scene has a shore)
var _sea_top := 0.0
var _floor_y := PackedFloat32Array()  ## Ground height per scene column
var focus_species := -1               ## Species to point out in the cell scene (from the family tree)
var _orgs: Array = []                 ## Creatures drawn, each kept from one refresh to the next (see Org)
var _next_seed := 0                   ## Seed of the next creature: sets where it lives and how it moves
var _feeding := Feeding.new()         ## The single cells' meals: where each is and what it eats
var _crowd := -1.0                    ## Biomass the scene's crowd stands for (eased; -1: take the cell's)
var _empty_at := -1.0                 ## When the cell's life was last lost (-1: it has life)
var _mat := 0.0                       ## Vent mat shown (eased towards the cell's)
var _mat_img: Image                   ## The picture `_mat_tex` is made from
var _mat_stamps := {}                 ## Pictures of a mat cell, by colour and Feeding.Bite stage
var _mat_painted := 0.0               ## When eaten mat cells were last painted
var _mat_tex: ImageTexture            ## The mat's cells on the chimneys, over the backdrop
var _mat_step := -1                   ## Growth step `_mat_tex` shows (-1: must be redrawn)
var close_up_species := -1            ## Species shown big in front of the scene (-1: none)
var _close_up := {}                   ## Its picture: tex, size, labels, rooted
var _animals := {}                    ## Species id -> FRAMES entries of {tex, origin} (null until drawn)
var _animals_reg                      ## The registry those ids belong to
var _frame_budget := 0               ## Animal frames that may still be drawn in this redraw
var _hits: Array = []                 ## [screen Rect2, species id] of each creature, last drawn on top
var _sprites := {}
var _scene_ocean := true
var _time := 0.0


func _init() -> void:
	layer = 0
	visible = false
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_view)
	_canvas.gui_input.connect(_on_gui_input)
	_canvas.resized.connect(_canvas.queue_redraw)
	_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_canvas)
	_soft = Control.new()
	_soft.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_soft.clip_contents = true
	_soft.visible = false
	add_child(_soft)
	_front = Control.new()
	_front.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_front.set_anchors_preset(Control.PRESET_FULL_RECT)
	_front.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_front.draw.connect(_draw_front)
	add_child(_front)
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
	_snap = true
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
	show_close_up(-1)
	focus_species = -1
	_hover_cell = -1
	visible = false
	_biosphere = null
	_panning = false


func set_limbs_only(v: bool) -> void:
	if v != _limbs_only:
		_limbs_only = v
		_snap = true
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
	_clock += delta
	_timer -= delta
	if _timer <= 0.0:
		_refresh()
	if mode == Mode.CELL:
		_time += delta
		_fade_creatures(delta)
		var mat: float = _biosphere.vent_mat[_cell]
		_mat = lerpf(_mat, mat, 1.0 - exp(-delta * (1.5 if mat > _mat else 1.0 / MAT_FALL_S)))
		_step_feeding(delta)
		_sync_soft_cells()
		var on_creature := close_up_species < 0 and _creature_at(_canvas.get_local_mouse_position()) >= 0
		_canvas.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if on_creature else Control.CURSOR_ARROW
		_canvas.queue_redraw()
	_soft.visible = mode == Mode.CELL
	_front.queue_redraw()
	_hover.queue_redraw()


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if mode == Mode.CELL:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				show_close_up(-1 if close_up_species >= 0 else _creature_at(event.position))
			return
		var r := _view_rect()
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and event.double_click and mode == Mode.MAP and r.has_point(event.position):
				open_cell(_cell_at(event.position, r))
				return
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
	elif event is InputEventMouseMotion and _panning and mode != Mode.CELL:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_panning = false
			return
		var r := _view_rect()
		_centre -= Vector2(event.relative.x / r.size.x, event.relative.y / r.size.y) / _zoom
		_clamp_centre()
		_canvas.queue_redraw()


## The cell under a screen point on the map.
func _cell_at(p: Vector2, r: Rect2) -> int:
	var uv := _uv_at(p, r)
	return _biosphere.grid.nearest(_dir_of(Vector2(fposmod(uv.x, 1.0), uv.y)))


## Steps into a cell (-1: the one under the pointer).
func open_cell(t := -1) -> void:
	if _biosphere == null or mode == Mode.SIDE:
		return
	if t < 0:
		var r := _view_rect()
		var m := _canvas.get_local_mouse_position()
		if mode != Mode.MAP or not r.has_point(m):
			return
		t = _cell_at(m, r)
	show_close_up(-1)
	_cell = t
	mode = Mode.CELL
	_panning = false
	_hover_cell = -1
	_hover_clip.queue_redraw()
	_build_scene()
	_clear_creatures()
	_next_seed = 0
	_mat = _biosphere.vent_mat[t]
	_refresh()


## Back out of a cell to the map (where we were).
func leave_cell() -> void:
	focus_species = -1
	show_close_up(-1)
	if mode == Mode.CELL:
		mode = Mode.MAP
		_paint_cells()
		_canvas.queue_redraw()


func _clamp_centre() -> void:
	var h := 0.5 / _zoom
	_centre.x = clampf(_centre.x, h, 1.0 - h)
	_centre.y = clampf(_centre.y, h, 1.0 - h) if mode == Mode.MAP else 0.5


# --- Layout -------------------------------------------------------------------

func _left_margin() -> float:
	var w: float = left_panel.occupied_width() if left_panel != null else ControlPanel.PANEL_WIDTH
	return w + 24.0


func _plot_rect() -> Rect2:
	var s := _canvas.size
	_margin_left = _left_margin()
	var right := LifePanel.PANEL_WIDTH + 24.0
	return Rect2(_margin_left, TOP, maxf(s.x - _margin_left - right, 100.0), maxf(s.y - TOP - BOTTOM, 100.0))


## The rectangle the map (or side-view plot) occupies.
func _view_rect() -> Rect2:
	var r := _plot_rect()
	if mode == Mode.CELL:
		var sc := minf(r.size.x / SW, r.size.y / SH)
		return Rect2(r.position.x + (r.size.x - SW * sc) * 0.5, r.position.y + (r.size.y - SH * sc) * 0.5, SW * sc, SH * sc)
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
	_steady.update(_biosphere.tile_dominant(_limbs_only), _biosphere.tile_biomass(_limbs_only), _clock,
			_snap or not _biosphere.has_life())
	_dominant = _steady.dominant
	_biomass = _steady.biomass
	if mode == Mode.MAP:
		_paint_cells()
	elif mode == Mode.CELL:
		if _snap:
			_clear_creatures()
		_pick_creatures()
		_report_seen()
	_snap = false
	_canvas.queue_redraw()


func _paint_cells() -> void:
	var env = _biosphere.env
	var ease_in: bool = not _snap and _tile_color.size() == env.count
	_tile_color.resize(env.count)
	if not ease_in or _mat_shown.size() != env.count:
		_mat_shown.resize(env.count)
		_mat_shown.fill(0.0)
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
		_mat_shown[t] = maxf(_biosphere.vent_mat[t], _mat_shown[t] * 0.9)
		if e < 0.0 and _mat_shown[t] > 0.05:
			c = c.lerp(Color("#e08a34"), clampf(_mat_shown[t], 0.0, 1.0) * 0.75)   # Vent mat
		_tile_color[t] = _tile_color[t].lerp(c, 0.5) if ease_in else c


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
	elif mode == Mode.CELL:
		_draw_cell_scene()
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
	for t in _cell_poly.size():
		var b := t * 4
		for shift in [-1.0, 0.0, 1.0]:
			if _cell_box[b + 2] + shift < vis.position.x or _cell_box[b] + shift > vis.end.x \
					or _cell_box[b + 3] < vis.position.y or _cell_box[b + 1] > vis.end.y:
				continue
			var poly := _screen_poly(t, shift, r)
			_canvas.draw_colored_polygon(poly, _tile_color[t])
			if outline:
				poly.append(poly[0])
				_canvas.draw_polyline(poly, line_c, 1.0)
	# The map was drawn without clipping: cover what spills past its frame.
	var s := _canvas.size
	var grid = _biosphere.grid
	_canvas.draw_rect(Rect2(0, 0, s.x, r.position.y), SKY)
	_canvas.draw_rect(Rect2(0, r.end.y, s.x, s.y - r.end.y), SKY)
	_canvas.draw_rect(Rect2(0, 0, r.position.x, s.y), SKY)
	_canvas.draw_rect(Rect2(r.end.x, 0, s.x - r.end.x, s.y), SKY)
	_canvas.draw_rect(r, Color(1, 1, 1, 0.35), false, 1.0)
	# Green marker on every tile that holds life.
	var mark_r := clampf(2.0 + _zoom * 0.6, 3.0, 7.0)
	for t in _dominant.size():
		if _dominant[t] < 0:
			continue
		var uv := _uv_of(grid.dirs[t])
		for shift in [-1.0, 0.0, 1.0]:
			var sp := _screen_of(Vector2(uv.x + shift, uv.y), r)
			if r.has_point(sp):
				_canvas.draw_circle(sp, mark_r + 1.5, Color(0, 0, 0, 0.7))
				_canvas.draw_circle(sp, mark_r, Color("#2bff5a"))
	var ly := _screen_of(Vector2(0.5, (90.0 - lat_deg) / 180.0), r).y
	if ly >= r.position.y and ly <= r.end.y:
		_canvas.draw_line(Vector2(r.position.x, ly), Vector2(r.end.x, ly), Color(1, 1, 1, 0.5), 1.0)
	_canvas.draw_string(font, Vector2(r.position.x, 36), "World map", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(r.position.x, 56), "Wheel zooms (%.1fx; cell outlines from %.0fx), drag pans, double-click (or Enter) steps inside a cell. F returns to the globe." % [_zoom, OUTLINE_ZOOM], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))
	_canvas.draw_string(font, Vector2(r.position.x, 74), "Colour = dominant species; blue = sea, white = ice and peaks. Green dots mark where life is; orange sea floor has a vent mat. The line marks the side-view slice.", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))


static func _hash(a: int, b: int, c: int) -> int:
	var h := (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	return (h ^ (h >> 16)) & 0x7fffffff


# --- Cell scene ---------------------------------------------------------------

func _noise(seed_v: int, freq: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_v
	n.frequency = freq
	return n


## Paints the static backdrop of the cell: water or sky, far hills, ground,
## and (in the sea) vent chimneys with glowing lava veins.
func _build_scene() -> void:
	var env = _biosphere.env
	var t := _cell
	_scene_cell = t
	_vent_tops.clear()
	_vent_feet.clear()
	_vent_shape.clear()
	_feeding.reset(t)
	_mat_step = -1
	_scene_ocean = env.is_ocean[t] == 1
	var shore: bool = _scene_ocean and env.pool[t] >= POOL_SHOWN
	_sea_left = SHORE_X + 14.0 if shore else 0.0
	_sea_top = SHORE_SEA_Y if shore else 0.0
	var depth: float = env.depth_km[t]
	var vent: float = env.vent[t]
	var ice: float = env.ice[t]
	var ground: Color = _terrain_color[t] if t < _terrain_color.size() else Color("#5f8a4a")
	var img := Image.create(SW, SH, false, Image.FORMAT_RGBA8)
	var top: Color
	var bot: Color
	if _scene_ocean:
		top = Color("#1d4f7c").lerp(Color("#070d20"), clampf(depth / 1.5, 0.0, 1.0))
		bot = top.lerp(Color("#03060f"), 0.75)
	else:
		var lit := clampf(float(env.light[t]), 0.2, 1.2)
		top = Color("#101c3e").lerp(Color("#2d5690"), clampf(lit, 0.0, 1.0))
		bot = Color("#86aed6").lerp(top, 0.3)
	var far := _noise(t * 7 + 1, 0.012)
	var near := _noise(t * 7 + 2, 0.03)
	var grain := _noise(t * 7 + 3, 0.5)
	var floor_base := SH * (0.86 if _scene_ocean else 0.78)
	_floor_y.resize(SW)
	for x in SW:
		_floor_y[x] = floor_base + near.get_noise_1d(x) * 5.0
		if shore:   # A rock shelf just above the sea, falling steeply to the sea floor
			var shelf := POOL_BOX.position.y - 3.0 + near.get_noise_1d(x * 3.0) * 1.5
			_floor_y[x] = lerpf(shelf, _floor_y[x], smoothstep(SHORE_X - 12.0, SHORE_X + 14.0, float(x)))
	var rock_c := Color("#5b4b63") if _scene_ocean else ground.darkened(0.15)
	# Sky / water and far hills
	for y in SH:
		var f := float(y) / SH
		var bg := top.lerp(bot, f)
		for x in SW:
			var c := bg
			var hill := SH * 0.58 + far.get_noise_1d(x) * 28.0
			if not _scene_ocean and y < SH * 0.4 and _hash(x, y, t + 9) % 400 == 0:
				c = Color(1, 1, 1, 1)  # A few stars high in the sky
			if y < _sea_top:   # Open sky above the shore
				c = Color("#2d5690").lerp(Color("#9cc3e0"), float(y) / _sea_top)
			elif shore and y < _sea_top + 1.0:
				c = Color("#cfe8f5")
			elif y > hill:
				c = bg.lerp(Color("#27406d") if _scene_ocean else Color("#4c6a86"), 0.28)
			if y > _floor_y[x]:
				var g := grain.get_noise_2d(x, y)
				var shade := 0.92 + g * 0.12
				if _scene_ocean:
					c = Color("#3a3446")
					if shore and x < _sea_left:   # Sunlit rock, darker with depth
						c = ROCK.lerp(c, smoothstep(_sea_top, SH * 0.85, float(y)))
						if y < _floor_y[x] + 2.0:
							c = ROCK.lightened(0.25)
				else:
					# Land: dark soil under the cell's colour, a lighter fringe on top, ice frosting
					c = ground.darkened(0.3).lerp(Color("#cfdceb"), ice * 0.7)
					if y < _floor_y[x] + 2.0:
						c = ground.lightened(0.2).lerp(Color("#e8f0f8"), ice * 0.8)
				c = Color(c.r * shade, c.g * shade, c.b * shade)
				if _hash(x, y, t) % 100 < 7:
					c = c.darkened(0.4)
			img.set_pixel(x, y, c)
	# Vent chimneys
	var count := 0
	if _scene_ocean:
		count = clampi(int(vent * 6.0), 0, 6)
		if vent > 0.05 and count == 0:
			count = 1
	for i in count:
		var cx := _in_sea(SW * (i + 0.5) / count + float(_hash(t, i, 5) % 31) - 15.0)
		var h := 70.0 + float(_hash(t, i, 6) % 70)
		var w_base := 15.0 + float(_hash(t, i, 7) % 9)
		var w_top := 8.0 + float(_hash(t, i, 8) % 4)
		var phase := float(_hash(t, i, 9) % 628) / 100.0
		var vein := _noise(t * 31 + i, 0.035)
		var base_y := _floor_y[clampi(int(cx), 0, SW - 1)] + 6.0
		if shore:
			h = minf(h, base_y - _sea_top - 14.0)
		var top_y := base_y - h
		_vent_tops.append(Vector2(cx, top_y))
		_vent_feet.append(Vector3(cx, base_y - 6.0, w_base))
		_vent_shape.append(Vector3(h, w_top, phase))
		for y in range(int(top_y), mini(int(base_y), SH)):
			if y < 0:
				continue
			var hw := _vent_half_width(i, (float(y) - top_y) / h)
			for x in range(int(cx - hw), int(cx + hw) + 1):
				if x < 0 or x >= SW:
					continue
				var edge := minf(hw - absf(float(x) - cx), 3.0)
				var c := rock_c
				var lightness := 1.0 + (0.12 if float(x) < cx else -0.1)
				c = Color(c.r * lightness, c.g * lightness, c.b * lightness)
				if edge < 1.5:
					c = c.darkened(0.3)
				var g := grain.get_noise_2d(x * 1.7, y * 1.7)
				c = c.lightened(g * 0.08)
				if _hash(x, y, t + i) % 100 < 9:
					c = Color("#251b2d")
				if absf(vein.get_noise_2d(x, y)) < 0.017 * (0.5 + vent * 0.7):
					c = Color("#f58b2b") if _hash(x, y, 3) % 5 != 0 else Color("#ffb44d")
				img.set_pixel(x, y, c)
		for x in range(int(cx - w_top - 1), int(cx + w_top + 2)):  # The cap
			if x >= 0 and x < SW:
				for y in range(maxi(int(top_y) - 2, 0), int(top_y) + 1):
					img.set_pixel(x, y, Color("#7b5e4c"))
	if shore:
		_carve_pool(img)
	if _scene_tex == null:
		_scene_tex = ImageTexture.create_from_image(img)
	else:
		_scene_tex.set_image(img)


## A place across the whole scene, moved into the open water beside the shore (if any).
func _in_sea(x: float) -> float:
	return _sea_left + x * (SW - _sea_left) / SW


## Depth of the pool's basin (scene pixels) at column x, 0 outside it.
func _pool_depth(x: float) -> float:
	var u := (x - POOL_BOX.get_center().x) / (POOL_BOX.size.x * 0.5)
	return POOL_BOX.size.y * pow(maxf(1.0 - pow(absf(u), 3.0), 0.0), 0.7)


## Cuts the empty basin of the tide pool into the shore's rock.
func _carve_pool(img: Image) -> void:
	for x in range(int(POOL_BOX.position.x), int(POOL_BOX.end.x)):
		var bottom := POOL_BOX.position.y + _pool_depth(x + 0.5)
		for y in range(int(_floor_y[x]), int(bottom)):
			var c := Color("#9cc3e0") if y < POOL_BOX.position.y else ROCK_DARK.darkened(0.25)
			if y >= int(bottom) - 1:
				c = ROCK.lightened(0.12)
			img.set_pixel(x, y, c)


## The tide pool: the tide fills it and it dries, over and over. While the air has little
## oxygen, loose molecules join into a thread as the water shrinks; when it returns, matching
## molecules pair up along the thread and the copy drifts off.
func _draw_tide_pool(r: Rect2, sc: float) -> void:
	var u := fposmod(_time / THREAD_S, 1.0)
	var dry := smoothstep(0.12, 0.36, u) * (1.0 - smoothstep(0.44, 0.52, u))
	var level := POOL_BOX.position.y + 2.0 + dry * POOL_BOX.size.y * 0.5
	var px := Vector2(sc, sc)
	for x in range(int(POOL_BOX.position.x), int(POOL_BOX.end.x)):
		var bottom := floorf(POOL_BOX.position.y + _pool_depth(x + 0.5)) - 1.0
		var top := floorf(level + sin(_time * 1.6 + x * 0.25) * 0.6)
		if bottom <= top:
			continue
		_canvas.draw_rect(Rect2(r.position + Vector2(x, top) * sc, Vector2(sc, (bottom - top) * sc)), Color(0.16, 0.47, 0.62, 0.85))
		_canvas.draw_rect(Rect2(r.position + Vector2(x, top) * sc, px), Color(0.75, 0.92, 1.0, 0.9))
	if u > 0.43 and u < 0.53:   # The tide comes back over the rim
		for i in 26:
			var f := fposmod(_time * 1.3 + float(_hash(_cell, i, 41) % 100) / 100.0, 1.0)
			var from := Vector2(POOL_BOX.end.x + 8.0, POOL_BOX.position.y - 2.0)
			var p := from + Vector2(-f * (14.0 + float(i % 7) * 3.0), -sin(f * PI) * (4.0 + float(i % 5)))
			_canvas.draw_rect(Rect2(r.position + p.floor() * sc, px), Color(0.8, 0.93, 1.0, 0.8))
	if not _makes_threads():
		return
	var join := smoothstep(0.2, 0.42, u)
	var part := smoothstep(0.72, 0.84, u)
	var fade := smoothstep(0.0, 0.04, u) * (1.0 - smoothstep(0.95, 1.0, u))
	var mid := POOL_BOX.get_center() + Vector2(0.0, 8.0)
	var old := PackedVector2Array()
	var copy := PackedVector2Array()
	for i in THREAD_LEN:
		var on := mid + Vector2((i - (THREAD_LEN - 1) * 0.5) * 5.0, sin(i * 0.8 + _time * 0.9) * 1.5)
		var pair := smoothstep(0.0, 1.0, (u - 0.5 - 0.016 * i) / 0.05)   # One after another
		old.append(_loose(i, 51).lerp(on, join) + Vector2(0.0, 4.0 * part))
		copy.append(_loose(i, 53).lerp(on + Vector2(0.0, -5.0), pair) + Vector2(0.0, -4.0 * part))
		# Bonds: along each thread once joined, across while the two are paired
		if i > 0 and join > 0.9:
			_bond(r, sc, old[i - 1], old[i], 0.8 * fade)
		if i > 0 and pair > 0.9:
			_bond(r, sc, copy[i - 1], copy[i], 0.8 * fade)
		if pair > 0.9 and part < 0.2:
			_bond(r, sc, old[i], copy[i], 0.4 * fade)
	for i in THREAD_LEN:
		var kind := _hash(_cell, i, 55) % 4
		_molecule(r, sc, old[i], kind, fade)
		if u > 0.46:   # Washed in with the tide
			_molecule(r, sc, copy[i], kind ^ 1, fade * smoothstep(0.46, 0.5, u))


## Whether this cell's pool still has the molecules threads are made of.
func _makes_threads() -> bool:
	return _biosphere.env.pool_soup > 0.2


## Where a loose molecule drifts in the pool (scene pixels), always under water.
func _loose(i: int, salt: int) -> Vector2:
	var h := _hash(_cell, i, salt)
	return POOL_BOX.get_center() + Vector2(float(h % 60) - 30.0 + sin(_time * 0.7 + i) * 3.0,
			4.0 + float((h / 61) % 9) + cos(_time * 0.9 + i * 2.0) * 1.5)


func _bond(r: Rect2, sc: float, a: Vector2, b: Vector2, alpha: float) -> void:
	_canvas.draw_line(r.position + a * sc, r.position + b * sc, Color(1, 1, 1, alpha), maxf(sc * 0.6, 1.0))


func _molecule(r: Rect2, sc: float, p: Vector2, kind: int, alpha: float) -> void:
	var c := Color(THREAD_COLORS[kind])
	var at := r.position + (p * FINE).floor() / FINE * sc
	_canvas.draw_circle(at, 2.0 * sc, Color(c.darkened(0.45), alpha))
	_canvas.draw_circle(at, 1.5 * sc, Color(c, alpha))


## What is happening in the tide pool, in words.
func _pool_text() -> String:
	if not _makes_threads():
		return "Tide pool: oxygen in the air breaks up loose molecules before they can join."
	var u := fposmod(_time / THREAD_S, 1.0)
	if u < 0.2:
		return "Tide pool: loose molecules drift in the water."
	if u < 0.46:
		return "Tide pool: it dries up, and the crowded molecules join into a thread."
	if u < 0.72:
		return "Tide pool: the tide brings new molecules, which pair up along the thread."
	return "Tide pool: the thread has copied itself."


## Chooses which creatures to show: the cell's species in proportion to biomass.
## Creatures already in the scene stay: when a species gives way to another of the same
## kind of body (often its own descendant) they carry on as that one, and only a lasting
## surplus fades out. While the cell is briefly without life everyone stays: at high speed
## its vents and sea floor come and go, and it is resettled within seconds.
func _pick_creatures() -> void:
	if _biosphere == null or _cell < 0:
		return
	var reg = _biosphere.reg
	var fresh := _orgs.is_empty()
	var wanted := _wanted_creatures()
	if not wanted.is_empty():
		_empty_at = -1.0
	elif _biosphere.has_life():
		if _empty_at < 0.0:
			_empty_at = _time
		if _time - _empty_at < SteadyLife.LIFE_HOLD_S:
			return
	var crew := {}   # Species id -> its creatures in the scene
	for o in _orgs:
		if not crew.has(o[Org.ID]):
			crew[o[Org.ID]] = []
		crew[o[Org.ID]].append(o)
	var spare := []
	for id in crew:
		var have: Array = crew[id]
		var want: int = wanted.get(id, 0)
		# Small ups and downs in biomass leave the number as it is.
		if want > 0 and absi(want - have.size()) <= maxi(1, have.size() / 4):
			want = have.size()
			wanted[id] = want
		for q in have.size():
			if q < want:
				have[q][Org.LEFT_AT] = -1.0
			else:
				spare.append(have[q])
	for id in wanted:
		var form := AnimalArt.form_of(reg, id)
		for q in int(wanted[id]) - (crew[id].size() if crew.has(id) else 0):
			var o := []
			for s in spare:
				if s[Org.FORM] == form:
					o = s
					break
			if not o.is_empty() and (o[Org.LEFT_AT] < 0.0 or _time - o[Org.LEFT_AT] < SteadyLife.SWAP_S):
				# Too soon to take over: its own species may be back in a moment.
				if o[Org.LEFT_AT] < 0.0:
					o[Org.LEFT_AT] = _time
				spare.erase(o)
				continue
			if o.is_empty():
				o = [id, _next_seed, null, 0, form, AnimalArt.scene_len(reg, id), 1.0 if fresh else 0.0, -1.0, []]
				_next_seed += 1
				_orgs.append(o)
			else:
				spare.erase(o)
			o[Org.ID] = id
			o[Org.COLOR] = reg.color(id)
			o[Org.TYPE] = CellTypes.type_for(reg, id)
			o[Org.LEFT_AT] = -1.0
	for o in spare:
		if o[Org.LEFT_AT] < 0.0:
			o[Org.LEFT_AT] = _time
	# Rooted life at the back, then the biggest animals, the smallest in front.
	var depth := func(o: Array) -> float:
		return 1000.0 if AnimalArt.is_rooted(o[Org.FORM]) else AnimalArt.scene_len(reg, o[Org.ID])
	_orgs.sort_custom(func(a: Array, b: Array) -> bool:
		var da: float = depth.call(a)
		var db: float = depth.call(b)
		return da > db if da != db else a[Org.SEED] < b[Org.SEED])


func _clear_creatures() -> void:
	_orgs.clear()
	_feeding.cells.clear()
	_crowd = -1.0
	_empty_at = -1.0


## How many creatures of each species the cell's biomass calls for.
func _wanted_creatures() -> Dictionary:
	var bio = _biosphere
	var amounts := {}
	var total := 0.0
	for k in bio.slots:
		var si: int = _cell * bio.slots + k
		var sp: int = bio.slot_species[si]
		if sp >= 0 and bio.slot_biomass[si] > 0.0 and (sp == focus_species or not _limbs_only or bio.slot_is_limbed_or_plant(si)):
			amounts[sp] = amounts.get(sp, 0.0) + bio.slot_biomass[si]
			total += bio.slot_biomass[si]
	var out := {}
	if total <= 0.0:
		return out
	# The crowd follows the biomass slowly (on a log scale), most of all downwards.
	var seen := maxf(total, 0.003)
	_crowd = seen if _crowd < 0.0 else _crowd * pow(seen / _crowd, CROWD_RISE if seen > _crowd else CROWD_FALL)
	var density := clampf(log(maxf(_crowd, 0.003) / 0.003) / log(1.0 / 0.003), 0.05, 1.0)
	var crowd := int(MAX_ORGS * density) + 1
	var left := MAX_ORGS
	for sp in amounts:
		var cnt := maxi(1, int(round(crowd * amounts[sp] / total)))
		cnt = mini(cnt, MAX_BY_SCALE[clampi(int(AnimalArt.tiers(bio.reg, sp).get("scale", 0)), 0, 5)])
		if AnimalArt.is_lone(bio.reg, sp):
			cnt = 1
		elif SoftCell.is_soft(bio.reg, sp):
			cnt = mini(cnt, MAX_SOFT)
		cnt = mini(cnt, left)
		if cnt > 0:
			out[sp] = cnt
			left -= cnt
	return out


func _report_seen() -> void:
	var ids := {}
	for o in _orgs:
		if o[Org.ALPHA] >= 0.5:
			ids[o[Org.ID]] = true
	if not ids.is_empty():
		creatures_seen.emit(ids.keys())


## Newcomers fade in; creatures unwanted for HOLD_S fade out and are then dropped.
func _fade_creatures(delta: float) -> void:
	for i in range(_orgs.size() - 1, -1, -1):
		var o: Array = _orgs[i]
		var leaving: bool = o[Org.LEFT_AT] >= 0.0 and _time - o[Org.LEFT_AT] > HOLD_S
		o[Org.ALPHA] = move_toward(o[Org.ALPHA], 0.0 if leaving else 1.0, delta / FADE_S)
		if leaving and o[Org.ALPHA] <= 0.0:
			_orgs.remove_at(i)


## Frame `f` of a species' animation. New frames are drawn a few at a time
## (`_frame_budget` per redraw); until its own is ready, another one stands in.
func _animal_frame(id: int, f: int) -> Dictionary:
	if _animals_reg != _biosphere.reg:
		_animals.clear()
		_animals_reg = _biosphere.reg
	if not _animals.has(id):
		if _animals.size() >= MAX_CACHED:
			_animals.clear()
		var blank := []
		blank.resize(FRAMES)
		_animals[id] = blank
	var set_: Array = _animals[id]
	if set_[f] == null:
		if _frame_budget <= 0:
			for other in set_:
				if other != null:
					return other
		_frame_budget -= 1
		var pic := AnimalArt.render(_biosphere.reg, id, AnimalArt.scene_len(_biosphere.reg, id) * FINE, float(f) / FRAMES)
		set_[f] = {"tex": ImageTexture.create_from_image(pic["img"]), "origin": pic["origin"]}
	return set_[f]


## One animal or plant of the scene: where it is now, which way it faces, its frame.
func _draw_animal(r: Rect2, sc: float, o: Array) -> void:
	var id: int = o[Org.ID]
	var form: int = o[Org.FORM]
	var h := _hash(_cell, o[Org.SEED], 21)
	var ln: float = o[Org.LEN]
	var ph := float(h % 628) / 100.0
	var spd := (0.10 + float(h % 50) / 500.0) * 1.2
	var x := float((h / 7) % 1000) / 1000.0 * (SW - 40) + 20.0
	if _scene_ocean:
		x = _in_sea(x)
	var cycle := _time * (0.5 + float(h % 30) / 100.0) + ph
	var on_ground: bool = not _scene_ocean or form == AnimalArt.Form.STAR
	var face := 1.0
	var y: float
	if AnimalArt.is_rooted(form):
		cycle = _time * 0.25 + ph
		y = _floor_y[clampi(int(x), 0, SW - 1)] + 2.0 + float(h % 5)
	else:
		# Back and forth along its beat, turning at the ends; bodies without a front just drift.
		var beat := 26.0 + ln * 1.1
		var swing := _time * spd + ph
		var room := minf(beat + ln * 1.4, (SW - _sea_left) * 0.5)
		beat = minf(beat, room)
		x = clampf(x, _sea_left + room, SW - room) + sin(swing) * beat
		var headed: bool = form == AnimalArt.Form.BEAST or form == AnimalArt.Form.WORM
		if headed:
			face = clampf(cos(swing) * 9.0, -1.0, 1.0)
			if absf(face) < 0.15:
				face = 0.15 if face >= 0.0 else -0.15
		var fl := _floor_y[clampi(int(x), 0, SW - 1)]
		if on_ground:
			y = fl
			if headed:   # Steps keep pace with the ground covered
				cycle = sin(swing) * beat * signf(face) / (ln * 0.9) + ph
		else:
			y = lerpf(_sea_top + 14.0 + ln * 0.6, maxf(fl - 16.0 - ln * 0.5, _sea_top + 40.0), float((h / 13) % 1000) / 1000.0) + cos(swing * 1.7) * 6.0
	var pic := _animal_frame(id, int(fposmod(cycle, 1.0) * FRAMES) % FRAMES)
	var tex: ImageTexture = pic["tex"]
	var origin: Vector2 = pic["origin"]
	if on_ground and not AnimalArt.is_rooted(form):
		y -= (tex.get_height() - origin.y) / FINE - 2.0   # Feet on the ground
	# Keep all of it inside the frame.
	var left := origin.x if face > 0.0 else tex.get_width() - origin.x
	x = clampf(x, _sea_left + left / FINE + 1.0, SW - (tex.get_width() - left) / FINE - 1.0)
	y = maxf(y, _sea_top + origin.y / FINE + 1.0)
	if not on_ground and not AnimalArt.is_rooted(form):
		y = minf(y, SH - (tex.get_height() - origin.y) / FINE - 1.0)
	var px := sc / FINE
	var at := r.position + (Vector2(x, y) * FINE).floor() * px
	_canvas.draw_set_transform(at, 0.0, Vector2(px * face, px))
	_canvas.draw_texture(tex, -origin, Color(1, 1, 1, o[Org.ALPHA]))
	_canvas.draw_set_transform(Vector2.ZERO)
	var box := Rect2(at - Vector2(left, origin.y) * px, tex.get_size() * px)
	_hits.append([box, id])
	if id == focus_species:
		_canvas.draw_arc(box.get_center(), maxf(box.size.x, box.size.y) * 0.5 + 4.0 * sc, 0.0, TAU, 40, Color(1, 1, 1, 0.55 + 0.35 * sin(_time * 4.0)), 1.5, true)


## The species of the frontmost creature under a screen point, or -1.
func _creature_at(p: Vector2) -> int:
	if not _view_rect().has_point(p):
		return -1
	for i in range(_hits.size() - 1, -1, -1):
		if (_hits[i][0] as Rect2).grow(3.0).has_point(p):
			return _hits[i][1]
	return -1


# --- Close-up -------------------------------------------------------------------

## Shows a species big in front of the cell scene, cut open and labelled (-1: closes it).
func show_close_up(id: int) -> void:
	close_up_species = -1
	_close_up = {}
	if id < 0 or _biosphere == null or id >= _biosphere.reg.count:
		return
	close_up_species = id
	var pic := AnimalArt.render_big(_biosphere.reg, id, CLOSE_UP_ROOM)
	var src: Image = pic["img"]
	# A bright outline: the silhouette in green, stamped all round behind the picture.
	var pad := 4
	var size := src.get_size() + Vector2i(pad, pad) * 2
	var green := Image.create(src.get_width(), src.get_height(), false, Image.FORMAT_RGBA8)
	green.fill(GLOW)
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var whole := Rect2i(Vector2i.ZERO, src.get_size())
	for k in 16:
		img.blend_rect_mask(green, src, whole, Vector2i((Vector2(pad, pad) + Vector2.from_angle(TAU * k / 16.0) * 3.0).round()))
	img.blend_rect(src, whole, Vector2i(pad, pad))
	var labels: Array = pic["labels"].slice(0, MAX_LABELS)
	for e in labels:
		e[1] += Vector2(pad, pad)
	labels.sort_custom(func(a: Array, b: Array) -> bool: return a[1].x < b[1].x)
	_close_up = {"tex": ImageTexture.create_from_image(img), "size": Vector2(size), "labels": labels,
			"rooted": AnimalArt.is_rooted(AnimalArt.form_of(_biosphere.reg, id))}


func _draw_close_up(r: Rect2, sc: float) -> void:
	var font := ThemeDB.fallback_font
	var reg = _biosphere.reg
	_front.draw_rect(r, Color(0.02, 0.04, 0.09, 0.45))
	var px := sc / FINE
	var size: Vector2 = _close_up["size"]
	var tex: ImageTexture = _close_up["tex"]
	var corner := r.position + ((r.size - size * px) * 0.5 / px).floor() * px + Vector2(0, 4.0 * sc)
	# The body ripples slowly from head to tail: thin upright strips, each a little higher or lower.
	var sway: float = 0.0 if _close_up["rooted"] else 3.0
	var ripple := func(x: float) -> float: return roundf(sin(x * 0.012 - _time * 1.6) * sway)
	var step := 4.0
	var x := 0.0
	while x < size.x:
		var w := minf(step, size.x - x)
		_front.draw_texture_rect_region(tex, Rect2(corner + Vector2(x, ripple.call(x)) * px, Vector2(w, size.y) * px), Rect2(x, 0, w, size.y))
		x += step
	# Labels: a row above and a row below the body, each with a line to its part.
	var fs := clampi(int(sc * 4.4), 10, 20)
	var rows := [[], []]
	for e in _close_up["labels"]:
		var up: bool = e[1].y < size.y * 0.5
		if rows[0].size() - rows[1].size() >= 2:
			up = false
		elif rows[1].size() - rows[0].size() >= 2:
			up = true
		rows[0 if up else 1].append(e)
	for side in 2:
		_draw_labels(rows[side], side == 0, r, corner, px, size, ripple, font, fs)
	var t := AnimalArt.tiers(reg, close_up_species)
	var scale := clampi(int(t.get("scale", 0)), 0, 5)
	var title: String = "%s  -  %s, %s" % [reg.name_of(close_up_species), SpeciesTraits.SCALE_NAMES[scale], SpeciesTraits.SCALE_SIZES[scale]]
	_tag(title, r.position + Vector2(4, 4) * sc, font, fs, Color("#ffd24a"))
	_tag("Click or Esc to close", Vector2(r.end.x - 4.0 * sc - font.get_string_size("Click or Esc to close", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x - fs, r.position.y + 4.0 * sc), font, fs, Color(0.75, 0.8, 0.9))


func _draw_labels(row: Array, above: bool, r: Rect2, corner: Vector2, px: float, size: Vector2,
		ripple: Callable, font: Font, fs: int) -> void:
	var n := row.size()
	if n == 0:
		return
	var gap := 6.0
	var widths := PackedFloat32Array()
	var lefts := PackedFloat32Array()
	for e in row:
		widths.append(font.get_string_size(e[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + fs)
	# Each label over its part, pushed right past its neighbour, then back inside the frame.
	var edge := r.position.x + gap
	for i in n:
		lefts.append(maxf(corner.x + row[i][1].x * px - widths[i] * 0.5, edge))
		edge = lefts[i] + widths[i] + gap
	edge = r.end.x - gap
	for i in range(n - 1, -1, -1):
		lefts[i] = minf(lefts[i], edge - widths[i])
		edge = lefts[i] - gap
	var box_h := fs * 1.5
	var y := maxf(corner.y - box_h - 10.0, r.position.y + box_h * 1.8) if above 			else minf(corner.y + size.y * px + 10.0, r.end.y - box_h - 4.0)
	for i in n:
		var part: Vector2 = row[i][1]
		var tint: Color = row[i][2]
		var at := corner + (part + Vector2(0, ripple.call(part.x))) * px
		var from := Vector2(lefts[i] + widths[i] * 0.5, y + (box_h if above else 0.0))
		_front.draw_line(from, at, Color(0.05, 0.06, 0.12, 0.8), 4.0)
		_front.draw_line(from, at, tint, 1.5)
		_front.draw_rect(Rect2(at - Vector2(3, 3), Vector2(6, 6)), tint)
	for i in n:
		_tag(row[i][0], Vector2(lefts[i], y), font, fs, row[i][2])


## Text on a dark box; p is the box's top left corner.
func _tag(text: String, p: Vector2, font: Font, fs: int, tint: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	_front.draw_rect(Rect2(p, Vector2(w + fs, fs * 1.5)), Color("#1a2036"))
	_front.draw_string(font, p + Vector2(fs * 0.5, fs * 1.12), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tint)


func _bubble_sprite(r: int) -> ImageTexture:
	if _sprites.has(r):
		return _sprites[r]
	var d := 2 * r + 3
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var mid := Vector2(d - 1, d - 1) * 0.5
	for y in d:
		for x in d:
			var off := Vector2(x, y) - mid
			var dist := off.length()
			if dist > r + 0.5:
				continue
			var c := Color(0.78, 0.88, 1.0, 0.95) if dist > r - 1.0 else Color(0.2, 0.32, 0.5, 0.35)
			if off.x < -r * 0.3 and off.y < -r * 0.3 and dist > r * 0.45 and dist < r * 0.8:
				c = Color(1, 1, 1, 0.8)
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	_sprites[r] = tex
	return tex


## Half the width of chimney `vi` in scene pixels, `rel` of the way down it (0 top, 1 foot).
func _vent_half_width(vi: int, rel: float) -> float:
	var sh := _vent_shape[vi]
	return sh.y + (_vent_feet[vi].z - sh.y) * pow(rel, 0.8) + 2.6 * sin(rel * sh.x / 7.0 + sh.z)


## How far down the chimneys the mat reaches, as a share of their height.
func _mat_reach(mat: float) -> float:
	return 0.2 + 0.75 * mat


## One cell of the vent mat, MAT_CELL pixels square: a lit middle in a darker rim. One
## that is being eaten is paler and smaller, among specks of what has been digested.
func _mat_stamp(color: int, stage: int) -> Image:
	var key := color * 16 + stage
	if _mat_stamps.has(key):
		return _mat_stamps[key]
	var img := Image.create(MAT_CELL, MAT_CELL, false, Image.FORMAT_RGBA8)
	var col := Color(MAT_COLORS[color])
	if stage in [Feeding.Bite.PALE, Feeding.Bite.SMALL, Feeding.Bite.REMAINS]:
		col = col.lerp(MAT_REMAINS, 0.45)
		for y in MAT_CELL:
			for x in MAT_CELL:
				if (x + y) % 2 == 0:
					img.set_pixel(x, y, Color(MAT_REMAINS, 0.3 if stage == Feeding.Bite.REMAINS else 0.55))
	var side: int = MAT_SIDES[stage]
	if side > 0:
		img.fill_rect(Rect2i(0, 0, side, side), col.darkened(0.45))
		img.fill_rect(Rect2i(0, 0, maxi(side - 1, 1), maxi(side - 1, 1)), col)
	if side == MAT_CELL:
		img.set_pixel(1, 1, col.lightened(0.35))
	_mat_stamps[key] = img
	return img


## Paints the vent mat: single cells packed over the chimneys' rock. They crowd
## round the top, where the vent water pours out, and thin to bare rock at the foot;
## as the mat grows it fills in and creeps further down.
func _build_mat(mat: float) -> void:
	_mat_img = Image.create(int(SW * FINE), int(SH * FINE), false, Image.FORMAT_RGBA8)
	_feeding.clear_mat()
	var size := MAT_CELL / FINE   # In scene pixels
	var clump := _noise(_cell * 13 + 5, 0.09)
	for vi in _vent_feet.size():
		var top_y := _vent_tops[vi].y
		var tall := _vent_shape[vi].x
		var reach := _mat_reach(mat)
		for row in range(maxi(int(top_y / size), 0), int(SH / size)):
			var y := (row + 0.5) * size
			var rel := (y - top_y) / tall
			if rel < 0.0 or rel > 1.0:
				continue
			var hw := _vent_half_width(vi, rel)
			var cx := _vent_feet[vi].x
			for col in range(maxi(int((cx - hw) / size), 0), mini(int((cx + hw) / size) + 1, int(SW / size))):
				var x := (col + 0.5) * size
				if absf(x - cx) > hw:
					continue
				# The lower limit is ragged: it runs further down in some places.
				var patchy := clump.get_noise_2d(x, y)
				var cover := (0.45 + 0.23 * mat) * smoothstep(0.0, 0.3, reach + patchy * 0.25 - rel) + patchy * 0.3
				var h := _hash(col, row, _cell + 77)
				if float(h % 1000) / 1000.0 < cover:
					_feeding.set_mat(col, row, (h / 1000) % MAT_COLORS.size())
					_paint_mat_cell(row * Feeding.MAT_W + col)
	if _mat_tex == null:
		_mat_tex = ImageTexture.create_from_image(_mat_img)
	else:
		_mat_tex.update(_mat_img)


## Paints mat cell `k` of the mat's picture as it looks now: whole, being eaten or growing back.
func _paint_mat_cell(k: int) -> void:
	if _feeding.mat[k] == 0:
		return
	_mat_img.blit_rect(_mat_stamp(_feeding.mat[k] - 1, _feeding.bite_stage(k)), Rect2i(0, 0, MAT_CELL, MAT_CELL),
			Vector2i(k % Feeding.MAT_W, k / Feeding.MAT_W) * MAT_CELL)


## The vent mat: a crust of chemosynthetic microbes, the vent's plants.
func _draw_vent_mats() -> void:
	var mat := _mat
	if mat < 0.02 or _vent_feet.is_empty():
		if _feeding.mat_count > 0:
			_feeding.clear_mat()
			_mat_step = -1
		return
	var step := ceili(mat * MAT_STEPS)
	if step != _mat_step:
		_mat_step = step
		_build_mat(float(step) / MAT_STEPS)
	elif not _feeding.changed.is_empty() and _time - _mat_painted >= Feeding.TICK_S:
		for k in _feeding.changed:
			_paint_mat_cell(k)
		_mat_tex.update(_mat_img)
		_feeding.changed.clear()
		_mat_painted = _time
	_canvas.draw_texture_rect(_mat_tex, _view_rect(), false)


const MAT_CELL := 4      ## Size of one mat cell, in picture pixels (FINE per scene pixel)
const MAT_STEPS := 40    ## Growth steps the mat is repainted at
const MAT_COLORS := ["#d98436", "#e89c48", "#bf6a2c", "#c97530", "#99522c"]
const MAT_REMAINS := Color("#b9a9c4")  ## What digested mat leaves on the rock
const MAT_SIDES := [4, 3, 2, 0, 0, 1, 2, 3]  ## Size of a mat cell at each Feeding.Bite stage
const MICROBE_COLOR := Color("#a5d67c")
const DIGESTED := Color("#8f9488")  ## What a swallowed cell fades to
const DIV_GAP := 0.7     ## How far each daughter drifts off once parted, in radii


## A cell's picture at a step of its division, on the scene's drawing budget. Until
## it is ready the closest earlier step stands in; the step used comes back with it.
func _cell_picture(type: int, r: int, col: Color, step: int) -> Array:
	if not CellTypes.is_cached(type, r, col, step):
		if _frame_budget <= 0:
			for s in range(step - 1, -1, -1):
				if CellTypes.is_cached(type, r, col, s):
					return [CellTypes.sprite(type, r, col, s), s]
			return []
		_frame_budget -= 1
	return [CellTypes.sprite(type, r, col, step), step]


## How far a cell has divided at a point of its cycle: 0 whole, 0.5 two cells just
## touching, 1 apart; out and back again.
func _division(cycle: float) -> float:
	return minf(smoothstep(0.4, 0.65, cycle), 1.0 - smoothstep(0.75, 1.0, cycle))


## One cell through its division cycle (phase 0..1), swimming towards `heading`: it
## rests, stretches and pinches in the middle, parts into two cells, then the two drift
## back together and merge. One sprite stands for many, so nothing has to vanish to keep
## the number steady. `size` and `shown` (0..1) scale the picture and its opacity.
func _draw_dividing_org(r: Rect2, sc: float, c: Vector2, rad: int, o: Array,
		cycle: float, heading: float, face: float, size: float, shown: float) -> void:
	var p := _division(cycle)
	var fine := int(rad * FINE)
	var steps := CellTypes.DIVIDE_STEPS
	var step := 0
	if p < 0.5:
		step = clampi(int(p / 0.5 * (steps + 1)), 0, steps)
	var pic := _cell_picture(o[Org.TYPE], fine, o[Org.COLOR], step)
	if not pic.is_empty():
		o[Org.LOOK] = [pic[0], o[Org.TYPE]]
	elif o[Org.LOOK].is_empty():
		o[Org.ALPHA] = 0.0   # Nothing to show yet: it fades in once drawn
		return
	# Until its new picture is ready, a creature keeps the one it had.
	var tex: ImageTexture = o[Org.LOOK][0]
	var alpha: float = o[Org.ALPHA] * shown
	if p < 0.5:
		_org_sprite(r, sc, tex, c, 0.0, size, alpha, heading, face)
		return
	var touch := CellTypes.lobe_offset(o[Org.LOOK][1], fine, steps) / FINE
	var off := touch + DIV_GAP * rad * (p - 0.5) / 0.5
	_org_sprite(r, sc, tex, c, off, CellTypes.LOBE * size, alpha, heading, face)
	_org_sprite(r, sc, tex, c, -off, CellTypes.LOBE * size, alpha, heading, face)


## Draws a cell picture `along` scene pixels ahead of `c` in the direction it is
## heading; `face` -1 mirrors it (for cells that stay upright on the ground).
func _org_sprite(r: Rect2, sc: float, tex: ImageTexture, c: Vector2, along: float, scale: float,
		alpha: float, heading: float, face: float, on: CanvasItem = _canvas) -> void:
	if alpha <= 0.01:
		return
	var px := sc / FINE
	var at := r.position + (c * FINE).floor() * px
	on.draw_set_transform(at, heading, Vector2(px * face, px))
	var sz := tex.get_size() * scale
	on.draw_texture_rect(tex, Rect2(Vector2(along * FINE, 0.0) - sz * 0.5, sz), false, Color(1, 1, 1, alpha))
	on.draw_set_transform(Vector2.ZERO)


## Radius a cell creature is drawn at, in scene pixels.
func _cell_radius(o: Array) -> int:
	return 6 + _hash(_cell, o[Org.SEED], 21) % 4


## How far a cell is through its division cycle (0..1). Each divides on its own cycle,
## which stands still during its meals.
func _cell_phase(o: Array) -> float:
	var h := _hash(_cell, o[Org.SEED], 21)
	var period := 16.0 + float((h / 29) % 160) / 10.0
	return fposmod((_time - _feeding.cell(o[Org.SEED]).lag) / period + float((h / 31) % 1000) / 1000.0, 1.0)


## Gives each cell its place on its own path between meals, then lets them all feed.
func _step_feeding(delta: float) -> void:
	var here := {}
	for o in _orgs:
		if o[Org.FORM] != AnimalArt.Form.CELL:
			continue
		here[o[Org.SEED]] = true
		var c := _feeding.cell(o[Org.SEED])
		var h := _hash(_cell, o[Org.SEED], 21)
		c.role = int(AnimalArt.tiers(_biosphere.reg, o[Org.ID]).get("role", 0))
		var soft := _is_soft(o)
		c.body = CellTypes.body_radius(o[Org.TYPE], _cell_radius(o)) if not soft else (_cell_radius(o) * 0.5 + 4.0) * 0.66 * SoftCell.SIZE
		c.stand = (CellTypes.EXTENT[int(o[Org.TYPE]) / 50].y if not soft else 0.95) * c.body - 1.0
		c.undivided = _cell_phase(o) < 0.38
		var px := float(h % (SW - 40)) + 20.0
		var py: float
		var ph := float(h % 628) / 100.0
		var spd := 0.25 + float(h % 50) / 100.0
		if _scene_ocean:
			if _sea_left > 0.0:   # Clear of the rock and the frame, with room to swim
				px = remap(px, 20.0, SW - 20.0, _sea_left + 24.0, SW - 26.0)
			var fl := _floor_y[clampi(int(px), 0, SW - 1)]
			py = _sea_top + 16.0 + float((h / 13) % 1000) / 1000.0 * (fl - _sea_top - 40.0)
			px += sin(_time * spd + ph) * 14.0
			py += cos(_time * spd * 0.8 + ph) * 6.0
			# Nose first, tail behind, the way it is moving
			c.home_heading = Vector2(cos(_time * spd + ph) * 14.0, -sin(_time * spd * 0.8 + ph) * 4.8).angle()
		else:
			px += sin(_time * spd * 0.5 + ph) * 12.0
			c.home_heading = 0.0
			c.home_face = 1.0 if cos(_time * spd * 0.5 + ph) >= 0.0 else -1.0
			py = _floor_y[clampi(int(px), 0, SW - 1)] - c.stand - absf(sin(_time * spd * 2.0 + ph)) * 2.0
		c.home = Vector2(px, py)
		if soft:   # All of it inside the frame, also as two
			var edge := c.body * 2.0
			c.home.x = clampf(px, _sea_left + edge, SW - edge)
			if _scene_ocean:
				c.home.y = clampf(py, _sea_top + edge, maxf(_floor_y[clampi(int(c.home.x), 0, SW - 1)] - edge, _sea_top + edge))
	_feeding.keep_only(here)
	_feeding.step(delta, _scene_ocean, _floor_y, _sea_left, _sea_top)


## One single cell where its meals have taken it, with what it has eaten inside it.
func _draw_cell(r: Rect2, sc: float, o: Array) -> void:
	var c := _feeding.cell(o[Org.SEED])
	if Feeding.is_hidden(c):
		return   # Drawn inside the cell that caught it, if at all
	var rad := float(_cell_radius(o))
	if _is_soft(o):
		rad = c.body   # Drawn by _sync_soft_cells
	else:
		_draw_dividing_org(r, sc, c.pos, int(rad), o, _cell_phase(o), c.heading, c.face, c.scale, c.alpha)
	var alpha: float = o[Org.ALPHA] * c.alpha
	for g in c.gulps:
		var at: Vector2 = c.pos + (g[0] as Vector2).rotated(c.heading)
		_speck(r, sc, at, lerpf(1.5, 0.8, g[1] / Feeding.GULP_S), Color(_food_color(g[2]), alpha * (1.0 - g[1] / Feeding.GULP_S)))
	var reach := (rad + 1.0) * sc
	_hits.append([Rect2(r.position + c.pos * sc - Vector2(reach, reach), Vector2(reach, reach) * 2.0), o[Org.ID]])
	if o[Org.ID] == focus_species:
		_canvas.draw_arc(r.position + c.pos.floor() * sc, (rad + 4.0) * sc, 0.0, TAU, 28, Color(1, 1, 1, 0.55 + 0.35 * sin(_time * 4.0)), 1.5, true)


## The cell that a hunter `c` has caught, over the hunter's body: it turns grey and shrinks away.
func _draw_caught(r: Rect2, sc: float, c: Feeding.Cell) -> void:
	for meal in _orgs:
		if meal[Org.SEED] != c.other or meal[Org.LOOK].is_empty():
			continue
		var p := _feeding.cell(c.other)
		var alpha: float = meal[Org.ALPHA] * p.alpha
		_org_sprite(r, sc, meal[Org.LOOK][0], p.pos, 0.0, p.scale, alpha * (1.0 - p.grey), p.heading, p.face, _front)
		if p.grey > 0.0:
			var tex := CellTypes.sprite(meal[Org.TYPE], int(_cell_radius(meal) * FINE), DIGESTED)
			_org_sprite(r, sc, tex, p.pos, 0.0, p.scale, alpha * p.grey, p.heading, p.face, _front)


## Places the soft predator cells over the scene and sets how each is folded (see SoftCell).
func _sync_soft_cells() -> void:
	var r := _view_rect()
	_soft.position = r.position
	_soft.size = r.size
	var px := r.size.x / SW / FINE
	var n := 0
	for o in _orgs:
		if not _is_soft(o):
			continue
		var c := _feeding.cell(o[Org.SEED])
		if Feeding.is_hidden(c):
			continue
		if n >= _soft.get_child_count():
			var fresh := ColorRect.new()
			fresh.mouse_filter = Control.MOUSE_FILTER_IGNORE
			fresh.material = SoftCell.material()
			_soft.add_child(fresh)
		var box: ColorRect = _soft.get_child(n)
		n += 1
		var radius := c.body * c.scale * FINE
		var p := _division(_cell_phase(o))
		var gap := radius * (smoothstep(0.0, 0.5, p) * SoftCell.LOBE + maxf(p - 0.5, 0.0) * 2.0 * 0.25)
		var half := ceilf(radius * 1.25 + SoftCell.ROOM * FINE + gap)
		box.visible = true
		box.position = ((c.pos * FINE).floor() - Vector2(half, half)) * px
		box.size = Vector2(half, half) * 2.0 * px
		var fold := 0.0
		var mouth := 0.0
		var prey := Vector2.ZERO
		if c.state in [Feeding.State.SWALLOW, Feeding.State.DIGEST] and _feeding.cells.has(c.other):
			var q := _feeding.cell(c.other)
			var k := c.t / Feeding.SWALLOW_S if c.state == Feeding.State.SWALLOW else 1.0
			prey = (q.pos - c.pos) * FINE
			# The skin grows out on both sides of the prey, then closes behind it and rounds off.
			fold = (q.body + 2.5) * FINE * smoothstep(0.1, 0.5, k)
			mouth = q.body * 0.75 * FINE * (1.0 - smoothstep(0.3, 0.62, k))
			if c.state == Feeding.State.DIGEST:
				fold *= 1.0 - smoothstep(0.0, 1.8, c.t)
		var m: ShaderMaterial = box.material
		m.set_shader_parameter("half_size", half)
		m.set_shader_parameter("radius", radius)
		m.set_shader_parameter("wobble", _time * 1.3 + float(o[Org.SEED]) * 2.4)
		m.set_shader_parameter("drift", (c.vel / 16.0).limit_length(1.0) * (1.0 - smoothstep(0.0, 0.3, p)))
		m.set_shader_parameter("split", Vector2(gap, 0.0).rotated(float(_hash(_cell, o[Org.SEED], 23) % 314) / 100.0 if _scene_ocean else 0.0))
		m.set_shader_parameter("lobe", lerpf(1.0, SoftCell.LOBE, smoothstep(0.0, 0.5, p)))
		m.set_shader_parameter("prey", prey)
		m.set_shader_parameter("fold", fold)
		m.set_shader_parameter("mouth", mouth)
		m.set_shader_parameter("tint", SoftCell.body_color(o[Org.COLOR]))
		m.set_shader_parameter("shown", o[Org.ALPHA] * c.alpha)
	for i in range(n, _soft.get_child_count()):
		(_soft.get_child(i) as ColorRect).visible = false


func _is_soft(o: Array) -> bool:
	return o[Org.FORM] == AnimalArt.Form.CELL and SoftCell.is_soft(_biosphere.reg, o[Org.ID])


## What lies in front of the soft cells: what they have swallowed, and the close-up.
func _draw_front() -> void:
	if mode != Mode.CELL or _biosphere == null or _cell < 0:
		return
	var r := _view_rect()
	var sc := r.size.x / SW
	for o in _orgs:
		if o[Org.FORM] == AnimalArt.Form.CELL:
			var c := _feeding.cell(o[Org.SEED])
			if c.state == Feeding.State.SWALLOW or c.state == Feeding.State.DIGEST:
				_draw_caught(r, sc, c)
	if close_up_species >= 0:
		_draw_close_up(r, sc)


## The colour of a kind of food (see Feeding.MICROBE).
func _food_color(kind: int) -> Color:
	return MICROBE_COLOR if kind == Feeding.MICROBE else Color(MAT_COLORS[kind])


## A square speck `size` scene pixels wide, kept to the pictures' pixels.
func _speck(r: Rect2, sc: float, p: Vector2, size: float, col: Color) -> void:
	var px := sc / FINE
	var side := maxf(roundf(size * FINE), 1.0)
	_canvas.draw_rect(Rect2(r.position + (p * FINE - Vector2(side, side) * 0.5).round() * px, Vector2(side, side) * px), col)


## Bites on their way from where they were taken into the cell that took them.
func _draw_crumbs(r: Rect2, sc: float) -> void:
	for b in _feeding.crumbs:
		if _feeding.cells.has(b[1]):
			var k: float = b[2] / Feeding.CRUMB_S
			_speck(r, sc, (b[0] as Vector2).lerp(_feeding.cells[b[1]].pos, k * k), b[4], _food_color(b[3]).lightened(0.2 * (1.0 - k)))


## The loose microbes prey cells live on where there is no mat: tiny rods.
func _draw_microbes(r: Rect2, sc: float) -> void:
	var px := sc / FINE
	for m in _feeding.microbes:
		if m[2] <= 0.0:
			continue
		var at: Vector2 = r.position + ((m[0] as Vector2) * FINE).floor() * px
		var long := Vector2(7, 4) if not _scene_ocean or sin(m[1] * 0.4) > 0.0 else Vector2(4, 7)
		var rim := Color(MICROBE_COLOR.darkened(0.5), m[2])
		_canvas.draw_rect(Rect2(at - (long * 0.5).floor() * px, long * px), rim)
		_canvas.draw_rect(Rect2(at - ((long - Vector2(2, 2)) * 0.5).floor() * px, (long - Vector2(2, 2)) * px), Color(MICROBE_COLOR, m[2]))


func _draw_cell_scene() -> void:
	var env = _biosphere.env
	var font := ThemeDB.fallback_font
	var r := _view_rect()
	var sc := r.size.x / SW
	if _scene_cell != _cell or _scene_tex == null:
		_build_scene()
	_canvas.draw_texture_rect(_scene_tex, r, false)
	var at := func(p: Vector2) -> Vector2: return r.position + Vector2(floorf(p.x), floorf(p.y)) * sc
	if _scene_ocean:
		# Marine snow
		for i in 110:
			var h := _hash(_cell, i, 11)
			var spd := 2.0 + float(h % 40) / 10.0
			var x := float(h % SW) + sin(_time * 0.4 + float(h % 100)) * 3.0
			var y := fposmod(float((h / 7) % SH) + _time * spd, float(SH))
			if y > _sea_top and y < _floor_y[clampi(int(x), 0, SW - 1)]:
				_canvas.draw_rect(Rect2(at.call(Vector2(x, y)), Vector2(sc, sc)), Color(0.85, 0.92, 1.0, 0.25 + float(h % 50) / 100.0))
		# Bubbles rising from the vents
		for vi in _vent_tops.size():
			for b in 6:
				var h := _hash(_cell, vi * 17 + b, 12)
				var life := 70.0 + float(h % 40)
				var ph := fposmod(_time * (12.0 + float(h % 8)) + float(h % 100), life)
				var rad := 2 + h % 4
				var pos := _vent_tops[vi] + Vector2(sin(ph * 0.25 + float(h % 7)) * 6.0 + float(h % 9) - 4.0, -ph - 3.0)
				if pos.y < _sea_top + 4.0:
					continue
				var tex := _bubble_sprite(rad)
				var sz := Vector2(tex.get_width(), tex.get_height()) * sc
				_canvas.draw_texture_rect(tex, Rect2(at.call(pos) - sz * 0.5, sz), false, Color(1, 1, 1, clampf(1.5 - ph / life, 0.0, 1.0)))
	else:
		# Drifting pollen / dust over the land
		for i in 50:
			var h := _hash(_cell, i, 13)
			var x := fposmod(float(h % SW) + _time * (3.0 + float(h % 30) / 10.0), float(SW))
			var y := float((h / 5) % int(SH * 0.7)) + sin(_time * 0.7 + float(h % 60)) * 4.0
			_canvas.draw_rect(Rect2(at.call(Vector2(x, y)), Vector2(sc, sc)), Color(1, 1, 0.85, 0.35 + float(h % 40) / 100.0))
	if _scene_ocean:
		_draw_vent_mats()
	if _sea_left > 0.0:
		_draw_tide_pool(r, sc)
	_draw_microbes(r, sc)
	# Creatures
	_hits.clear()
	_frame_budget = 2
	for o in _orgs:
		if o[Org.FORM] != AnimalArt.Form.CELL:
			_draw_animal(r, sc, o)
			continue
		_draw_cell(r, sc, o)
	_draw_crumbs(r, sc)
	_canvas.draw_rect(r, Color(1, 1, 1, 0.3), false, 1.0)

	# Text: where, what the environment is like, who lives here
	var lat := 90.0 - _uv_of(_biosphere.grid.dirs[_cell]).y * 180.0
	var lon := _uv_of(_biosphere.grid.dirs[_cell]).x * 360.0 - 180.0
	var e: float = env.elev_km[_cell]
	_canvas.draw_string(font, Vector2(r.position.x, 36), "Inside cell %d" % _cell, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(r.position.x, 56), "Lat %.0f° Lon %.0f°  |  %s %.1f km  |  %.0f °C  |  vents %d%%  |  F or Esc returns to the map." % [lat, lon, "sea depth" if e < 0.0 else "elevation", absf(e), env.temp_k[_cell] - 273.15, int(env.vent[_cell] * 100.0)], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.7))
	var who := PackedStringArray()
	var seen := {}
	for o in _orgs:
		seen[o[Org.ID]] = seen.get(o[Org.ID], 0) + 1
	for sp in seen:
		who.append("%s ×%d" % [_biosphere.reg.name_of(sp), seen[sp]])
	if focus_species >= 0 and focus_species < _biosphere.reg.count:
		_canvas.draw_string(font, Vector2(r.position.x, 76), "Ringed in white: %s" % _biosphere.reg.name_of(focus_species), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.9))
	var line := "No life here." if who.is_empty() else "Creatures drawn: " + ", ".join(who) + " (one sprite stands for many)"
	var mat := _mat
	if _scene_ocean and mat >= 0.02 and not _vent_feet.is_empty():
		line += "  |  Vent mat %d%%" % int(mat * 100.0)
	_canvas.draw_string(font, Vector2(r.position.x, r.end.y + 24), line, HORIZONTAL_ALIGNMENT_LEFT, r.size.x, 13, Color.WHITE)
	if _sea_left > 0.0:
		_canvas.draw_string(font, r.position + Vector2(10, 22), _pool_text(), HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 20.0, 14, Color.WHITE)
	if not _orgs.is_empty():
		_canvas.draw_string(font, Vector2(r.position.x, r.end.y + 44), "Click a creature to look inside it.", HORIZONTAL_ALIGNMENT_LEFT, r.size.x, 13, Color(0.55, 0.78, 1.0))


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
	if mode == Mode.CELL:
		return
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
