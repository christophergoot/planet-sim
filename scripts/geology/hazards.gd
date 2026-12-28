extends RefCounted
## Natural disasters on the plate model's terrain: volcanoes, asteroid
## impacts and the earthquakes and landslides that start tsunamis. Rates and
## sizes follow Earth's record, scaled to the planet; effects are worked out
## from the size of each event.
##
## Volcanoes. Eruptions of each size class (VEI 4 to 8, plus rare flood-basalt
## floods) occur at random in proportion to the vent energy the plates leave
## along ridges and arcs, and 20% of the time over a few fixed mantle hot
## spots, which the drifting plates carry across and so draw island chains.
## An eruption piles up a cone (its erupted volume spread over the cell),
## kills life under its ash, and loads the stratosphere with sulphate haze
## (cooling the climate for a few years). Flood basalts add CO2. An eruption in
## shallow water can start a tsunami.
##
## Asteroids. Impactors follow the observed size distribution, N(>D) ~ D^-2,
## with Earth's rate (a 1 km body about every 500,000 years, 10 km every
## 50-100 million years). Small ones burn up in thick air. The crater comes
## from the Collins et al. (2005) scaling of impact energy, speed, angle and
## gravity; it excavates the terrain (volume conserved, ejecta blanket around
## it, sediment filling it in over time), lights a hydrothermal vent, kills
## life by blast and heat nearby and, for the largest, everywhere, and throws
## up dust that blocks the sun. Ocean impacts start a tsunami.
##
## Earthquakes. Strain builds where plates close on each other, and is
## released with the Gutenberg-Richter size spread. Great quakes under the
## sea lift the sea floor and start a tsunami (the wave itself is simulated by
## tsunami.gd, but only when the clock is slow enough to watch it).
##
## Landslides. Slopes fail in proportion to the relief the plates build and the
## shaking along convergent boundaries (and great quakes and big eruptions set
## them off): from small slides up to sector collapses and submarine megaslides
## like Storegga. The rock moves downhill, kills life in its run-out and, if it
## lands in the sea, starts a tsunami.
##
## Wildfires, hurricanes, floods, droughts and blizzards live in
## climate_hazards.gd (they need the climate): see there.
##
## Major disasters. With a viewer (`paced`), natural disasters take turns: one
## becomes a major disaster only when the scene has room for it (`stage_open`),
## the rest pass in the background with the effects described above. A major
## disaster, or one started by hand, hits everything within the area it is
## drawn over, kills far more of it, visibly reshapes the land, leaves a mark on
## the ground (hazard_scars.gd) and is logged with its death toll.
##
## At high clock speeds a tick spans many events. Small classes are then
## sampled as a few weighted "swarms" (the terrain and haze statistics stay
## right) and only the individual large events are logged.

const TileGrid = preload("res://scripts/life/tile_grid.gd")
const Plates = preload("res://scripts/geology/plates.gd")
const Util = preload("res://scripts/geology/hazard_util.gd")
const ClimateHazards = preload("res://scripts/geology/climate_hazards.gd")

const EARTH_RADIUS_M := 6.371e6
const HOTSPOTS := 5
const HOTSPOT_SHARE := 0.2           ## Share of eruptions that happen over hot spots
const HOTSPOT_KM3_PER_YR := 0.06     ## Lava a hot spot adds (km3/yr)
const SHOW_LAMBDA := 2.0               ## Events up to this many a second of viewing are drawn even when too many to log
const SLIDE_REFRESH_STEPS := 8         ## Redo the landslide weights every this many plate steps
const MAX_SAMPLES := 24              ## Largest number of sampled events per class per tick
const LOG_LAMBDA := 0.15             ## Log single events of a kind only if fewer than this many happen per second of viewing
const DUST_DECAY_YR := 2.0
const SULPHATE_DECAY_YR := 1.5
const MAJOR_REACH := 1.5             ## Major disasters: how much further they kill
const MAJOR_MIN_ANGLE := 0.09        ## ... and the least they reach (radians, about 570 km on Earth)
const MAJOR_MIN_MORT := 0.35         ## ... and the least share they kill at the centre
const CONE_KM := {4: 0.4, 5: 0.8, 6: 1.2, 7: 1.8, 8: 2.6}   ## Height a major eruption builds, by VEI
const QUAKE_MIN_MW := 7.5
const QUAKE_MAX_MW := 9.6

## Eruption classes: VEI, events/yr on Earth, mean volume (km3), haze optical
## depth, ash fall radius (km), haze lifetime (yr).
const VOLCANO_CLASSES := [
	{"vei": 4, "rate": 1.0, "vol": 0.3, "tau": 0.01, "ash": 15.0, "decay": 1.5},
	{"vei": 5, "rate": 0.12, "vol": 3.0, "tau": 0.05, "ash": 40.0, "decay": 1.5},
	{"vei": 6, "rate": 0.012, "vol": 30.0, "tau": 0.2, "ash": 120.0, "decay": 2.0},
	{"vei": 7, "rate": 0.0015, "vol": 300.0, "tau": 0.8, "ash": 400.0, "decay": 2.5},
	{"vei": 8, "rate": 2.5e-5, "vol": 3000.0, "tau": 5.0, "ash": 1500.0, "decay": 3.0},
	{"vei": 9, "rate": 2.5e-8, "vol": 1.5e6, "tau": 0.4, "ash": 1500.0, "decay": 3.0e5},
]
## Landslides: volume (km3), events/yr on Earth (those that matter), run-out (km).
const SLIDE_CLASSES := [
	{"name": "Landslide", "vol": 0.05, "rate": 60.0, "run": 8.0},
	{"name": "Rock avalanche", "vol": 1.0, "rate": 1.0, "run": 30.0},
	{"name": "Sector collapse", "vol": 30.0, "rate": 0.004, "run": 120.0},
	{"name": "Submarine megaslide", "vol": 1500.0, "rate": 3.0e-5, "run": 300.0, "sea": true},
]
const CO2_PERCENT_PER_KM3 := 8.0e-8  ## Flood basalts: ~0.12% of the air per 1.5 million km3

