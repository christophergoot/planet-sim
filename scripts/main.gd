extends Node3D
## Builds the scene in code: space environment, star, rotating planet, tidal
## ocean, atmosphere, moons, the camera and the control panel, and runs the
## simulation.
##
## Two phases: SETUP (edit the planet; a preview animates it) and RUNNING (the
## planet is locked in, the clock runs at the chosen speed, tides slowly
## evolve the spin and moon orbits, and the star slowly brightens with age).

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const SurfaceMesh = preload("res://scripts/surface_mesh.gd")
const Ocean = preload("res://scripts/ocean.gd")
const MoonBody = preload("res://scripts/moon_body.gd")
const ControlPanel = preload("res://scripts/control_panel.gd")
const TidalEvolution = preload("res://scripts/tidal_evolution.gd")
const TimeFormat = preload("res://scripts/time_format.gd")
const Climate = preload("res://scripts/climate.gd")
const Weather = preload("res://scripts/weather.gd")
const CloudShell = preload("res://scripts/cloud_shell.gd")
const SunBody = preload("res://scripts/sun_body.gd")
const AtmosphereShell = preload("res://scripts/atmosphere_shell.gd")
const WebQuality = preload("res://scripts/web_quality.gd")
const WebTest = preload("res://scripts/web_test.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const BiosphereOverlay = preload("res://scripts/life/biosphere_overlay.gd")
const Hazards = preload("res://scripts/geology/hazards.gd")
const Tsunami = preload("res://scripts/geology/tsunami.gd")
const HazardFlash = preload("res://scripts/hazard_flash.gd")
const HazardScars = preload("res://scripts/hazard_scars.gd")
const LifePanel = preload("res://scripts/life/life_panel.gd")
const CrossSectionView = preload("res://scripts/life/cross_section_view.gd")
const CreatureIndexView = preload("res://scripts/life/creature_index_view.gd")
const BIOSPHERE_CONFIG := "res://config/biosphere.tres"

enum Phase { SETUP, RUNNING }

const KM_PER_UNIT := 1000.0        ## 1 display unit = 1,000 km
const EBB_SHARE := 0.02            ## Low tide is drawn at most this share of the deepest trench down
const SHADOW_SINK := 0.003         ## The shadow caster lies this share of the radius below the ground
const REGEN_DELAY := 0.2           ## Wait for slider dragging to pause before rebuilding
const TIDE_INTERVAL := 1.0 / 30.0
const TIDE_INTERVAL_WEB := 1.0 / 15.0  ## GDScript is slower in WebAssembly
const READOUT_INTERVAL := 0.25
const CAMERA_TILT_DEG := 12.0      ## Default view: just above the equator, poles up
const MIN_ZOOM := 1.4
const MAX_ZOOM := 120.0
const START_ZOOM := 3.2
const PREVIEW_SPEED := 4.0 * 3600.0    ## Setup preview: 4 simulated hours per second
const START_SPEED := 3600.0            ## Clock speed when a planet is locked in
## Fastest on-screen turning (rad/s) for the spin and each orbit. Faster than
## this, motion would alias into a meaningless flicker, so it is slowed down.
const MAX_VISUAL_RATE := 12.0
const DRAG_SENSITIVITY := 0.005    ## Radians of view rotation per pixel dragged
## Where the year starts: the star 20° before the spring equinox, which puts it
## to the right of and slightly in front of the planet in the default view.
const START_SUN_LONGITUDE_DEG := -20.0

const LIFE_SLOW_FRAME_S := 0.037       ## Frames longer than this (under ~27 fps) don't get more evolution
## Evolution's share of a frame in the browser, normally and while it catches up: the page can't
## respond while it runs, and scripts are slower there. Ticks get longer instead. Where frames
## are long anyway it gets a share of them, or life would hardly move.
const LIFE_BUDGET_WEB_MS := 7.0
const LIFE_CATCH_UP_WEB_MS := 11.0
const LIFE_SHARE_WEB := 0.25
const LIFE_MAX_WEB_MS := 20.0
const LIFE_LAG_NOTE_YR := 1.0e7        ## Say so when life is this far behind the clock (or 2%),
const LIFE_LAG_NOTE_S := 3.0           ## and more than this many seconds of viewing at the current speed

## "Skip to creatures with limbs": evolution sets the pace of the clock, in long ticks.
const SKIP_AHEAD_YR := 1.0e7           ## Years evolution is given at a time (ticks are half of it or less)
const SKIP_BUDGET_MS := 80.0           ## Evolution's share of each frame
const SKIP_BUDGET_WEB_MS := 40.0       ## ... in the browser: this, or 60% of a longer frame
const SKIP_HELP_S := 45.0              ## Real seconds before evolution is helped to limbs
const SKIP_GIVE_UP_S := 240.0          ## ... and before a planet where nothing lives is given up

## Tsunamis: waves are played in their own time (a crossing of the ocean takes
## about WAVE_CROSSING_S real seconds, whatever the planet clock does). Natural
## tsunamis are only started when the clock is slow enough to watch them.
const WAVE_CROSSING_S := 28.0 * HazardFlash.SLOWDOWN
const WAVE_GROUND_S := 1.0             ## Real seconds between checks that the ground hasn't drifted under a wave
const FLOOD_INTERVAL_S := 15.0         ## Real seconds between checks of the coasts a wave has reached
## Natural major disasters take turns: at most this many play at once, with at least
## this many real seconds between starts (at Earth's rate; the slider changes both).
const MAX_NATURAL_DISASTERS := 2
const NATURAL_GAP_S := 60.0
const WAVE_MAX_STEPS := 3              ## Wave solver steps per frame at most
const TSUNAMI_MAX_CLOCK := 10.0 * 86400.0
const WAVE_SHOW_MAX_UNITS := 0.016     ## Tallest drawn wave (display units, 1 = 1,000 km)
const WAVE_SHOW_REF_M := 2.0           ## Wave height that is drawn at 76% of that
const IMPACT_SIZES_KM := [0.1, 0.5, 2.0, 10.0, 50.0]
const VOLCANO_VEIS := [4, 5, 6, 7, 8, 9]
const QUAKE_MAGNITUDES := [7.5, 8.0, 8.5, 9.0, 9.5]
## Disasters that Hazards.trigger_at() handles: the click fires the size class `level`.
const WEATHER_HAZARDS := ["wildfire", "hurricane", "flood", "drought", "blizzard", "landslide"]

var cfg: PlanetConfig

var _planet_pivot: Node3D
var _planet_mesh: MeshInstance3D
var _planet_mat: ShaderMaterial
var _planet_shadow: MeshInstance3D         ## Unseen: casts the planet's shadow
var _shadow_mat: ShaderMaterial
var _terrain_tex: ImageTexture             ## Slope and elevation per terrain vertex, for the shaders
var _ocean: Ocean
var _atmosphere: AtmosphereShell
var _sun: SunBody
var _moons_root: Node3D
var _moons: Array = []
var _camera: Camera3D
var _panel: ControlPanel

var _phase := Phase.SETUP
var _initial: PlanetConfig        ## The planet as it was locked in
var _life_ms := 0.0               ## Evolution's time budget this frame (ms), see _life_budget
var _was_slow := false
var _time_scale := START_SPEED    ## Simulated seconds per real second
var _paused := false
var _skipping := false            ## Skipping ahead to creatures with limbs
var _skip_s := 0.0                ## Real seconds since the skip began
var _speed_before_skip := START_SPEED
var _sim_time := 0.0
var _spin_angle := 0.0            ## Planet rotation (kept in double precision)
var _motion_slowed := false
var _events := PackedStringArray()
var _orbit_m := 0.0               ## Planet's mean anomaly: where it is in its year
var _insolation: Dictionary       ## Climate.insolation_table() for this planet
var _climate: Dictionary          ## Climate.solve() result
var _weather: Dictionary          ## Weather.solve() result: rain and zones for this climate
var _clouds: CloudShell           ## Clouds and storms, turning with the planet
var _regime := ""
var _initial_climate: Dictionary  ## The climate when the planet was locked in

var _bio_cfg: Resource            ## BiosphereConfig (config/biosphere.tres)
var _biosphere: Biosphere         ## Life; exists while RUNNING
var _overlay: BiosphereOverlay
var _view_clock := 0.0                ## Real seconds, for steadying the overlay
var _life_panel: LifePanel
var _flat_view: CrossSectionView  ## 2D side view / world map (F)
var _index_view: CreatureIndexView  ## Every creature the player has seen
var _terrain_elev := PackedFloat32Array()  ## Elevation (km) of every terrain vertex
var _terrain_shown := -1          ## Biosphere terrain_version drawn on the mesh
var _terrain_cooldown := 0.0      ## Seconds until the mesh may be rebuilt again

var _tsunami: Tsunami             ## Wave simulation (built when first needed)
var _tsunami_live := false        ## A tsunami is being played
var _wave_time := 0.0             ## Wave seconds owed to the solver (under one step)
var _wave_from := PackedFloat32Array()   ## Drawn wave heights before the latest solver step
var _wave_to := PackedFloat32Array()     ## ... and after it: the frames between blend them
var _flood_timer := 0.0
var _wave_ground := PackedFloat32Array() ## Terrain (km) the wave is running over
var _wave_ground_step := 0        ## ... and the plates' step it is from
var _wave_ground_timer := 0.0
var _flood_done := PackedFloat32Array()  ## Flooding already applied to the coasts
var _flood_toll := {}             ## Life the wave has killed so far
var _scars := HazardScars.new()   ## Marks disasters left on the ground
var _playing: Array = []          ## HazardFlash nodes on the globe
var _hazard_gap := 0.0            ## Real seconds until the next natural major disaster may start
var _hazard_armed := {}           ## {"kind","level"}: the next click on the planet fires it
var _hazard_rate := 1.0           ## Natural disaster frequency multiplier
var _press_pos := Vector2.ZERO

var _follow := true               ## Camera co-rotates with the planet (geosynchronous)
var _view_basis := Basis()        ## Camera orientation, in the planet's frame when following
var _dragging := false
var _mouse_pos := Vector2.ZERO    ## Last pointer position
var _mouse_on_planet := false     ## The pointer is over the 3D view, not a panel

var _regen_countdown := -1.0
var _tide_timer := 0.0
var _readout_timer := 0.0
var _zoom := START_ZOOM            ## Camera distance in planet radii
var _land_fraction := 0.0
var _tide_interval := TIDE_INTERVAL


## Calm background jazz loop, kept quiet (see tools/make_jazz.py).
const MUSIC_PATH := "res://assets/audio/calm_jazz.ogg"
const MUSIC_VOLUME_DB := -22.0


func _start_music() -> void:
	if not ResourceLoader.exists(MUSIC_PATH):
		return
	var stream := load(MUSIC_PATH) as AudioStreamOggVorbis
	if stream == null:
		return
	stream.loop = true
	var player := AudioStreamPlayer.new()
	player.name = "Music"
	player.stream = stream
	player.volume_db = MUSIC_VOLUME_DB
	player.process_mode = Node.PROCESS_MODE_ALWAYS  # never pauses with the sim
	player.autoplay = true
	add_child(player)
	player.play()

	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	var btn := Button.new()
	btn.toggle_mode = true
	btn.button_pressed = true
	btn.text = "Music: On"
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = "Toggle background music"
	btn.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	btn.toggled.connect(func(on: bool) -> void:
		player.stream_paused = not on
		btn.text = "Music: On" if on else "Music: Off")
	layer.add_child(btn)
	# Browsers block audio until the first click/key; make sure it (re)starts then.
	if OS.has_feature("web"):
		var kick := func() -> void:
			if btn.button_pressed and not player.playing:
				player.play()
		get_viewport().gui_focus_changed.connect(func(_c: Control) -> void: kick.call())
		btn.get_tree().root.window_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton or e is InputEventKey:
				kick.call())


