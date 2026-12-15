extends RefCounted
## Rainfall, storms and climate zones, built on top of Climate's temperatures.
##
## 1. Moisture: the air can hold more water as it warms (about +6 % per K), and
##    the planet needs surface water and enough pressure for liquid water.
## 2. Circulation: warm air rises where the sun is overhead (the tropical rain
##    belt, which follows the sun through the seasons), sinks about one cell
##    further out (deserts) and rises again where the cells meet (the storm
##    tracks of mid-latitudes). Fast spin makes narrower cells and more belts;
##    slow spin makes one wide cell.
## 3. Zones: each latitude band is named from its yearly temperature and rain
##    (rainforest, savanna, desert, steppe, temperate, boreal, tundra, ice cap).
## 4. Storms: heavy rain over warm water or land builds towering storm clouds
##    (rain below freezing falls as snow).
##
## Not modelled: continents' shapes (rain is the same on land and sea of one
## latitude), mountain rain shadows, monsoons.

const Climate = preload("res://scripts/climate.gd")

const BANDS := Climate.BANDS
const STEPS := Climate.STEPS
const TROPICAL_BELT_DEG := 25.0   ## Furthest the rain belt follows the sun (at 90°+ tilts)
const EARTH_DAY_S := 86400.0

## Zone ids, in the order the readout and legend list them.
enum Zone { ICE_CAP, TUNDRA, COLD_DESERT, BOREAL, TEMPERATE, STEPPE, DESERT, SAVANNA, RAINFOREST,
		STEAM, BARREN }

const ZONE_NAMES := {
	Zone.ICE_CAP: "Ice cap",
	Zone.TUNDRA: "Tundra",
	Zone.COLD_DESERT: "Cold desert",
	Zone.BOREAL: "Boreal forest",
	Zone.TEMPERATE: "Temperate",
	Zone.STEPPE: "Steppe",
	Zone.DESERT: "Desert",
	Zone.SAVANNA: "Savanna",
	Zone.RAINFOREST: "Rainforest",
	Zone.STEAM: "Steam",
	Zone.BARREN: "Barren (no liquid water)",
}


## Solves the weather for a solved climate.
## Returns {
##   "precip":   PackedFloat32Array (BANDS * STEPS): rain or snowfall, 0 = none, 1 = monsoon
##   "annual":   PackedFloat32Array (BANDS): yearly mean of precip
##   "zone":     PackedInt32Array (BANDS): Zone of each band
##   "cells":    number of circulation cells per hemisphere
##   "moisture": 0..1 how much water the air can carry (planet-wide)
##   "active":   false if there is no weather at all (airless or waterless)
## }
static func solve(cfg, climate: Dictionary, table: Dictionary) -> Dictionary:
	var precip := PackedFloat32Array()
	precip.resize(BANDS * STEPS)
	var annual := PackedFloat32Array()
	annual.resize(BANDS)
	var zone := PackedInt32Array()
	zone.resize(BANDS)

	var t_global: float = climate["t_global"]
	var wet := _supply(cfg, t_global)
	var cells := cell_count(cfg)
	var band_annual: PackedFloat32Array = climate["band_annual"]
	var season: PackedFloat32Array = climate["season"]
	var tilt := deg_to_rad(cfg.axial_tilt_deg)

	for k in STEPS:
		# Where the sun is overhead at this time of year (the rain belt's centre).
		var orb := Climate.orbit_position(cfg, TAU * float(k) / float(STEPS))
		var dec_deg := rad_to_deg(asin(sin(tilt) * sin(float(orb["longitude"]))))
		var belt := clampf(dec_deg * 0.5, -TROPICAL_BELT_DEG, TROPICAL_BELT_DEG)
		for i in BANDS:
			var lat := Climate.band_latitude(i)
			var tb: float = season[i * STEPS + k]
			precip[i * STEPS + k] = band_precip(lat, belt, cells, wet, tb, cfg)

	for i in BANDS:
		var s := 0.0
		for k in STEPS:
			s += precip[i * STEPS + k]
		annual[i] = s / float(STEPS)
		zone[i] = classify(cfg, float(band_annual[i]), annual[i], t_global, climate)

	return {
		"precip": precip,
		"annual": annual,
		"zone": zone,
		"cells": cells,
		"moisture": wet,
		"active": wet > 0.0,
	}


## Number of rising-air belts (rain belts) per hemisphere: one tropical, plus a
## mid-latitude belt for each further cell. Earth (24 h day) has 3 cells.
static func cell_count(cfg) -> int:
	var day: float = maxf(float(cfg.day_length_s()), 1.0)
	# Cell width shrinks as the spin quickens (the Rossby number): ~30° on Earth.
	var width_deg := clampf(30.0 * pow(day / EARTH_DAY_S, 0.4), 12.0, 90.0)
	return clampi(roundi(90.0 / width_deg), 1, 7)


## Water the air can carry, 0..1 (Earth ~0.8). Zero without liquid water.
static func _supply(cfg, t_global: float) -> float:
	if cfg.water_percent <= 0.0 or cfg.pressure_atm < 0.00604:
		return 0.0
	if t_global > cfg.boiling_point_k():
		return 0.0  # Steam, not rain
	var ocean := clampf(cfg.water_percent / 30.0, 0.0, 1.0)
	var warmth := exp(0.06 * (t_global - 288.0))  # Clausius-Clapeyron
	return clampf(ocean * clampf(warmth, 0.0, 1.4) * 0.8, 0.0, 1.0)


