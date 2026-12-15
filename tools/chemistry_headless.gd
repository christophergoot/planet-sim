extends SceneTree
## Checks the chemistry formulas against known Earth values.
##   godot --headless -s tools/chemistry_headless.gd
const Chem = preload("res://scripts/chemistry.gd")
var _fail := 0

func _check(name: String, got: float, lo: float, hi: float) -> void:
	var ok := got >= lo and got <= hi
	if not ok:
		_fail += 1
	print("%s %s: %s (expect %s .. %s)" % ["ok  " if ok else "FAIL", name, _n(got), _n(lo), _n(hi)])

func _n(v: float) -> String:
	return String.num(v, 6) if absf(v) >= 0.001 or v == 0.0 else String.num_scientific(v)


func _init() -> void:
	var p := 0.00042
	var t := 288.0
	var alk := Chem.alk_saturated(p, t)
	_check("Earth surface ocean pH at 420 ppm", Chem.ph(p, alk, t), 7.95, 8.25)
	_check("Earth alkalinity (mol/L)", alk, 1.8e-3, 3.2e-3)
	_check("Earth DIC (mol/L)", Chem.dic(p, alk, t), 1.6e-3, 2.7e-3)
	# Henry's law: colder water holds more CO2.
	_check("KH(278)/KH(298)", Chem.kh(278.0) / Chem.kh(298.0), 1.4, 2.0)
	# Doubling CO2 at fixed alkalinity: pH drops by ~0.15-0.25.
	_check("pH drop for 2x CO2 (fixed alk)", Chem.ph(p, alk, t) - Chem.ph(2.0 * p, alk, t), 0.12, 0.3)
	# Pinned carbonate: ~0.5 pH per decade of pCO2.
	var d := Chem.ph(p, Chem.alk_saturated(p, t), t) - Chem.ph(10.0 * p, Chem.alk_saturated(10.0 * p, t), t)
	_check("pH drop for 10x CO2 (carbonate compensation)", d, 0.4, 0.6)
	# Earth air/sea carbon split.
	var r := 6.371e6
	var air := Chem.air_moles(1.0, r, 9.8)
	var sea := 0.71 * 4.0 * PI * r * r * 3700.0 * 1000.0
	_check("air moles (e20)", air / 1e20, 1.6, 2.0)
	var tot := Chem.total_carbon(p / 1.0, 1.0, alk, t, air, sea)
	_check("sea:air carbon ratio", (tot - p * air) / (p * air), 20.0, 60.0)
	# A CO2 pulse doubling the air's CO2 is mostly absorbed.
	var f2 := Chem.partition(tot + p * air, 1.0, alk, t, air, sea)
	_check("airborne fraction of a pulse", (f2 - p) / p, 0.15, 0.45)
	# Round trip.
	_check("partition round trip", Chem.partition(tot, 1.0, alk, t, air, sea) / p, 0.999, 1.001)
	# Warming the sea 3 K outgasses CO2 at fixed total carbon.
	_check("pCO2 rise for +3 K (ratio)", Chem.partition(tot, 1.0, alk, t + 3.0, air, sea) / p, 1.05, 1.25)
	_check("CH4 lifetime anoxic (yr)", Chem.ch4_lifetime_years(0.0, 1.0e4, 0.02), 9999.0, 10001.0)
	_check("CH4 lifetime in Earth's air (yr)", Chem.ch4_lifetime_years(20.95, 1.0e4, 0.02), 5.0, 15.0)
	print("FAILED %d" % _fail if _fail > 0 else "ALL OK")
	quit(1 if _fail > 0 else 0)