func _ready() -> void:
	randomize()
	cfg = PlanetConfig.new()
	cfg.randomize_earthlike()
	if OS.has_feature("web"):
		_tide_interval = TIDE_INTERVAL_WEB
	_view_basis = _default_view()
	_build_environment()
	_start_music()

	_planet_pivot = Node3D.new()
	_planet_pivot.name = "Planet"
	add_child(_planet_pivot)
	_planet_mesh = MeshInstance3D.new()
	_planet_mat = PlanetGenerator.planet_material(SurfaceMesh.glsl())
	_planet_mesh.mesh = SurfaceMesh.build(SurfaceMesh.SPLIT_WEB if OS.has_feature("web") else SurfaceMesh.SPLIT)
	_planet_mesh.material_override = _planet_mat
	_planet_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_planet_pivot.add_child(_planet_mesh)
	# Shadows are drawn several times a frame, so a mesh with far fewer triangles casts them.
	_planet_shadow = MeshInstance3D.new()
	_shadow_mat = PlanetGenerator.planet_material(SurfaceMesh.glsl())
	_planet_shadow.mesh = SurfaceMesh.build(1)
	_planet_shadow.material_override = _shadow_mat
	_planet_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_planet_pivot.add_child(_planet_shadow)
	_clouds = CloudShell.new()
	_planet_pivot.add_child(_clouds)

	_ocean = Ocean.new(_planet_mesh.mesh)
	_ocean.name = "Ocean"
	add_child(_ocean)

	_atmosphere = AtmosphereShell.new()
	add_child(_atmosphere)
	_reset_year()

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
	_panel.climate_changed.connect(func() -> void: _update_climate(true))
	_panel.lock_requested.connect(_lock_in)
	_panel.new_planet_requested.connect(_new_planet)
	_panel.speed_changed.connect(_set_speed)
	_panel.speed_stepped.connect(_step_speed)
	_panel.pause_toggled.connect(_set_paused)
	_panel.skip_toggled.connect(func(on: bool) -> void:
		if on:
			_start_skip()
		else:
			_stop_skip()
	)
	_panel.view_reset.connect(func() -> void: _view_basis = _default_view())
	_panel.follow_toggled.connect(_set_follow)
	_panel.hazard_requested.connect(_arm_hazard)
	_panel.hazard_rate_changed.connect(func(m: float) -> void:
		_hazard_rate = m
		_hazard_gap = minf(_hazard_gap, NATURAL_GAP_S / maxf(m, 0.1))   # Don't sit out the old, longer wait
		if _biosphere != null and _biosphere.hazards != null:
			_biosphere.hazards.rate_mult = m * _bio_cfg.hazard_rate_scale
	)

	_bio_cfg = load(BIOSPHERE_CONFIG)
	_life_panel = LifePanel.new()
	_life_panel.visible = false
	add_child(_life_panel)
	_flat_view = CrossSectionView.new()
	_flat_view.left_panel = _panel
	add_child(_flat_view)
	_index_view = CreatureIndexView.new()
	add_child(_index_view)
	_panel.index_requested.connect(_toggle_index)
	_life_panel.index_requested.connect(_toggle_index)
	_life_panel.species_seen.connect(func(id: int) -> void: _index_view.saw([id]))
	_flat_view.creatures_seen.connect(func(ids: Array) -> void:
		if not _index_view.visible and not _life_panel.tree_visible():   # (they cover the scene)
			_index_view.saw(ids)
	)
	_panel.collapsed_changed.connect(func() -> void:
		_life_panel.set_left_width(_panel.occupied_width())
		_index_view.set_left_width(_panel.occupied_width())
	)
	_life_panel.overlay_mode_changed.connect(func(_m: int) -> void: _update_life_view())
	_life_panel.species_view_requested.connect(_show_species_2d)

	get_viewport().size_changed.connect(_update_camera)
	if OS.has_feature("web"):
		var off := WebTest.parts_off()
		add_child(WebQuality.new(_sun.light, off))
		if not off.is_empty():
			add_child(WebTest.new(off, {"clouds": [_clouds], "air": [_atmosphere], "sea": [_ocean],
					"land": [_planet_mesh, _planet_shadow], "sky": [_sun.disc(), get_node("Stars")]}))
	# The 2D views cover the globe: don't draw it underneath.
	_flat_view.visibility_changed.connect(func() -> void:
		get_viewport().disable_3d = _flat_view.visible
		_update_life_view())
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
		if _biosphere != null:
			if _biosphere.hazards != null:
				_biosphere.hazards.clock_year = (_sim_time + dt_sim) / PlanetConfig.YEAR_S
				_biosphere.hazards.years_per_second = _time_scale / PlanetConfig.YEAR_S
			# Evolution runs in ticks within a frame budget. The planet clock
			# never waits for it: ticks get as long as this machine needs to keep up.
			var speed := _time_scale / PlanetConfig.YEAR_S
			if _skipping:
				# The clock goes as far as life gets, instead of life following the clock.
				_biosphere.advance(maxf(SKIP_AHEAD_YR - _biosphere.lag_years(), 0.0), speed,
						clampf(delta * 600.0, SKIP_BUDGET_WEB_MS, SKIP_BUDGET_MS) if OS.has_feature("web") else SKIP_BUDGET_MS)
				dt_sim = maxf(_biosphere.year * PlanetConfig.YEAR_S - _sim_time, 0.0)
			else:
				_biosphere.advance(dt_sim / PlanetConfig.YEAR_S, speed, _life_budget(delta, speed))
		_sim_time += dt_sim
		_evolve(dt_sim)
		if _biosphere != null:
			for e in _biosphere.take_events():
				_log_event(e)
		if _skipping:
			_check_skip(delta)
	_update_hazards(delta)
	_terrain_cooldown -= delta
	if _biosphere != null and _biosphere.plates != null \
			and _biosphere.terrain_version != _terrain_shown and _terrain_cooldown <= 0.0:
		_show_drifted_terrain()

	if dt_sim > 0.0:
		_animate(dt_sim, MAX_VISUAL_RATE * delta)
	_clouds.advance(delta)
	_update_sky()
	_update_camera()
	_update_planet_hover()

	_tide_timer -= delta
	if _tide_timer <= 0.0:
		_tide_timer = _tide_interval
		_update_tides()

	_view_clock += delta
	_readout_timer -= delta
	if _readout_timer <= 0.0:
		_readout_timer = READOUT_INTERVAL
		if _phase == Phase.RUNNING and not _paused:
			_update_climate(false)
		_panel.set_readout(_build_readout())
		if _phase == Phase.RUNNING:
			var note := ""
			if _paused:
				note = "Paused"
			elif _skipping:
				note = "Skipping ahead until an animal with a body and limbs lives…"
			elif _motion_slowed:
				note = "Spin and orbits are too fast to show at this speed, so they're drawn slowed down. The physics runs at full speed."
			_panel.set_clock(TimeFormat.clock(_sim_time), note)
			_update_life_view()


