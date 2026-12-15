extends RefCounted
## Surface temperature: a simple energy-balance climate model.
##
## 1. Sunlight: daily-mean insolation is computed for 18 latitude bands at 24
##    points through the year, from the axial tilt and the (possibly oval) orbit.
## 2. Global temperature: absorbed sunlight sets the no-greenhouse temperature
##      T_eq = (S (1 - A) / 4σ)^¼
##    and a grey greenhouse warms the surface: T = T_eq (1 + ¾τ)^¼, where the
##    infrared optical depth τ comes from CO₂, CH₄, water vapour and
##    pressure-induced absorption. Calibrated so Earth gives ~15 °C, Venus
##    ~500 °C and Mars ~−60 °C.
## 3. Feedbacks: water vapour grows with temperature (and can run away), and
##    ice raises the albedo (and can spread to a snowball). The temperature
##    is found by walking from the previous state to the nearest equilibrium,
##    so the climate has memory: a snowball needs a lot of warming to thaw.
## 4. Latitude and seasons: each band's temperature follows its own sunlight,
##    evened out by heat transport (stronger in thick atmospheres) and with
##    seasons damped by thermal inertia (oceans, thick air).
##
## Not modelled: day/night swings, winds and ocean currents, clouds beyond a
## simple albedo term, continents' positions, the oceans boiling away.

const BANDS := 18          ## 10° latitude bands, centred on -85° ... +85°
const STEPS := 24          ## Points through the year (evenly spaced in time)
const SIGMA := 5.670e-8    ## Stefan–Boltzmann constant
const ICE_ANNUAL_K := 263.0    ## Bands with an annual mean below this are ice-covered (Budyko)
const FREEZE_K := 271.0        ## Seasonal sea ice / snow below this
const LAPSE_K_PER_KM := 6.5    ## Air cools with height

const ALBEDO_OCEAN := 0.06
const ALBEDO_LAND := 0.22
const ALBEDO_ICE := 0.60
const ALBEDO_CLOUD := 0.45
const ALBEDO_THICK := 0.75     ## Very thick atmospheres (Venus) reflect most light
## Share of the planet's albedo that moves to ice's when the continental ice sheets
## are at their fullest (cfg.glacial_ice = 1); the Last Glacial Maximum was ~5 K colder.
const GLACIAL_ALBEDO_SHARE := 0.10


## Latitude (degrees) of band i's centre.
static func band_latitude(i: int) -> float:
	return -85.0 + 10.0 * float(i)


## Sunlight by latitude and time of year, normalised so the global yearly
## mean is 1. Depends only on tilt and orbit shape.
## Returns {"q": PackedFloat32Array (BANDS * STEPS, band-major),
##          "annual": PackedFloat32Array (BANDS), "area": PackedFloat32Array (BANDS)}.
static func insolation_table(cfg) -> Dictionary:
	var tilt := deg_to_rad(cfg.axial_tilt_deg)
	var e: float = clampf(cfg.eccentricity, 0.0, 0.95)
	var q := PackedFloat32Array()
	q.resize(BANDS * STEPS)
	var area := PackedFloat32Array()
	area.resize(BANDS)
	for i in BANDS:
		var lo := deg_to_rad(band_latitude(i) - 5.0)
		var hi := deg_to_rad(band_latitude(i) + 5.0)
		area[i] = (sin(hi) - sin(lo)) * 0.5
	for k in STEPS:
		var orb := orbit_position(cfg, TAU * float(k) / float(STEPS))
		var dist_factor: float = orb["flux_factor"]
		var dec := asin(sin(tilt) * sin(float(orb["longitude"])))
		for i in BANDS:
			var phi := deg_to_rad(band_latitude(i))
			q[i * STEPS + k] = dist_factor * daily_insolation(phi, dec)
	# Normalise to a global yearly mean of 1.
	var mean := 0.0
	for i in BANDS:
		for k in STEPS:
			mean += area[i] * q[i * STEPS + k]
	mean /= float(STEPS)
	var annual := PackedFloat32Array()
	annual.resize(BANDS)
	for i in BANDS:
		var s := 0.0
		for k in STEPS:
			q[i * STEPS + k] /= mean
			s += q[i * STEPS + k]
		annual[i] = s / float(STEPS)
	return {"q": q, "annual": annual, "area": area}


