extends RefCounted
## Weather and climate disasters: wildfires, hurricanes, floods, droughts and
## blizzards. They are part of Hazards (hazards.gd), which owns the log, the
## flashes, the haze and the life kills; this class decides where and how often
## each one happens, from the climate the biosphere solved for every tile.
##
## Rates are Earth's, scaled to the planet's size and to how much of its
## surface is prone to each hazard compared with Earth (EARTH_FRACTIONS are
## what the default Earth-like planet gives, so it starts at Earth's rates;
## tools/weather_hazards_headless.gd prints them for recalibrating).
##
## Wildfires. Burn land that has plants to burn (the biosphere's plant biomass)
## and is dry enough but not desert, in a warm season. No plants, no fires;
## fire also needs oxygen (none below 13% of the air, more above Earth's 21%).
## They kill life in the burned area and the biggest throw smoke into the
## stratosphere. A drought in force makes fires near it likelier.
##
## Hurricanes. Form over sea that is at least 26.5 C in its warm season and
## far enough from the equator for the spin to organise them (a slowly turning
## planet has fewer). The storm is followed on a track: trade winds carry it
## west, then it curves poleward and back east. It weakens over cool water and
## fast over land, and flattens life along the coast it hits.
##
## Floods. Heavy rain over wet lowlands (monsoon regions most). Droughts. Dry
## spells over semi-arid land that last years to decades; they wither life and
## feed fires. Blizzards. Snow and bitter cold over land and sea ice that has
## a cold winter; the rare polar outbreak freezes a whole region.
##
## At high clock speeds a tick spans many events: only the few that can be
## watched get individual effects (as in hazards.gd); the rest are counted.

const Util = preload("res://scripts/geology/hazard_util.gd")

const EARTH_OMEGA := 7.2921e-5          ## Earth's spin (rad/s)
const MAX_SAMPLES := 24
const LOG_LAMBDA := 0.15                ## As in hazards.gd
const SHOW_LAMBDA := 2.0                ## Events up to this many a second are drawn even when too many to log
const REFRESH_YR := 100.0               ## Redo the where-to-strike weights at least this often (planet years)
const REFRESH_TICKS := 20.0             ## ... and at long ticks, every this many ticks
const STORM_STEP_KM := 300.0
const STORM_MAX_STEPS := 16
## Warm-season sea temperature that feeds a hurricane. Earth's is 299.65 K
## (26.5 C), but the climate model starts the planet with cooler tropics (a
## young, fainter star: 296.7 K at the equator), so the threshold is set to
## match: the default planet starts at Earth's storm rate, and the storm belt
## widens as it warms.
const SST_STORM_K := 296.0
const HAZE_SMOKE_YR := 0.7              ## Smoke from the biggest fires clears in months

## What fraction of the Earth's surface is prone to each hazard, by the weights
## below (calibrated on the default planet's start).
const EARTH_FRACTIONS := {"fire": 0.059, "storm": 0.050, "flood": 0.094, "drought": 0.041, "cold": 0.055}

## Fires: burned area (km2), events/yr on Earth, share of life killed at the
## centre, smoke optical depth.
const FIRE_CLASSES := [
	{"name": "Wildfire", "area": 20000.0, "rate": 60.0, "mort": 0.5, "tau": 0.0},
	{"name": "Megafire", "area": 150000.0, "rate": 3.0, "mort": 0.6, "tau": 0.004},
	{"name": "Conflagration", "area": 400000.0, "rate": 0.01, "mort": 0.7, "tau": 0.03},
]
## Hurricanes: Saffir-Simpson categories reached (lo..hi) and events/yr on Earth.
const STORM_CLASSES := [
	{"lo": 1, "hi": 2, "rate": 45.0},
	{"lo": 3, "hi": 4, "rate": 14.0},
	{"lo": 5, "hi": 5, "rate": 4.0},
]
const FLOOD_CLASSES := [
	{"name": "River flood", "radius": 150.0, "rate": 25.0, "mort": 0.12},
	{"name": "Great flood", "radius": 500.0, "rate": 0.8, "mort": 0.2},
	{"name": "Megaflood", "radius": 1500.0, "rate": 0.01, "mort": 0.3},
]
## Droughts: radius (km), events/yr, length (yr), share of life lost over it.
const DROUGHT_CLASSES := [
	{"name": "Drought", "radius": 700.0, "rate": 0.4, "years": 2.0, "mort": 0.12},
	{"name": "Megadrought", "radius": 1800.0, "rate": 0.01, "mort": 0.4, "years": 30.0},
]
const BLIZZARD_CLASSES := [
	{"name": "Blizzard", "radius": 400.0, "rate": 10.0, "mort": 0.03},
	{"name": "Great blizzard", "radius": 1000.0, "rate": 0.8, "mort": 0.1},
	{"name": "Polar outbreak", "radius": 2500.0, "rate": 0.03, "mort": 0.3},
]

