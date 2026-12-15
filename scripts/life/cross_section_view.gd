extends CanvasLayer
## 2D views (F cycles globe -> side view -> world map -> globe, see main.gd).
## Side view: a slice through the planet along one line of latitude, drawn
## as a strip (longitude across, height up). Shows the sea floor and land, the
## sea level, and the life on each cell (coloured by its dominant species, the
## band's height showing its biomass). Toggled with F in main.gd.

const ControlPanel = preload("res://scripts/control_panel.gd")
const LifePanel = preload("res://scripts/life/life_panel.gd")

enum Mode { SIDE, MAP }
const MAP_W := 512
const MAP_H := 256
const MAX_ZOOM := 40.0
const OUTLINE_ZOOM := 2.5  ## Cell outlines appear from this zoom
const COLUMNS := 360
const LAT_STEP := 5.0
const REFRESH_S := 0.5
const SKY := Color("#10182b")
const SEA := Color(0.10, 0.32, 0.55, 0.85)
const ROCK := Color("#6b5a48")
const ROCK_DARK := Color("#4a3e32")
const SNOW := Color("#e8eef2")

var lat_deg := 0.0
var mode := Mode.SIDE
var _map_tiles := PackedInt32Array()  ## Tile under each map texel
var _map_img: Image
var _map_tex: ImageTexture
var _edge_tex: ImageTexture            ## Cell boundaries (transparent elsewhere)
var _zoom := 1.0
var _centre := Vector2(0.5, 0.5)      ## Visible centre, 0..1 across the map / longitude
var _panning := false
var _canvas: Control
var _biosphere
var _tiles := PackedInt32Array()      ## Tile under each column
var _dominant := PackedInt32Array()
var _biomass := PackedFloat32Array()
var _limbs_only := false
var _timer := 0.0
var mode_life_visible := true  ## Colour cells by their dominant species on the map


func _init() -> void:
	layer = 0
	visible = false
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_view)
	_canvas.gui_input.connect(_on_gui_input)
	_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_canvas)


func open(biosphere, limbs_only: bool, new_mode := Mode.SIDE) -> void:
	_biosphere = biosphere
	if new_mode != mode:
		_zoom = 1.0
		_centre = Vector2(0.5, 0.5)
	mode = new_mode
	if _map_tiles.is_empty():
		_build_map_tiles()
	_limbs_only = limbs_only
	visible = true
	_rebuild_tiles()
	_refresh()


func close() -> void:
	visible = false
	_biosphere = null


func set_biosphere(biosphere) -> void:
	_biosphere = biosphere


func set_limbs_only(v: bool) -> void:
	_limbs_only = v


func move_slice(delta_deg: float) -> void:
	lat_deg = clampf(lat_deg + delta_deg, -90.0, 90.0)
	_rebuild_tiles()
	_canvas.queue_redraw()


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
	elif event is InputEventMouseMotion and _panning:
		var r := _view_rect()
		_centre -= Vector2(event.relative.x / r.size.x, event.relative.y / r.size.y) / _zoom
		_clamp_centre()


func _clamp_centre() -> void:
	var h := 0.5 / _zoom
	_centre.x = clampf(_centre.x, h, 1.0 - h)
	_centre.y = clampf(_centre.y, h, 1.0 - h) if mode == Mode.MAP else 0.5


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


func _process(delta: float) -> void:
	if not visible or _biosphere == null:
		return
	_timer -= delta
	if _timer <= 0.0:
		_refresh()
	_canvas.queue_redraw()  # Hover readout follows the pointer


func _rebuild_tiles() -> void:
	if _biosphere == null:
		return
	var grid = _biosphere.grid
	var lat := deg_to_rad(lat_deg)
	_tiles.resize(COLUMNS)
	var prev := -1
	for x in COLUMNS:
		var lon := ((float(x) + 0.5) / COLUMNS - 0.5) * TAU
		var d := Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
		prev = grid.nearest(d, prev)
		_tiles[x] = prev


func _refresh() -> void:
	_timer = REFRESH_S
	if _biosphere == null:
		return
	_dominant = _biosphere.tile_dominant(_limbs_only)
	_biomass = _biosphere.tile_biomass(_limbs_only)
	if mode == Mode.MAP:
		_paint_map()