var plates: Plates                    ## Plates (terrain, vents, convergence)
var rate_mult := 1.0                  ## 0 = no natural disasters; the user's setting
var life_share := 1.0                 ## Share of the clock's years that evolution keeps up with (1 = all)
var years_per_second := 0.0           ## Clock speed (years per real second); 0 in headless runs (then per step)
var clock_year := -1.0                ## Planet clock (years): events are stamped with it when set (>= 0)
var visual_ok := false                ## The clock is slow enough to show a tsunami
var events := PackedStringArray()     ## Plain sentences for the event log
var tsunami_requests: Array = []      ## {"dir","amp","radius_km","kind","damping","text"} for a wave simulation
var flashes: Array = []               ## {"dir","kind","size"}: where to draw a flash (size 0..1)
var major_change := false             ## A large change to the terrain: the biosphere should rebuild its tiles
var co2_pulse := 0.0                  ## % of the air to add (drained by the biosphere)
var disturbance := Callable()         ## (dir, radius_km, mortality, land, sea): kills life
var census := Callable()              ## () -> what is alive, and
var toll_since := Callable()          ## (census) -> what has died since (see Biosphere)
var paced := false                    ## Someone is watching: natural disasters take turns
var stage_open := false               ## There is room for a natural major disaster now (set every frame)
var counts := {"volcano": 0, "impact": 0, "quake": 0, "landslide": 0, "wildfire": 0, "hurricane": 0,
		"flood": 0, "drought": 0, "blizzard": 0}   ## Events so far (sampled "swarms" count once)
var climate: ClimateHazards           ## Fires, storms, floods, droughts, blizzards (need attach_climate)

var _cfg                              ## PlanetConfig (a copy)
var _grid: TileGrid
var _rng := RandomNumberGenerator.new()
var _radius_m := EARTH_RADIUS_M
var _area_ratio := 1.0
var _cell_km2 := 50000.0
var _spacing_km := 220.0
var _hot_dirs := PackedVector3Array()
var _haze: Array = []                 ## {"t","area","decay"}: haze events (area = optical depth x years), for the display
var _haze_life: Array = []            ## The same events, for the life simulation (consumed tick by tick)
var _w_steps := -1
var _weighing := false                ## rebuild_weights() has started and isn't finished
var _cum_vent := PackedFloat32Array()
var _cum_conv := PackedFloat32Array()
var _cum_slide := PackedFloat32Array()
var _slide_steps := -1000000           ## plates.steps when the slide weights were last made
var _ref_slide := 1.0
var _act_slide := 1.0
var _ref_vent := 1.0
var _ref_conv := 1.0
var _act_vent := 1.0
var _act_conv := 1.0
var _stamp := PackedInt32Array()
var _stamp_id := 0
var _year := 0.0
var _ref_ready := false
var _hot_years := 0.0
var _show_events := false             ## The class being sampled is rare enough to draw each event
var _manual := false                  ## The event was started by hand
var _step_dt := 0.0                   ## Length (years) of the step being drawn; 0 for manual events


func _init(planet_cfg, plates_model: Plates, seed_value: int) -> void:
	_cfg = planet_cfg
	plates = plates_model
	_grid = plates.grid
	_rng.seed = hash([seed_value, "hazards"])
	_radius_m = planet_cfg.radius_m()
	_area_ratio = pow(_radius_m / EARTH_RADIUS_M, 2.0)
	_cell_km2 = 4.0 * PI * pow(_radius_m / 1000.0, 2.0) / _grid.count
	_spacing_km = sqrt(_cell_km2) * 1.07
	_stamp.resize(_grid.count)
	climate = ClimateHazards.new(self, planet_cfg, seed_value)
	for i in HOTSPOTS:
		_hot_dirs.append(Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized())
	rebuild_weights()
	_ref_vent = maxf(_cum_vent[_cum_vent.size() - 1], 1.0e-6)   # Earth-like activity = the start
	_ref_conv = maxf(_cum_conv[_cum_conv.size() - 1], 1.0e-6)
	_ref_slide = maxf(_cum_slide[_cum_slide.size() - 1], 1.0e-6)
	_ref_ready = true


# --- Natural events ------------------------------------------------------------

## Draws the events of dt_years (ending at year `now`). A step of any length
## works: short ones give single events, long ones swarms. Call it every
## frame with the clock's years, so events happen as the clock passes.
func step(dt_years: float, now: float) -> void:
	_year = now
	_step_dt = dt_years
	if plates.steps != _w_steps and not _weighing:
		rebuild_weights()
	var scale := rate_mult * _area_ratio
	if scale <= 0.0 or dt_years <= 0.0:
		return
	if _haze.size() > 4000:
		haze_tau(_clock_now(), 1.0)   # Forget faded haze (the display list; the screen normally does this)
	_hotspots(dt_years)
	var horizon := years_per_second if years_per_second > 0.0 else dt_years
	for c in VOLCANO_CLASSES:
		var lam: float = float(c["rate"]) * _act_vent * scale * dt_years
		var loggable: bool = float(c["rate"]) * _act_vent * scale * horizon <= LOG_LAMBDA
		_show_events = float(c["rate"]) * _act_vent * scale * horizon <= SHOW_LAMBDA
		_sample_class(lam, func(w: float, single: bool) -> void:
			_erupt_random(c, w, single, loggable))
	_asteroids(dt_years, scale, horizon)
	for c in SLIDE_CLASSES:
		var rate: float = float(c["rate"]) * _act_slide * scale
		_show_events = rate * horizon <= SHOW_LAMBDA
		_sample_class(rate * dt_years, func(w: float, single: bool) -> void:
			_slide_random(c, w, single, rate * horizon <= LOG_LAMBDA))
	climate.step(dt_years, now, scale, horizon)
	if visual_ok and tsunami_requests.is_empty() and (stage_open or not paced):
		_natural_quakes(dt_years, scale)