var env                                   ## TileEnvironment (climate per tile); null = these hazards are off
var tiles                                 ## TileGrid of the biosphere tiles
var fuel := Callable()                    ## () -> PackedFloat32Array: plant biomass per tile (invalid = fuel everywhere)

var _hz_ref: WeakRef                      ## Weak, as Hazards holds this object: two strong links would never be freed
var _hz:                                  ## The owning Hazards
	get: return _hz_ref.get_ref()
var _cfg                                  ## PlanetConfig
var _rng := RandomNumberGenerator.new()
var _radius_m := 6.371e6
var _year := 0.0
var _show := false                        ## The class being sampled is rare enough to draw each event
var _dt := 0.0                            ## Length of the last step (years)
var _w_year := -1.0e30
var _weights_ready := false
var _rot := 1.0                           ## Spin compared with Earth's
var _o2_fire := 1.0                       ## Fire activity from the oxygen in the air
var _cum := {}                            ## kind -> cumulative weights over tiles
var _frac := {}                           ## kind -> prone fraction of the surface
var _act := {}                            ## kind -> activity compared with Earth (0..4)
var _major := false                       ## The event being worked out is a major disaster
var _before := {}                         ## ... and what was alive before it
var _droughts: Array = []                 ## {"dir","r","end","name","log"}: droughts in force


func _init(owner, planet_cfg, seed_value: int) -> void:
	_hz_ref = weakref(owner)
	_cfg = planet_cfg
	_radius_m = planet_cfg.radius_m()
	_rot = clampf(planet_cfg.omega() / EARTH_OMEGA, 0.0, 3.0)
	_rng.seed = hash([seed_value, "climate_hazards"])
	for k in EARTH_FRACTIONS:
		_cum[k] = PackedFloat32Array()
		_frac[k] = 0.0
		_act[k] = 0.0


func is_ready() -> bool:
	return env != null and tiles != null


## Fraction of the surface prone to each hazard now, and the activity compared
## with Earth (what the rates are multiplied by).
func fractions() -> Dictionary:
	_ensure_weights(_year)
	return _frac.duplicate()


func activity() -> Dictionary:
	_ensure_weights(_year)
	var a := _act.duplicate()
	a["fire"] = float(a["fire"]) * _o2_fire
	return a


# --- Natural events ---------------------------------------------------------------

## The events of dt_years (ending at year `now`). scale = rate multiplier x area
## ratio; horizon = years the viewer sees per real second (or dt).
func step(dt_years: float, now: float, scale: float, horizon: float) -> void:
	if not is_ready():
		return
	_year = now
	_dt = dt_years
	_ensure_weights(now)
	_expire_droughts()
	if scale <= 0.0 or dt_years <= 0.0:
		return
	_run(FIRE_CLASSES, float(_act["fire"]) * _o2_fire, scale, dt_years, horizon, "fire", _fire_random)
	_run(STORM_CLASSES, float(_act["storm"]), scale, dt_years, horizon, "storm", _storm_random)
	_run(FLOOD_CLASSES, float(_act["flood"]), scale, dt_years, horizon, "flood", _flood_random)
	_run(DROUGHT_CLASSES, float(_act["drought"]), scale, dt_years, horizon, "drought", _drought_random)
	_run(BLIZZARD_CLASSES, float(_act["cold"]), scale, dt_years, horizon, "cold", _blizzard_random)