func _build_map_tiles() -> void:
	var grid = _biosphere.grid
	_map_tiles.resize(MAP_W * MAP_H)
	var prev := -1
	for y in MAP_H:
		var lat := (0.5 - (float(y) + 0.5) / MAP_H) * PI
		for x in MAP_W:
			var lon := ((float(x) + 0.5) / MAP_W - 0.5) * TAU
			prev = grid.nearest(Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)), prev)
			_map_tiles[y * MAP_W + x] = prev
	var edges := Image.create(MAP_W, MAP_H, false, Image.FORMAT_RGBA8)
	var edge_c := Color(0, 0, 0, 0.55)
	for y in MAP_H - 1:
		for x in MAP_W - 1:
			var t := _map_tiles[y * MAP_W + x]
			if t != _map_tiles[y * MAP_W + x + 1] or t != _map_tiles[(y + 1) * MAP_W + x]:
				edges.set_pixel(x, y, edge_c)
	_edge_tex = ImageTexture.create_from_image(edges)


func _paint_map() -> void:
	var env = _biosphere.env
	if _map_img == null:
		_map_img = Image.create(MAP_W, MAP_H, false, Image.FORMAT_RGBA8)
		_map_tex = ImageTexture.create_from_image(_map_img)
	var shown := mode_life_visible
	for i in _map_tiles.size():
		var t := _map_tiles[i]
		var e: float = env.elev_km[t]
		var c: Color
		if e < 0.0:
			c = Color("#1c4f86").lerp(Color("#07162e"), clampf(-e / 6.0, 0.0, 1.0))
		else:
			c = Color("#5f8a4a").lerp(Color("#8a7458"), clampf(e / 2.5, 0.0, 1.0)).lerp(SNOW, clampf((e - 3.0) / 3.0, 0.0, 1.0))
		if env.ice[t] > 0.3:
			c = c.lerp(SNOW, 0.85)
		if shown and t < _dominant.size() and _dominant[t] >= 0:
			var sp: Color = _biosphere.reg.color(_dominant[t])
			c = c.lerp(sp, clampf(0.6 + _biomass[t], 0.6, 0.95))
		_map_img.set_pixel(i % MAP_W, i / MAP_W, c)
	_map_tex.update(_map_img)


func _plot_rect() -> Rect2:
	var s := _canvas.size
	var left := ControlPanel.PANEL_WIDTH + 24.0
	var right := LifePanel.PANEL_WIDTH + 24.0
	return Rect2(left, 90.0, maxf(s.x - left - right, 100.0), maxf(s.y - 90.0 - 70.0, 100.0))


func _draw_map() -> void:
	var font := ThemeDB.fallback_font
	var mr := _view_rect()
	if _map_tex != null:
		var vis := Vector2(MAP_W, MAP_H) / _zoom
		var src := Rect2(Vector2(_centre.x * MAP_W, _centre.y * MAP_H) - vis * 0.5, vis)
		_canvas.draw_texture_rect_region(_map_tex, mr, src)
		if _zoom >= OUTLINE_ZOOM and _edge_tex != null:
			_canvas.draw_texture_rect_region(_edge_tex, mr, src)
	_canvas.draw_rect(mr, Color(1, 1, 1, 0.35), false, 1.0)
	var ly := mr.position.y + ((90.0 - lat_deg) / 180.0 - _centre.y + 0.5 / _zoom) * _zoom * mr.size.y
	if ly >= mr.position.y and ly <= mr.end.y:
		_canvas.draw_line(Vector2(mr.position.x, ly), Vector2(mr.end.x, ly), Color(1, 1, 1, 0.5), 1.0)
	_canvas.draw_string(font, Vector2(mr.position.x, 36), "World map", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(mr.position.x, 58), "Wheel zooms (%.1fx, cell outlines from %.1fx), drag pans. Colour = dominant species; deep blue = deep sea, white = ice and peaks. F returns to the globe." % [_zoom, OUTLINE_ZOOM], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))
	var m := _canvas.get_local_mouse_position()
	if mr.has_point(m) and _biosphere != null:
		var uv := _uv_at(m, mr)
		var t := _map_tiles[clampi(int(uv.y * MAP_H), 0, MAP_H - 1) * MAP_W + clampi(int(uv.x * MAP_W), 0, MAP_W - 1)]
		var e: float = _biosphere.env.elev_km[t]
		var line := "Cell %d  Lat %.0f° Lon %.0f°  %s %.1f km" % [t, 90.0 - uv.y * 180.0, uv.x * 360.0 - 180.0, "depth" if e < 0.0 else "elevation", absf(e)]
		var top_sp: Vector2 = _biosphere.tile_top(t, _limbs_only)
		if top_sp.x >= 0:
			line += "  |  %s (%d%%)" % [_biosphere.reg.name_of(int(top_sp.x)), int(top_sp.y * 100.0)]
		else:
			line += "  |  no life"
		_canvas.draw_string(font, Vector2(mr.position.x, mr.end.y + 24), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)


