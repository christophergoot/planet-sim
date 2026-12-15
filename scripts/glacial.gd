extends RefCounted
## Ice ages: slow orbital cycles that grow and melt continental ice sheets.
##
## 1. Orbital cycles (Milankovitch). The axial tilt wobbles with a 41,000-year
##    period, the orbit's eccentricity beats with 95,000, 124,000 and 400,000
##    years, and the closest point of the orbit (perihelion) circles the orbit
##    every 21,000 years (precession). At lock-in the orbit is exactly the one
##    the planet was given. A planet with no moon to steady it wobbles much more.
## 2. Ice sheets. Ice volume `ice` (0 none .. 1 the fullest glacial maximum)
##    grows when summers at 65° N are weak and the planet is cool, and melts when
##    they are strong or the planet is warm. It grows slowly (30,000 years) and
##    melts fast (8,000 years), which gives the sawtooth of real glacial cycles.
##    Ice cools the planet further (albedo, in Climate), so the cycles are
##    amplified, and a planet that is cold enough stays glaciated, while a warm
##    one never grows ice sheets at all.
## 3. Sea level falls by up to 120 m while the water is locked up in ice.
##
## `mean_ice` is a 0.5 Myr average: while it is high the planet is in an "ice
## age" in the long sense (an icehouse era, like the last 2.6 million years on
## Earth), and between glacial periods it is in an interglacial.
##
## Not modelled: where the land is (ice sheets need high-latitude land; here
## they are assumed to find it), the real timing of Earth's ice ages (the
## cycles start from the planet's own orbit, not from a calendar), and the CO2
## that ice ages pump in and out of the sea.

const Climate = preload("res://scripts/climate.gd")

const OBLIQUITY_PERIOD := 41000.0
const PRECESSION_PERIOD := 21000.0
const ECC_PERIODS := [95000.0, 124000.0, 400000.0]
const ECC_WEIGHTS := [0.45, 0.30, 0.25]
const ECC_SWING := 1.2          ## Eccentricity swings by e^(±1.2): 0.0167 -> ~0.005 .. 0.055
const TILT_SWING_MOON := 1.2    ## ° either way with a big moon (Earth: 22.1–24.5°)
const TILT_SWING_NO_MOON := 4.0 ## ° either way with none to steady the spin (Mars swings far more)

const FORCING_LAT_DEG := 65.0   ## Northern summer sunlight at this latitude drives the ice
const FORCING_GAIN := 14.0       ## Ice growth pushed by each unit of relative insolation change
const T_REF := 287.5            ## K, the (ice-free) temperature at which ice sheets neither grow nor melt on average
const T_SCALE := 12.0            ## K of cooling that adds 1.0 to the ice the climate can support
const ICE_COOLING_K := 5.5      ## K that the fullest ice sheets cool the planet (matches Climate)
const V_BASE := 0.17            ## Ice supported at T_REF and average summer sunlight
const TAU_GROW := 15000.0       ## yr
const TAU_MELT := 5000.0        ## yr
const TAU_MEAN := 500000.0      ## yr, averaging time of mean_ice
const SEA_LEVEL_DROP_M := 120.0 ## Sea level at the fullest glacial maximum (Last Glacial Maximum: ~120 m)

const GLACIAL_ON := 0.45        ## ice above this: a glacial period (with hysteresis)
const GLACIAL_OFF := 0.30
const ERA_ON := 0.15            ## mean_ice above this: an ice age era
const ERA_OFF := 0.08

const MIN_STEP := 1000.0        ## yr, finest integration step
const MAX_STEPS := 400          ## per call, so a 20 Myr jump stays cheap
const DETAIL_SPAN := 1500.0     ## yr: only calls shorter than this (a slow clock) log single glacial periods
const DETAIL_BUDGET := 12       ## ...and only this many such lines, then summaries take over
const SUMMARY_GAP := 2.0e6      ## yr (at least) between summaries of cycles not logged one by one

