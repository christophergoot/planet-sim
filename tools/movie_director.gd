extends Node
## Directs the film made by tools/make_movie.gd: steps the planet, places the camera, cuts
## between the views, draws the captions and hands out the finished frames.
## Runs after the main scene each frame (process_priority).

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const AnimalArt = preload("res://scripts/life/animal_art.gd")
const CreatureViewer = preload("res://scripts/life/creature_viewer.gd")
const FamilyTreeView = preload("res://scripts/life/family_tree_view.gd")
const HazardFlash = preload("res://scripts/hazard_flash.gd")
const CrossSectionView = preload("res://scripts/life/cross_section_view.gd")

const FPS := 30.0
const FADE := 9                 ## Frames of fade at each end of a cut
const EFFECT_PACE := 14.0       ## Disasters play this much faster than in the app (they take minutes there)
const MAJOR_GAP_S := 40.0
const SPIN := 0.16              ## Radians per second the planet turns under the camera
const AIM_FRAMES := 260          ## Frames over which the planet turns towards a coming impact
const CAMERA_YAW_DEG := 58.0
const INK := Color(0.93, 0.95, 1.0)
const DIM := Color(0.68, 0.73, 0.82)
const BARE := Color("#8d7660")
const BLOOM := Color("#2cc7a6")
const CRUST := Color("#a08a3e")
const GREEN := Color("#3f8f35")
const ACCENT := Color("#ffb45c")

var main: Node
var args := {}
var story := {}

var _shots: Array = []          ## {"start","frames","hold"?,"sim0"}: runs of simulated frames and holds, in film order
var _total := 0
var _frame := -1                ## Film frame being made
var _boot := 0
var _sim_frame := 0             ## Simulated frames so far
var _from := 0
var _to := 1 << 30
var _stills := {}
var _scout := false
var _hold_open := -1
var _drew := false

var _ui: CanvasLayer
var _draw: Control
var _map: Control
var _black: ColorRect
var _viewer
var _tree
var _tree_layer: CanvasLayer
var _font: Font
var _bold: Font
var _prev_elev := PackedFloat32Array()
var _next_elev := PackedFloat32Array()
var _elev_step := 0
var _version := -1
var _map_col := PackedColorArray()
var _map_hue := PackedColorArray()
var _strikes: Array = []
var _centred := false              ## The globe sits in the middle of the frame, not beside the words
var _aim_from := 0.0
var _aim_to := 0.0
var _life_col := PackedColorArray()
var _look := {"temp": 288.0, "species": 0.0, "o2": 0.0, "co2": 0.0}
var _turn := 0.0
var _zoom := 3.0
var _mix := 0.0
var _history: Array = []
var _met := {}


func _ready() -> void:
	process_priority = 1000
	story = JSON.parse_string(FileAccess.get_file_as_string(args["story"]))
	_scout = args.has("scout")
	_from = int(args.get("from", "0"))
	_to = int(args.get("to", str(1 << 30)))
	for s in String(args.get("shots", "")).split(",", false):
		_stills[int(s)] = true
	_font = _face(400)
	_bold = _face(650)
	_build_ui()
	main._life_panel.process_mode = Node.PROCESS_MODE_DISABLED


func _face(weight: int) -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Inter", "DejaVu Sans"])
	f.font_weight = weight
	return f


func _myr(sim_frame: int) -> float:
	return sim_frame * float(story["years_per_frame"]) / 1.0e6


func _plan() -> void:
	var per: float = float(story["years_per_frame"]) / 1.0e6
	var last := int(round(float(story["end"]) / 1.0e6 / per))
	var holds: Array = [] if _scout else story.get("holds", []).duplicate()
	holds.sort_custom(func(x, y): return x["at"] < y["at"])
	var at := 0
	for h in holds:
		var s := clampi(int(round(float(h["at"]) / per)), 0, last)
		if s > at:
			_add_shot({"frames": s - at, "sim0": at})
			at = s
		_add_shot({"frames": int(round(float(h["s"]) * FPS)), "sim0": at, "hold": h})
	if last > at:
		# Any hold at the very end comes after the last simulated frame, so this is only for stories without one.
		_add_shot({"frames": last - at, "sim0": at})


