extends Node3D
## Builds the scene in code: space environment, rotating planet, tidal ocean,
## moons, the camera and the control panel, and runs the simulation.
##
## Two phases: SETUP (edit the planet; a preview animates it) and RUNNING (the
## planet is locked in, the clock runs at the chosen speed and tides slowly
## evolve the spin and moon orbits).

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Ocean = preload("res://scripts/ocean.gd")
const MoonBody = preload("res://scripts/moon_body.gd")
const ControlPanel = preload("res://scripts/control_panel.gd")
const TidalEvolution = preload("res://scripts/tidal_evolution.gd")
const TimeFormat = preload("res://scripts/time_format.gd")

enum Phase { SETUP, RUNNING }

const KM_PER_UNIT := 1000.0        ## 1 display unit = 1,000 km
const REGEN_DELAY := 0.2           ## Wait for slider dragging to pause before rebuilding
const TIDE_INTERVAL := 1.0 / 30.0
const TIDE_INTERVAL_WEB := 1.0 / 15.0  ## GDScript is slower in WebAssembly
const READOUT_INTERVAL := 0.25
const CAMERA_TILT_DEG := 12.0      ## Default view: just above the equator, poles up
const MIN_ZOOM := 1.4
const MAX_ZOOM := 120.0
const PREVIEW_SPEED := 4.0 * 3600.0    ## Setup preview: 4 simulated hours per second
const START_SPEED := 3600.0            ## Clock speed when a planet is locked in
## Fastest on-screen turning (rad/s) for the spin and each orbit. Faster than
## this, motion would alias into a meaningless flicker, so it is slowed down.
const MAX_VISUAL_RATE := 12.0
const DRAG_SENSITIVITY := 0.005    ## Radians of view rotation per pixel dragged

var cfg: PlanetConfig

var _planet_pivot: Node3D
var _planet_mesh: MeshInstance3D
var _ocean: Ocean
var _moons_root: Node3D
var _moons: Array = []
var _camera: Camera3D
var _panel: ControlPanel

var _phase := Phase.SETUP
var _initial: PlanetConfig        ## The planet as it was locked in
var _time_scale := START_SPEED    ## Simulated seconds per real second
var _paused := false
var _sim_time := 0.0
var _spin_angle := 0.0            ## Planet rotation (kept in double precision)
var _motion_slowed := false
var _events := PackedStringArray()

var _follow := true               ## Camera co-rotates with the planet (geosynchronous)
var _view_basis := Basis()        ## Camera orientation, in the planet's frame when following
var _dragging := false

var _regen_countdown := -1.0
var _tide_timer := 0.0
var _readout_timer := 0.0
var _zoom := 3.2                   ## Camera distance in planet radii
var _land_fraction := 0.0
var _tide_interval := TIDE_INTERVAL


func _ready() -> void:
	randomize()
	cfg = PlanetConfig.new()
	cfg.randomize_earthlike()
	if OS.has_feature("web"):
		_tide_interval = TIDE_INTERVAL_WEB
	_view_basis = _default_view()
	_build_environment()

	_planet_pivot = Node3D.new()
	_planet_pivot.name = "Planet"
	add_child(_planet_pivot)
	_planet_mesh = MeshInstance3D.new()
	_planet_mesh.material_override = PlanetGenerator.vertex_color_material(0.95)
	_planet_pivot.add_child(_planet_mesh)

	_ocean = Ocean.new()
	_ocean.name = "Ocean"
	add_child(_ocean)

	_moons_root = Node3D.new()
	_moons_root.name = "Moons"
	add_child(_moons_root)

	_camera = Camera3D.new()
	_camera.fov = 50.0
	_camera.near = 0.02
	_camera.far = 6000.0
	add_child(_camera)
	_camera.make_current()

	_panel = ControlPanel.new()
	add_child(_panel)
	_panel.setup(cfg)
	_panel.terrain_changed.connect(func() -> void: _regen_countdown = REGEN_DELAY)
	_panel.moons_changed.connect(_sync_moons)
	_panel.lock_requested.connect(_lock_in)
	_panel.new_planet_requested.connect(_new_planet)
	_panel.speed_changed.connect(_set_speed)
	_panel.speed_stepped.connect(_step_speed)
	_panel.pause_toggled.connect(func(p: bool) -> void:
		_paused = p
		_panel.set_time_state(_time_scale, _paused)
	)
	_panel.view_reset.connect(func() -> void: _view_basis = _default_view())
	_panel.follow_toggled.connect(_set_follow)

	get_viewport().size_changed.connect(_update_camera)
	_regenerate_planet()