# Orbit as the planet was given it.
var base_tilt_deg := 23.44
var base_ecc := 0.0167
var base_peri_deg := 283.0
var tilt_swing_deg := TILT_SWING_MOON
var _i_ref := 0.3
var _i_scale := 0.3

# State.
var year := 0.0                 ## Years since lock-in that the ice has been brought up to
var ice := 0.0                  ## 0..1
var mean_ice := 0.0
var glacial := false            ## in a glacial period now
var icehouse := false           ## in an ice age era now
var cycles := 0                 ## glacial periods since lock-in
var last_onsets := 0            ## glacial periods that began in the last advance() call
var tilt_deg := 23.44           ## current orbit
var ecc := 0.0167
var peri_deg := 283.0

var _unreported := 0
var _detail_left := DETAIL_BUDGET
var _peak_ice := 0.0
var _last_summary := 0.0


## cfg: the locked-in PlanetConfig, before any ice-age changes.
func _init(cfg) -> void:
	base_tilt_deg = cfg.axial_tilt_deg
	base_ecc = cfg.eccentricity
	base_peri_deg = cfg.perihelion_deg
	tilt_swing_deg = TILT_SWING_MOON if cfg.moons.size() > 0 else TILT_SWING_NO_MOON
	# Neutral summer sunlight: the planet's own tilt and orbit shape, averaged over a
	# whole precession cycle (so a start near perihelion or aphelion doesn't tilt the cycles).
	var sum := 0.0
	for k in 36:
		sum += summer_insolation(base_tilt_deg, base_ecc, 10.0 * float(k))
	_i_ref = sum / 36.0
	_i_scale = maxf(_i_ref, 0.05)
	tilt_deg = base_tilt_deg
	ecc = base_ecc
	peri_deg = base_peri_deg


## Starts the ice in balance with the planet's present, ice-free temperature.
func start(temp_k: float, cfg) -> void:
	var can := _can_freeze(cfg)
	var v := 0.0
	for _i in 40:
		v = clampf(V_BASE + (T_REF - (temp_k - ICE_COOLING_K * v)) / T_SCALE, 0.0, 1.0) * can
	ice = v
	mean_ice = v
	glacial = v > GLACIAL_ON
	icehouse = v > ERA_ON
	_peak_ice = v


## The orbit `years` after lock-in: {"tilt": °, "ecc": , "peri": ° (perihelion longitude)}.
func orbit_at(years: float) -> Dictionary:
	var ph := TAU * years
	var tilt := clampf(base_tilt_deg + tilt_swing_deg * sin(ph / OBLIQUITY_PERIOD), 0.0, 90.0)
	var mix := 0.0
	for i in ECC_PERIODS.size():
		mix += float(ECC_WEIGHTS[i]) * sin(ph / float(ECC_PERIODS[i]))
	var e := clampf(base_ecc * exp(ECC_SWING * mix), 0.0, 0.9)
	var peri := fposmod(base_peri_deg + 360.0 * years / PRECESSION_PERIOD, 360.0)
	return {"tilt": tilt, "ecc": e, "peri": peri}


## Daily-mean sunlight (fraction of the flux facing the star, relative to the
## planet's yearly mean) at 65° N on the northern summer solstice.
static func summer_insolation(tilt_deg_: float, ecc_: float, peri_deg_: float) -> float:
	var nu := fposmod(PI * 0.5 - deg_to_rad(peri_deg_), TAU)   # solstice: sun at longitude 90°
	var e := clampf(ecc_, 0.0, 0.95)
	var a_over_r := (1.0 + e * cos(nu)) / (1.0 - e * e)
	return a_over_r * a_over_r * sqrt(1.0 - e * e) \
			* Climate.daily_insolation(deg_to_rad(FORCING_LAT_DEG), deg_to_rad(tilt_deg_))


## Relative change of 65° N summer sunlight from the neutral value: + melts, − grows ice.
func forcing(tilt_deg_: float, ecc_: float, peri_deg_: float) -> float:
	return (summer_insolation(tilt_deg_, ecc_, peri_deg_) - _i_ref) / _i_scale