func _run(classes: Array, act: float, scale: float, dt: float, horizon: float, kind: String, fn: Callable) -> void:
	if act <= 0.0 or (_cum[kind] as PackedFloat32Array).is_empty():
		return
	for c in classes:
		var r: float = float(c["rate"]) * act * scale
		var loggable := r * horizon <= LOG_LAMBDA
		_show = r * horizon <= SHOW_LAMBDA
		Util.sample_class(_rng, r * dt, MAX_SAMPLES, func(w: float, single: bool) -> void:
			fn.call(c, w, single, loggable))


func _fire_random(c: Dictionary, w: float, single: bool, loggable: bool) -> void:
	var dir := _fire_place()
	if dir != Vector3.ZERO:
		_fire(c, dir, w, single, loggable)


func _storm_random(c: Dictionary, _w: float, single: bool, loggable: bool) -> void:
	var dir := _place("storm")
	if dir != Vector3.ZERO:
		_hurricane(dir, _rng.randi_range(int(c["lo"]), int(c["hi"])), single, loggable)


func _flood_random(c: Dictionary, _w: float, single: bool, loggable: bool) -> void:
	var dir := _place("flood")
	if dir != Vector3.ZERO:
		_flood(c, dir, single, loggable)


func _drought_random(c: Dictionary, _w: float, single: bool, loggable: bool) -> void:
	var dir := _place("drought")
	if dir != Vector3.ZERO:
		_drought(c, dir, single, loggable)


func _blizzard_random(c: Dictionary, _w: float, single: bool, loggable: bool) -> void:
	var dir := _place("cold")
	if dir != Vector3.ZERO:
		_blizzard(c, dir, single, loggable)


# --- Manual events -----------------------------------------------------------------

## A disaster of the given kind at direction dir (level: index of its size
## class; hurricanes: category - 1). Returns false for an unknown kind.
func trigger(kind: String, dir: Vector3, level: int) -> bool:
	_show = true
	match kind:
		"wildfire":
			_fire(FIRE_CLASSES[clampi(level, 0, FIRE_CLASSES.size() - 1)], dir, 1.0, true, true)
		"hurricane":
			if not is_ready():
				return false
			_hurricane(dir, clampi(level + 1, 1, 5), true, true)
		"flood":
			_flood(FLOOD_CLASSES[clampi(level, 0, FLOOD_CLASSES.size() - 1)], dir, true, true)
		"drought":
			_drought(DROUGHT_CLASSES[clampi(level, 0, DROUGHT_CLASSES.size() - 1)], dir, true, true)
		"blizzard":
			_blizzard(BLIZZARD_CLASSES[clampi(level, 0, BLIZZARD_CLASSES.size() - 1)], dir, true, true)
		_:
			return false
	return true


# --- Wildfires ---------------------------------------------------------------------

func _fire(c: Dictionary, dir: Vector3, w: float, single: bool, loggable: bool) -> void:
	_hz.counts["wildfire"] += 1
	var area: float = c["area"]
	var tau: float = c["tau"]
	if tau > 0.0:
		_hz.scatter_haze(tau, HAZE_SMOKE_YR, w)
	if not single:
		return
	_begin(loggable)
	_kill(dir, sqrt(area / PI), float(c["mort"]), 1.0, 0.0)
	if _drawn(loggable):
		var line := "%s %s: about %s of forest and grass burn." % [c["name"], _hz.place_name(dir), _fmt_area(area)]
		if tau >= 0.01:
			line += " Smoke dims the sun for a year."
		_announce(loggable, line, dir, "wildfire", clampf(0.15 + area / 400000.0 * 0.6, 0.15, 0.8), _ang(sqrt(area / PI) * 1.5))