func _add_shot(s: Dictionary) -> void:
	s["start"] = _total
	_total += s["frames"]
	_shots.append(s)


func _begin() -> void:
	var cfg = PlanetConfig.new()
	for k in story["planet"]:
		cfg.set(k, story["planet"][k])
	cfg.tide_exaggeration = 1.0   # Display only: the tides would race round the globe at this pace
	main.cfg = cfg
	main._panel.show_setup(cfg)
	var bio: Resource = main._bio_cfg.duplicate()
	bio.rng_seed = int(story["seed"])
	bio.frame_budget_ms = 1.0e9   # Every frame finishes its work, however slow the machine
	bio.catch_up_budget_ms = 1.0e9
	main._bio_cfg = bio
	main._regenerate_planet()
	main._lock_in()
	main._time_scale = float(story["years_per_frame"]) * FPS * PlanetConfig.YEAR_S
	main.process_priority = 0
	for n in [main._panel, main._life_panel]:
		n.visible = false
	for c in main.get_children():
		if c is CanvasLayer and c.layer == 10:
			c.visible = false   # The music button
	main._sun.light.shadow_enabled = false   # Hardly seen with the star behind the camera, and slow to draw
	main.set_process(false)
	main._life_panel._mode.select(0)
	# Bare rock where the app paints meadows: the film shows life itself (_paint_life)
	var ground := PackedVector3Array()
	for c: Color in [PlanetGenerator.C_DEEP, PlanetGenerator.C_SHELF, PlanetGenerator.C_SEABED_SAND, Color("#a8937a"),
			BARE, BARE.darkened(0.12), PlanetGenerator.C_ROCK, PlanetGenerator.C_HIGH_ROCK]:
		var lin := c.srgb_to_linear()
		ground.append(Vector3(lin.r, lin.g, lin.b))
	main._planet_mat.set_shader_parameter("land_colors", ground)
	main._clouds.material_override.set_shader_parameter("rain_tint", Color(0.42, 0.46, 0.54))
	_prev_elev = main._terrain_elev
	_next_elev = main._terrain_elev
	_version = main._biosphere.terrain_version
	_plan()
	if args.has("plan") or _scout:
		print("film: %d frames, %.1f s" % [_total, _total / FPS])


func _process(_delta: float) -> void:
	# The engine's first few frame times vary, and the planet's history hangs on every step:
	# wait until they settle, and step the planet by the same time always.
	_boot += 1
	if _boot < 15:
		return
	if _boot == 15:
		_begin()
		return
	# The frame directed last time has been drawn by now.
	if _drew:
		_save()
	_frame += 1
	while not _scout and _frame < _from and _stills.is_empty() and _is_hold(_frame):
		_frame += 1             # Nothing happens on the planet in a hold: skip it
	if _frame >= _total or _frame >= _to or (not _stills.is_empty() and _frame > _stills.keys().max()):
		get_tree().quit()
		return
	var shot := _shot_at(_frame)
	var wanted: bool = not _scout and (_stills.has(_frame) if not _stills.is_empty() else _frame >= _from)
	# Views are readied a little before they are filmed, so nothing is caught half way.
	RenderingServer.render_loop_enabled = wanted
	var k: int = _frame - int(shot["start"])
	if shot.has("hold"):
		_freeze(true)
		if wanted:
			_hold(shot, k)
	else:
		_close_hold()
		_freeze(false)
		_step(1.0 / FPS)
		if not _scout:
			_film(wanted)
	if wanted:
		_black.color.a = _fade(shot, k)
		_draw.queue_redraw()
	_drew = wanted