func _process(delta: float) -> void:
	var dt_sim := 0.0
	if _phase == Phase.SETUP:
		if _regen_countdown >= 0.0:
			_regen_countdown -= delta
			if _regen_countdown < 0.0:
				_regenerate_planet()
		dt_sim = delta * PREVIEW_SPEED
	elif not _paused:
		dt_sim = delta * _time_scale
		_sim_time += dt_sim
		_evolve(dt_sim)

	if dt_sim > 0.0:
		_animate(dt_sim, MAX_VISUAL_RATE * delta)
	_update_camera()

	_tide_timer -= delta
	if _tide_timer <= 0.0:
		_tide_timer = _tide_interval
		_update_tides()

	_readout_timer -= delta
	if _readout_timer <= 0.0:
		_readout_timer = READOUT_INTERVAL
		_panel.set_readout(_build_readout())
		if _phase == Phase.RUNNING:
			var note := ""
			if _paused:
				note = "Paused"
			elif _motion_slowed:
				note = "Spin and orbits are too fast to show at this speed, so they're drawn slowed down. The physics runs at full speed."
			_panel.set_clock(TimeFormat.clock(_sim_time), note)


## Turns the planet and moves the moons, capping each at max_step radians.
func _animate(dt_sim: float, max_step: float) -> void:
	var spin_step := cfg.omega() * dt_sim
	_motion_slowed = spin_step > max_step
	_spin_angle = fposmod(_spin_angle + minf(spin_step, max_step), TAU)
	_planet_pivot.rotation.y = _spin_angle
	for m in _moons:
		if m.advance(dt_sim, max_step):
			_motion_slowed = true


## Long-term tidal evolution of spin and orbits, plus the event log.
func _evolve(dt_sim: float) -> void:
	var events := TidalEvolution.advance(cfg, dt_sim)
	for ev in events:
		if ev.has("removed_index"):
			var i: int = ev["removed_index"]
			var m: Node = _moons[i]
			_moons.remove_at(i)
			m.queue_free()
		_log_event(ev["text"])
	for i in _moons.size():
		_moons[i].configure(cfg.moons[i], cfg, _vis_radius(), KM_PER_UNIT)


func _log_event(text: String) -> void:
	_events.append("%s: %s" % [TimeFormat.clock(_sim_time), text])
	_panel.set_events(_events)


func _lock_in() -> void:
	if _regen_countdown >= 0.0:
		_regenerate_planet()
	for i in cfg.moons.size():
		cfg.moons[i]["label"] = "Moon %d" % (i + 1)
	_initial = cfg.clone()
	_phase = Phase.RUNNING
	_sim_time = 0.0
	_paused = false
	_time_scale = START_SPEED
	_events.clear()
	_panel.show_running(_initial, _time_scale, _paused)
	_log_event("Planet locked in. Day length %s." % TimeFormat.duration(cfg.day_length_s()))
	_evolve(0.0)


func _new_planet() -> void:
	cfg = PlanetConfig.new()
	cfg.randomize_earthlike()
	_phase = Phase.SETUP
	_events.clear()
	for m in _moons:
		m.queue_free()
	_moons.clear()
	_panel.show_setup(cfg)
	_regenerate_planet()


func _set_speed(v: float) -> void:
	_time_scale = clampf(v, 1.0, ControlPanel.MAX_SPEED)
	_panel.set_time_state(_time_scale, _paused)


## Jumps to the next slower (-1) or faster (+1) preset speed.
func _step_speed(direction: int) -> void:
	var presets: Array = ControlPanel.SPEED_PRESETS
	if direction > 0:
		for p in presets:
			if p > _time_scale * 1.02:
				_set_speed(p)
				return
	else:
		for i in range(presets.size() - 1, -1, -1):
			if presets[i] < _time_scale / 1.02:
				_set_speed(presets[i])
				return


func _set_follow(on: bool) -> void:
	# Keep the camera where it is on screen when switching frames.
	var spin := Basis(Vector3.UP, _spin_angle)
	_view_basis = (spin.inverse() * _view_basis) if on else (spin * _view_basis)
	_follow = on