func _sample_class(lam: float, call: Callable) -> void:
	Util.sample_class(_rng, lam, MAX_SAMPLES, call)


func _poisson(lam: float) -> int:
	return Util.poisson(_rng, lam)


func _hotspots(dt_years: float) -> void:
	_hot_years += dt_years
	if _hot_years < 500.0:
		return   # Lava adds up too slowly to bother the terrain every frame
	var volume := HOTSPOT_KM3_PER_YR * _hot_years * _area_ratio * rate_mult
	_hot_years = 0.0
	for d in _hot_dirs:
		var v := _grid.nearest(d)
		plates.add_relief(v, volume / _cell_km2)
		plates.heat(v, 0.5)


func _erupt_random(c: Dictionary, w: float, single: bool, loggable: bool) -> void:
	var v: int
	if _rng.randf() < HOTSPOT_SHARE:
		v = _grid.nearest(_hot_dirs[_rng.randi() % HOTSPOTS])
	else:
		v = _pick(_cum_vent)
		if v < 0:
			return
	_eruption(v, c, w, single and loggable and int(c["vei"]) >= 6, single, false)


## One eruption (or a swarm of w similar ones) at vertex v.
func _eruption(v: int, c: Dictionary, w: float, log_it: bool, single: bool, manual: bool) -> void:
	var vei: int = c["vei"]
	var dir := _grid.dirs[v]
	var depth_km := maxf(-plates.elev[v], 0.0)
	var volume: float = float(c["vol"]) * w
	var major := take_stage(single, log_it or (_show_events and vei >= 5))
	var before := begin_toll(major)
	log_it = major or (log_it and (not paced or vei >= 8))
	if major and vei < 9:
		_build_cone(v, CONE_KM[vei])
		major_change = true
	if vei >= 9:
		_flood_basalt(v, volume)
		major_change = true
	else:
		major_change = major_change or (vei >= 7 and single)
		plates.add_relief(v, volume / _cell_km2)
	plates.heat(v, minf(0.5 + 0.1 * float(vei - 4), 1.0))
	# Sulphate haze reaches the stratosphere unless a deep sea smothers the blast.
	var tau: float = float(c["tau"]) * (0.1 if depth_km > 0.5 else 1.0)
	var decay: float = c["decay"]
	_add_haze(tau * decay * w, decay)
	if vei >= 9:
		co2_pulse += CO2_PERCENT_PER_KM3 * volume
	if single and disturbance.is_valid():
		var mort := 0.9 if vei < 9 else 0.8
		strike(dir, float(c["ash"]), mort, 1.0, 0.25, major)
	counts["volcano"] += 1
	if depth_km < 2.5 and vei >= 6 and single and (manual or visual_ok):
		# Krakatoa: an eruption or caldera collapse in or beside the sea.
		if _near_sea(v):
			var amp := minf(10.0 * pow(3.5, float(vei - 6)), 150.0)
			_request_tsunami(dir, amp, 25.0 * float(vei - 5), "uplift",
					"A %s eruption sends a tsunami across the sea." % _vei_name(vei))
	if single and vei >= 5 and depth_km < 2.5 and _rng.randf() < 0.1 * float(vei - 4):
		_slide(v, SLIDE_CLASSES[2], 1.0, true, log_it, manual)   # A flank of the cone collapses (St Helens)
	if log_it:
		var big: float = float(c["vol"]) * w
		var line := "%s eruption %s: %s of ash and lava" % [_vei_name(vei), _where(dir), _fmt_km3(big)]
		if vei >= 9:
			line = "Flood basalt: lava floods %s %s and releases CO2 (%.2f%% of the air)." % [
					_fmt_km3(big), _where(dir), CO2_PERCENT_PER_KM3 * volume]
		elif vei >= 7:
			line += ", a haze that will cool the planet for years."
		else:
			line += "."
		events.append(line + toll_text(before))
	if major or (not paced and single and (log_it or (_show_events and vei >= 5))):
		_flash(dir, "volcano", clampf(float(vei) / 9.0, 0.1, 1.0), _angle(minf(float(c["ash"]), 1200.0) * 0.8))


## A flood basalt covers a disc of cells about 2 km deep.
func _flood_basalt(v: int, volume_km3: float) -> void:
	var radius_km := sqrt(volume_km3 / 2.0 / PI)
	var disc := _disk(v, maxf(radius_km, _spacing_km * 0.6))
	var per := volume_km3 / maxi(disc.size(), 1)
	for u in disc:
		plates.add_relief(u, per / _cell_km2)
	plates.heat(v, 1.0)


## The end of the step being drawn, on the planet clock.
func _clock_now() -> float:
	return clock_year if clock_year >= 0.0 else _year