func _shot_at(f: int) -> Dictionary:
	for s in _shots:
		if f < int(s["start"]) + int(s["frames"]):
			return s
	return _shots[-1]


func _is_hold(f: int) -> bool:
	return f < _total and _shot_at(f).has("hold")


func _save() -> void:
	var img := get_viewport().get_texture().get_image()
	if not _stills.is_empty():
		img.save_png("%s/%05d.png" % [args["out"], _frame])
		return
	img.save_jpg("%s/%05d.jpg" % [args["out"], _frame], 0.97)


func _fade(shot: Dictionary, k: int) -> float:
	var n := int(shot["frames"])
	var a := 0.0
	if k < FADE and shot["start"] > 0:
		a = 1.0 - float(k + 1) / FADE
	elif n - 1 - k < FADE and _shots[-1] != shot:
		a = 1.0 - float(n - 1 - k) / FADE
	if _shots[-1] == shot:
		a = maxf(a, 1.0 - float(n - 1 - k) / 30.0)
	if int(shot["start"]) == 0:
		a = maxf(a, 1.0 - float(k) / 30.0)
	if not shot.has("hold"):
		# A cut between globe and map
		var myr := _myr(_sim_frame)
		for v in story["views"]:
			var d := absf(float(v["at"]) - myr) / (float(story["years_per_frame"]) / 1.0e6)
			if d < FADE and v.get("cut", false):
				a = maxf(a, 1.0 - d / FADE)
	return clampf(a, 0.0, 1.0)


# --- The planet ---------------------------------------------------------------------

func _freeze(on: bool) -> void:
	main._planet_pivot.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT


## One simulated frame: the main scene's own step, then what the film shows of it.
func _step(delta: float) -> void:
	main._mouse_on_planet = false
	main._terrain_cooldown = 1.0e9   # The film draws the terrain itself, smoothly
	main._hazard_gap = minf(main._hazard_gap, MAJOR_GAP_S)
	var before: int = main._events.size()
	main._process(delta)
	for p in main._playing:
		if is_instance_valid(p["node"]):
			p["node"]._process(delta * (EFFECT_PACE - 1.0))
	for fx in _strikes:
		if is_instance_valid(fx):
			fx._process(delta * (EFFECT_PACE - 1.0))
	main._scars.advance(delta * (EFFECT_PACE - 1.0), main._planet_mat)
	_sim_frame += 1
	var b = main._biosphere
	if b.terrain_version != _version:
		_version = b.terrain_version
		_prev_elev = _next_elev
		_next_elev = b.plates.elev.duplicate()
		_elev_step = 0
	_elev_step += 1
	_look["temp"] = lerpf(_look["temp"], main._climate["t_global"], 1.0 if _sim_frame < 3 else 0.06)
	_look["species"] = b.living_species()
	_look["o2"] = b.o2_percent
	_look["co2"] = b.co2_percent
	if _sim_frame % 4 == 0:
		_history.append([_myr(_sim_frame), float(b.living_species()), float(_look["temp"])])
	if _sim_frame % 100 == 0:   # The same in every run of a story, or parts of the film would not match
		print("check %d %d %d" % [_sim_frame, b.reg.count, hash(b.slot_biomass)])
	if _scout:
		_report(before)


func _view_now() -> Dictionary:
	var myr := _myr(_sim_frame)
	var v: Dictionary = story["views"][0]
	for x in story["views"]:
		if float(x["at"]) <= myr:
			v = x
	return v


## Camera, light and terrain for the globe; colours for the map.
func _film(wanted: bool) -> void:
	var v := _view_now()
	_turn_globe()
	_zoom = lerpf(_zoom, float(v.get("zoom", 3.0)), 0.02) if _sim_frame > 2 else float(v.get("zoom", 3.0))
	_mix = 1.0
	var map: bool = v.get("view", "globe") == "map"
	_map.visible = map
	if map:
		_paint_map()
	else:
		_paint_life()
	if not wanted:
		return
	get_viewport().disable_3d = map
	if map:
		_map.queue_redraw()
		return
	_pose_globe()


