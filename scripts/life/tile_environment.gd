extends RefCounted
## What each tile offers life, as flat per-tile arrays.
##
## Terrain-derived (set_terrain, when the terrain changes):
##   elev_km, is_ocean, depth_km, coast_hops, habitat, salinity, vent
## Climate-derived (set_climate, every few ticks):
##   temp_k, light, moisture, nutrients, uv, ice, pool, plus global o2 and UV levels
##
## The climate model only knows latitude bands, so tiles read their band's
## yearly mean temperature (interpolated), corrected for height on land.
## Moisture is a stand-in for rainfall: wetter near coasts and in the
## equatorial and mid-latitude rain belts, dry in the subtropics and the cold.

const Climate = preload("res://scripts/climate.gd")
const ClimateZones = preload("res://scripts/life/climate_zones.gd")
const PlanetConfig = preload("res://scripts/planet_config.gd")

const Pacer = preload("res://scripts/pacer.gd")

const LAPSE_K_PER_KM := 6.5
const SEA_FREEZE_K := 271.2
const SEEP_VENT := 0.04

var count := 0
var pacer := Pacer.new()               ## Spreads set_climate over frames when the owner sets a deadline

# Terrain
var elev_km := PackedFloat32Array()    ## Height above sea level (negative = sea floor)
var is_ocean := PackedByteArray()
var depth_km := PackedFloat32Array()   ## Sea depth (0 on land)
var coast_hops := PackedInt32Array()   ## Tiles to the nearest tile of the other kind
var habitat := PackedFloat32Array()    ## 0 open ocean, ~0.42 shelf, 0.58+ land, 1 high mountains
var salinity := PackedFloat32Array()   ## 1 sea, 0.05 fresh water on land
var vent := PackedFloat32Array()       ## Hydrothermal / volcanic energy, 0..1

# Climate
var temp_k := PackedFloat32Array()
var light := PackedFloat32Array()      ## Sunlight, 1 = Earth's global mean
var moisture := PackedFloat32Array()   ## 0..1
var nutrients := PackedFloat32Array()  ## 0..1
var uv := PackedFloat32Array()         ## UV dose reaching life
var ice := PackedFloat32Array()        ## 0..1 permanent ice
var pool := PackedFloat32Array()       ## Tide pools on the tile's shore, 0..1: strong tides, warm and shallow
var pool_soup := 1.0                   ## Supply of energy-rich molecules in the pools, 0..1 (oxygen destroys them)
var tide_m := 0.0                      ## Height of the moons' tides, set by the biosphere
var zone := PackedInt32Array()         ## ClimateZones.Zone per tile (0 = sea)
var dry_season := PackedFloat32Array() ## 0..1 rain missing the growing season
var swing_k := PackedFloat32Array()    ## Half the yearly temperature range (K)
var o2_percent := 0.0
var uv_surface := 1.0
var boiling_k := 373.15
var ocean_fraction := 0.0
var ocean_ph := 0.0                    ## Surface sea pH (0 = no ocean chemistry), set by the biosphere


func _init(n: int) -> void:
	count = n
	elev_km.resize(n)
	depth_km.resize(n)
	habitat.resize(n)
	salinity.resize(n)
	vent.resize(n)
	temp_k.resize(n)
	light.resize(n)
	moisture.resize(n)
	nutrients.resize(n)
	uv.resize(n)
	ice.resize(n)
	pool.resize(n)
	zone.resize(n)
	swing_k.resize(n)
	dry_season.resize(n)
	is_ocean.resize(n)
	coast_hops.resize(n)


## elev: terrain elevation (km) per tile. vents: raw vent energy 0..1 per
## tile (from plates or procedural_vents); here it is weakened on land (hot
## springs) and in shallow seas, and every sea floor gets a little seepage.
func set_terrain(grid, elev: PackedFloat32Array, vents: PackedFloat32Array) -> void:
	var oceans := 0
	for t in count:
		var e := elev[t]
		elev_km[t] = e
		var sea := e < 0.0
		is_ocean[t] = 1 if sea else 0
		if sea:
			oceans += 1
			depth_km[t] = -e
			habitat[t] = 0.42 * exp(-(-e) / 1.0)
			salinity[t] = 1.0
		else:
			depth_km[t] = 0.0
			habitat[t] = 0.58 + 0.42 * clampf(e / 4.0, 0.0, 1.0)
			salinity[t] = 0.05
		var v := vents[t]
		if not sea:
			v *= 0.2
		else:
			if e > -1.0:
				v *= 0.6
			v = maxf(v, SEEP_VENT)  # Weak seepage everywhere on the sea floor
		vent[t] = v
	ocean_fraction = float(oceans) / float(count)
	if pacer.due():
		await pacer.resumed
	# Coast distance: from tiles that touch the other kind.
	var shore := PackedByteArray()
	shore.resize(count)
	for t in count:
		for k in range(grid.nbr_start[t], grid.nbr_start[t + 1]):
			if is_ocean[grid.nbr[k]] != is_ocean[t]:
				shore[t] = 1
				break
	if oceans == 0 or oceans == count:
		coast_hops.fill(1000)
	else:
		coast_hops = grid.hops_from(shore)