## Sets the planet time (years) that events are stamped with.
func set_year(y: float) -> void:
	_year = y
	_step_dt = 0.0


## Manual eruption of the given VEI (4..9) at direction dir.
func erupt_at(dir: Vector3, vei: int) -> void:
	_step_dt = 0.0
	_show_events = true
	_manual = true
	var v := _grid.nearest(dir)
	for c in VOLCANO_CLASSES:
		if c["vei"] == vei:
			_year = maxf(_year, 0.0)
			_eruption(v, c, 1.0, true, true, true)
			break
	_manual = false


## A major eruption's mountain: height_km at the vent, sloping down over the cells around it.
func _build_cone(v: int, height_km: float) -> void:
	var r := 1.4 * _spacing_km
	for u in _disk(v, r):
		plates.add_relief(u, height_km * (1.0 - _dist_km(_grid.dirs[v], _grid.dirs[u]) / r))


func _vei_name(vei: int) -> String:
	return "VEI %d" % vei if vei < 9 else "Flood-basalt"


# --- Asteroids -------------------------------------------------------------------

## Smallest impactor (km) that gets through the air as a crater-maker.
func min_diameter_km() -> float:
	return clampf(0.05 * pow(maxf(_cfg.pressure_atm, 0.0), 0.8), 0.002, 20.0)


## Impact rate per year of bodies of at least d_km on this planet.
func impact_rate(d_km: float, scale: float) -> float:
	return 2.0e-6 * pow(d_km, -2.0) * scale


func _asteroids(dt_years: float, scale: float, horizon: float) -> void:
	var d_air := min_diameter_km()
	# Sample only as many impacts as is sensible: skip those too small to matter at this tick length.
	var d_min := maxf(d_air, sqrt(2.0e-6 * scale * dt_years / float(MAX_SAMPLES)))
	var d_max := 200.0
	if d_min >= d_max:
		return
	var lam := impact_rate(d_min, 1.0) * scale * dt_years - impact_rate(d_max, 1.0) * scale * dt_years
	var d_log := maxf(sqrt(2.0e-6 * scale * horizon / LOG_LAMBDA), 0.1)
	var d_show := maxf(sqrt(2.0e-6 * scale * horizon / SHOW_LAMBDA), 0.05)
	var n := _poisson(lam)
	for _i in mini(n, MAX_SAMPLES * 2):
		# Inverse transform of N(>D) ~ D^-2 between d_min and d_max.
		var u := _rng.randf()
		var d := d_min / sqrt(1.0 - u * (1.0 - pow(d_min / d_max, 2.0)))
		var dir := Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()
		_show_events = d >= d_show
		impact(dir, d, -1.0, -1.0, d >= d_log)


## Physics of one impact. Returns the numbers (for the caller's own report).
## speed_kms / angle_deg: pass a negative value to draw them at random.
func impact(dir: Vector3, d_km: float, speed_kms := -1.0, angle_deg := -1.0, log_it := true, manual := false) -> Dictionary:
	var v_esc: float = _cfg.escape_velocity()
	var speed := speed_kms * 1000.0
	if speed <= 0.0:
		var v_inf := _rng.randf_range(8.0, 22.0) * 1000.0
		speed = sqrt(v_inf * v_inf + v_esc * v_esc)
	var theta := deg_to_rad(angle_deg) if angle_deg > 0.0 else asin(sqrt(_rng.randf()))
	theta = clampf(theta, deg_to_rad(10.0), deg_to_rad(90.0))
	var g: float = _cfg.surface_gravity()
	var rho_i := 3000.0
	var rho_t := 2700.0
	var len_m := d_km * 1000.0
	var mass := rho_i * PI / 6.0 * pow(len_m, 3.0)
	var energy := 0.5 * mass * speed * speed                   # J
	var e_mt := energy / 4.184e15                              # megatons of TNT

	# Transient crater (Collins et al. 2005), then the final crater.
	var d_tc := 1.161 * pow(rho_i / rho_t, 1.0 / 3.0) * pow(len_m, 0.78) \
			* pow(speed, 0.44) * pow(g, -0.22) * pow(sin(theta), 1.0 / 3.0)
	var d_simple_complex := 3200.0 * 9.81 / g
	var d_f: float
	var depth_f: float
	if d_tc < d_simple_complex / 1.25:
		d_f = 1.25 * d_tc
		depth_f = 0.2 * d_f
	else:
		d_f = 1.17 * pow(d_tc, 1.13) / pow(d_simple_complex, 0.13)
		depth_f = 0.294 * pow(d_f / 1000.0, 0.301) * 1000.0
	var d_f_km := d_f / 1000.0
	var depth_f_km := depth_f / 1000.0
	var major := take_stage(true, log_it or _show_events)
	var before := begin_toll(major)
	log_it = major or (log_it and (not paced or d_km >= 5.0))
	major_change = major_change or major or d_f_km >= 20.0

	var v := _grid.nearest(dir)
	var sea_m := maxf(-plates.elev[v] * 1000.0, 0.0)
	var ocean := sea_m > 20.0
	# In deep water the sea floor is spared; shallow water hardly matters.
	var floor_hit := 1.0
	if ocean:
		floor_hit = clampf((1.2 - sea_m / maxf(d_tc, 1.0)), 0.0, 1.0)
	if floor_hit > 0.0:
		_dig(v, dir, d_f_km, depth_f_km * floor_hit, major)
	if d_f_km >= 30.0 and floor_hit > 0.0:
		for u in _disk(v, d_f_km * 0.5):
			plates.heat(u, 0.85)    # Melt sheet and fractured rock: a hydrothermal system

	# Life: blast, heat and falling ejecta around the crater, everywhere for the largest.
	var kill_km := maxf(0.75 * d_f_km, 4.0 * pow(maxf(e_mt, 0.0), 1.0 / 3.0))
	kill_km = minf(kill_km, PI * _radius_m / 1000.0)
	var global_land := 0.0
	if e_mt > 1.0e6:
		global_land = clampf(0.1 + 0.2 * log(e_mt / 1.0e6) / log(10.0), 0.0, 0.97)
	if disturbance.is_valid():
		strike(dir, kill_km, 1.0, 1.0, 0.5 if not ocean else 1.0, major)
		if global_land > 0.0:
			disturbance.call(dir, -1.0, global_land, 1.0, 0.5)

	# Dust and soot in the sky (water absorbs most of an ocean impact's).
	var tau := clampf(0.8 * sqrt(e_mt / 1.0e5), 0.0, 40.0) * (0.35 if ocean else 1.0)
	if tau > 0.001:
		_add_haze(tau * DUST_DECAY_YR, DUST_DECAY_YR)

	# Ocean impacts push the water out of a cavity: a tsunami.
	var tsunami := false
	if ocean and sea_m > 50.0:
		var cavity_m := minf(sea_m, d_tc / 2.83)
		if cavity_m > 30.0 and (manual or visual_ok):
			_request_tsunami(dir, cavity_m, d_tc / 2000.0, "crater", "", 3.0e-5)
			tsunami = true

	counts["impact"] += 1
	if log_it:
		var line := "Asteroid impact %s: a %s body hit %s at %.0f km/s (%s TNT), leaving a %s crater." % [
				_where(dir), _fmt_length_km(d_km), "the sea" if ocean else "the land",
				speed / 1000.0, _fmt_megatons(e_mt), _fmt_length_km(d_f_km)]
		if tsunami:
			line += " A tsunami spreads from the splash."
		if global_land >= 0.5:
			line += " The sky goes dark; about %d%% of life on land is lost." % roundi(global_land * 100.0)
		elif tau >= 0.3:
			line += " Dust dims the sun for years."
		events.append(line + toll_text(before))
	if major or (not paced and (log_it or _show_events)):
		_flash(dir, "impact", clampf(0.25 + log(maxf(d_km, 0.01) / 0.1) / log(10.0) * 0.25, 0.2, 1.0),
				_angle(clampf(d_f_km * 2.5, 150.0, 4000.0)))
	return {"crater_km": d_f_km, "energy_mt": e_mt, "tau": tau, "speed_kms": speed / 1000.0,
			"ocean": ocean}