## Turns the planet, bringing the place of a coming impact round to the camera in time.
func _turn_globe() -> void:
	for x in story.get("strikes", []):
		var left := roundi(float(x["at"]) * 1.0e6 / float(story["years_per_frame"])) - _sim_frame
		if left < 0 or left > AIM_FRAMES:
			continue
		var lat := deg_to_rad(float(x["lat"]))
		var lon := deg_to_rad(float(x["lon"]))
		var d := Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
		if left == AIM_FRAMES:
			_aim_from = _turn
			_aim_to = _turn + fposmod(deg_to_rad(CAMERA_YAW_DEG) - atan2(d.x, d.z) - _turn, TAU)
		if left == 0 and x.get("draw", false):
			# The app only shows a few disasters, in turns. This one happened all the same.
			var fx = HazardFlash.new()
			main._planet_pivot.add_child(fx)
			fx.setup(d, main._vis_radius(), "impact", 1.0, {"angle": float(x["reach"])})
			_strikes.append(fx)
			main._scars.add(d, HazardFlash.drawn_reach(float(x["reach"])) * 0.9, "impact", fx.life_s() * 0.7)
		_turn = lerpf(_aim_from, _aim_to, smoothstep(0.0, 1.0, 1.0 - float(left) / AIM_FRAMES))
		return
	_turn += SPIN / FPS


func _pose_globe() -> void:
	# At most a plate step apart: blend, so continents glide instead of jumping
	var f := clampf(_elev_step / 4.0, 0.0, 1.0)
	var elev := _next_elev
	if f < 1.0 and _prev_elev.size() == _next_elev.size():
		elev = _next_elev.duplicate()
		for i in elev.size():
			elev[i] = lerpf(_prev_elev[i], _next_elev[i], f)
	main._show_terrain(elev)
	main._spin_angle = fposmod(_turn, TAU)
	main._planet_pivot.rotation.y = main._spin_angle
	main._orbit_m = fposmod(deg_to_rad(-20.0 - main.cfg.perihelion_deg), TAU)   # The same season throughout
	for m in main._moons:
		m.angle = 2.1 + _turn * 0.35
		m._place()
	main._update_sky()
	main._zoom = _zoom
	main._follow = false
	# The star shines from the right and a little behind the camera
	main._view_basis = Basis(Vector3.UP, deg_to_rad(CAMERA_YAW_DEG)) * Basis(Vector3.RIGHT, -deg_to_rad(14.0))
	main._update_camera()
	main._camera.h_offset = 0.0 if _centred else float(story.get("shift", 0.0))
	for mat in [main._planet_mat, main._ocean.shader_material]:
		mat.set_shader_parameter("life_mix", _mix)


## Life on the globe as it might look from space: seas tinted by their microbes, bare rock that
## turns green where plants live and ochre where only other life does. Written over the app's
## overlay texture, which main.gd leaves alone while its overlay is off.
func _paint_life() -> void:
	var b = main._biosphere
	var o = main._overlay
	var all: PackedFloat32Array = b.tile_biomass(false)
	var plants: PackedFloat32Array = b.tile_plant_biomass()
	var first: bool = _life_col.size() != all.size()
	_life_col.resize(all.size())
	for t in all.size():
		var c := Color(BARE, 0.0)
		var m := all[t]
		var amount := clampf(log(maxf(m, 0.003) / 0.003) / log(1.0 / 0.003), 0.0, 1.0)
		if b.env.is_ocean[t] == 1:
			c = Color(BLOOM, 0.5 * amount)
		elif m > 0.0:
			var g := clampf(log(maxf(plants[t], 0.003) / 0.003) / log(0.5 / 0.003), 0.0, 1.0)
			c = CRUST.lerp(GREEN, g)
			c.a = clampf(maxf(amount * 0.6, g), 0.0, 0.9)
		c = c if first else _life_col[t].lerp(c, 0.12)
		_life_col[t] = c
		o._put(t, c, c.a)
	var tr: PackedInt32Array = o._tile_rgba.to_int32_array()
	var data := PackedInt32Array()
	data.resize(o.W * o.H)
	var tt: PackedInt32Array = o._texel_tile
	for p in tt.size():
		data[p] = tr[tt[p]]
	o._img.set_data(o.W, o.H, false, Image.FORMAT_RGBA8, data.to_byte_array())
	o.texture.update(o._img)


