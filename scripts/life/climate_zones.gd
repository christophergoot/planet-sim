extends RefCounted
## Earth-like climate zones (a simplified Köppen–Geiger classification).
##
## Each land tile is classified from
##   - its yearly mean temperature (already corrected for height),
##   - the warmest and coldest month, taken from the climate model's seasons for
##     the tile's latitude (and shifted by the same height correction), and
##   - its moisture, scaled to a yearly rainfall in mm.
##
## Groups: A tropical, B dry, C temperate, D continental (cold winters),
## E polar. Rainfall seasons are a stand-in (the model has no monsoons):
## summers are dry on the west-facing subtropical belt, winters on the tropical
## fringe, so the Mediterranean and savanna climates appear where they do on Earth.

const Climate = preload("res://scripts/climate.gd")

enum Zone {
	NONE, AF, AM, AW, BWH, BWK, BSH, BSK, CSA, CSB, CWA, CFA, CFB, CFC,
	DSA, DWA, DFA, DFB, DFC, DFD, ET, EF,
}

## [code, name, colour] per zone, in Zone order (NONE first). Colours follow the
## usual Köppen map: blues for tropical, reds/oranges dry, greens temperate,
## purples cold, greys polar.
const INFO := [
	["", "Sea", Color(0, 0, 0, 0)],
	["Af", "Tropical rainforest", Color("#0000fe")],
	["Am", "Tropical monsoon", Color("#0077ff")],
	["Aw", "Tropical savanna", Color("#46a9fa")],
	["BWh", "Hot desert", Color("#fe0000")],
	["BWk", "Cold desert", Color("#fe9695")],
	["BSh", "Hot steppe", Color("#f5a301")],
	["BSk", "Cold steppe", Color("#ffdb63")],
	["Csa", "Mediterranean, hot summer", Color("#ffff00")],
	["Csb", "Mediterranean, warm summer", Color("#c6c700")],
	["Cwa", "Humid subtropical, dry winter", Color("#96ff96")],
	["Cfa", "Humid subtropical", Color("#32c832")],
	["Cfb", "Oceanic", Color("#329632")],
	["Cfc", "Subpolar oceanic", Color("#c8ff50")],
	["Dsa", "Continental, dry hot summer", Color("#ff6eff")],
	["Dwa", "Continental, dry winter", Color("#c800c8")],
	["Dfa", "Hot-summer continental", Color("#963296")],
	["Dfb", "Warm-summer continental", Color("#966496")],
	["Dfc", "Subarctic (taiga)", Color("#00ffff")],
	["Dfd", "Extreme subarctic", Color("#007d7d")],
	["ET", "Tundra", Color("#b2b2b2")],
	["EF", "Ice cap", Color("#f0f0f0")],
]

const MM_PER_MOISTURE := 2400.0   ## Yearly rainfall of a fully wet tile
const FREEZE := 273.15


static func zone_name(z: int) -> String:
	return "%s · %s" % [INFO[z][0], INFO[z][1]] if z > 0 else "Sea"


static func zone_color(z: int) -> Color:
	return INFO[z][2]


