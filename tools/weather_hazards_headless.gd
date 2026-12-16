extends SceneTree
## Headless check of the weather and slope disasters (wildfires, hurricanes,
## floods, droughts, blizzards, landslides), without the 3D scene.
##   godot --headless -s tools/weather_hazards_headless.gd -- [--ticks N] [--o2 PERCENT] [--seed S]
## Builds an Earth-like planet, runs N life ticks (default 40) so there is a
## climate (and some plants), then prints: how much of the planet is prone to
## each hazard, one manual event of every kind, and the natural event counts
## over a few tick lengths against the Earth rates the classes are built on.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const ClimateHazards = preload("res://scripts/geology/climate_hazards.gd")
const Hazards = preload("res://scripts/geology/hazards.gd")

var _kills := 0
var _kill_sum := 0.0


func _init() -> void:
	var args := _args()
	var cfg := PlanetConfig.new()
	cfg.o2_percent = float(args.get("o2", "21.0"))   # Earth's air, so fires can burn
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.max_ticks_per_frame = 1 << 30
	bio.rng_seed = int(args.get("seed", "1"))
	var built := PlanetGenerator.build_planet(cfg, 6.371, 1000.0)
	var b := Biosphere.new(cfg, bio, built["elev"])
	for k in int(args.get("ticks", "40")):
		b.advance(bio.years_per_tick)
	var hz: Hazards = b.hazards
	hz.disturbance = func(_d, _r, m, _l, _s) -> void:
		_kills += 1
		_kill_sum += m
	print("planet seed %d, ocean %.0f%%, year %.0f Myr, o2 %.1f%%" % [cfg.terrain_seed,
			b.env.ocean_fraction * 100.0, b.year / 1.0e6, b.env.o2_percent])

	print("--- prone share of the surface (EARTH_FRACTIONS are calibrated to these, with fuel everywhere)")
	hz.climate.fuel = Callable()
	hz.climate._rebuild(0.0)
	var f: Dictionary = hz.climate.fractions()
	for k in f:
		print("  %-8s %.3f   (const %.3f)" % [k, f[k], ClimateHazards.EARTH_FRACTIONS[k]])
	print("  activity vs Earth: %s" % str(hz.climate.activity()))
	hz.climate.fuel = b.tile_plant_biomass
	hz.climate._rebuild(0.0)
	print("  with the planet's real plants: fire share %.3f, o2 factor %.2f" % [
			hz.climate.fractions()["fire"], hz.climate._o2_fire])
	var patchy := func() -> PackedFloat32Array:   # Half the land has plants, in varying amounts
		var out := PackedFloat32Array()
		out.resize(b.grid.count)
		for t in b.grid.count:
			out[t] = float(t % 7) if t % 2 == 0 else 0.0
		return out
	hz.climate.fuel = patchy
	hz.climate._rebuild(0.0)
	print("  with patchy plants: fire share %.3f" % hz.climate.fractions()["fire"])
	hz.climate.fuel = Callable()
	hz.climate._rebuild(0.0)

	print("--- sea surface, warm season (K), by latitude band: mean / max, and how many tiles pass %.2f K" % ClimateHazards.SST_STORM_K)
	for lo in range(0, 60, 10):
		var sum := 0.0
		var mx := 0.0
		var n := 0
		var warm := 0
		for t in b.grid.count:
			if b.env.is_ocean[t] == 1 and absf(b.grid.lat_deg[t]) >= lo and absf(b.grid.lat_deg[t]) < lo + 10:
				var sst: float = b.env.temp_k[t] + b.env.swing_k[t]
				sum += sst
				mx = maxf(mx, sst)
				n += 1
				if sst >= ClimateHazards.SST_STORM_K:
					warm += 1
		print("  %2d-%2d deg: %.1f / %.1f  (%d of %d tiles warm enough)" % [lo, lo + 10, sum / maxf(n, 1), mx, warm, n])
	hz.take_events()
	hz.flashes.clear()

	print("--- manual events")
	var land := _find(b, false)
	var sea := _find(b, true)
	print("  land tile %d (%s), sea tile %d (%s)" % [land, hz.place_name(b.grid.dirs[land]), sea, hz.place_name(b.grid.dirs[sea])])
	var warm_sea := _warm_sea(b)
	var cases := [["wildfire", 0, land], ["wildfire", 2, land], ["hurricane", 0, warm_sea], ["hurricane", 4, warm_sea],
			["hurricane", 2, land], ["flood", 1, land], ["drought", 0, land], ["drought", 1, land],
			["blizzard", 1, _cold_land(b)], ["blizzard", 2, _cold_land(b)],
			["landslide", 0, land], ["landslide", 1, land], ["landslide", 2, land], ["landslide", 3, sea]]
	for c in cases:
		_kills = 0
		_kill_sum = 0.0
		hz.visual_ok = true
		hz.trigger_at(c[0], b.grid.dirs[c[2]], c[1])
		var lines := hz.take_events()
		print("  %-9s level %d: %d kill calls (sum mortality %.2f), %d flashes, %d tsunami requests" % [
				c[0], c[1], _kills, _kill_sum, hz.flashes.size(), hz.tsunami_requests.size()])
		for l in lines:
			print("      | ", l)
		hz.flashes.clear()
		hz.tsunami_requests.clear()

	print("--- 400 hurricane tracks from natural genesis points, by category")
	for cat in [1, 3, 5]:
		var landed := 0
		var damage := 0
		hz.take_events()
		hz.flashes.clear()
		for i in 400:
			var dir: Vector3 = hz.climate._place("storm")
			if dir == Vector3.ZERO:
				break
			_kills = 0
			hz.climate._hurricane(dir, cat, true, true)
			if _kills > 0:
				landed += 1
			damage += _kills
		var sample := hz.take_events()
		print("  category %d: %d of 400 hit land (%.1f damage calls each when they do)" % [cat, landed, float(damage) / maxf(landed, 1)])
		if sample.size() > 0:
			print("      e.g. ", sample[sample.size() / 2])
		hz.flashes.clear()

	print("--- natural events (Earth-like rates), by tick length; single events only count at short ticks")
	for dt in [0.01, 1.0, 100.0, 1.0e5]:
		var steps: int = int(minf(300.0 / dt, 4000.0)) if dt < 100.0 else 200
		var h2 := Hazards.new(cfg, hz.plates, 11)
		h2.attach_climate(b.env, b.grid, Callable())
		h2.disturbance = func(_d, _r, _m, _l, _s) -> void: pass
		h2.visual_ok = false
		var t1 := Time.get_ticks_usec()
		for k in steps:
			h2.step(dt, k * dt)
		var years: float = steps * dt
		print("  tick %s yr x %d (%s yr): fire %d, storm %d, flood %d, drought %d, blizzard %d, slide %d; %d log lines; %.2f ms/tick" % [
				str(dt), steps, str(years), h2.counts["wildfire"], h2.counts["hurricane"], h2.counts["flood"],
				h2.counts["drought"], h2.counts["blizzard"], h2.counts["landslide"], h2.events.size(),
				float(Time.get_ticks_usec() - t1) / 1000.0 / steps])
		if dt <= 1.0:
			var act: Dictionary = h2.climate.activity()
			var expect := func(classes: Array, a: float) -> float:
				var r := 0.0
				for c in classes:
					r += float(c["rate"])
				return r * a * years
			print("    expected on this planet: fire %.0f, storm %.0f, flood %.0f, drought %.0f, blizzard %.0f, slide %.0f" % [
					expect.call(ClimateHazards.FIRE_CLASSES, act["fire"]), expect.call(ClimateHazards.STORM_CLASSES, act["storm"]),
					expect.call(ClimateHazards.FLOOD_CLASSES, act["flood"]), expect.call(ClimateHazards.DROUGHT_CLASSES, act["drought"]),
					expect.call(ClimateHazards.BLIZZARD_CLASSES, act["cold"]), expect.call(Hazards.SLIDE_CLASSES, h2._act_slide)])
	quit()


func _find(b, want_sea: bool) -> int:
	var best := -1
	for t in b.grid.count:
		var land: bool = b.env.is_ocean[t] == 0
		if want_sea and not land and b.env.depth_km[t] > 2.0:
			return t
		if not want_sea and land and b.env.elev_km[t] > 0.3 and b.env.moisture[t] > 0.3 and absf(b.grid.lat_deg[t]) < 50.0:
			best = t
			if b.env.elev_km[t] > 1.0:
				return t
	return maxi(best, 0)


func _warm_sea(b) -> int:
	var best := 0
	for t in b.grid.count:
		if b.env.is_ocean[t] == 1 and absf(b.grid.lat_deg[t] - 15.0) < 6.0 and b.env.temp_k[t] > b.env.temp_k[best]:
			best = t
	return best


func _cold_land(b) -> int:
	var best := 0
	for t in b.grid.count:
		if b.env.is_ocean[t] == 0 and absf(b.grid.lat_deg[t]) > 50.0 and absf(b.grid.lat_deg[t]) < 75.0:
			return t
	return best


func _args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			out[a[i].substr(2)] = a[i + 1]
			i += 2
		else:
			i += 1
	return out
