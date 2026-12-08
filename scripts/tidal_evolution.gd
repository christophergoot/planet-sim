extends RefCounted
## Long-term tidal evolution of the planet's spin and its moons' orbits.
##
## Uses the classic constant-Q tide model. A moon raises a bulge on the planet;
## friction drags the bulge ahead of (or behind) the moon, and the resulting
## torque trades angular momentum between the planet's spin and the orbit:
##
##   da/dt = ±3 (k2/Q) (m/M) R^5 sqrt(G(M+m)) a^(-11/2)
##
## "+" when the planet spins faster than the moon orbits (the moon drifts out
## and the day gets longer, like Earth's Moon), "-" inside the synchronous orbit
## (the moon spirals in and the planet spins up). Because the rate depends only
## on a, a^(13/2) changes linearly in time, so each orbit is advanced exactly.
## The planet's spin then follows from conservation of angular momentum.
##
## k2/Q is calibrated to present-day Earth: the Moon recedes 3.8 cm/yr and the
## day lengthens ~2 ms per century, matching lunar laser ranging. The Sun's
## tides and moon-moon interactions are not modelled.

const PlanetConfig = preload("res://scripts/planet_config.gd")

const LOVE_K2 := 0.3                 ## Planet's tidal Love number (Earth ≈ 0.3)
const TIDAL_Q := 12.0                ## Dissipation quality factor (Earth today ≈ 12)
const MOMENT_OF_INERTIA := 0.33      ## C / (M R²), Earth ≈ 0.33
const LOCK_TOLERANCE := 1.0e-3       ## |spin - orbit| / orbit below this counts as locked
const MAX_SUBSTEPS := 64             ## Per call; each substep ends at an event


## Mean motion (orbital angular speed, rad/s) of a moon.
static func mean_motion(cfg, d: Dictionary) -> float:
	var a: float = float(d["distance_radii"]) * cfg.radius_m()
	var m := PlanetConfig.moon_mass_kg(float(d["diameter_km"]))
	return sqrt(PlanetConfig.G * (cfg.mass_kg() + m) / pow(a, 3.0))


## +1: moon pushed outward, -1: pulled inward, 0: planet spin locked to this moon.
static func direction(omega: float, n: float) -> float:
	var gap := omega - n
	if absf(gap) <= LOCK_TOLERANCE * n:
		return 0.0
	return signf(gap)


## Signed rate of change of a moon's orbit radius (m/s) at the current state.
static func drift_rate(cfg, d: Dictionary) -> float:
	var s := direction(cfg.omega(), mean_motion(cfg, d))
	var a: float = float(d["distance_radii"]) * cfg.radius_m()
	return s * _k(cfg, d) / (6.5 * pow(a, 5.5))


## Rate of change of the planet's spin (rad/s per s) at the current state.
static func spin_rate(cfg) -> float:
	var torque := 0.0
	for d in cfg.moons:
		var a: float = float(d["distance_radii"]) * cfg.radius_m()
		# dL/dt for L = mu * sqrt(G (M+m) a)
		torque += _orbit_l(cfg, d, a) / (2.0 * a) * drift_rate(cfg, d)
	return -torque / _inertia(cfg)


## Advances spin and orbits by dt seconds, editing cfg in place.
## Returns events in order: {"text": String} plus "removed_index": int when a
## moon is destroyed (it has already been removed from cfg.moons).
static func advance(cfg, dt: float) -> Array:
	var events := []
	var remaining := dt
	var steps := 0
	# A moon already inside the Roche limit is torn apart straight away.
	var roche_r := PlanetConfig.roche_limit_radii()
	for i in range(cfg.moons.size() - 1, -1, -1):
		if float(cfg.moons[i]["distance_radii"]) < roche_r:
			events.append(_breakup_event(cfg, i))
	while remaining > 0.0 and cfg.moons.size() > 0:
		steps += 1
		var omega: float = cfg.omega()
		var dirs := PackedFloat64Array()
		var active := false
		for d in cfg.moons:
			var s := direction(omega, mean_motion(cfg, d))
			dirs.append(s)
			active = active or s != 0.0
		if not active:
			break  # Everything is locked: nothing changes any more.

		# 1. Will a moon reach the Roche limit within this step?
		var h := remaining
		var doomed := -1
		var roche_a: float = PlanetConfig.roche_limit_radii() * cfg.radius_m()
		for i in cfg.moons.size():
			if dirs[i] < 0.0:
				var a: float = float(cfg.moons[i]["distance_radii"]) * cfg.radius_m()
				var t := maxf((pow(roche_a, 6.5) - pow(a, 6.5)) / (-_k(cfg, cfg.moons[i])), 0.0)
				if t <= h:
					h = t
					doomed = i

		# 2. Will the spin catch up with an orbit (tidal lock) first?
		if steps < MAX_SUBSTEPS and _crosses_lock(cfg, dirs, h):
			var lo := 0.0
			var hi := h
			for _k in 60:
				var mid := 0.5 * (lo + hi)
				if _crosses_lock(cfg, dirs, mid):
					hi = mid
				else:
					lo = mid
			h = hi
			doomed = -1

		var locked_before := _locked_flags(cfg)
		_apply(cfg, dirs, h)
		remaining -= h

		var locked_after := _locked_flags(cfg)
		for i in cfg.moons.size():
			var d: Dictionary = cfg.moons[i]
			if locked_after[i] and not locked_before[i] and not d.get("lock_logged", false):
				d["lock_logged"] = true
				events.append({"text": "%s and the planet are now tidally locked: the same face of the planet always points at it. Day = month = %s." % [
						label(d, i), _fmt_days(cfg.day_length_s())]})

		if doomed >= 0:
			events.append(_breakup_event(cfg, doomed))
	return events