## Milliseconds evolution may use this frame: more while life is behind the clock,
## but only as long as frames stay short. One slow frame is ignored (some steps of a
## tick can't be split), two in a row lower the budget.
func _life_budget(delta: float, years_per_s: float) -> float:
	var web := OS.has_feature("web")
	var base: float = _bio_cfg.frame_budget_ms
	if web:
		base = clampf(delta * 1000.0 * LIFE_SHARE_WEB, LIFE_BUDGET_WEB_MS, LIFE_MAX_WEB_MS)
	var most: float = LIFE_CATCH_UP_WEB_MS if web else _bio_cfg.catch_up_budget_ms
	var slow := delta > LIFE_SLOW_FRAME_S
	if not _biosphere.is_catching_up(years_per_s):
		_life_ms = base
	elif slow and _was_slow:
		_life_ms = maxf(_life_ms - 4.0, base)
	elif not slow:
		_life_ms = clampf(_life_ms + 0.25, base, maxf(most, base))
	_was_slow = slow
	return _life_ms


## Turns the planet, moves the moons and the planet along its year, capping
## each at max_step radians.
func _animate(dt_sim: float, max_step: float) -> void:
	var spin_step := cfg.omega() * dt_sim
	_motion_slowed = spin_step > max_step
	_spin_angle = fposmod(_spin_angle + minf(spin_step, max_step), TAU)
	_planet_pivot.rotation.y = _spin_angle
	var year_step := TAU * dt_sim / cfg.year_s()
	if year_step > max_step:
		year_step = max_step
		_motion_slowed = true
	_orbit_m = fposmod(_orbit_m + year_step, TAU)
	for m in _moons:
		if m.advance(dt_sim, max_step):
			_motion_slowed = true


## Long-term evolution: the star ages, tides change the spin and orbits; plus
## the event log.
func _evolve(dt_sim: float) -> void:
	var age_before := cfg.star_age_fraction
	cfg.star_age_fraction = minf(age_before + dt_sim / cfg.star_lifetime_s(), 1.0)
	if age_before < 1.0 and cfg.star_age_fraction >= 1.0:
		_log_event("The star has used up the hydrogen in its core and would now swell into a red giant (not simulated yet: its brightness stays at %.2f × the Sun)." % cfg.star_luminosity_solar())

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
	_update_climate(true)
	_initial = cfg.clone()
	_phase = Phase.RUNNING
	_sim_time = 0.0
	_paused = false
	_skipping = false
	_time_scale = START_SPEED
	_hazard_rate = 1.0  # Where the new panel's slider starts
	_events.clear()
	_panel.show_running(_initial, _time_scale, _paused)
	_log_event("Planet locked in. Day length %s, average temperature %s. Climate: %s." % [
			TimeFormat.duration(cfg.day_length_s()), _fmt_c(_climate["t_global"]),
			_regime.to_lower()])
	_initial_climate = _climate
	_evolve(0.0)
	_start_life()


