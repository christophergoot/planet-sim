extends SceneTree
## Checks the ice-age model (scripts/glacial.gd) on its own, without the 3D scene.
##   godot --headless -s tools/glacial_headless.gd [-- --verbose]
## Closes the loop the way the biosphere does: each step the ice is advanced with the
## last climate's temperature, the orbit and ice go onto the config, the climate is re-solved.
const PlanetConfig = preload("res://scripts/planet_config.gd")
const Climate = preload("res://scripts/climate.gd")
const Glacial = preload("res://scripts/glacial.gd")
var _fail := 0
var _verbose := false


func _check(name: String, got: float, lo: float, hi: float) -> void:
	var ok := got >= lo and got <= hi
	if not ok:
		_fail += 1
	print("%s %s: %s (expect %s .. %s)" % ["ok  " if ok else "FAIL", name, String.num(got, 4), String.num(lo, 4), String.num(hi, 4)])


## Runs the closed loop; returns {"min","max","mean","cycles","t_min","t_max","t_mean","g"}.
func _run(cfg, years: float, step: float) -> Dictionary:
	var table := Climate.insolation_table(cfg)
	var climate := Climate.solve(cfg, table)
	var g = Glacial.new(cfg)
	g.start(climate["t_global"], cfg)
	g.apply(cfg)
	climate = Climate.solve(cfg, Climate.insolation_table(cfg), climate["t_global"])
	var lo := 9.0
	var hi := -9.0
	var sum := 0.0
	var tlo := 1.0e9
	var thi := -1.0e9
	var tsum := 0.0
	var n := int(years / step)
	for k in n:
		g.advance(float(k + 1) * step, climate["t_global"], cfg)
		g.apply(cfg)
		climate = Climate.solve(cfg, Climate.insolation_table(cfg), climate["t_global"])
		lo = minf(lo, g.ice)
		hi = maxf(hi, g.ice)
		sum += g.ice
		var t: float = climate["t_global"]
		tlo = minf(tlo, t)
		thi = maxf(thi, t)
		tsum += t
		if _verbose and k % 5 == 0:
			print("  %7.0f kyr  tilt %.2f  ecc %.4f  peri %3.0f  ice %.2f  T %.1f C  %s" % [
					float(k + 1) * step / 1000.0, g.tilt_deg, g.ecc, g.peri_deg, g.ice, t - 273.15,
					"GLACIAL" if g.glacial else ""])
	return {"min": lo, "max": hi, "mean": sum / n, "cycles": g.cycles, "t_min": tlo, "t_max": thi,
			"t_mean": tsum / n, "g": g}


