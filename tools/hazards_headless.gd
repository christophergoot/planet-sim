extends SceneTree
## Headless check of the disaster physics, without the 3D scene.
##   godot --headless -s tools/hazards_headless.gd
## Prints: impact craters, eruptions, a tsunami's speed and size, and the
## natural event counts over long runs at a few tick lengths.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Plates = preload("res://scripts/geology/plates.gd")
const Hazards = preload("res://scripts/geology/hazards.gd")
const Tsunami = preload("res://scripts/geology/tsunami.gd")


func _init() -> void:
	var cfg := PlanetConfig.new()
	var bio = load("res://config/biosphere.tres")
	var plates := Plates.new(cfg, bio, PlanetGenerator.generate_elevation(cfg))
	for i in 20:
		plates.step(1.0e6)
	var hz := Hazards.new(cfg, plates, 1)
	hz.disturbance = func(_d, r, m, _l, _s) -> void: print("    life: kill %.2f within %.0f km" % [m, r])
	var land := _find(plates, true)
	var sea := _find(plates, false)

	print("--- impacts (land / sea), by impactor diameter")
	for d in [0.1, 0.5, 2.0, 10.0, 50.0]:
		for where in [land, sea]:
			var before := plates.elev.duplicate()
			var r := hz.impact_at(plates.grid.dirs[where], d)
			var worst := 0.0
			var total := 0.0
			for v in plates.elev.size():
				worst = minf(worst, plates.elev[v] - before[v])
				total += plates.elev[v] - before[v]
			print("  %6.1f km body: crater %.1f km, %s Mt, haze tau %.2f, deepest change %.2f km" % [
					d, r["crater_km"], str(snappedf(r["energy_mt"], 0.1)), r["tau"], worst])
	for e in hz.take_events():
		print("  | ", e)

	print("--- eruptions")
	for vei in [4, 5, 6, 7, 8, 9]:
		var before := plates.elev.duplicate()
		hz.erupt_at(plates.grid.dirs[land], vei)
		var up := 0.0
		for v in plates.elev.size():
			up = maxf(up, plates.elev[v] - before[v])
		print("  VEI %d: biggest rise %.3f km, CO2 pulse %.4f%%" % [vei, up, hz.take_co2()])
	for e in hz.take_events():
		print("  | ", e)
	print("  haze now: %.3f, after 5 yr: %.3f, after 100 yr: %.4f" % [
			hz.haze_tau(0.0, 1.0), hz.haze_tau(5.0, 1.0), hz.haze_tau(100.0, 1.0)])

	print("--- tsunami: Mw 9.0 in the deepest sea")
	var deep := 0
	for v in plates.elev.size():
		if plates.elev[v] < plates.elev[deep]:
			deep = v
	var ts := Tsunami.new(plates.grid, cfg.radius_m(), cfg.surface_gravity())
	ts.start(plates.elev, 3.0e-6, 40.0)
	ts.add_source(plates.grid.dirs[deep], 7.6, 250.0, "uplift")
	print("  step %.0f s, cross-ocean time at %.0f m/s: %.1f h" % [ts.dt_s, ts.ocean_speed(),
			PI * cfg.radius_m() / ts.ocean_speed() / 3600.0])
	var t0 := Time.get_ticks_usec()
	var steps := 0
	var far := deep
	var arrive := {}
	while ts.active and steps < 4000:
		ts.advance(ts.dt_s, 1)
		steps += 1
		if steps % 20 == 0:
			var peak := 0.0
			for v in plates.elev.size():
				var d := acos(clampf(plates.grid.dirs[v].dot(plates.grid.dirs[deep]), -1.0, 1.0)) * cfg.radius_m() / 1000.0
				for lim in [2000, 5000, 10000]:
					if d > lim and not arrive.has(lim) and absf(ts.eta[v]) > 0.1 and plates.elev[v] < 0.0:
						arrive[lim] = ts.elapsed_s / 3600.0
				peak = maxf(peak, absf(ts.eta[v]))
			if steps % 100 == 0:
				print("  t=%5.1f h  highest |eta| %.2f m" % [ts.elapsed_s / 3600.0, peak])
	print("  %d steps, %.1f ms/step; first 0.1 m wave beyond 2,000 / 5,000 / 10,000 km at %s h" % [
			steps, float(Time.get_ticks_usec() - t0) / 1000.0 / steps,
			str([snappedf(arrive.get(2000, -1.0), 0.1), snappedf(arrive.get(5000, -1.0), 0.1), snappedf(arrive.get(10000, -1.0), 0.1)])])
	var flood := ts.flood_depths(plates.elev)
	var nf := 0
	var worst := 0.0
	for f in flood:
		if f > 0.0:
			nf += 1
			worst = maxf(worst, f)
	var high := 0.0
	for e in ts.eta_max:
		high = maxf(high, e)
	print("  highest wave %.1f m, flooded cells %d, worst flood %.1f m" % [high, nf, worst])

	print("--- natural events per run (Earth-like rates), by tick length")
	for dt in [1.0, 1000.0, 1.0e5, 2.0e6]:
		var h2 := Hazards.new(cfg, plates, 7)
		h2.disturbance = Callable()
		h2.visual_ok = false
		var span := minf(dt * 400.0, 5.0e7)
		var ticks := int(span / dt)
		var t1 := Time.get_ticks_usec()
		for k in ticks:
			h2.step(dt, k * dt)
		print("  tick %s yr x %d (%s yr): volcanoes %d, impacts %d, %d log lines, %.1f ms/tick" % [
				str(dt), ticks, str(span), h2.counts["volcano"], h2.counts["impact"], h2.events.size(),
				float(Time.get_ticks_usec() - t1) / 1000.0 / ticks])
	quit()


func _find(plates, want_land: bool) -> int:
	for v in range(3000, plates.elev.size()):
		if want_land and plates.elev[v] > 0.3 and plates.elev[v] < 1.5:
			return v
		if not want_land and plates.elev[v] < -3.5:
			return v
	return 0