static func label(d: Dictionary, index: int) -> String:
	return String(d.get("label", "Moon %d" % (index + 1)))


# --- Internals --------------------------------------------------------------

## Removes moon i from cfg.moons and describes what happened.
static func _breakup_event(cfg, i: int) -> Dictionary:
	var ev := {
		"text": "%s came inside the Roche limit and was torn apart by tides (its debris would form a ring)." % label(cfg.moons[i], i),
		"removed_index": i,
	}
	cfg.moons.remove_at(i)
	return ev


## d(a^6.5)/dt for a moon being pushed outward (constant in time).
static func _k(cfg, d: Dictionary) -> float:
	var m := PlanetConfig.moon_mass_kg(float(d["diameter_km"]))
	var big_m: float = cfg.mass_kg()
	return 6.5 * 3.0 * LOVE_K2 / TIDAL_Q * (m / big_m) * pow(cfg.radius_m(), 5.0) \
			* sqrt(PlanetConfig.G * (big_m + m))


static func _inertia(cfg) -> float:
	return MOMENT_OF_INERTIA * cfg.mass_kg() * pow(cfg.radius_m(), 2.0)


## Orbital angular momentum of a moon at orbit radius a (metres).
static func _orbit_l(cfg, d: Dictionary, a: float) -> float:
	var m := PlanetConfig.moon_mass_kg(float(d["diameter_km"]))
	var big_m: float = cfg.mass_kg()
	var mu := m * big_m / (m + big_m)
	return mu * sqrt(PlanetConfig.G * (big_m + m) * a)


## State after h seconds with fixed tide directions: {"omega", "a": PackedFloat64Array}.
static func _state_after(cfg, dirs: PackedFloat64Array, h: float) -> Dictionary:
	var r: float = cfg.radius_m()
	var l_total: float = _inertia(cfg) * cfg.omega()
	var new_a := PackedFloat64Array()
	for i in cfg.moons.size():
		var d: Dictionary = cfg.moons[i]
		var a := float(d["distance_radii"]) * r
		l_total += _orbit_l(cfg, d, a)
		var a65 := maxf(pow(a, 6.5) + dirs[i] * _k(cfg, d) * h, pow(r, 6.5))
		new_a.append(pow(a65, 1.0 / 6.5))
	var l_spin := l_total
	for i in cfg.moons.size():
		l_spin -= _orbit_l(cfg, cfg.moons[i], new_a[i])
	var omega := clampf(l_spin / _inertia(cfg), 0.0, cfg.breakup_omega())
	return {"omega": omega, "a": new_a}


static func _apply(cfg, dirs: PackedFloat64Array, h: float) -> void:
	var st := _state_after(cfg, dirs, h)
	cfg.rotation_rpm = float(st["omega"]) * 60.0 / TAU
	var a: PackedFloat64Array = st["a"]
	for i in cfg.moons.size():
		cfg.moons[i]["distance_radii"] = a[i] / cfg.radius_m()


## True if, after h seconds, the spin has passed some moon's orbital rate.
static func _crosses_lock(cfg, dirs: PackedFloat64Array, h: float) -> bool:
	var st := _state_after(cfg, dirs, h)
	var omega: float = st["omega"]
	var a: PackedFloat64Array = st["a"]
	for i in cfg.moons.size():
		if dirs[i] == 0.0:
			continue
		var m := PlanetConfig.moon_mass_kg(float(cfg.moons[i]["diameter_km"]))
		var n := sqrt(PlanetConfig.G * (cfg.mass_kg() + m) / pow(a[i], 3.0))
		if signf(omega - n) != dirs[i]:
			return true
	return false


static func _locked_flags(cfg) -> Array:
	var out := []
	var omega: float = cfg.omega()
	for d in cfg.moons:
		out.append(direction(omega, mean_motion(cfg, d)) == 0.0)
	return out


static func _fmt_days(s: float) -> String:
	return "%.2f days" % (s / 86400.0)