## Where a natural fire starts: often near a drought in force, else wherever
## the fuel and dryness weights say.
func _fire_place() -> Vector3:
	if not _droughts.is_empty() and _rng.randf() < 0.5:
		var d: Dictionary = _droughts[_rng.randi() % _droughts.size()]
		for _try in 6:
			var cand := _scatter(d["dir"], float(d["r"]))
			if env.is_ocean[tiles.nearest(cand)] == 0:
				return cand
	return _place("fire")


# --- Hurricanes ----------------------------------------------------------------------

## A hurricane of the given category (1..5) that starts at dir (the sea, or
## land it strikes right there). Follows its track and hits whatever it reaches.
func _hurricane(dir: Vector3, cat: int, single: bool, loggable: bool) -> void:
	_hz.counts["hurricane"] += 1
	if not single:
		return
	_begin(loggable)
	var power := float(cat)
	var cur := dir
	var t: int = tiles.nearest(cur)
	var landfall := Vector3.ZERO
	var landed := false
	var steps := 0
	var track: Array = [dir]
	while power >= 1.0 and steps < STORM_MAX_STEPS:
		t = tiles.nearest(cur, t)
		if env.is_ocean[t] == 0:
			if not landed:
				landed = true
				landfall = cur
			_storm_damage(cur, power)
			power -= 1.3      # Cut off from the warm water, a hurricane dies within a day or two
		else:
			var sst: float = env.temp_k[t] + env.swing_k[t]
			var lat := rad_to_deg(asin(clampf(absf(cur.y), 0.0, 1.0)))
			if sst < SST_STORM_K - 1.5 or lat > 40.0:
				power -= 0.6
		cur = _storm_step(cur)
		track.append(cur)
		steps += 1
	if not landed:
		_before = {}   # It never touched land: no toll to report
	if _drawn(loggable):
		var title := "Category %d hurricane" % cat
		var started_at_sea: bool = env.is_ocean[tiles.nearest(dir)] == 1
		var line: String
		if landed and started_at_sea:
			line = "%s %s: forms over the sea and strikes the coast %s." % [title, _hz.place_name(dir), _hz.place_name(landfall)]
		elif landed:
			line = "%s strikes %s." % [title, _hz.place_name(dir)]
		else:
			line = "%s %s: spins itself out over the open sea." % [title, _hz.place_name(dir)]
		if landed and cat >= 4:
			line += " Forests are flattened along its path."
		_announce(loggable, line, dir, "storm", clampf(0.1 + 0.14 * float(cat), 0.2, 0.9), _ang(250.0 + 80.0 * float(cat)), track)


func _storm_damage(dir: Vector3, power: float) -> void:
	var cat := clampf(power, 1.0, 5.0)
	_kill(dir, 100.0 + 50.0 * cat, 0.05 + 0.075 * (cat - 1.0), 1.0, 0.0)


## One step of a storm's track: west in the trades, then poleward and back
## east at higher latitudes, with some wobble.
func _storm_step(dir: Vector3) -> Vector3:
	var frame := _tangents(dir)
	var east: Vector3 = frame[0]
	var north: Vector3 = frame[1]
	var s := 1.0 if dir.y >= 0.0 else -1.0
	var x := clampf(rad_to_deg(asin(clampf(absf(dir.y), 0.0, 1.0))) / 45.0, 0.0, 1.0)
	var h := -east * cos(PI * x) + north * s * (0.3 + 0.7 * x)
	h += (east * _rng.randfn() + north * _rng.randfn()) * 0.25
	h = h.normalized()
	var a := STORM_STEP_KM * 1000.0 / _radius_m
	return (dir * cos(a) + h * sin(a)).normalized()


# --- Floods, droughts, blizzards ---------------------------------------------------------

func _flood(c: Dictionary, dir: Vector3, single: bool, loggable: bool) -> void:
	_hz.counts["flood"] += 1
	if not single:
		return
	_begin(loggable)
	var radius: float = c["radius"]
	_kill(dir, radius, float(c["mort"]), 1.0, 0.0)
	if _drawn(loggable):
		_announce(loggable, "%s %s: rain swamps about %s of lowland." % [c["name"], _hz.place_name(dir),
				_fmt_area(PI * radius * radius)], dir, "flood", clampf(radius / 2000.0 + 0.15, 0.15, 0.7), _ang(radius))