## Rain (0..1) at a latitude at one moment. belt: the rain belt's latitude now.
static func band_precip(lat_deg: float, belt_deg: float, cells: int, wet: float,
		temp_k: float, cfg) -> float:
	if wet <= 0.0:
		return 0.0
	# A wave of rising (wet) and sinking (dry) air, one wavelength per cell pair.
	var cell_deg := 90.0 / float(cells)
	var wave := 0.5 + 0.5 * cos(PI * (lat_deg - belt_deg) / cell_deg)
	# Wet belts beat the dry ones by a lot (deserts are really dry).
	wave = pow(wave, 1.6)
	# Cold air holds little water: rain thins out toward cold bands.
	var cold := clampf(exp(0.03 * (temp_k - 288.0)), 0.0, 1.3)
	return clampf(wave * (0.1 + 0.9 * wet) * cold * 1.35, 0.0, 1.0)


## Names the zone of a band from its yearly mean temperature and rain.
static func classify(cfg, temp_k: float, rain: float, t_global: float, climate: Dictionary) -> int:
	if cfg.water_percent <= 0.0 or cfg.pressure_atm < 0.00604:
		return Zone.BARREN
	if t_global > cfg.boiling_point_k():
		return Zone.STEAM
	if temp_k < Climate.ICE_ANNUAL_K:
		return Zone.ICE_CAP
	var humid := rain > 0.50
	var moderate := rain > 0.20
	var dry := rain > 0.12
	if temp_k < 273.0:
		return Zone.TUNDRA if rain > 0.1 else Zone.COLD_DESERT
	if temp_k < 279.0:
		if humid or moderate:
			return Zone.BOREAL
		return Zone.TUNDRA if dry else Zone.COLD_DESERT
	if temp_k < 290.0:
		if humid or moderate:
			return Zone.TEMPERATE
		return Zone.STEPPE if dry else Zone.DESERT
	if humid:
		return Zone.RAINFOREST
	if moderate:
		return Zone.SAVANNA
	return Zone.STEPPE if dry else Zone.DESERT


## Rain (0..1) for band i at time-of-year fraction f (0..1), interpolated.
static func precip_at(w: Dictionary, i: int, f: float) -> float:
	var p: PackedFloat32Array = w["precip"]
	var x := fposmod(f, 1.0) * float(STEPS)
	var k0 := int(floorf(x)) % STEPS
	var k1 := (k0 + 1) % STEPS
	return lerpf(p[i * STEPS + k0], p[i * STEPS + k1], x - floorf(x))


## What the sky of every band is doing at time-of-year fraction f, for drawing:
## {"cover": cloud cover 0..1, "storm": storm strength 0..1, "snow": 0..1 (share of the
## precipitation that falls as snow)} as PackedFloat32Arrays of BANDS.
static func sky_at(cfg, climate: Dictionary, w: Dictionary, f: float) -> Dictionary:
	var cover := PackedFloat32Array()
	var storm := PackedFloat32Array()
	var snow := PackedFloat32Array()
	cover.resize(BANDS)
	storm.resize(BANDS)
	snow.resize(BANDS)
	if not w["active"]:
		# No weather. Steam worlds are overcast all over.
		var steamy: bool = cfg.water_percent > 0.0 and float(climate["t_global"]) > cfg.boiling_point_k() \
				and cfg.pressure_atm > 0.05
		cover.fill(1.0 if steamy else 0.0)
		return {"cover": cover, "storm": storm, "snow": snow}
	for i in BANDS:
		var rain := precip_at(w, i, f)
		var t := Climate.season_temp(climate, i, f)
		cover[i] = clampf(0.06 + 0.6 * rain, 0.0, 1.0)
		# Storms: heavy rain, helped by warmth (lots of energy), and
		# mid-latitude fronts, where warm and cold air meet.
		var energy := clampf((t - 275.0) / 25.0, 0.0, 1.0)
		var front := clampf(1.0 - absf(absf(Climate.band_latitude(i)) - 50.0) / 25.0, 0.0, 1.0)
		storm[i] = clampf(maxf(rain - 0.45, 0.0) * 2.2 * (0.35 + 0.65 * maxf(energy, front)), 0.0, 1.0)
		snow[i] = clampf((273.0 - t) / 4.0 + 0.5, 0.0, 1.0)
	return {"cover": cover, "storm": storm, "snow": snow}


## One line for each run of bands of the same zone, from the north pole down.
static func zone_lines(w: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var zone: PackedInt32Array = w["zone"]
	var i := BANDS - 1
	while i >= 0:
		var j := i
		while j > 0 and zone[j - 1] == zone[i]:
			j -= 1
		var hi := Climate.band_latitude(i) + 5.0
		var lo := Climate.band_latitude(j) - 5.0
		out.append("%s to %s: %s" % [_lat(hi), _lat(lo), ZONE_NAMES[zone[i]]])
		i = j - 1
	return out


static func _lat(deg: float) -> String:
	if absf(deg) < 0.5:
		return "equator"
	return "%d° %s" % [roundi(absf(deg)), "N" if deg > 0.0 else "S"]
