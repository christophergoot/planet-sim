extends Node3D
## Builds the scene in code: space environment, rotating planet, tidal ocean,
## moons, a camera fixed over the equator and the configuration panel.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Ocean = preload("res://scripts/ocean.gd")
const MoonBody = preload("res://scripts/moon_body.gd")
const ControlPanel = preload("res://scripts/control_panel.gd")

const KM_PER_UNIT := 1000.0        ## 1 display unit = 1,000 km
const REGEN_DELAY := 0.2           ## Wait for slider dragging to pause before rebuilding
const TIDE_INTERVAL := 1.0 / 30.0
const TIDE_INTERVAL_WEB := 1.0 / 15.0  ## GDScript is slower in WebAssembly
const READOUT_INTERVAL := 0.25
const CAMERA_TILT_DEG := 12.0      ## Camera sits just above the equator plane
const MIN_ZOOM := 1.4
const MAX_ZOOM := 120.0

var cfg: PlanetConfig

var _planet_pivot: Node3D
var _planet_mesh: MeshInstance3D
var _ocean: Ocean
var _moons_root: Node3D
var _moons: Array = []
var _camera: Camera3D
var _panel: ControlPanel

var _paused := false
var _sim_time := 0.0
var _regen_countdown := -1.0
var _tide_timer := 0.0
var _readout_timer := 0.0
var _zoom := 3.2                   ## Camera distance in planet radii
var _land_fraction := 0.0
var _tide_interval := TIDE_INTERVAL


func _ready() -> void:
	cfg = PlanetConfig.new()
	if OS.has_feature("web"):
		_tide_interval = TIDE_INTERVAL_WEB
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
	_panel.pause_toggled.connect(func(p: bool) -> void: _paused = p)

	get_viewport().size_changed.connect(_update_camera)
	_regenerate_planet()


func _process(delta: float) -> void:
	if _regen_countdown >= 0.0:
		_regen_countdown -= delta
		if _regen_countdown < 0.0:
			_regenerate_planet()

	if not _paused:
		var dt_sim := delta * cfg.time_speed_hours * 3600.0
		_sim_time += dt_sim
		_planet_pivot.rotation.y = fposmod(_planet_pivot.rotation.y + cfg.omega() * dt_sim, TAU)
		for m in _moons:
			m.advance(dt_sim)

	_tide_timer -= delta
	if _tide_timer <= 0.0:
		_tide_timer = _tide_interval
		_update_tides()

	_readout_timer -= delta
	if _readout_timer <= 0.0:
		_readout_timer = READOUT_INTERVAL
		_panel.set_readout(_build_readout())


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxf(MIN_ZOOM, _zoom * 0.9)
			_update_camera()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = minf(MAX_ZOOM, _zoom * 1.1)
			_update_camera()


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
	_update_camera()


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
	var tilt := deg_to_rad(CAMERA_TILT_DEG)
	_camera.position = Vector3(0.0, sin(tilt), cos(tilt)) * dist
	_camera.look_at(Vector3.ZERO, Vector3.UP)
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
	var lines := PackedStringArray()
	var g := cfg.surface_gravity()
	lines.append("Mass: %.2f Earths" % (cfg.mass_kg() / PlanetConfig.EARTH_MASS))
	lines.append("Surface gravity: %.2f m/s² (%.2f g)" % [g, g / 9.81])
	lines.append("Escape velocity: %.1f km/s" % (cfg.escape_velocity() / 1000.0))
	lines.append("Day length: %s" % _fmt_seconds(cfg.day_length_s()))
	lines.append("Shortest possible day: %s" % _fmt_seconds(TAU / cfg.breakup_omega()))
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
		var period := _fmt_seconds(cfg.moon_period_s(diam, dist))
		lines.append("Moon %d: %.3f lunar masses" % [i + 1, lunar])
		lines.append("  Orbit: %s,  tide ±%.2f m" % [period, amp])
		if dist < roche:
			lines.append("  Inside the Roche limit (%.1f × radius): tides would tear it apart." % roche)
		elif dist < sync_r:
			lines.append("  Orbits faster than the planet spins: tides slowly pull it inward.")
		else:
			lines.append("  Tides slowly push it outward.")
	if cfg.moons.size() > 0:
		lines.append("")
		var shown := int(cfg.vertical_exaggeration * cfg.tide_exaggeration)
		lines.append("Max tidal range: %.2f m (shown ×%d)" % [total_tide * 1.5, shown])

	lines.append("")
	lines.append("Elapsed: %s" % _fmt_seconds(_sim_time))
	return "\n".join(lines)


static func _fmt_seconds(s: float) -> String:
	if is_inf(s):
		return "never (no spin)"
	return ControlPanel.fmt_hours(s / 3600.0)