## Digs a crater: the excavated volume leaves the terrain around the impact
## (with the middle deepest), and 40% of it is thrown out over the ground
## within four crater radii (falling off as 1/r^3, the ejecta blanket).
## A major impact digs its cell at least to the crater's own depth and a half.
func _dig(v: int, dir: Vector3, d_km: float, depth_km: float, major := false) -> void:
	var r_km := maxf(d_km * 0.5, 0.5)
	var excavated := PI / 8.0 * d_km * d_km * depth_km          # km3 (paraboloid)
	var r_cells := maxf(r_km, _spacing_km * 0.6)
	var pit := _disk(v, r_cells)
	var weights := PackedFloat32Array()
	var wsum := 0.0
	for u in pit:
		var rr := _dist_km(dir, _grid.dirs[u]) / r_cells
		var wt := maxf(1.0 - rr * rr, 0.05)
		weights.append(wt)
		wsum += wt
	if major:   # The middle cell (weight 1) drops by excavated / wsum / cell area
		excavated = maxf(excavated, 1.5 * depth_km * wsum * _cell_km2)
	for i in pit.size():
		var drop := excavated * weights[i] / wsum / _cell_km2
		plates.add_relief(pit[i], -drop, drop)
	var out_r := maxf(r_cells * 4.0, _spacing_km * 2.0)
	var ring: PackedInt32Array = _disk(v, out_r)
	var rw := PackedFloat32Array()
	var rsum := 0.0
	for u in ring:
		var dd := _dist_km(dir, _grid.dirs[u])
		var wt := 0.0 if dd < r_cells else pow(r_cells / dd, 3.0)
		rw.append(wt)
		rsum += wt
	if rsum > 0.0:
		for i in ring.size():
			if rw[i] > 0.0:
				plates.add_relief(ring[i], 0.4 * excavated * rw[i] / rsum / _cell_km2)


## Manual impact. Returns the result dictionary.
func impact_at(dir: Vector3, d_km: float) -> Dictionary:
	_step_dt = 0.0
	_show_events = true
	_manual = true
	var r := impact(dir, d_km, -1.0, -1.0, true, true)
	_manual = false
	return r


# --- Earthquakes and tsunamis ----------------------------------------------------

func _natural_quakes(dt_years: float, scale: float) -> void:
	# Gutenberg-Richter: 14 quakes a year of Mw >= 7 on Earth, b = 1.1.
	var lam := 14.0 * pow(10.0, -1.1 * (QUAKE_MIN_MW - 7.0)) * _act_conv * scale * dt_years
	if lam <= 0.0 or _rng.randf() > 1.0 - exp(-lam):
		return
	var cap := 1.0 - pow(10.0, -1.1 * (QUAKE_MAX_MW - QUAKE_MIN_MW))
	var mw := QUAKE_MIN_MW - log(1.0 - _rng.randf() * cap) / log(10.0) / 1.1
	var v := _pick(_cum_conv)
	if v < 0:
		return
	quake(_grid.dirs[v], mw, v)