func _new_planet() -> void:
	cfg = PlanetConfig.new()
	cfg.randomize_earthlike()
	_phase = Phase.SETUP
	_events.clear()
	_stop_life()
	for m in _moons:
		m.queue_free()
	_moons.clear()
	_reset_year()
	_zoom = START_ZOOM
	_panel.show_setup(cfg)
	_regenerate_planet()


func _set_paused(on: bool) -> void:
	_stop_skip()
	_paused = on
	_panel.set_time_state(_time_scale, _paused)


## Runs ahead to the first animal with a body and limbs (or shows it, if one lives already).
func _start_skip() -> void:
	if _phase != Phase.RUNNING or _biosphere == null or _skipping:
		return
	_skipping = true
	_skip_s = 0.0
	_speed_before_skip = _time_scale
	_time_scale = ControlPanel.MAX_SPEED
	_paused = false
	_panel.set_skipping(true)
	_panel.set_time_state(_time_scale, _paused)
	_check_skip(0.0)


## Back to the speed from before the skip.
func _stop_skip() -> void:
	if not _skipping:
		return
	_skipping = false
	_time_scale = _speed_before_skip
	if _biosphere != null:
		_biosphere.sync_to(_sim_time / PlanetConfig.YEAR_S)
	_panel.set_skipping(false)
	_panel.set_time_state(_time_scale, _paused)


## Ends the skip once there is a creature with limbs, helping evolution after a while.
func _check_skip(delta: float) -> void:
	_skip_s += delta
	if not _biosphere.is_idle():
		return
	var id := _biosphere.limbed_animal()
	if id < 0 and _skip_s >= SKIP_HELP_S:
		id = _biosphere.leap_to_limbs()
		if id >= 0:
			_log_event("Evolution got a helping hand from the skip: %s grew a body and limbs in a single leap, which nature would have taken far longer over." % _biosphere.reg.name_of(id))
	if id >= 0:
		_log_event("Skipped to a creature with a body and limbs: %s." % _biosphere.reg.name_of(id))
		_set_paused(true)
		_index_view.close_index()
		_life_panel.set_tree_visible(false)
		_show_species_2d(id)
	elif _skip_s >= SKIP_GIVE_UP_S:
		_log_event("Stopped skipping: nothing lives on this planet that could grow limbs.")
		_set_paused(true)


func _set_speed(v: float) -> void:
	_stop_skip()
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
	if event is InputEventMouseMotion:
		_mouse_pos = event.position
		_mouse_on_planet = false  # Set again in _unhandled_input if no panel took it
		return
	# Keyboard shortcuts for the timeline (handled before the GUI sees them),
	# except while typing, e.g. a species name.
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if _phase != Phase.RUNNING or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_ESCAPE:
			if _hazard_armed.is_empty() and _life_panel.close_top():
				pass  # A card, picture or tree lies over everything else
			elif _flat_view.visible and _hazard_armed.is_empty():
				if _flat_view.close_up_species >= 0:
					_flat_view.show_close_up(-1)
				elif _flat_view.mode == CrossSectionView.Mode.CELL:
					_flat_view.leave_cell()
				else:
					_flat_view.close()
			elif _hazard_armed.is_empty():
				return
			else:
				_disarm_hazard()
		KEY_SPACE:
			_set_paused(not _paused)
		KEY_F when not _index_view.visible:   # (it covers the views)
			_cycle_flat_view()
		KEY_ENTER, KEY_KP_ENTER:
			if not _flat_view.visible or _index_view.visible:
				return
			_flat_view.open_cell()
		KEY_UP, KEY_DOWN:
			if not _flat_view.visible or _index_view.visible or _flat_view.mode != CrossSectionView.Mode.SIDE:
				return
			_flat_view.move_slice(CrossSectionView.LAT_STEP * (1 if event.keycode == KEY_UP else -1))
		KEY_BRACKETLEFT, KEY_MINUS, KEY_KP_SUBTRACT:
			_step_speed(-1)
		KEY_BRACKETRIGHT, KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			_step_speed(1)
		_:
			return
	get_viewport().set_input_as_handled()


## From the family tree: open the 2D scene of the cell where a species is most
## abundant, with the species ringed.
func _show_species_2d(id: int) -> void:
	if _biosphere == null:
		return
	var bio = _biosphere
	var best := -1
	var best_b := 0.0
	for i in bio.slot_species.size():
		if bio.slot_species[i] == id and bio.slot_biomass[i] > best_b:
			best_b = bio.slot_biomass[i]
			best = i / bio.slots
	if best < 0:
		return
	_dragging = false
	_flat_view.open(bio, _life_panel.limbs_only(), CrossSectionView.Mode.MAP)
	_flat_view.open_cell(best)
	_flat_view.focus_species = id


func _toggle_index() -> void:
	if _index_view.visible:
		_index_view.close_index()
		return
	_dragging = false
	_life_panel.set_tree_visible(false)
	_index_view.set_left_width(_panel.occupied_width())
	_index_view.open_index()


## F: globe -> side view -> world map -> globe.
func _cycle_flat_view() -> void:
	if _biosphere == null:
		return
	var lim := _life_panel.limbs_only()
	_dragging = false
	if not _flat_view.visible:
		_flat_view.open(_biosphere, lim, CrossSectionView.Mode.SIDE)
	elif _flat_view.mode == CrossSectionView.Mode.CELL:
		_flat_view.leave_cell()
	elif _flat_view.mode == CrossSectionView.Mode.SIDE:
		_flat_view.open(_biosphere, lim, CrossSectionView.Mode.MAP)
	else:
		_flat_view.close()


func _unhandled_input(event: InputEvent) -> void:
	if _flat_view != null and _flat_view.visible:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if event.pressed:
				_press_pos = event.position
			elif not _hazard_armed.is_empty() and event.position.distance_to(_press_pos) < 6.0:
				_fire_hazard(event.position)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxf(MIN_ZOOM, _zoom * 0.9)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = minf(MAX_ZOOM, _zoom * 1.1)
	elif event is InputEventMouseMotion and not _dragging:
		_mouse_on_planet = true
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
	_show_terrain(PlanetGenerator.generate_elevation(cfg))
	_ocean.set_base_radius(r)
	_ocean.visible = cfg.water_percent > 0.0
	# Just above the highest possible peak (terrain is drawn exaggerated).
	var peak := cfg.terrain_height_km * 0.45 * cfg.vertical_exaggeration / KM_PER_UNIT
	_atmosphere.set_radius(r, r * 1.035 + peak)
	_clouds.set_radius(r * 1.012 + peak)
	_update_climate(true)
	_sync_moons()