## Daily-mean sunlight at latitude phi with solar declination dec, as a
## fraction of the light falling on a surface facing the star.
static func daily_insolation(phi: float, dec: float) -> float:
	var c := -tan(phi) * tan(dec)
	var h0: float
	if c >= 1.0:
		h0 = 0.0        # Polar night
	elif c <= -1.0:
		h0 = PI         # Midnight sun
	else:
		h0 = acos(c)
	return maxf((h0 * sin(phi) * sin(dec) + cos(phi) * cos(dec) * sin(h0)) / PI, 0.0)


## Where the planet is on its orbit at mean anomaly m (0..TAU, uniform in time).
## Returns {"longitude": the star's position along the planet's sky, measured
## from the northern spring equinox, "flux_factor": (a/r)²}.
static func orbit_position(cfg, m: float) -> Dictionary:
	var e: float = clampf(cfg.eccentricity, 0.0, 0.95)
	var ecc_anom := m
	for _i in 8:  # Kepler's equation, Newton's method
		ecc_anom -= (ecc_anom - e * sin(ecc_anom) - m) / (1.0 - e * cos(ecc_anom))
	var nu := 2.0 * atan2(sqrt(1.0 + e) * sin(ecc_anom * 0.5), sqrt(1.0 - e) * cos(ecc_anom * 0.5))
	var r := 1.0 - e * cos(ecc_anom)  # In units of a
	var perihelion := deg_to_rad(cfg.perihelion_deg)
	return {"longitude": fposmod(nu + perihelion, TAU), "flux_factor": 1.0 / (r * r)}


## Solves the climate. prev_t: the previous global temperature (K) to start
## from, or a negative value for a fresh start (from 15 °C).
static func solve(cfg, table: Dictionary, prev_t: float = -1.0) -> Dictionary:
	var t0 := prev_t if prev_t > 0.0 else 288.0
	var t := _find_equilibrium(cfg, table, t0)
	var st := _state(cfg, table, t)

	# Seasonal temperatures per band.
	var h := heat_transport(cfg)
	var m := seasonal_damping(cfg)
	var q: PackedFloat32Array = table["q"]
	var annual: PackedFloat32Array = table["annual"]
	var season := PackedFloat32Array()
	season.resize(BANDS * STEPS)
	var band_annual: PackedFloat32Array = st["band_annual"]
	for i in BANDS:
		for k in STEPS:
			var eff := h + (1.0 - h) * (m * annual[i] + (1.0 - m) * q[i * STEPS + k])
			season[i * STEPS + k] = t * pow(maxf(eff, 0.0), 0.25)

	st["season"] = season
	st["t_global"] = t
	st["t_no_greenhouse"] = st["t_eq"]
	st["boiling_k"] = cfg.boiling_point_k()
	st["regime"] = _regime(cfg, st)
	return st


## Temperature (K) of band i at time-of-year fraction f (0..1), interpolated.
static func season_temp(state: Dictionary, i: int, f: float) -> float:
	var season: PackedFloat32Array = state["season"]
	var x := fposmod(f, 1.0) * float(STEPS)
	var k0 := int(floorf(x)) % STEPS
	var k1 := (k0 + 1) % STEPS
	var w := x - floorf(x)
	return lerpf(season[i * STEPS + k0], season[i * STEPS + k1], w)


