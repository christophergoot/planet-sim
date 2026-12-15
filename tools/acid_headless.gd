extends SceneTree
## Tests the acid-sea penalty.
##   godot --headless -s tools/acid_headless.gd
## 1. A CO2-rich planet starts with a low pH; sea life should carry less biomass
##    with the penalty on than with ph_max_penalty = 0.
## 2. A big CO2 pulse (flood basalts) on an Earth-like planet lowers the pH,
##    mostly absorbed by the sea.
const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
var _fail := 0

func _check(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_fail += 1
	print("%s %s: %s" % ["ok  " if ok else "FAIL", name, detail])

func _run(co2: float, penalty: float, ticks: int) -> Dictionary:
	var cfg := PlanetConfig.new()
	cfg.co2_percent = co2
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.max_ticks_per_frame = 1 << 30
	bio.hazards_enabled = false
	bio.ph_max_penalty = penalty
	var built := PlanetGenerator.build_planet(cfg, 6.371, 1000.0)
	var b := Biosphere.new(cfg, bio, built["elev"])
	for k in ticks:
		b.advance(bio.years_per_tick)
	return {"b": b, "ph": b.ocean_ph, "bm": b.total_biomass}

func _init() -> void:
	var on := _run(50.0, 0.9, 150)
	var off := _run(50.0, 0.0, 150)
	print("50%% CO2 planet: pH %.2f" % on["ph"])
	_check("CO2-rich sea is acid", on["ph"] < 7.0 and on["ph"] > 5.0, "pH %.2f" % on["ph"])
	_check("penalty lowers biomass", on["bm"] < 0.95 * off["bm"],
			"%.2f with penalty vs %.2f without" % [on["bm"], off["bm"]])
	var earth := _run(0.042, 0.9, 5)
	var b = earth["b"]
	var ph0: float = b.ocean_ph
	var co2_0: float = b.co2_percent
	b._add_co2(0.5)   # a huge flood-basalt pulse: +0.5% of the air
	var airborne: float = (b.co2_percent - co2_0) / 0.5
	_check("pulse acidifies the sea", b.ocean_ph < ph0 - 0.1, "pH %.2f -> %.2f" % [ph0, b.ocean_ph])
	_check("sea absorbs most of the pulse", airborne < 0.5, "%.0f%% stays in the air" % (airborne * 100.0))
	var log := PackedStringArray(b.take_events())
	print("events: ", log)
	print("FAILED %d" % _fail if _fail > 0 else "ALL OK")
	quit(1 if _fail > 0 else 0)