## Puts terrain (km per terrain vertex) on the planet.
func _show_terrain(elev: PackedFloat32Array) -> void:
	_terrain_elev = elev
	_land_fraction = PlanetGenerator.land_fraction(elev)
	_terrain_tex = SurfaceMesh.to_texture(PlanetGenerator.slopes_and_elevation(elev),
			Image.FORMAT_RGBAF, _terrain_tex)
	var r := _vis_radius()
	var height_scale := cfg.vertical_exaggeration / KM_PER_UNIT
	for mat in [_planet_mat, _shadow_mat]:
		mat.set_shader_parameter("terrain_tex", _terrain_tex)
		mat.set_shader_parameter("base_radius", r)
		mat.set_shader_parameter("height_scale", height_scale)
		mat.set_shader_parameter("depth_km", cfg.terrain_height_km * 0.55)
		mat.set_shader_parameter("peak_km", cfg.terrain_height_km * 0.45)
	_shadow_mat.set_shader_parameter("sink", r * SHADOW_SINK)
	# Low tide bares a strip of the coast, and nothing on a world without land.
	_ocean.set_max_ebb(cfg.terrain_height_km * 0.55 * EBB_SHARE * height_scale if _land_fraction > 0.0 else 0.0)
	var box := SurfaceMesh.bounds(r * 1.1 + cfg.terrain_height_km * height_scale)
	_planet_mesh.custom_aabb = box
	_planet_shadow.custom_aabb = box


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


func _reset_year() -> void:
	_orbit_m = fposmod(deg_to_rad(START_SUN_LONGITUDE_DEG - PlanetConfig.PERIHELION_LONGITUDE_DEG), TAU)


## Recomputes the climate. fresh: start from scratch (setup edits, using the
## current tilt and orbit); otherwise continue from the current climate, so a
## frozen or overheated planet stays that way until it is pushed far enough.
func _update_climate(fresh: bool) -> void:
	# While life runs, the ice-age cycles (orbit and ice sheets) set the sunlight.
	var glacial = _biosphere.glacial if (_biosphere != null and _phase == Phase.RUNNING) else null
	if glacial != null:
		glacial.apply(cfg)
	if _biosphere != null and _phase == Phase.RUNNING:
		# Life, rocks and volcanoes change the air.
		cfg.o2_percent = _biosphere.o2_percent
		cfg.co2_percent = _biosphere.co2_percent
		cfg.ch4_ppm = _biosphere.ch4_ppm
	if fresh or _insolation.is_empty() or glacial != null:
		_insolation = Climate.insolation_table(cfg)
	var prev := -1.0 if (fresh or _climate.is_empty()) else float(_climate["t_global"])
	cfg.aerosol_tau = _haze_now()
	_climate = Climate.solve(cfg, _insolation, prev)
	_weather = Weather.solve(cfg, _climate, _insolation)
	var regime: String = _climate["regime"]
	if _phase == Phase.RUNNING and not fresh and regime != _regime:
		_log_event("Climate changed to %s (average %s)." % [regime.to_lower(), _fmt_c(_climate["t_global"])])
	_regime = regime
	_sun.configure(cfg.star_color(), cfg.star_angular_diameter(),
			cfg.mean_flux() / PlanetConfig.EARTH_FLUX)
	_atmosphere.configure(cfg, _climate["tau"])
	_update_sky()


## Moves the star around the sky over the year (seasons come from the axial
## tilt) and updates snow and sea ice for the time of year.
func _update_sky() -> void:
	if _climate.is_empty():
		return
	var orb := Climate.orbit_position(cfg, _orbit_m)
	var lon: float = orb["longitude"]
	var tilt := deg_to_rad(cfg.axial_tilt_deg)
	var dir := Basis(Vector3.RIGHT, tilt) * Vector3(cos(lon), 0.0, -sin(lon))
	_sun.set_direction(dir)
	_atmosphere.set_sun_direction(dir)
	_clouds.set_sun_direction(dir)
	_clouds.configure(cfg, Weather.sky_at(cfg, _climate, _weather, _orbit_m / TAU))

	var temps: PackedFloat32Array
	if cfg.water_percent <= 0.0:
		temps = PackedFloat32Array()
		temps.resize(Climate.BANDS)
		temps.fill(1000.0)  # No water: no snow or ice
	else:
		temps = Climate.ice_temps(_climate, _orbit_m / TAU)
	_planet_mat.set_shader_parameter("band_temp", temps)
	_ocean.shader_material.set_shader_parameter("band_temp", temps)


func _start_life() -> void:
	_biosphere = Biosphere.new(cfg, _bio_cfg, _terrain_elev)
	if _overlay == null:
		_overlay = BiosphereOverlay.new(_biosphere.grid)
	for mat in [_planet_mat, _ocean.shader_material]:
		mat.set_shader_parameter("life_tex", _overlay.texture)
	_life_panel.visible = true
	_index_view.set_biosphere(_biosphere)
	if _biosphere.hazards != null:
		_biosphere.hazards.rate_mult = _hazard_rate * _bio_cfg.hazard_rate_scale
		_biosphere.hazards.paced = true
	_terrain_shown = _biosphere.terrain_version
	if _biosphere.plates != null:
		_log_event("%d tectonic plates drift at %.0f–%.0f cm per year." % [_biosphere.plates.plate_count,
				_bio_cfg.plate_speed_min_cm_yr, _bio_cfg.plate_speed_max_cm_yr])
	_log_event("Life can start %s after lock-in, at a sea vent or in a tide pool." % TimeFormat.duration(
			_bio_cfg.origin_delay_years * PlanetConfig.YEAR_S))
	_update_life_view()


## Shows the terrain again after the plates have moved (at most every 2 s).
func _show_drifted_terrain() -> void:
	_terrain_shown = _biosphere.terrain_version
	_terrain_cooldown = 2.0
	_show_terrain(_biosphere.plates.elev)


func _stop_life() -> void:
	_stop_skip()
	if _flat_view != null:
		_flat_view.close()
	_end_tsunami(true)
	if _biosphere != null:
		_biosphere.settle()
	_biosphere = null
	_index_view.set_biosphere(null)
	for p in _playing:
		if is_instance_valid(p["node"]):
			p["node"].queue_free()
	_playing.clear()
	_scars.clear(_planet_mat)
	_hazard_gap = 0.0
	cfg.aerosol_tau = 0.0
	cfg.glacial_ice = 0.0
	_disarm_hazard()
	_tsunami = null  # Built for this planet's size and gravity
	_life_panel.reset()
	_life_panel.visible = false
	for mat in [_planet_mat, _ocean.shader_material]:
		mat.set_shader_parameter("life_mix", 0.0)


## With the dominant-species overlay on, names the species under the pointer.
func _update_planet_hover() -> void:
	if _biosphere == null:
		return
	var id := -1
	var share := 0.0
	if _mouse_on_planet and not _dragging and _life_panel.overlay_mode() == BiosphereOverlay.Mode.DOMINANT:
		var tile := _tile_under(_mouse_pos)
		if tile >= 0:
			var top := _biosphere.tile_top(tile, _life_panel.limbs_only())
			id = int(top.x)
			share = top.y
	_life_panel.show_planet_hover(id, share, _mouse_pos)