func _drought(c: Dictionary, dir: Vector3, single: bool, loggable: bool) -> void:
	_hz.counts["drought"] += 1
	if not single:
		return
	_begin(loggable)
	var radius: float = c["radius"]
	var years: float = c["years"]
	_kill(dir, radius, float(c["mort"]), 1.0, 0.0)
	_droughts.append({"dir": dir, "r": radius, "end": _year + years, "name": c["name"], "log": _logged(loggable)})
	if _drawn(loggable):
		_announce(loggable, "%s %s: no rain for about %d years over %s; plants wither and fires spread." % [
				c["name"], _hz.place_name(dir), roundi(years), _fmt_area(PI * radius * radius)],
				dir, "drought", clampf(radius / 2500.0 + 0.15, 0.15, 0.7), _ang(radius))


func _blizzard(c: Dictionary, dir: Vector3, single: bool, loggable: bool) -> void:
	_hz.counts["blizzard"] += 1
	if not single:
		return
	_begin(loggable)
	var radius: float = c["radius"]
	_kill(dir, radius, float(c["mort"]), 1.0, 0.0)
	if _drawn(loggable):
		var line := "%s %s: snow and bitter cold over about %s." % [c["name"], _hz.place_name(dir),
				_fmt_area(PI * radius * radius)]
		if c["name"] == "Polar outbreak":
			line = "A polar outbreak %s: a deep freeze over about %s kills much of the plant life." % [
					_hz.place_name(dir), _fmt_area(PI * radius * radius)]
		_announce(loggable, line, dir, "blizzard", clampf(radius / 3000.0 + 0.15, 0.15, 0.8), _ang(radius))


func _expire_droughts() -> void:
	var i := 0
	while i < _droughts.size():
		var d: Dictionary = _droughts[i]
		if _year >= float(d["end"]):
			if d["log"]:
				_hz.report("The %s %s breaks: the rains return." % [String(d["name"]).to_lower(),
						_hz.place_name(d["dir"])], d["dir"], "", 0.0)
			_droughts.remove_at(i)
		else:
			i += 1


# --- Where things happen -------------------------------------------------------------------

func _ensure_weights(now: float) -> void:
	if not is_ready():
		return
	# Climate and fuel change slowly: at long ticks, redo the weights only every few steps.
	if not _weights_ready or now - _w_year >= maxf(REFRESH_YR, REFRESH_TICKS * _dt) or now < _w_year:
		_rebuild(now)