# --- The map ------------------------------------------------------------------------

func _paint_map() -> void:
	var b = main._biosphere
	var fv = main._flat_view
	if fv._cell_poly.is_empty():
		fv._biosphere = b
		fv._build_cells()
		fv._biosphere = null
	var dom: PackedInt32Array = b.tile_dominant(false)
	var mass: PackedFloat32Array = b.tile_biomass(false)
	var env = b.env
	var first: bool = _map_col.size() != env.count
	_map_col.resize(env.count)
	_map_hue.resize(env.count)
	for t in env.count:
		var e: float = env.elev_km[t]
		var c: Color
		var sea: bool = b.env.is_ocean[t] == 1
		if sea:
			c = Color("#1b4a80").lerp(Color("#0a1f40"), clampf(-e / 6.0, 0.0, 1.0))
		else:
			c = Color("#a08c6c").lerp(Color("#7d6750"), clampf(e / 4.0, 0.0, 1.0))
		# The species' colours ease in, the terrain doesn't: it would smear as the continents drift
		var hue := Color(0, 0, 0, 0)
		if dom[t] >= 0:
			hue = b.reg.color(dom[t])
			hue.a = clampf(0.6 + mass[t] * 0.3, 0.6, 0.9)
		hue = hue if first else _map_hue[t].lerp(hue, 0.3)
		_map_hue[t] = hue
		# Land is bright and the sea deep, so the continents can be told apart under the colours
		c = c.lerp(Color(hue, 1.0).darkened(0.55), hue.a * 0.55) if sea else c.lerp(Color(hue, 1.0).lightened(0.25), hue.a)
		if env.ice[t] > 0.3:
			c = c.lerp(Color("#e8eef2"), 0.55 if sea else 0.75)
		_map_col[t] = c


func _draw_map() -> void:
	var fv = main._flat_view
	_map.draw_rect(Rect2(Vector2.ZERO, _map.size), Color("#070b16"))
	var w := 1140.0
	var r := Rect2((_map.size.x - w) * 0.5, 124.0, w, w * 0.5)
	for t in _map_col.size():
		var poly: PackedVector2Array = fv._cell_poly[t]
		for shift in [-1.0, 0.0, 1.0]:
			if fv._cell_box[t * 4 + 2] + shift < 0.0 or fv._cell_box[t * 4] + shift > 1.0:
				continue
			var pts := PackedVector2Array()
			for q in poly:
				pts.append(r.position + Vector2(q.x + shift, q.y) * r.size)
			_map.draw_colored_polygon(pts, _map_col[t])
	_map.draw_rect(Rect2(0, 0, r.position.x, _map.size.y), Color("#070b16"))
	_map.draw_rect(Rect2(r.end.x, 0, _map.size.x, _map.size.y), Color("#070b16"))
	_map.draw_rect(Rect2(0, 0, _map.size.x, r.position.y), Color("#070b16"))
	_map.draw_rect(Rect2(0, r.end.y, _map.size.x, _map.size.y), Color("#070b16"))
	_map.draw_rect(r, Color(1, 1, 1, 0.25), false, 1.5)


# --- Holds --------------------------------------------------------------------------

func _close_hold() -> void:
	if _hold_open < 0:
		return
	_hold_open = -1
	_viewer.close_viewer()
	_viewer.visible = false
	_tree_layer.visible = false
	main._flat_view.close()
	main._flat_view.transform = Transform2D.IDENTITY