func _default_view() -> Basis:
	return Basis(Vector3.RIGHT, -deg_to_rad(CAMERA_TILT_DEG))


func _input(event: InputEvent) -> void:
	# Keyboard shortcuts for the timeline (handled before the GUI sees them).
	if _phase != Phase.RUNNING or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_SPACE:
			_paused = not _paused
			_panel.set_time_state(_time_scale, _paused)
		KEY_BRACKETLEFT, KEY_MINUS, KEY_KP_SUBTRACT:
			_step_speed(-1)
		KEY_BRACKETRIGHT, KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			_step_speed(1)
		_:
			return
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxf(MIN_ZOOM, _zoom * 0.9)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = minf(MAX_ZOOM, _zoom * 1.1)
	elif event is InputEventMouseMotion and _dragging:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_dragging = false
			return
		# Orbit the camera so the surface follows the mouse. Free rotation: the
		# poles can end up anywhere, "Reset view" stands them back up.
		var k := DRAG_SENSITIVITY * clampf((_zoom - 1.0) / 2.2, 0.15, 1.0)
		_view_basis = (_view_basis * Basis(Vector3.UP, -event.relative.x * k)
				* Basis(Vector3.RIGHT, -event.relative.y * k)).orthonormalized()


func _vis_radius() -> float:
	return cfg.diameter_km * 0.5 / KM_PER_UNIT


func _regenerate_planet() -> void:
	_regen_countdown = -1.0
	var r := _vis_radius()
	var result := PlanetGenerator.build_planet(cfg, r, KM_PER_UNIT)
	_planet_mesh.mesh = result["mesh"]
	_land_fraction = result["land_fraction"]
	_ocean.set_base_radius(r)
	_ocean.visible = cfg.water_percent > 0.0
	_sync_moons()


func _sync_moons() -> void:
	while _moons.size() < cfg.moons.size():
		var m := MoonBody.new()
		m.setup_index(_moons.size())
		_moons_root.add_child(m)
		_moons.append(m)
	while _moons.size() > cfg.moons.size():
		var m: Node = _moons.pop_back()
		m.queue_free()
	for i in _moons.size():
		_moons[i].configure(cfg.moons[i], cfg, _vis_radius(), KM_PER_UNIT)
	_update_tides()


func _update_tides() -> void:
	# Real tide (m) -> km -> exaggerated -> display units.
	var tide_scale := cfg.vertical_exaggeration * cfg.tide_exaggeration / 1000.0 / KM_PER_UNIT
	var bulges := []
	for m in _moons:
		var p: Vector3 = m.position
		if p.length_squared() > 0.0:
			bulges.append({"dir": p.normalized(), "amp": m.tide_amp_m * tide_scale})
	_ocean.update_tides(bulges)


func _update_camera() -> void:
	if _camera == null or not _camera.is_inside_tree():
		return
	var dist := _vis_radius() * _zoom
	var b := _view_basis
	if _follow:
		b = Basis(Vector3.UP, _spin_angle) * b
	_camera.transform = Transform3D(b, b.z * dist)
	# Shift the view so the planet is centred in the area right of the panel.
	var view_size := get_viewport().get_visible_rect().size
	if view_size.x > 0.0 and view_size.y > 0.0:
		var half_w_world := dist * tan(deg_to_rad(_camera.fov) * 0.5) * view_size.x / view_size.y
		_camera.h_offset = -(ControlPanel.PANEL_WIDTH * 0.5) / (view_size.x * 0.5) * half_w_world


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.025)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.40, 0.55)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-15.0, 70.0, 0.0)  # Light from the right, slightly in front
	sun.light_energy = 1.3
	sun.shadow_enabled = true  # Moons cast eclipse shadows
	sun.directional_shadow_max_distance = 500.0
	add_child(sun)

	add_child(_make_starfield())


func _make_starfield() -> MeshInstance3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	for i in 2000:
		var dir := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		points.append(dir * 4000.0)
		var b := rng.randf_range(0.3, 1.0)
		colors.append(Color(b, b, b * rng.randf_range(0.9, 1.1)))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.use_point_size = true
	mat.point_size = 2.0
	var stars := MeshInstance3D.new()
	stars.name = "Stars"
	stars.mesh = mesh
	stars.material_override = mat
	stars.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return stars