func _init() -> void:
	_verbose = "--verbose" in OS.get_cmdline_user_args()
	var cfg := PlanetConfig.new()
	var g = Glacial.new(cfg)

	# Orbit: exactly the planet's own at lock-in, then cycling within Earth-like ranges.
	var o0: Dictionary = g.orbit_at(0.0)
	_check("tilt at lock-in", o0["tilt"], 23.44, 23.44)
	_check("eccentricity at lock-in", o0["ecc"], 0.0167, 0.0167)
	_check("perihelion at lock-in", o0["peri"], 283.0, 283.0)
	var tmin := 99.0
	var tmax := 0.0
	var emin := 9.0
	var emax := 0.0
	for k in 5000:   # 2 Myr in 400-year steps
		var o: Dictionary = g.orbit_at(k * 400.0)
		tmin = minf(tmin, o["tilt"])
		tmax = maxf(tmax, o["tilt"])
		emin = minf(emin, o["ecc"])
		emax = maxf(emax, o["ecc"])
	_check("tilt min over 2 Myr", tmin, 22.1, 22.4)
	_check("tilt max over 2 Myr", tmax, 24.5, 24.8)
	_check("eccentricity min over 2 Myr", emin, 0.003, 0.012)
	_check("eccentricity max over 2 Myr", emax, 0.03, 0.07)
	_check("perihelion after one precession cycle", g.orbit_at(Glacial.PRECESSION_PERIOD)["peri"], 282.9, 283.1)
	var moonless := PlanetConfig.new()
	moonless.moons.clear()
	_check("tilt swing without a moon", Glacial.new(moonless).tilt_swing_deg, 3.0, 6.0)

	# Forcing: a circular, untilted orbit has no seasonal drive; more tilt = hotter high-latitude summers.
	_check("65N summer sunlight rises with tilt",
			Glacial.summer_insolation(24.5, 0.0167, 283.0) / Glacial.summer_insolation(22.1, 0.0167, 283.0), 1.02, 1.12)

	# The ice effect on temperature (Climate's albedo term).
	var table := Climate.insolation_table(cfg)
	var t_free: float = Climate.solve(cfg, table)["t_global"]
	cfg.glacial_ice = 1.0
	var t_ice: float = Climate.solve(cfg, table, t_free)["t_global"]
	cfg.glacial_ice = 0.0
	_check("Cooling of the fullest ice sheets (K)", t_free - t_ice, 3.5, 7.5)
	_check("Earth-like temperature without ice sheets (C)", t_free - 273.15, 12.0, 17.0)

	# Earth-like planet over 2 Myr: glacial cycles come and go.
	var earth := PlanetConfig.new()
	var r := _run(earth, 2.0e6, 1000.0)
	print("Earth-like: ice %.2f..%.2f (mean %.2f), %d glacial periods, T %.1f..%.1f C (mean %.1f)" % [
			r["min"], r["max"], r["mean"], r["cycles"], float(r["t_min"]) - 273.15, float(r["t_max"]) - 273.15,
			float(r["t_mean"]) - 273.15])
	_check("Earth-like peak ice", r["max"], 0.55, 1.0)
	_check("Earth-like minimum ice", r["min"], 0.0, 0.2)
	_check("Earth-like glacial periods in 2 Myr", r["cycles"], 20, 70)
	_check("Earth-like swing in global temperature (K)", float(r["t_max"]) - float(r["t_min"]), 2.0, 9.0)
	_check("Earth-like sea level at the fullest", Glacial.SEA_LEVEL_DROP_M * float(r["max"]), 70.0, 120.0)
	_check("Earth-like mean ice (an ice age era)", r["mean"], 0.2, 0.7)

	# Coarse steps: a 2 Myr call must still give a sane state, fast.
	var coarse := PlanetConfig.new()
	var gc = Glacial.new(coarse)
	gc.start(288.0, coarse)
	var t0 := Time.get_ticks_usec()
	var ev: PackedStringArray = gc.advance(20.0e6, 288.0, coarse)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("20 Myr in one call: %.1f ms, ice %.2f, %d glacial periods, events: %s" % [ms, gc.ice, gc.cycles, ev])
	_check("20 Myr call time (ms)", ms, 0.0, 100.0)
	_check("20 Myr call ice stays in range", gc.ice, 0.0, 1.0)

	# A hot planet never grows ice sheets; a cold one is glaciated for good; a dry one has none.
	var hot := PlanetConfig.new()
	hot.orbit_au = 0.9
	var rh := _run(hot, 400000.0, 1000.0)
	_check("Hot planet peak ice", rh["max"], 0.0, 0.02)
	var cold := PlanetConfig.new()
	cold.orbit_au = 1.25
	var rc := _run(cold, 400000.0, 1000.0)
	_check("Cold planet minimum ice", rc["min"], 0.7, 1.0)
	var dry := PlanetConfig.new()
	dry.water_percent = 0.0
	var rd := _run(dry, 200000.0, 1000.0)
	_check("Dry planet peak ice", rd["max"], 0.0, 0.0)

	# Slow clock (short calls): the first glacial periods log one by one, then summaries take over.
	var gd = Glacial.new(PlanetConfig.new())
	gd.start(288.0, PlanetConfig.new())
	var single := 0
	var summaries := 0
	for k in 3000:
		for e in gd.advance(float(k + 1) * 1000.0, 288.0, PlanetConfig.new()):
			if e.begins_with("A glacial") or e.begins_with("The glacial"):
				single += 1
			elif e.begins_with("Ice age cycles"):
				summaries += 1
	print("1 kyr calls over 3 Myr: %d single lines, %d summaries" % [single, summaries])
	_check("single glacial lines are capped", single, 1, Glacial.DETAIL_BUDGET)
	_check("summaries follow", summaries, 1, 3)

	# Era change is logged.
	var slow := PlanetConfig.new()
	var gs = Glacial.new(slow)
	gs.start(288.0 + 6.0, slow)    # warm start: no ice age yet
	var logged := 0
	for k in 600:
		var e: PackedStringArray = gs.advance(float(k + 1) * 5000.0, 288.0 - 3.0 * (1.0 if k > 100 else 0.0), slow)
		logged += e.size()
	print("Slow run: %d glacial periods, %d events logged" % [gs.cycles, logged])
	_check("Slow run logs events", logged, 2, 400)

	print("\n%s" % ("ALL OK" if _fail == 0 else "%d FAILED" % _fail))
	quit(1 if _fail > 0 else 0)