func _species_for(h: Dictionary) -> int:
	if h.has("species"):
		return int(h["species"])
	# None named: the most abundant
	var mass := {}
	var b = main._biosphere
	for i in b.slot_species.size():
		if b.slot_species[i] >= 0:
			mass[b.slot_species[i]] = mass.get(b.slot_species[i], 0.0) + b.slot_biomass[i]
	var best := -1
	for id in mass:
		if best < 0 or mass[id] > mass[best]:
			best = id
	return best


func _hold(shot: Dictionary, k: int) -> void:
	var h: Dictionary = shot["hold"]
	var b = main._biosphere
	var fresh: bool = _hold_open != int(shot["start"])
	if fresh:
		_close_hold()
		_hold_open = int(shot["start"])
		if h.has("species"):
			var id := int(h["species"])
			print("hold %s: %s alive=%s %s" % [h["at"], h["type"], b.reg.is_alive(id), SpeciesTraits.profile(b.reg, id)])
	_map.visible = false
	get_viewport().disable_3d = h["type"] in ["creature", "cell", "tree"]
	match h["type"]:
		"title", "end":
			_turn += SPIN / FPS
			_zoom = lerpf(3.9, 3.0, smoothstep(0.0, 1.0, float(k) / float(shot["frames"]))) if h["type"] == "title" else _zoom
			main._clouds.advance(1.0 / FPS)
			_centred = true
			_pose_globe()
			_centred = false
		"creature":
			if fresh:
				_viewer.show_species(b.reg, _species_for(h))
				_viewer.set_process(false)
				_viewer._dist *= float(h.get("dist", 1.0))
			_viewer._yaw = CreatureViewer.YAW + float(k) / FPS * 0.22
			_viewer._apply()
		"cell":
			if fresh:
				seed(int(h["at"]))
				main._show_species_2d(_species_for(h))
				if h.has("cell"):
					main._flat_view.open_cell(int(h["cell"]))
				main._flat_view.focus_species = -1
				main._flat_view.left_panel = null
			var r: Rect2 = main._flat_view._view_rect()
			var s := get_viewport().get_visible_rect().size.x / r.size.x * (1.0 + 0.05 * float(k) / float(shot["frames"]))
			var mid := get_viewport().get_visible_rect().size * 0.5
			main._flat_view.transform = Transform2D(0.0, Vector2(s, s), 0.0, mid - (r.position + r.size * 0.5) * s)
		"tree":
			if fresh:
				_tree.refresh(b)
				_tree_layer.visible = true
			_tree.queue_redraw()


# --- Words --------------------------------------------------------------------------

func _build_ui() -> void:
	var ml := CanvasLayer.new()
	ml.layer = 20
	add_child(ml)
	_map = Control.new()
	_map.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map.draw.connect(_draw_map)
	_map.visible = false
	ml.add_child(_map)
	_tree_layer = CanvasLayer.new()
	_tree_layer.layer = 21
	_tree_layer.visible = false
	add_child(_tree_layer)
	var back := ColorRect.new()
	back.color = Color(0.04, 0.05, 0.08)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tree_layer.add_child(back)
	_tree = FamilyTreeView.new()
	_tree.position = Vector2(40, 122)
	_tree.size = Vector2(1520, 590)
	_tree_layer.add_child(_tree)
	var vl := CanvasLayer.new()
	vl.layer = 22
	add_child(vl)
	_viewer = CreatureViewer.new()
	_viewer.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_viewer.set_anchors_preset(Control.PRESET_FULL_RECT)
	vl.add_child(_viewer)
	_viewer._title.get_parent().visible = false
	_viewer._sub.visible = false
	_viewer._cam.fov = 32.0
	_ui = CanvasLayer.new()
	_ui.layer = 50
	add_child(_ui)
	_black = ColorRect.new()
	_black.color = Color(0, 0, 0, 0)
	_black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_black)
	_draw = Control.new()
	_draw.set_anchors_preset(Control.PRESET_FULL_RECT)
	_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw.draw.connect(_draw_words)
	_ui.add_child(_draw)