func _build_readout() -> String:
	var running := _phase == Phase.RUNNING
	var lines := PackedStringArray()
	var g := cfg.surface_gravity()
	lines.append("Mass: %.2f Earths" % (cfg.mass_kg() / PlanetConfig.EARTH_MASS))
	lines.append("Surface gravity: %.2f m/s² (%.2f g)" % [g, g / 9.81])
	lines.append("Escape velocity: %.1f km/s" % (cfg.escape_velocity() / 1000.0))
	var day := "Day length: %s" % TimeFormat.duration(cfg.day_length_s())
	if running:
		day += "  (started %s)" % TimeFormat.duration(_initial.day_length_s())
	lines.append(day)
	if running and cfg.moons.size() > 0:
		lines.append("Day changing by %s per century" % _fmt_day_change(
				-TAU / pow(cfg.omega(), 2.0) * TidalEvolution.spin_rate(cfg) * 100.0 * TimeFormat.YEAR))
	if not running:
		lines.append("Shortest possible day: %s" % TimeFormat.duration(TAU / cfg.breakup_omega()))
	var spin_ratio := cfg.omega() / cfg.breakup_omega()
	if spin_ratio >= 1.0:
		lines.append("WARNING: spinning faster than gravity can hold the planet together!")
	elif spin_ratio > 0.3:
		lines.append("Fast spin would flatten the poles (not simulated yet).")
	var land_pct := _land_fraction * 100.0
	lines.append("Land %.0f%%  /  ocean %.0f%%" % [land_pct, 100.0 - land_pct])

	var sync_r := cfg.sync_orbit_radii()
	lines.append("Synchronous orbit: %.1f × radius" % sync_r)

	var roche := PlanetConfig.roche_limit_radii()
	var total_tide := 0.0
	for i in cfg.moons.size():
		var d: Dictionary = cfg.moons[i]
		var diam := float(d["diameter_km"])
		var dist := float(d["distance_radii"])
		var amp := cfg.tide_amplitude_m(diam, dist)
		total_tide += amp
		lines.append("")
		var lunar := PlanetConfig.moon_mass_kg(diam) / PlanetConfig.LUNAR_MASS
		var period := TimeFormat.duration(cfg.moon_period_s(diam, dist))
		lines.append("%s: %.3f lunar masses" % [TidalEvolution.label(d, i), lunar])
		lines.append("  Orbit: %s,  tide ±%.2f m" % [period, amp])
		if running:
			var start := _initial_distance(d)
			lines.append("  Distance: %.2f × radius (started %.2f)" % [dist, start])
			var rate := TidalEvolution.drift_rate(cfg, d)
			if rate > 0.0:
				lines.append("  Receding %s" % TimeFormat.drift(rate))
			elif rate < 0.0:
				lines.append("  Spiralling in %s" % TimeFormat.drift(rate))
			else:
				lines.append("  Tidally locked with the planet")
		elif dist < roche:
			lines.append("  Inside the Roche limit (%.1f × radius): tides would tear it apart." % roche)
		elif dist < sync_r:
			lines.append("  Orbits faster than the planet spins: tides slowly pull it inward.")
		else:
			lines.append("  Tides slowly push it outward.")
	if cfg.moons.size() > 0:
		lines.append("")
		var shown := int(cfg.vertical_exaggeration * cfg.tide_exaggeration)
		lines.append("Max tidal range: %.2f m (shown ×%d)" % [total_tide * 1.5, shown])
	elif running and _initial.moons.size() > 0:
		lines.append("")
		lines.append("No moons left: the spin will no longer change.")
	return "\n".join(lines)


func _initial_distance(d: Dictionary) -> float:
	for m in _initial.moons:
		if m.get("label") == d.get("label"):
			return float(m["distance_radii"])
	return float(d["distance_radii"])


## Change in day length over a century, given in seconds.
static func _fmt_day_change(s: float) -> String:
	var sign := "+" if s >= 0.0 else "-"
	var v := absf(s)
	if v < 1.0:
		return "%s%.2f ms" % [sign, v * 1000.0]
	if v < 120.0:
		return "%s%.1f s" % [sign, v]
	return sign + TimeFormat.duration(v)