func _rebuild(now: float) -> void:
	_weights_ready = true
	_w_year = now
	var n: int = env.count
	var fire := PackedFloat32Array()
	var storm := PackedFloat32Array()
	var flood := PackedFloat32Array()
	var drought := PackedFloat32Array()
	var cold := PackedFloat32Array()
	fire.resize(n)
	storm.resize(n)
	flood.resize(n)
	drought.resize(n)
	cold.resize(n)
	var biomass := PackedFloat32Array()
	var bmax := 0.0
	var use_fuel := fuel.is_valid()
	if use_fuel:
		biomass = fuel.call()
		for b in biomass:
			bmax = maxf(bmax, b)
	_o2_fire = clampf((float(env.o2_percent) - 13.0) / 8.0, 0.0, 2.0)
	for t in n:
		var mean_k: float = env.temp_k[t]
		var swing: float = env.swing_k[t]
		var lat := absf(tiles.lat_deg[t])
		var ice: float = env.ice[t]
		var moist: float = env.moisture[t]
		var wet_season: float = env.dry_season[t]
		var winter := mean_k - swing
		var chill := clampf((272.0 - winter) / 20.0, 0.0, 1.0)
		if env.is_ocean[t] == 1:
			# Hurricanes: warm sea in its warm season, away from the equator, not too far poleward.
			var warm := clampf((mean_k + swing - (SST_STORM_K - 1.0)) / 2.0, 0.0, 1.0)
			var spin := clampf((sin(deg_to_rad(lat)) * _rot - 0.07) / 0.1, 0.0, 1.0)
			var reach := 1.0 - clampf((lat - 30.0) / 10.0, 0.0, 1.0)
			storm[t] = warm * spin * reach * (1.0 - ice)
			if ice > 0.3:
				cold[t] = 0.3 * chill
			continue
		var land := 1.0 - ice
		var warm_land := clampf((mean_k + swing - 265.0) / 20.0, 0.0, 1.0)
		var fuel_w := 1.0
		if use_fuel:
			fuel_w = clampf(sqrt(biomass[t] / bmax), 0.0, 1.0) if bmax > 0.0 else 0.0
		fire[t] = fuel_w * exp(-pow((moist - 0.4) / 0.3, 2.0)) * (0.6 + 0.4 * wet_season) * warm_land * land
		var low := clampf(1.0 - maxf(env.elev_km[t], 0.0) / 2.0, 0.1, 1.0)
		flood[t] = pow(moist, 1.5) * low * (1.0 + wet_season) * warm_land * land
		drought[t] = exp(-pow((moist - 0.35) / 0.25, 2.0)) * (0.6 + 0.4 * wet_season) * warm_land * land
		cold[t] = chill * (0.3 + 0.7 * moist)
	var all := {"fire": fire, "storm": storm, "flood": flood, "drought": drought, "cold": cold}
	for k in all:
		var w: PackedFloat32Array = all[k]
		var sum := 0.0
		for x in w:
			sum += x
		_cum[k] = Util.cumulative(w)
		_frac[k] = sum / float(maxi(n, 1))
		_act[k] = clampf(float(_frac[k]) / float(EARTH_FRACTIONS[k]), 0.0, 4.0)


## A point inside a tile drawn by the weights of `kind` (ZERO if none qualifies).
func _place(kind: String) -> Vector3:
	var t := Util.pick(_rng, _cum[kind])
	if t < 0:
		return Vector3.ZERO
	return _scatter(tiles.dirs[t], 0.5 * sqrt(4.0 * PI * _radius_m * _radius_m / 1.0e6 / float(tiles.count)))


## A random point within radius_km of dir (uniform over the disc).
func _scatter(dir: Vector3, radius_km: float) -> Vector3:
	var frame := _tangents(dir)
	var theta := _rng.randf() * TAU
	var a := radius_km * 1000.0 / _radius_m * sqrt(_rng.randf())
	var h: Vector3 = (frame[0] as Vector3) * cos(theta) + (frame[1] as Vector3) * sin(theta)
	return (dir * cos(a) + h * sin(a)).normalized()


## East and north unit vectors at dir.
func _tangents(dir: Vector3) -> Array:
	var east := dir.cross(Vector3.UP)
	if east.length_squared() < 1.0e-8:
		east = Vector3.RIGHT.cross(dir)
	east = east.normalized()
	var north := east.cross(dir).normalized()
	return [east, north]


## A single event starts: is it a major disaster (hazards.gd)?
func _begin(loggable: bool) -> void:
	_major = _hz.take_stage(true, loggable or _show)
	_before = _hz.begin_toll(_major)


func _logged(loggable: bool) -> bool:
	return _major or (loggable and not _hz.paced)


func _drawn(loggable: bool) -> bool:
	return _major or (not _hz.paced and (loggable or _show))


## Draws an event, and logs it too if the clock is slow enough to read the log.
func _announce(logged: bool, line: String, dir: Vector3, kind: String, size: float, angle: float, path: Array = []) -> void:
	_hz.report(line + _hz.toll_text(_before) if _logged(logged) else "", dir, kind, size, angle, path)


func _ang(km: float) -> float:
	return km * 1000.0 / _radius_m


func _kill(dir: Vector3, radius_km: float, mortality: float, land: float, sea: float) -> void:
	_hz.strike(dir, radius_km, mortality, land, sea, _major)


static func _fmt_area(km2: float) -> String:
	if km2 >= 1.0e6:
		return "%.1f million km²" % (km2 / 1.0e6)
	if km2 >= 1000.0:
		return "%.0f thousand km²" % (km2 / 1000.0)
	return "%.0f km²" % km2