## One earthquake of moment magnitude mw near vertex v (pass -1 to find it).
## The seafloor moves if the rupture is under the sea: a tsunami.
func quake(dir: Vector3, mw: float, v := -1, exact := false) -> void:
	_manual = exact
	if v < 0:
		v = _grid.nearest(dir)
	# The great thrust is on the sea side: move to the deepest water around
	# (unless the epicentre was picked by hand).
	var best := v
	var best_depth := -plates.elev[v]
	for k in range(_grid.nbr_start[v], _grid.nbr_start[v + 1]):
		var w := _grid.nbr[k]
		if not exact and -plates.elev[w] > best_depth:
			best_depth = -plates.elev[w]
			best = w
	var epicentre := _grid.dirs[best]
	counts["quake"] += 1
	var major := take_stage(true, true)
	var before := begin_toll(major)
	if major:
		_fault(best, 0.1 + 0.2 * maxf(mw - QUAKE_MIN_MW, 0.0))
	var length_km := pow(10.0, 0.5 * mw - 1.8)               # rupture length
	if best_depth > 0.05:
		var uplift := 1.2 * pow(10.0, 0.8 * (mw - 8.0))        # m of seafloor lift
		_request_tsunami(epicentre, uplift, length_km * 0.5, "uplift",
				"Earthquake Mw %.1f %s: the sea floor lifts %.1f m and a tsunami spreads." % [
						mw, _where(epicentre), uplift], 3.0e-6)
		_flash(epicentre, "quake", clampf((mw - 7.0) / 3.0, 0.2, 1.0), _angle(length_km * 1.2))
		_quake_slides(best, mw, exact)
	elif disturbance.is_valid():
		strike(epicentre, length_km * 0.7, 0.15 * clampf(mw - 7.0, 0.0, 2.5), 1.0, 0.0, major)
		events.append("Earthquake Mw %.1f %s on land.%s" % [mw, _where(epicentre), toll_text(before)])
		_flash(epicentre, "quake", clampf((mw - 7.0) / 3.0, 0.2, 1.0), _angle(length_km * 1.2))
		_quake_slides(best, mw, exact)
	_manual = false


## A major quake throws the ground up on one side of the fault and drops the other.
func _fault(v: int, throw_km: float) -> void:
	plates.add_relief(v, throw_km)
	for k in range(_grid.nbr_start[v], mini(_grid.nbr_start[v] + 2, _grid.nbr_start[v + 1])):
		plates.add_relief(_grid.nbr[k], -throw_km * 0.5)
	major_change = true


## Great quakes shake slopes loose: a rock avalanche, or for the greatest a sector collapse.
func _quake_slides(v: int, mw: float, manual: bool) -> void:
	if _rng.randf() < clampf((mw - 7.0) * 0.5, 0.0, 0.9):
		_slide(v, SLIDE_CLASSES[2 if mw >= 8.7 else 1], 1.0, true, true, manual)


func _request_tsunami(dir: Vector3, amp_m: float, radius_km: float, kind: String,
		text: String, damping := 1.0e-5) -> void:
	tsunami_requests.append({"dir": dir, "amp": amp_m, "radius_km": radius_km, "kind": kind,
			"damping": damping, "text": text})
	if text != "":
		events.append(text)


# --- Landslides ------------------------------------------------------------------

func _slide_random(c: Dictionary, w: float, single: bool, loggable: bool) -> void:
	var v := _pick(_cum_slide)
	if v < 0:
		return
	if c.has("sea") and plates.elev[v] > -0.05:
		# A submarine slide starts below the water: slide down to the sea floor next door.
		for k in range(_grid.nbr_start[v], _grid.nbr_start[v + 1]):
			if plates.elev[_grid.nbr[k]] < plates.elev[v]:
				v = _grid.nbr[k]
	_slide(v, c, w, single, loggable, false)


## A slope fails at vertex v: volume c["vol"] x w moves to the lowest neighbour.
func _slide(v: int, c: Dictionary, w: float, single: bool, loggable: bool, manual := false) -> void:
	counts["landslide"] += 1
	if not single:
		return
	var vol: float = float(c["vol"]) * w
	var dir := _grid.dirs[v]
	var major := take_stage(single, loggable or _show_events)
	var before := begin_toll(major)
	var logged := major or (loggable and not paced)
	if major or vol >= 1.0:
		var low := v
		for k in range(_grid.nbr_start[v], _grid.nbr_start[v + 1]):
			if plates.elev[_grid.nbr[k]] < plates.elev[low]:
				low = _grid.nbr[k]
		var drop := vol / _cell_km2
		if major:   # A visible bite, but never so much that the slope turns round
			drop = maxf(drop, minf(0.25 * pow(vol / 0.05, 0.2), 0.45 * (plates.elev[v] - plates.elev[low])))
		plates.add_relief(v, -drop, drop)
		if low != v:
			plates.add_relief(low, drop)
		major_change = major_change or major or vol >= 100.0
	if disturbance.is_valid():
		strike(dir, float(c["run"]), 0.9, 1.0, 0.5, major)
	var tsunami := false
	if vol >= 5.0 and (manual or visual_ok) and (plates.elev[v] < 0.0 or _near_sea(v)):
		_request_tsunami(dir, minf(3.0 * pow(vol, 0.35), 60.0), 8.0 * pow(vol, 0.3), "uplift", "", 3.0e-6)
		tsunami = true
	if logged:
		var line := "%s %s: %s of rock lets go" % [c["name"], _where(dir),
				"%.2f km³" % vol if vol < 1.0 else _fmt_km3(vol)]
		line += " and falls into the sea, starting a tsunami." if tsunami else "."
		events.append(line + toll_text(before))
	if major or (not paced and (loggable or _show_events)):
		_flash(dir, "landslide", clampf(0.15 + 0.12 * log(maxf(vol, 0.05) / 0.05) / log(10.0), 0.15, 0.9),
				_angle(maxf(float(c["run"]) * 2.0, 250.0)))