## The life tile under a screen position, or -1 if the planet isn't there.
func _tile_under(screen: Vector2) -> int:
	var dir := _dir_under(screen)
	if dir == Vector3.ZERO:
		return -1
	return _biosphere.grid.nearest(dir)


## The point of the planet under a screen position, as a unit vector in the
## planet's own frame (Vector3.ZERO if the planet isn't there).
func _dir_under(screen: Vector2) -> Vector3:
	var o := _camera.project_ray_origin(screen)
	var d := _camera.project_ray_normal(screen)
	var r := _vis_radius()
	# Ray-sphere intersection (planet centred at the origin).
	var b := o.dot(d)
	var c := o.dot(o) - r * r
	var disc := b * b - c
	if disc < 0.0:
		return Vector3.ZERO
	var t := -b - sqrt(disc)
	if t < 0.0:
		return Vector3.ZERO
	var local := _planet_pivot.global_transform.affine_inverse() * (o + d * t)
	return local.normalized()


## Repaints the life overlay and the life panel.
func _update_life_view() -> void:
	if _biosphere == null:
		return
	var mode := _life_panel.overlay_mode()
	var mix := 0.0 if mode == BiosphereOverlay.Mode.OFF else 1.0
	if mix > 0.0 and not _flat_view.visible:   # (it hides the globe)
		_overlay.update(_biosphere, mode, _life_panel.limbs_only(), _view_clock)
	for mat in [_planet_mat, _ocean.shader_material]:
		mat.set_shader_parameter("life_mix", mix)
	var b := _biosphere
	var status: String
	if b.has_life():
		status = "%d living species." % b.living_species()
	elif b.origins > 0:
		status = "All life is extinct."
	elif b.year < _bio_cfg.origin_delay_years:
		status = "Lifeless. Life can start in %s." % TimeFormat.duration(
				(_bio_cfg.origin_delay_years - b.year) * PlanetConfig.YEAR_S)
	else:
		status = "Lifeless, waiting for life to start at a sea vent or in a tide pool."
	var note := ""
	var behind := _sim_time / PlanetConfig.YEAR_S - b.year
	var lag_ok := maxf(LIFE_LAG_NOTE_YR, LIFE_LAG_NOTE_S * _time_scale / PlanetConfig.YEAR_S)
	if behind > maxf(lag_ok, 0.02 * b.year):
		note = "Life is %s behind the clock and catching up." % TimeFormat.duration(
				behind * PlanetConfig.YEAR_S)
	var stats := "Species ever: %d (%d extinct)\nTotal biomass: %.2f\nOrigins of life: %d" % [
			b.reg.count, b.reg.count - b.living_species(), b.total_biomass, b.origins]
	_life_panel.set_status(status, note, stats)
	_life_panel.show_biosphere(b)
	_life_panel.set_limbs_available(b.has_limbed_life())
	if _flat_view.visible:
		_flat_view.set_limbs_only(_life_panel.limbs_only())


# --- Disasters ---------------------------------------------------------------

## Haze (optical depth) in the sky now, on the planet clock, for the climate shown.
func _haze_now() -> float:
	if _biosphere == null or _biosphere.hazards == null:
		return 0.0
	var frame_years := _time_scale * get_process_delta_time() / PlanetConfig.YEAR_S
	return _biosphere.hazards.haze_tau(_sim_time / PlanetConfig.YEAR_S, maxf(frame_years, 1.0))


func _arm_hazard(kind: String, level: int) -> void:
	if _phase != Phase.RUNNING or _biosphere == null or _biosphere.hazards == null:
		return
	# The click has to land on the globe: clear away what covers it.
	_index_view.close_index()
	_flat_view.close()
	_life_panel.set_tree_visible(false)
	_hazard_armed = {"kind": kind, "level": level}
	var what := {"impact": "an asteroid to hit", "volcano": "a volcano to erupt", "tsunami": "an earthquake to start a tsunami",
			"wildfire": "a wildfire to start", "hurricane": "a hurricane to form (on the sea) or strike (on land)",
			"flood": "a flood", "drought": "a drought", "blizzard": "a blizzard", "landslide": "a slope to give way"}
	_panel.set_hazard_note("Click the planet where you want %s. Esc cancels." % what.get(kind, "it"))


func _disarm_hazard() -> void:
	_hazard_armed = {}
	_panel.set_hazard_note("")


func _fire_hazard(screen: Vector2) -> void:
	var dir := _dir_under(screen)
	if dir == Vector3.ZERO or _biosphere == null or _biosphere.hazards == null:
		return
	_biosphere.settle()   # The ground must not be half way through a plate step
	var hz = _biosphere.hazards
	hz.clock_year = _sim_time / PlanetConfig.YEAR_S
	var level: int = _hazard_armed["level"]
	match _hazard_armed["kind"]:
		"impact":
			hz.impact_at(dir, IMPACT_SIZES_KM[level])
		"volcano":
			hz.erupt_at(dir, VOLCANO_VEIS[level])
		"tsunami":
			hz.quake(dir, QUAKE_MAGNITUDES[level], -1, true)
		_:
			if _hazard_armed["kind"] in WEATHER_HAZARDS:
				hz.trigger_at(_hazard_armed["kind"], dir, level)
	_disarm_hazard()
	_biosphere.terrain_edited()
	_drain_biosphere_events()


func _drain_biosphere_events() -> void:
	for e in _biosphere.take_events():
		_log_event(e)


## Every frame: flashes for new events, tsunami waves, and the log while paused.
func _update_hazards(delta: float) -> void:
	if _biosphere == null or _biosphere.hazards == null:
		return
	var hz = _biosphere.hazards
	hz.clock_year = _sim_time / PlanetConfig.YEAR_S
	if _paused:
		_drain_biosphere_events()
	hz.visual_ok = _time_scale <= TSUNAMI_MAX_CLOCK and not _tsunami_live and not _paused and not _skipping
	for f in hz.flashes:
		var fx := HazardFlash.new()
		_planet_pivot.add_child(fx)
		fx.setup(f["dir"], _vis_radius(), f["kind"], f["size"], f)
		_playing.append({"node": fx, "manual": f["manual"]})
		_mark_ground(f, fx.life_s())
		if not f["manual"]:
			_hazard_gap = NATURAL_GAP_S / maxf(_hazard_rate, 0.1)
	hz.flashes.clear()
	_scars.advance(delta, _planet_mat)
	_hazard_gap -= delta
	_playing = _playing.filter(func(p: Dictionary) -> bool: return is_instance_valid(p["node"]))
	var natural := 0
	for p in _playing:
		if not p["manual"]:
			natural += 1
	var room := clampi(roundi(MAX_NATURAL_DISASTERS * sqrt(_hazard_rate)), 1, 6)
	hz.stage_open = natural < room and _hazard_gap <= 0.0 and not _paused
	if _tsunami_live:
		for r in hz.tsunami_requests:   # Another source while a wave is running: they mix
			_tsunami.add_source(r["dir"], r["amp"], r["radius_km"], r["kind"])
			_tsunami.extend(_wave_hours())
		hz.tsunami_requests.clear()
		_play_tsunami(delta)
	elif not hz.tsunami_requests.is_empty():
		var best: Dictionary = hz.tsunami_requests[0]
		for r in hz.tsunami_requests:
			if float(r["amp"]) * float(r["radius_km"]) > float(best["amp"]) * float(best["radius_km"]):
				best = r
		hz.tsunami_requests.clear()
		_start_tsunami(best)