func _text(p: Vector2, s: String, size: int, c: Color, bold := false, align := HORIZONTAL_ALIGNMENT_LEFT, w := -1.0) -> void:
	var f := _bold if bold else _font
	_draw.draw_string_outline(f, p, s, align, w, size, 8, Color(0, 0, 0, 0.55 * c.a))
	_draw.draw_string(f, p, s, align, w, size, c)


static func _age(myr: float) -> String:
	return "%.0f million years" % myr if myr < 999.5 else "%.2f billion years" % (myr / 1000.0)


## Shade behind the words, so they read over snow as well as space.
func _shade(top: float, bottom: float, a0: float, a1: float) -> void:
	var w := _draw.size.x
	var c0 := Color(0.01, 0.015, 0.03, a0)
	var c1 := Color(0.01, 0.015, 0.03, a1)
	_draw.draw_polygon(PackedVector2Array([Vector2(0, top), Vector2(w, top), Vector2(w, bottom), Vector2(0, bottom)]),
			PackedColorArray([c0, c0, c1, c1]))


func _draw_words() -> void:
	if _shots.is_empty() or _frame < 0:
		return
	var shot := _shot_at(_frame)
	var k: int = _frame - int(shot["start"])
	var t := float(k) / FPS
	var span := float(shot["frames"]) / FPS
	var h: Dictionary = shot.get("hold", {})
	var size := _draw.size
	var type: String = h.get("type", "")
	if type == "title" or type == "end":
		var a := smoothstep(0.8, 2.0, t) * (1.0 - smoothstep(span - 0.8, span - 0.1, t))
		_shade(0.0, size.y, 0.25 * a, 0.5 * a)
		_text(Vector2(0, size.y * 0.46), h["title"], 78, Color(INK, a), true, HORIZONTAL_ALIGNMENT_CENTER, size.x)
		var y := size.y * 0.46 + 62.0
		for line in String(h["text"]).split("\n"):
			_text(Vector2(0, y), line, 28, Color(DIM.lightened(0.3), a), false, HORIZONTAL_ALIGNMENT_CENTER, size.x)
			y += 42.0
		return
	_shade(size.y - 260.0, size.y, 0.0, 0.88)
	_shade(0.0, 150.0, 0.6, 0.0)
	_draw_timeline(size)
	if not h.is_empty():
		_caption(size, h, t, span)
		return
	var myr := _myr(_sim_frame)
	for c in story["captions"]:
		var age := (myr - float(c["at"])) / float(story["years_per_frame"]) * 1.0e6 / FPS
		if age >= 0.0 and age < float(c["s"]):
			_caption(size, c, age, float(c["s"]))


func _caption(size: Vector2, c: Dictionary, t: float, span: float) -> void:
	var a := smoothstep(0.1, 0.6, t) * (1.0 - smoothstep(span - 0.6, span - 0.1, t))
	var slide := (1.0 - smoothstep(0.0, 0.7, t)) * 14.0
	var y := size.y - 158.0
	_draw.draw_rect(Rect2(56, y - 34 + slide, 4, 78), Color(ACCENT, a))
	_text(Vector2(76, y + slide), c["title"], 38, Color(INK, a), true)
	_text(Vector2(76, y + 38 + slide), c["text"], 23, Color(0.84, 0.88, 0.95, a))