func _draw_view() -> void:
	var s := _canvas.size
	_canvas.draw_rect(Rect2(Vector2.ZERO, s), SKY)
	if _biosphere == null:
		return
	if mode == Mode.MAP:
		_draw_map()
		return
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
		var bottom := r.end.y
		if e < 0.0:
			_canvas.draw_rect(Rect2(x0, sea_y, x1 - x0, top - sea_y), SEA)
		var rock := ROCK.lerp(SNOW, clampf(e / 6.0, 0.0, 1.0)) if e > 0.0 else ROCK_DARK
		if env.ice[t] > 0.3 and e >= 0.0:
			rock = SNOW
		_canvas.draw_rect(Rect2(x0, top, x1 - x0, bottom - top), rock)
		# Life: a band of the dominant species' colour, taller with more biomass.
		var sp := _dominant[t] if t < _dominant.size() else -1
		if sp >= 0:
			var v := clampf(log(maxf(_biomass[t], 0.003) / 0.003) / log(1.0 / 0.003), 0.0, 1.0)
			var h := 4.0 + 26.0 * v
			var c: Color = _biosphere.reg.color(sp)
			if e < 0.0:
				_canvas.draw_rect(Rect2(x0, top - h, x1 - x0, h), c)  # Sits on the sea floor
			else:
				_canvas.draw_rect(Rect2(x0, top - h, x1 - x0, h), c)
	if _zoom >= OUTLINE_ZOOM:  # Cell boundaries: where the slice passes into the next cell
		for x in range(first + 1, last + 1):
			if _tiles[x] != _tiles[x - 1]:
				var bx: float = x_of.call(x)
				if bx > r.position.x and bx < r.end.x:
					_canvas.draw_line(Vector2(bx, r.position.y), Vector2(bx, r.end.y), Color(1, 1, 1, 0.35), 1.0)
	# Sea surface line and frame.
	_canvas.draw_line(Vector2(r.position.x, sea_y), Vector2(r.end.x, sea_y), Color(0.6, 0.8, 1.0, 0.8), 1.0)
	_canvas.draw_rect(r, Color(1, 1, 1, 0.35), false, 1.0)
	_canvas.draw_string(font, Vector2(r.end.x + 4, sea_y + 4), "sea level", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.6, 0.8, 1.0))
	var step := 2.0 if hi - lo > 12.0 else 1.0
	var k := ceilf(lo / step) * step
	while k <= hi:
		var yy: float = y_of.call(k)
		_canvas.draw_string(font, Vector2(r.position.x - 4, yy + 4), "%+.0f km" % k, HORIZONTAL_ALIGNMENT_RIGHT, 0, 10, Color(1, 1, 1, 0.55))
		k += step
	for lon_mark in [-180, -90, 0, 90, 180]:
		var xx: float = x_of.call(0) + (float(lon_mark) + 180.0) / 360.0 * r.size.x * _zoom
		if xx < r.position.x - 1.0 or xx > r.end.x + 1.0:
			continue
		_canvas.draw_string(font, Vector2(xx - 20, r.end.y + 16), "%d°" % lon_mark, HORIZONTAL_ALIGNMENT_CENTER, 40, 11, Color(1, 1, 1, 0.6))

	_canvas.draw_string(font, Vector2(r.position.x, 36), "Side view: slice at latitude %.0f°" % lat_deg, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	_canvas.draw_string(font, Vector2(r.position.x, 58), "Wheel zooms (%.1fx, cell boundaries from %.1fx), drag pans, Up/Down moves the slice. F returns to the globe." % [_zoom, OUTLINE_ZOOM], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.65))

	# Hover readout
	var m := _canvas.get_local_mouse_position()
	if r.has_point(m):
		var x := clampi(int(_uv_at(m, r).x * COLUMNS), 0, COLUMNS - 1)
		var t := _tiles[x]
		var lon := (float(x) + 0.5) / COLUMNS * 360.0 - 180.0
		var line := "Cell %d  Lon %.0f°  %s %.1f km" % [t, lon, "depth" if env.elev_km[t] < 0.0 else "elevation", absf(env.elev_km[t])]
		var top_sp: Vector2 = _biosphere.tile_top(t, _limbs_only)
		if top_sp.x >= 0:
			line += "  |  %s (%d%% of biomass here)" % [_biosphere.reg.name_of(int(top_sp.x)), int(top_sp.y * 100.0)]
		else:
			line += "  |  no life"
		_canvas.draw_line(Vector2(m.x, r.position.y), Vector2(m.x, r.end.y), Color(1, 1, 1, 0.3), 1.0)
		_canvas.draw_string(font, Vector2(r.position.x, r.end.y + 40), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