## Manual disaster of one of the weather or slope kinds ("landslide",
## "wildfire", "hurricane", "flood", "drought", "blizzard") at direction dir;
## level indexes its size classes.
func trigger_at(kind: String, dir: Vector3, level: int) -> void:
	_step_dt = 0.0
	_show_events = true
	_manual = true
	if kind == "landslide":
		_slide(_grid.nearest(dir), SLIDE_CLASSES[clampi(level, 0, SLIDE_CLASSES.size() - 1)], 1.0, true, true, true)
	else:
		climate.trigger(kind, dir, level)
	_manual = false


## Gives the weather hazards the climate they need: tile_env (TileEnvironment),
## its tile grid, and optionally a Callable returning plant biomass per tile.
func attach_climate(tile_env, tile_grid, fuel_fn := Callable()) -> void:
	climate.env = tile_env
	climate.tiles = tile_grid
	climate.fuel = fuel_fn


## For climate_hazards.gd: a log sentence and a flash on the globe (kind "" = no flash).
func report(line: String, dir: Vector3, kind: String, size: float, angle := 0.0, path: Array = []) -> void:
	if line != "":
		events.append(line)
	if kind != "":
		_flash(dir, kind, size, angle, path)


## For climate_hazards.gd: haze of optical depth tau that clears in `decay` years.
func scatter_haze(tau: float, decay: float, w := 1.0) -> void:
	_add_haze(tau * decay * w, decay)


func place_name(dir: Vector3) -> String:
	return _where(dir)


# --- Haze --------------------------------------------------------------------------

func _add_haze(area: float, decay: float) -> void:
	var ago := _rng.randf() * _step_dt   # Somewhere within the step being drawn
	_haze.append({"t": _clock_now() - ago, "area": area, "decay": decay})
	# Life can lag far behind the clock, so its copy is stamped with evolution's own time
	# (or it would pile up, waiting for a time life is slow to reach). While it
	# falls behind, only its share of the events counts, so the haze it sees isn't denser.
	if _step_dt <= 0.0 or life_share >= 1.0 or _rng.randf() < life_share:
		_haze_life.append({"t": _year - ago, "area": area, "decay": decay})


## Mean optical depth of the haze over the `window` years up to `now`, for the
## climate on screen (clock time). Forgets what has faded.
func haze_tau(now: float, window: float) -> float:
	var sum := _haze_mean(_haze, now, window)
	var keep: Array = []
	for e in _haze:
		if now - float(e["t"]) <= 12.0 * float(e["decay"]) or float(e["t"]) > now:
			keep.append(e)
	_haze = keep
	return sum


## The same for the life simulation (evolution time). Each tick asks for the
## window it covers, so events are forgotten once that window is past.
func haze_tau_life(now: float, window: float) -> float:
	var w := maxf(window, 1.0)
	var sum := _haze_mean(_haze_life, now, w)
	var keep: Array = []
	for e in _haze_life:
		if now - w - float(e["t"]) <= 12.0 * float(e["decay"]) or float(e["t"]) > now - w:
			keep.append(e)
	_haze_life = keep
	return sum


static func _haze_mean(list: Array, now: float, window: float) -> float:
	var w := maxf(window, 1.0)
	var a := now - w
	var sum := 0.0
	for e in list:
		var t: float = e["t"]
		if t >= now:
			continue
		var decay: float = e["decay"]
		var from := maxf(a, t)
		sum += float(e["area"]) * (exp(-(from - t) / decay) - exp(-(now - t) / decay))
	return sum / w


# --- Major disasters ---------------------------------------------------------------

## Whether this event is a major disaster (see the top of the file). Natural ones
## need `visible` (rare enough to watch) and take the free place on the stage.
func take_stage(single: bool, visible: bool) -> bool:
	if _manual:
		return true
	if not (paced and stage_open and single and visible):
		return false
	stage_open = false
	return true


## Kills life around dir; a major disaster reaches further and kills more.
func strike(dir: Vector3, radius_km: float, mortality: float, land: float, sea: float, major: bool) -> void:
	if not disturbance.is_valid():
		return
	if major:
		radius_km = minf(maxf(radius_km * MAJOR_REACH, MAJOR_MIN_ANGLE * _radius_m / 1000.0), PI * _radius_m / 1000.0)
		mortality = maxf(1.0 - pow(1.0 - clampf(mortality, 0.0, 1.0), 3.0), MAJOR_MIN_MORT)
	disturbance.call(dir, radius_km, mortality, land, sea)


## Counts what is alive before a major disaster ({} for any other).
func begin_toll(major: bool) -> Dictionary:
	return census.call() if major and census.is_valid() else {}


## A sentence on what the disaster killed ("" if it wasn't counted or nothing was alive).
func toll_text(before: Dictionary) -> String:
	if before.is_empty() or not toll_since.is_valid():
		return ""
	return toll_sentence(toll_since.call(before))


static func toll_sentence(toll: Dictionary) -> String:
	if not toll["alive"]:
		return ""
	var pct: float = 100.0 * float(toll["share"])
	var gone: int = toll["species"]
	if pct < 0.01 and gone == 0:
		return " Almost nothing lived there to be harmed."
	var line := " It kills %s of all life" % ("less than 0.1%" if pct < 0.1 else "%.1f%%" % pct if pct < 10.0 else "%.0f%%" % pct)
	if gone > 0:
		line += " and wipes out %d species" % gone
	return line + "."