## Classifies every tile of env (a TileEnvironment) on grid, using the Climate.solve()
## result. Returns {"zone": one Zone per tile (NONE for sea),
## "swing": half the yearly temperature range per tile, in K (small at sea),
## "dry": 0..1 how much of the rain misses the growing season}.
static func analyze(grid, env, climate: Dictionary) -> Dictionary:
	var out := PackedInt32Array()
	out.resize(env.count)
	var swing_k := PackedFloat32Array()
	swing_k.resize(env.count)
	var dry := PackedFloat32Array()
	dry.resize(env.count)
	if climate.is_empty() or not climate.has("season"):
		return {"zone": out, "swing": swing_k, "dry": dry}
	# Warmest / coldest month per latitude band.
	var warm := PackedFloat32Array()
	var cold := PackedFloat32Array()
	warm.resize(Climate.BANDS)
	cold.resize(Climate.BANDS)
	var season: PackedFloat32Array = climate["season"]
	for i in Climate.BANDS:
		var hi := -1.0e9
		var lo := 1.0e9
		for k in Climate.STEPS:
			var v := season[i * Climate.STEPS + k]
			hi = maxf(hi, v)
			lo = minf(lo, v)
		warm[i] = hi
		cold[i] = lo
	var band_t: PackedFloat32Array = climate["band_annual"]
	for t in env.count:
		var lat: float = grid.lat_deg[t]
		var x := clampf((lat + 85.0) / 10.0, 0.0, 17.0)
		var i := int(x)
		var j := mini(i + 1, 17)
		var f := x - float(i)
		var mean_band := lerpf(band_t[i], band_t[j], f)
		var shift: float = env.temp_k[t] - mean_band   # Height correction (<= 0)
		var tw := lerpf(warm[i], warm[j], f) + shift
		var tc := lerpf(cold[i], cold[j], f) + shift
		var tm: float = env.temp_k[t]
		# Continents are more extreme than the band mean away from the coast.
		if env.is_ocean[t] == 1:
			swing_k[t] = 0.1 * (tw - tc)   # The sea evens out the seasons
			continue
		var inland := clampf(float(env.coast_hops[t]) / 12.0, 0.0, 1.0)
		var swing := 0.5 * (tw - tc) * 0.35 * inland
		tw += swing
		tc -= swing
		swing_k[t] = 0.5 * (tw - tc)
		if is_summer_dry(absf(lat), inland):
			dry[t] = 1.0     # The growing season is the dry one
		elif is_winter_dry(absf(lat), inland):
			dry[t] = 0.5     # Plants can rest through it
		out[t] = _zone(lat, tm - FREEZE, tw - FREEZE, tc - FREEZE,
				env.moisture[t] * MM_PER_MOISTURE, inland, env.ice[t])
	return {"zone": out, "swing": swing_k, "dry": dry}


## Rain seasons (stand-in, see the header): dry summers on the subtropical belt
## near coasts, dry winters near the tropics and deep inland.
static func is_summer_dry(alat: float, inland: float) -> bool:
	return alat > 28.0 and alat < 46.0 and inland < 0.55


static func is_winter_dry(alat: float, inland: float) -> bool:
	return (alat < 30.0 and inland > 0.15) or (alat >= 30.0 and inland > 0.7)


## One tile's zone from temperatures in °C (mean, warmest and coldest month),
## yearly rainfall (mm), inland-ness 0..1 and permanent ice 0..1.
static func _zone(lat: float, tm: float, tw: float, tc: float, rain: float,
		inland: float, ice: float) -> int:
	var alat := absf(lat)
	# E: no month reaches 10 °C.
	if tw < 10.0 or ice > 0.8:
		return Zone.EF if (tw < 0.0 or ice > 0.8) else Zone.ET

	# Seasonality of the rain (stand-in): dry summer on the subtropical belt,
	# dry winter near the tropics and deep inland.
	var summer_dry := is_summer_dry(alat, inland)
	var winter_dry := is_winter_dry(alat, inland)

	# B: dry, if rain is below a threshold that grows with temperature.
	var threshold := 20.0 * tm + (280.0 if not summer_dry else 140.0)
	threshold = maxf(threshold, 150.0)
	if rain < threshold:
		var desert := rain < 0.5 * threshold
		var hot := tm >= 18.0
		if desert:
			return Zone.BWH if hot else Zone.BWK
		return Zone.BSH if hot else Zone.BSK

	# A: tropical, every month at least 18 °C.
	if tc >= 18.0:
		if rain > 1800.0 and not winter_dry:
			return Zone.AF
		if rain > 1300.0:
			return Zone.AM
		return Zone.AW

	var hot_summer := tw >= 22.0
	# C: temperate, coldest month between -3 and 18 °C.
	if tc > -3.0:
		if summer_dry:
			return Zone.CSA if hot_summer else Zone.CSB
		if winter_dry and hot_summer:
			return Zone.CWA
		if hot_summer:
			return Zone.CFA
		if tw >= 10.0 and tm > 4.0:
			return Zone.CFB
		return Zone.CFC
	# D: continental, coldest month below -3 °C.
	if summer_dry and hot_summer:
		return Zone.DSA
	if winter_dry and hot_summer:
		return Zone.DWA
	if hot_summer:
		return Zone.DFA
	if tc < -38.0:
		return Zone.DFD
	if tm > 0.0 and tw >= 18.0:
		return Zone.DFB
	return Zone.DFC if tc > -38.0 else Zone.DFD