## Brings the ice up to `to_year` (years since lock-in) and returns plain
## sentences for the event log. temp_k: the global temperature of the climate
## as last solved with cfg.glacial_ice as it is now.
func advance(to_year: float, temp_k: float, cfg) -> PackedStringArray:
	var events := PackedStringArray()
	last_onsets = 0
	var span := to_year - year
	if span <= 0.0:
		return events
	var can := _can_freeze(cfg)
	var t_free := temp_k + ICE_COOLING_K * clampf(cfg.glacial_ice, 0.0, 1.0)
	var n := clampi(ceili(span / MIN_STEP), 1, MAX_STEPS)
	var dt := span / float(n)
	var detailed := span <= DETAIL_SPAN and _detail_left > 0
	for k in n:
		var o := orbit_at(year + (float(k) + 0.5) * dt)
		var f := forcing(o["tilt"], o["ecc"], o["peri"])
		var t_eff := t_free - ICE_COOLING_K * ice
		var v_eq := clampf(V_BASE + (T_REF - t_eff) / T_SCALE - FORCING_GAIN * f, 0.0, 1.0) * can
		var tau := TAU_GROW if v_eq > ice else TAU_MELT
		ice += (v_eq - ice) * (1.0 - exp(-dt / tau))
		mean_ice += (ice - mean_ice) * (1.0 - exp(-dt / TAU_MEAN))
		_peak_ice = maxf(_peak_ice, ice)
		if not glacial and ice > GLACIAL_ON:
			glacial = true
			cycles += 1
			last_onsets += 1
			if detailed:
				_detail_left -= 1
				events.append("A glacial period begins: ice sheets spread over the high latitudes and the sea starts to fall.")
			else:
				_unreported += 1
		elif glacial and ice < GLACIAL_OFF:
			glacial = false
			if detailed:
				_detail_left -= 1
				events.append("The glacial period ends: the ice sheets retreat and the sea rises again.")
		if not icehouse and mean_ice > ERA_ON:
			icehouse = true
			events.append("An ice age begins: the orbit's slow cycles now bring ice sheets back again and again.")
		elif icehouse and mean_ice < ERA_OFF:
			icehouse = false
			events.append("The ice age ends: the planet is too warm for ice sheets to return.")
	year = to_year
	var now := orbit_at(to_year)
	tilt_deg = now["tilt"]
	ecc = now["ecc"]
	peri_deg = now["peri"]
	if _unreported > 0 and not detailed and to_year - _last_summary >= maxf(SUMMARY_GAP, 20.0 * span):
		events.append("Ice age cycles continue: %s in %.0f million years, the sea falling by up to %.0f m." % [
				"one glacial period" if _unreported == 1 else "about %d glacial periods" % _unreported,
				(to_year - _last_summary) / 1.0e6, SEA_LEVEL_DROP_M * _peak_ice])
		_unreported = 0
		_peak_ice = ice
		_last_summary = to_year
	return events


## Puts the current orbit and ice onto a PlanetConfig for the climate to use.
func apply(cfg) -> void:
	cfg.axial_tilt_deg = tilt_deg
	cfg.eccentricity = ecc
	cfg.perihelion_deg = peri_deg
	cfg.glacial_ice = ice


## Sea level relative to the ice-free sea (m, 0 or negative).
func sea_level_m() -> float:
	return -SEA_LEVEL_DROP_M * ice


## One line for the readout, or "" when the planet has no ice age to speak of.
func status_text() -> String:
	if not icehouse and not glacial and ice < 0.02:
		return ""
	var phase := "Glacial period" if glacial else "Interglacial"
	if not icehouse:
		phase = "Glacial period (not recurring)" if glacial else "Ice sheets shrinking"
	return "Ice age: %s, ice sheets %d%% of their fullest, sea level %.0f m" % [
			phase, roundi(ice * 100.0), sea_level_m()]


## 0..1: how much water can freeze into ice sheets at all.
static func _can_freeze(cfg) -> float:
	if cfg.pressure_atm < 0.00604:
		return 0.0
	return clampf(cfg.water_percent / 5.0, 0.0, 1.0)