## Leaves a disaster's mark on the ground, spreading as the disaster plays out.
func _mark_ground(f: Dictionary, life_s: float) -> void:
	var reach := HazardFlash.drawn_reach(f["angle"])
	if f["kind"] != "storm":
		_scars.add(f["dir"], reach * 0.9, f["kind"], life_s * 0.7)
		return
	# A storm flattens the land it crosses, as it gets there.
	var path: Array = f["path"]
	for i in path.size():
		if _biosphere.env.is_ocean[_biosphere.grid.nearest(path[i])] == 0:
			_scars.add(path[i], reach * 0.6, "storm", life_s * 0.1,
					life_s * 0.85 * float(i) / maxf(path.size() - 1, 1.0))


func _wave_hours() -> float:
	return 1.3 * PI * cfg.radius_m() / _tsunami.ocean_speed() / 3600.0


func _start_tsunami(req: Dictionary) -> void:
	var plates = _biosphere.plates
	if _tsunami == null:
		_tsunami = Tsunami.new(plates.grid, cfg.radius_m(), cfg.surface_gravity())
	_wave_ground = plates.elev.duplicate()
	_wave_ground_step = plates.steps
	_wave_ground_timer = WAVE_GROUND_S
	_tsunami.start(_wave_ground, req["damping"], _wave_hours())
	_tsunami.add_source(req["dir"], req["amp"], req["radius_km"], req["kind"])
	_tsunami_live = true
	_wave_time = 0.0
	_wave_to = _drawn_waves()
	_wave_from = PackedFloat32Array()
	_wave_from.resize(_wave_to.size())
	_flood_timer = FLOOD_INTERVAL_S
	_flood_done = PackedFloat32Array()
	_flood_done.resize(_tsunami.count)
	_flood_toll = {"share": 0.0, "species": 0, "alive": false}


func _play_tsunami(delta: float) -> void:
	# At a fast clock the continents drift while the wave crosses the sea.
	_wave_ground_timer -= delta
	if _wave_ground_timer <= 0.0:
		_wave_ground_timer = WAVE_GROUND_S
		var plates = _biosphere.plates
		if plates.steps != _wave_ground_step:
			_flood_coasts()   # What it reached on the old coast
			_wave_ground = plates.elev.duplicate()
			_wave_ground_step = plates.steps
			_tsunami.set_sea_floor(_wave_ground)
	# The wave crosses the sea in minutes, so a solver step lasts many frames: blend between steps.
	_wave_time += delta * _tsunami.playback_rate(WAVE_CROSSING_S)
	if _wave_time >= _tsunami.dt_s:
		_wave_from = _wave_to
		_wave_time -= _tsunami.advance(_wave_time, WAVE_MAX_STEPS)
		_wave_time = minf(_wave_time, _tsunami.dt_s)
		_wave_to = _drawn_waves()
	var blend := clampf(_wave_time / _tsunami.dt_s, 0.0, 1.0)
	var shown := PackedFloat32Array()
	shown.resize(_wave_to.size())
	for i in shown.size():
		shown[i] = lerpf(_wave_from[i], _wave_to[i], blend)
	_ocean.set_waves(shown)
	_flood_timer -= delta
	if _flood_timer <= 0.0:
		_flood_timer = FLOOD_INTERVAL_S
		_flood_coasts()
	if not _tsunami.active:
		_end_tsunami()


## The wave field as heights to draw (display units).
func _drawn_waves() -> PackedFloat32Array:
	var n := _ocean.vertex_count()
	var out := PackedFloat32Array()
	out.resize(n)
	var eta := _tsunami.eta
	for i in n:
		out[i] = WAVE_SHOW_MAX_UNITS * tanh(eta[i] / WAVE_SHOW_REF_M)
	return out


## Floods the coasts the wave has reached so far: kills life there and leaves mud.
## Returns how many places are flooded.
func _flood_coasts() -> int:
	var flood := _tsunami.flood_depths(_wave_ground)
	var fresh: Array = []
	var grew := false
	for v in flood.size():
		flood[v] = maxf(flood[v], _flood_done[v])
		grew = grew or flood[v] > _flood_done[v]
		if flood[v] > 0.0 and _flood_done[v] <= 0.0:
			fresh.append(v)
	if grew:
		var before := _biosphere.census()
		_biosphere.apply_flood(flood, _flood_done)
		var toll := _biosphere.toll_since(before)
		_flood_toll["share"] = 1.0 - (1.0 - float(_flood_toll["share"])) * (1.0 - float(toll["share"]))
		_flood_toll["species"] += toll["species"]
		_flood_toll["alive"] = _flood_toll["alive"] or toll["alive"]
	# Mud on the deepest-flooded new places, a few cells apart.
	fresh.sort_custom(func(a: int, b: int) -> bool: return flood[a] > flood[b])
	var dirs := _biosphere.plates.grid.dirs
	var marked: Array = []
	for v in fresh:
		if marked.size() >= 4:
			break
		if marked.all(func(m: int) -> bool: return dirs[m].dot(dirs[v]) < cos(0.08)):
			marked.append(v)
			_scars.add(dirs[v], 0.07, "flood", 20.0)
	_flood_done = flood
	var places := 0
	for f in flood:
		places += int(f > 0.0)
	return places


## The wave is over: report. quiet: the planet is going away, so just stop.
func _end_tsunami(quiet := false) -> void:
	if not _tsunami_live:
		return
	_tsunami_live = false
	_ocean.set_waves(PackedFloat32Array())
	if quiet or _biosphere == null or _biosphere.plates == null:
		return
	var places := _flood_coasts()
	if places > 0:
		var worst := 0.0
		for f in _flood_done:
			worst = maxf(worst, f)
		_log_event("The tsunami floods %d coastal areas, up to %.1f m deep at the shore.%s" % [places, worst,
				Hazards.toll_sentence(_flood_toll)])
	else:
		var high := 0.0
		for e in _tsunami.eta_max:
			high = maxf(high, e)
		_log_event("The tsunami fades without flooding the land (highest wave %.1f m)." % high)


func _update_camera() -> void:
	if _camera == null or not _camera.is_inside_tree():
		return
	var dist := _vis_radius() * _zoom
	var b := _view_basis
	if _follow:
		b = Basis(Vector3.UP, _spin_angle) * b
	_camera.transform = Transform3D(b, b.z * dist)
	_sun.fit_shadow(dist + _vis_radius())
	# Shift the view so the planet is centred between the panels.
	var view_size := get_viewport().get_visible_rect().size
	if view_size.x > 0.0 and view_size.y > 0.0:
		var half_w_world := dist * tan(deg_to_rad(_camera.fov) * 0.5) * view_size.x / view_size.y
		var right := LifePanel.PANEL_WIDTH if (_life_panel != null and _life_panel.visible) else 0.0
		_camera.h_offset = -((_panel.occupied_width() - right) * 0.5) / (view_size.x * 0.5) * half_w_world
	# The ocean shell doesn't turn with the planet: tell its shader the spin,
	# so life drawn on the sea stays on its tiles.
	if _ocean != null:
		_ocean.shader_material.set_shader_parameter("life_frame", Basis(Vector3.UP, -_spin_angle))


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

	_sun = SunBody.new()
	add_child(_sun)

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
	_star_readout(lines, running)
	lines.append("")
	_climate_readout(lines, running)
	lines.append("")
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