## cfg: PlanetConfig (gases, star, water). climate: Climate.solve() result.
## insol: Climate.insolation_table(). bio: BiosphereConfig.
func set_climate(grid, cfg, climate: Dictionary, insol: Dictionary, bio) -> void:
	var band_t: PackedFloat32Array = climate["band_annual"]
	var annual: PackedFloat32Array = insol["annual"]
	var flux: float = cfg.mean_flux() / PlanetConfig.EARTH_FLUX
	boiling_k = cfg.boiling_point_k()
	o2_percent = float(cfg.atmosphere_mix()["o2"])
	# Hotter stars give more UV; ozone (from O2) shields it.
	var star_uv: float = clampf(pow(cfg.star_temperature_k() / PlanetConfig.SUN_TEMPERATURE, 4.0), 0.2, 4.0)
	var shield: float = o2_percent / (o2_percent + bio.ozone_half_o2)
	uv_surface = bio.uv_base * star_uv * flux * (1.0 - 0.95 * shield)
	var wet := clampf(cfg.water_percent / 30.0, 0.0, 1.0)
	var liquid_possible: bool = cfg.water_percent > 0.0 and cfg.pressure_atm >= 0.00604

	var tide: float = maxf(tide_m, bio.pool_min_tide_m)
	var tide_k: float = tide / (tide + bio.pool_half_tide_m) if liquid_possible else 0.0
	pool_soup = bio.pool_half_o2 / (bio.pool_half_o2 + o2_percent)

	for t in count:
		if t & 255 == 255 and pacer.due():
			await pacer.resumed
		var lat: float = grid.lat_deg[t]
		var x := clampf((lat + 85.0) / 10.0, 0.0, 17.0)
		var i := int(x)
		var j := mini(i + 1, 17)
		var f := x - float(i)
		var tb := lerpf(band_t[i], band_t[j], f)
		var sun: float = lerpf(annual[i], annual[j], f) * flux
		var frozen := clampf((Climate.ICE_ANNUAL_K + 5.0 - tb) / 10.0, 0.0, 1.0)
		if not liquid_possible:
			frozen = 1.0 if cfg.water_percent > 0.0 else 0.0
		ice[t] = frozen
		var alat := absf(lat)
		pool[t] = 0.0
		if is_ocean[t] == 1:
			temp_k[t] = maxf(tb, SEA_FREEZE_K) if liquid_possible else tb
			light[t] = sun * (1.0 - 0.9 * frozen)
			moisture[t] = 1.0 if liquid_possible else 0.0
			if coast_hops[t] == 0:
				pool[t] = tide_k * exp(-depth_km[t]) * clampf((temp_k[t] - 273.0) / 20.0, 0.0, 1.0) \
						* (1.0 - frozen) * (1.0 if temp_k[t] < boiling_k else 0.0)
			# Shelves and upwelling are rich; the open ocean is a nutrient desert.
			nutrients[t] = clampf(0.15 + 0.6 * exp(-depth_km[t] / 0.4) + 0.3 * vent[t]
					+ 0.15 * alat / 90.0, 0.0, 1.0)
			# Tidal flats are exposed to the sky at low tide: they get a share of land UV.
			var tidal: float = exp(-depth_km[t] / 0.08) * bio.tidal_uv_exposure
			uv[t] = uv_surface * lerpf(bio.uv_ocean_factor, 1.0, tidal) * (1.0 - frozen)
		else:
			var tl: float = tb - LAPSE_K_PER_KM * maxf(elev_km[t], 0.0)
			temp_k[t] = tl
			light[t] = sun * (1.0 - 0.8 * frozen)
			var coast: float = exp(-float(coast_hops[t]) / bio.coast_moisture_hops)
			var belt: float
			if alat < 50.0:
				belt = 0.5 + 0.5 * cos(deg_to_rad(alat * 7.2))  # wet 0°, dry 25°, wet 50°
			else:
				belt = lerpf(1.0, 0.25, (alat - 50.0) / 40.0)
			var cold := clampf((tl - 255.0) / 20.0, 0.1, 1.0)
			var m: float = clampf((0.6 * coast + 0.4 * belt) * wet * cold, 0.0, 1.0)
			if not liquid_possible:
				m = 0.0
			moisture[t] = m
			nutrients[t] = clampf(0.1 + 0.5 * m + 0.25 * vent[t], 0.0, 1.0) * (1.0 - 0.8 * frozen)
			uv[t] = uv_surface
	if pacer.due():
		await pacer.resumed
	var za := ClimateZones.analyze(grid, self, climate)
	zone = za["zone"]
	swing_k = za["swing"]
	dry_season = za["dry"]


## Stand-in for geology when plates are off: narrow "mid-ocean ridges" from
## noise and a few hotspots (raw energy; set_terrain applies land/sea).
static func procedural_vents(grid, elev: PackedFloat32Array, seed_value: int) -> PackedFloat32Array:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = seed_value + 7919
	noise.frequency = 1.3
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 104729
	var hotspots := PackedVector3Array()
	for _i in 6:
		hotspots.append(Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized())
	var out := PackedFloat32Array()
	out.resize(grid.count)
	for t in grid.count:
		var d: Vector3 = grid.dirs[t]
		var ridge := clampf(1.0 - absf(noise.get_noise_3dv(d)) * 6.0, 0.0, 1.0)
		ridge = pow(ridge, 1.5)
		var hot := 0.0
		for h in hotspots:
			hot = maxf(hot, exp(-(1.0 - d.dot(h)) / 0.002))
		out[t] = maxf(ridge, hot)
	return out
