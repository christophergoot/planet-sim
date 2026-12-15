extends SceneTree
## Checks the rain and climate zones on a few planets and prints them.
##   godot --headless -s tools/weather_headless.gd

const Climate = preload("res://scripts/climate.gd")
const Weather = preload("res://scripts/weather.gd")
const PlanetConfig = preload("res://scripts/planet_config.gd")

var _fails := 0


func _init() -> void:
	var earth := _solve("Earth-like", {})
	print("   Earth rain by band: ", Array(a_print(earth)))
	_check(int(earth["cells"]) == 3, "Earth has 3 cells per hemisphere (got %d)" % int(earth["cells"]))
	var a: PackedFloat32Array = earth["annual"]
	_check(a[8] > a[6] and a[8] > 0.4, "the equator is wet")
	var subtropics := minf(a[5], a[12])
	_check(subtropics < a[8] * 0.7, "the subtropics are drier than the equator")
	_check(int(earth["zone"][8]) == Weather.Zone.RAINFOREST, "rainforest at the equator")
	_check(int(earth["zone"][17]) == Weather.Zone.ICE_CAP or int(earth["zone"][17]) == Weather.Zone.TUNDRA, "cold pole")
	_solve("Fast spin (6 h day)", {"rotation_rpm": 1.0 / 360.0})
	_solve("Slow spin (96 h day)", {"rotation_rpm": 1.0 / 5760.0})
	_solve("Dry world (3% water)", {"water_percent": 3.0})
	var dry := _solve("No water", {"water_percent": 0.0})
	_check(not dry["active"] and int(dry["zone"][8]) == Weather.Zone.BARREN, "no water: barren, no weather")
	_solve("Hot (CO2 5%)", {"co2_percent": 5.0})
	print("FAILED: %d" % _fails if _fails > 0 else "all checks passed")
	quit(1 if _fails > 0 else 0)


func _solve(label: String, overrides: Dictionary) -> Dictionary:
	var cfg := PlanetConfig.new()
	for k in overrides:
		cfg.set(k, overrides[k])
	var table := Climate.insolation_table(cfg)
	var cl := Climate.solve(cfg, table)
	var w := Weather.solve(cfg, cl, table)
	print("== %s: %.0f °C, %d cells, moisture %.2f" % [label, float(cl["t_global"]) - 273.15, int(w["cells"]), float(w["moisture"])])
	for l in Weather.zone_lines(w):
		print("   ", l)
	var sky := Weather.sky_at(cfg, cl, w, 0.25)
	var mx := 0.0
	for v in sky["storm"]:
		mx = maxf(mx, v)
	print("   strongest storm now: %.2f" % mx)
	return w


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		print("FAIL: ", what)


func a_print(w: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for v in w["annual"]:
		out.append("%.2f" % v)
	return out