func _star_readout(lines: PackedStringArray, running: bool) -> void:
	var cls: Array = cfg.star_class()
	lines.append("Star: %s-type %s, %s K" % [cls[0], cls[1],
			TimeFormat.thousands(roundf(cfg.star_temperature_k()))])
	var bright := "Brightness: %.2f × Sun" % cfg.star_luminosity_solar()
	if running:
		bright += "  (started %.2f)" % _initial.star_luminosity_solar()
	lines.append(bright)
	lines.append("Star age: %s (%d%% of its %s life)" % [_fmt_gyr(cfg.star_age_s()),
			int(cfg.star_age_fraction * 100.0), _fmt_gyr(cfg.star_lifetime_s())])
	lines.append("Year: %s" % TimeFormat.duration(cfg.year_s()))
	var e := cfg.eccentricity
	var s_mean := cfg.flux_at_mean_distance() / PlanetConfig.EARTH_FLUX
	var s_line := "Sunlight: %.2f × Earth's" % (cfg.mean_flux() / PlanetConfig.EARTH_FLUX)
	if e >= 0.005:
		s_line += " (%.2f–%.2f over the year)" % [s_mean / pow(1.0 + e, 2.0), s_mean / pow(1.0 - e, 2.0)]
	lines.append(s_line)
	var hz := cfg.habitable_zone_au()
	var where := "inside it"
	if cfg.orbit_au < hz.x:
		where = "planet is too close"
	elif cfg.orbit_au > hz.y:
		where = "planet is too far"
	lines.append("Habitable zone: %s–%s AU (%s)" % [_fmt_au(hz.x), _fmt_au(hz.y), where])


## Rain, storms and the climate zones from pole to pole.
func _weather_readout(lines: PackedStringArray) -> void:
	if _weather.is_empty():
		return
	if not _weather["active"]:
		lines.append("Weather: none (no liquid water to rain)")
	else:
		var storms := 0
		var sky := Weather.sky_at(cfg, _climate, _weather, _orbit_m / TAU)
		for v in sky["storm"]:
			if v > 0.15:
				storms += 1
		lines.append("Weather: %d rain belts per hemisphere, %s now" % [int(_weather["cells"]),
				"storms in %d of 18 latitude bands" % storms if storms > 0 else "no big storms"])
	lines.append("Climate zones:")
	for l in Weather.zone_lines(_weather):
		lines.append("  " + l)


func _climate_readout(lines: PackedStringArray, running: bool) -> void:
	var c := _climate
	var t: float = c["t_global"]
	var avg := "Average temperature: %s" % _fmt_c(t)
	if running and not _initial_climate.is_empty():
		avg += "  (started %s)" % _fmt_c(_initial_climate["t_global"])
	lines.append(avg)
	lines.append("Climate: %s" % c["regime"])
	var t_eq: float = c["t_no_greenhouse"]
	lines.append("Without greenhouse: %s (greenhouse adds %+.0f °C)" % [_fmt_c(t_eq), t - t_eq])
	var ba: PackedFloat32Array = c["band_annual"]
	var n := Climate.BANDS
	lines.append("Yearly average: equator %s, north pole %s, south pole %s" % [
			_fmt_c((ba[n / 2 - 1] + ba[n / 2]) * 0.5), _fmt_c(ba[n - 1]), _fmt_c(ba[0])])
	# Seasons at 45° in each hemisphere (bands centred on ±45°).
	for pair in [[13, "45° N"], [4, "45° S"]]:
		var lo := INF
		var hi := -INF
		for k in Climate.STEPS:
			var v := Climate.season_temp(c, pair[0], float(k) / Climate.STEPS)
			lo = minf(lo, v)
			hi = maxf(hi, v)
		lines.append("Seasons at %s: %s to %s" % [pair[1], _fmt_c(lo), _fmt_c(hi)])
	_weather_readout(lines)
	if cfg.water_percent > 0.0:
		lines.append("Ice cover: %d%% of the surface" % roundi(float(c["ice_fraction"]) * 100.0))
		if running and _biosphere != null and _biosphere.glacial != null:
			var ice_age: String = _biosphere.glacial.status_text()
			if ice_age != "":
				lines.append(ice_age)
			lines.append("Orbit now: tilt %.1f°, eccentricity %.3f (both cycle slowly, and the tilt, the orbit and its closest point set when ice ages come)" % [
					cfg.axial_tilt_deg, cfg.eccentricity])
		if cfg.pressure_atm < 0.00604:
			lines.append("Air pressure is below water's triple point: ice turns straight to vapour, no liquid water.")
		else:
			lines.append("Water boils at %s here" % _fmt_c(c["boiling_k"]))
	var mix := cfg.atmosphere_mix()
	lines.append("Air: %s atm. N2 %s, O2 %s, CO2 %s, CH4 %s" % [_fmt_atm(cfg.pressure_atm),
			_fmt_pct(mix["n2"]), _fmt_pct(mix["o2"]), _fmt_pct(mix["co2"]), _fmt_pct(mix["ch4"])])
	var tau: Dictionary = c["tau"]
	lines.append("Greenhouse strength: water vapour %.2f, CO2 %.2f, CH4 %.2f, dense air %.2f" % [
			tau["h2o"], tau["co2"], tau["ch4"], tau["cia"]])
	lines.append("Albedo (light reflected): %d%%" % roundi(float(c["albedo"]) * 100.0))


static func _fmt_c(k: float) -> String:
	return "%.0f °C" % (k - 273.15)


static func _fmt_gyr(s: float) -> String:
	var gyr := s / PlanetConfig.YEAR_S / 1.0e9
	if gyr >= 1000.0:
		return "%s billion years" % TimeFormat.thousands(roundf(gyr))
	if gyr >= 1.0:
		return "%.2f billion years" % gyr
	return "%.0f million years" % (gyr * 1000.0)


static func _fmt_au(v: float) -> String:
	return "%.3f" % v if v < 0.1 else "%.2f" % v


static func _fmt_atm(v: float) -> String:
	if v < 0.01:
		return "%.3f" % v
	if v < 10.0:
		return "%.2f" % v
	return "%.0f" % v


## A gas share given in percent: small amounts in ppm.
static func _fmt_pct(v: float) -> String:
	if v <= 0.0:
		return "0"
	var ppm := v * 1.0e4
	if ppm < 100.0:
		return "%.1f ppm" % ppm
	if v < 0.1:
		return "%s ppm" % TimeFormat.thousands(ppm)
	if v < 10.0:
		return "%.2f%%" % v
	return "%.1f%%" % v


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