func _draw_timeline(size: Vector2) -> void:
	var myr := _myr(_sim_frame)
	var end := float(story["end"]) / 1.0e6
	var x0 := 56.0
	var x1 := size.x - 56.0
	var y := size.y - 58.0
	_draw.draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.22), 4.0)
	var at := lerpf(x0, x1, myr / end)
	_draw.draw_line(Vector2(x0, y), Vector2(at, y), ACCENT, 4.0)
	for g in int(end / 1000.0) + 1:
		var x := lerpf(x0, x1, g * 1000.0 / end)
		_draw.draw_line(Vector2(x, y - 6), Vector2(x, y + 6), Color(1, 1, 1, 0.45), 2.0)
		var lab := "Start" if g == 0 else "%d billion" % g
		var al := HORIZONTAL_ALIGNMENT_LEFT if g == 0 else (HORIZONTAL_ALIGNMENT_RIGHT if g == int(end / 1000.0) else HORIZONTAL_ALIGNMENT_CENTER)
		var lx := x if g == 0 else (x - 160.0 if g == int(end / 1000.0) else x - 80.0)
		_text(Vector2(lx, y + 28), lab, 16, DIM, false, al, 160)
	for m in story.get("marks", []):
		if float(m) <= myr:
			_draw.draw_circle(Vector2(lerpf(x0, x1, float(m) / end), y), 6.0, INK)
	_draw.draw_circle(Vector2(at, y), 10.0, ACCENT)
	# Clock and vital signs
	_text(Vector2(56, 70), _age(myr), 46, INK, true)
	var o2: float = _look["o2"]
	var co2: float = _look["co2"]
	var bits := PackedStringArray(["%.0f °C average" % (float(_look["temp"]) - 273.15),
			"CO₂ %s%%" % ("%.1f" % co2 if co2 >= 1.0 else "%.2f" % co2), "Oxygen %s%%" % ("0" if o2 < 0.05 else "%.1f" % o2),
			"%d living species" % int(_look["species"])])
	_text(Vector2(58, 104), "   ·   ".join(bits), 21, DIM.lightened(0.25))


# --- Scouting -----------------------------------------------------------------------

func _report(before: int) -> void:
	var b = main._biosphere
	var myr := _myr(_sim_frame)
	for i in range(before, main._events.size()):
		var e: String = main._events[i]
		print("[%.0f] %s" % [myr, e.get_slice(": ", 1) + (": " + e.split(": ", true, 2)[2] if e.count(": ") > 1 else "")])
	if _sim_frame % 100 == 0:
		print("== %.0f T=%.1f %s species=%d mass=%.1f O2=%.2f CO2=%.3f CH4=%.0f land=%.2f sum=%d" % [myr, main._climate["t_global"] - 273.15,
				main._regime, b.living_species(), b.total_biomass, b.o2_percent, b.co2_percent, b.ch4_ppm, main._land_fraction, hash(b.slot_biomass)])
	if _sim_frame % 100 == 0:
		_cast(b, myr)


## The most abundant many-celled species now that have not been listed before.
func _cast(b, myr: float) -> void:
	var mass := {}
	for i in b.slot_species.size():
		var id: int = b.slot_species[i]
		if id >= 0:
			mass[id] = mass.get(id, 0.0) + b.slot_biomass[i]
	var ids := mass.keys()
	ids.sort_custom(func(x, y): return mass[x] > mass[y])
	var shown := 0
	for id in ids:
		var form: int = AnimalArt.form_of(b.reg, id)
		if form == AnimalArt.Form.CELL:
			continue
		var limbs: bool = SpeciesTraits.is_limbed_animal(AnimalArt.tiers(b.reg, id))
		if _met.has(id) or (shown >= 4 and not limbs):
			continue
		shown += 1
		if shown > 12:
			break
		_met[id] = true
		print("   cast %.0f id=%d form=%s limbs=%s size=%d mass=%.3f | %s | %s" % [myr, id, AnimalArt.Form.keys()[form], limbs,
				int(AnimalArt.tiers(b.reg, id).get("scale", 0)), mass[id], ", ".join(SpeciesTraits._features(b.reg.traits[id], AnimalArt.tiers(b.reg, id), false)), SpeciesTraits.summary(b.reg, id).replace("\n", " ").left(330)])