# --- Plumbing ----------------------------------------------------------------------

func take_events() -> PackedStringArray:
	var e := events
	events = PackedStringArray()
	return e


func take_co2() -> float:
	var c := co2_pulse
	co2_pulse = 0.0
	return c


## Where the plates now make each kind of disaster likely. Can take several frames (see
## Plates.pacer): the old weights stay in use until the new ones are done.
func rebuild_weights() -> void:
	_weighing = true
	_w_steps = plates.steps
	var n := _grid.count
	var cum_vent := PackedFloat32Array()
	var cum_conv := PackedFloat32Array()
	cum_vent.resize(n)
	cum_conv.resize(n)
	var sv := 0.0
	var sc := 0.0
	var cmax := 1.0e-6
	for v in n:
		var e := plates.vent[v]
		sv += e * sqrt(e)
		cum_vent[v] = sv
		sc += plates.convergence[v]
		cum_conv[v] = sc
		cmax = maxf(cmax, plates.convergence[v])
	# Slopes fail where the ground drops steeply to a neighbour, most where plates shake it.
	# Relief changes slowly: redo this (the costly part) only every few plate steps.
	var ss := 0.0
	if _cum_slide.size() == n and plates.steps - _slide_steps < SLIDE_REFRESH_STEPS:
		ss = _cum_slide[n - 1]
	else:
		_slide_steps = plates.steps
		var cum_slide := PackedFloat32Array()
		cum_slide.resize(n)
		for v in n:
			if v & 511 == 511 and plates.pacer.due():
				await plates.pacer.resumed
			var drop := 0.0
			var ev: float = plates.elev[v]
			for k in range(_grid.nbr_start[v], _grid.nbr_start[v + 1]):
				drop = maxf(drop, ev - plates.elev[_grid.nbr[k]])
			if drop > 0.0:
				ss += drop * sqrt(drop) * (0.3 + plates.convergence[v] / cmax)
			cum_slide[v] = ss
		_cum_slide = cum_slide
	_cum_vent = cum_vent
	_cum_conv = cum_conv
	_weighing = false
	if _ref_ready:
		_act_vent = clampf(sv / _ref_vent, 0.2, 3.0)
		_act_conv = clampf(sc / _ref_conv, 0.2, 3.0)
		_act_slide = clampf(ss / _ref_slide, 0.2, 3.0)


## A vertex drawn in proportion to the weights behind a cumulative array, or -1.
func _pick(cum: PackedFloat32Array) -> int:
	return Util.pick(_rng, cum)


## Vertices within radius_km of vertex v (breadth-first over the grid).
func _disk(v: int, radius_km: float) -> PackedInt32Array:
	_stamp_id += 1
	var centre := _grid.dirs[v]
	var cos_r := cos(minf(radius_km * 1000.0 / _radius_m, PI))
	var out := PackedInt32Array([v])
	_stamp[v] = _stamp_id
	var head := 0
	while head < out.size():
		var u := out[head]
		head += 1
		for k in range(_grid.nbr_start[u], _grid.nbr_start[u + 1]):
			var w := _grid.nbr[k]
			if _stamp[w] != _stamp_id and _grid.dirs[w].dot(centre) >= cos_r:
				_stamp[w] = _stamp_id
				out.append(w)
	return out


func _dist_km(a: Vector3, b: Vector3) -> float:
	return acos(clampf(a.dot(b), -1.0, 1.0)) * _radius_m / 1000.0


func _near_sea(v: int) -> bool:
	if plates.elev[v] < 0.0:
		return true
	for k in range(_grid.nbr_start[v], _grid.nbr_start[v + 1]):
		if plates.elev[_grid.nbr[k]] < 0.0:
			return true
	return false


## Queues a picture of an event: angle = how far it reaches over the surface (radians,
## 0 = from size), path = directions a moving event (a storm) travels through.
func _flash(dir: Vector3, kind: String, size: float, angle := 0.0, path: Array = []) -> void:
	if flashes.size() < 8:
		flashes.append({"dir": dir, "kind": kind, "size": size, "angle": angle, "path": path,
				"manual": _manual})


func _angle(km: float) -> float:
	return km * 1000.0 / _radius_m


func _where(dir: Vector3) -> String:
	var lat := rad_to_deg(asin(clampf(dir.y, -1.0, 1.0)))
	var lon := rad_to_deg(atan2(dir.z, dir.x))
	return "near %.0f°%s %.0f°%s" % [absf(lat), "N" if lat >= 0.0 else "S",
			absf(lon), "E" if lon >= 0.0 else "W"]


static func _fmt_length_km(km: float) -> String:
	if km < 1.0:
		return "%.0f m" % (km * 1000.0)
	if km < 10.0:
		return "%.1f km" % km
	return "%.0f km" % km


static func _fmt_megatons(mt: float) -> String:
	if mt < 1.0:
		return "%.0f kt" % (mt * 1000.0)
	if mt < 1000.0:
		return "%.0f Mt" % mt
	if mt < 1.0e6:
		return "%.0f thousand Mt" % (mt / 1000.0)
	return "%.1f million Mt" % (mt / 1.0e6)


static func _fmt_km3(v: float) -> String:
	if v >= 1.0e5:
		return "%.1f million km³" % (v / 1.0e6)
	if v >= 100.0:
		return "%.0f km³" % v
	return "%.1f km³" % v