## Temperatures (K) for drawing ice at time-of-year fraction f: one per band.
## Bands with permanent ice (annual mean below ICE_ANNUAL_K) stay frozen in summer.
static func ice_temps(state: Dictionary, f: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(BANDS)
	var band_annual: PackedFloat32Array = state["band_annual"]
	for i in BANDS:
		var v := season_temp(state, i, f)
		if band_annual[i] < ICE_ANNUAL_K:
			v = minf(v, FREEZE_K - 4.0)
		out[i] = v
	return out


## Share (0..1) of horizontal heat transport: 0 = every latitude keeps its own
## sunlight's heat (airless), 1 = the whole planet is one temperature (Venus).
static func heat_transport(cfg) -> float:
	return 1.0 - exp(-maxf(cfg.pressure_atm, 0.0) / 4.0)


## Share (0..1) of the seasonal swing that thermal inertia removes. Oceans and
## thick air store heat through the winter.
static func seasonal_damping(cfg) -> float:
	var w := clampf(cfg.water_percent / 100.0, 0.0, 1.0)
	return 1.0 - (1.0 - (0.35 + 0.5 * w)) * exp(-maxf(cfg.pressure_atm, 0.0) / 10.0)


## Infrared optical depths at global temperature t: {"co2", "ch4", "h2o", "cia", "total"}.
static func optical_depths(cfg, t: float) -> Dictionary:
	var p: float = maxf(cfg.pressure_atm, 0.0)
	var pco2: float = cfg.partial_pressure("co2")
	var ch4_ppm: float = float(cfg.atmosphere_mix()["ch4"]) * 1.0e4
	var pn2o2: float = cfg.partial_pressure("n2") + cfg.partial_pressure("o2")
	# CO₂: saturated bands grow slowly with the amount; pressure broadens them.
	var co2 := 2.07 * pow(maxf(pco2, 0.0), 0.3) * pow(p, 0.65)
	# CH₄: its bands saturate at high amounts.
	var x := sqrt(ch4_ppm / 1.9)
	var ch4 := 0.035 * x / (1.0 + x / 25.0) * sqrt(p)
	# Water vapour: needs water, and rises with temperature (capped at roughly
	# a whole ocean's worth of steam).
	var wet := _wetness(cfg)
	var h2o := 0.0
	if wet > 0.0:
		h2o = minf(0.65 * wet * exp(0.014 * (t - 288.0)) * pow(clampf(p, 0.01, 10.0), 0.3),
				150.0 * wet)
	# Collision-induced absorption in dense N₂/O₂ (Titan's main greenhouse).
	var cia := 0.01 * pn2o2 * pn2o2
	return {"co2": co2, "ch4": ch4, "h2o": h2o, "cia": cia, "total": co2 + ch4 + h2o + cia}


## 0..1: how thick the methane haze is (none below ~1,000 ppm).
static func methane_haze(cfg) -> float:
	var ch4_ppm: float = float(cfg.atmosphere_mix()["ch4"]) * 1.0e4
	var p: float = maxf(cfg.pressure_atm, 0.0)
	return clampf(log(maxf(ch4_ppm / 1000.0, 1.0)) / log(10.0) / 1.5, 0.0, 1.0) \
			* clampf(p / 0.5, 0.0, 1.0)


# --- Internals --------------------------------------------------------------

## 0..1: how much water the planet can put into its air.
static func _wetness(cfg) -> float:
	return clampf(cfg.water_percent / 30.0, 0.0, 1.0)


## Everything that follows from assuming a global temperature t.
static func _state(cfg, table: Dictionary, t: float) -> Dictionary:
	var h := heat_transport(cfg)
	var annual: PackedFloat32Array = table["annual"]
	var area: PackedFloat32Array = table["area"]
	var w := clampf(cfg.water_percent / 100.0, 0.0, 1.0)
	var can_freeze := clampf(cfg.water_percent / 5.0, 0.0, 1.0)  # Ice needs water
	var band_annual := PackedFloat32Array()
	band_annual.resize(BANDS)
	var ice := 0.0
	var surface_albedo := 0.0
	for i in BANDS:
		var tb := t * pow(h + (1.0 - h) * annual[i], 0.25)
		band_annual[i] = tb
		var ice_i := clampf((ICE_ANNUAL_K + 5.0 - tb) / 10.0, 0.0, 1.0) * can_freeze
		ice += area[i] * ice_i
		var bare := w * ALBEDO_OCEAN + (1.0 - w) * ALBEDO_LAND
		surface_albedo += area[i] * lerpf(bare, ALBEDO_ICE, ice_i)

	var tau := optical_depths(cfg, t)
	var p: float = maxf(cfg.pressure_atm, 0.0)
	var clouds := 0.5 * _wetness(cfg) * clampf(p / 0.3, 0.0, 1.0)
	var albedo := lerpf(surface_albedo, ALBEDO_CLOUD, clouds)
	albedo = lerpf(albedo, ALBEDO_THICK, 1.0 - exp(-p / 30.0))
	# Methane above ~0.1% makes an orange organic haze that reflects sunlight
	# (Titan; maybe the early Earth): an anti-greenhouse.
	albedo = lerpf(albedo, ALBEDO_THICK, 0.35 * methane_haze(cfg))
	# Volcanic sulphate and impact dust: tau 0.15 (Pinatubo) cools ~0.5 K,
	# a few tau (a supervolcano) years of deep cold.
	albedo = lerpf(albedo, ALBEDO_THICK, 1.0 - exp(-0.12 * maxf(cfg.aerosol_tau, 0.0)))
	# A steam-thick atmosphere is cloudy and bright too.
	albedo = lerpf(albedo, ALBEDO_THICK, 0.7 * clampf(float(tau["h2o"]) / 50.0, 0.0, 1.0))
	# Continental ice sheets of a glacial period (scripts/glacial.gd): bright, and
	# stand-in for the CO2 and dust changes that came with them.
	albedo = lerpf(albedo, ALBEDO_ICE, GLACIAL_ALBEDO_SHARE * clampf(cfg.glacial_ice, 0.0, 1.0) * can_freeze)

	var t_eq := pow(cfg.mean_flux() * (1.0 - albedo) / (4.0 * SIGMA), 0.25)
	var t_model := t_eq * pow(1.0 + 0.75 * float(tau["total"]), 0.25)
	return {
		"t_model": t_model,
		"t_eq": t_eq,
		"albedo": albedo,
		"ice_fraction": ice,
		"band_annual": band_annual,
		"tau": tau,
	}


## Walks from t0 in the direction the climate drifts until it crosses an
## equilibrium (model temperature = assumed temperature), then bisects.
static func _find_equilibrium(cfg, table: Dictionary, t0: float) -> float:
	var f0 := _gap(cfg, table, t0)
	if absf(f0) < 1.0e-3:
		return t0
	var dir := signf(f0)
	var a := t0
	var step := 0.5
	var b := t0
	var found := false
	for _i in 200:
		b = clampf(a + dir * step, 3.0, 5000.0)
		if b == a:
			return a  # Hit the limit
		if signf(_gap(cfg, table, b)) != dir:
			found = true
			break
		a = b
		step *= 1.3
	if not found:
		return b
	for _i in 40:
		var mid := 0.5 * (a + b)
		if signf(_gap(cfg, table, mid)) == dir:
			a = mid
		else:
			b = mid
	return 0.5 * (a + b)


static func _gap(cfg, table: Dictionary, t: float) -> float:
	return float(_state(cfg, table, t)["t_model"]) - t


static func _regime(cfg, st: Dictionary) -> String:
	var t: float = st["t_global"]
	var ice: float = st["ice_fraction"]
	if cfg.water_percent > 0.0 and t > float(st["boiling_k"]):
		return "Runaway greenhouse: the oceans are boiling"
	if cfg.water_percent <= 0.0:
		return "Dry: no water to freeze or boil"
	if ice > 0.95:
		return "Snowball: frozen from pole to pole"
	if ice > 0.005:
		return "Ice caps"
	return "No permanent ice"
