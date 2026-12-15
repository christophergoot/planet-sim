extends Resource
## Planet + moon configuration, and the physics derived from it.
##
## Everything here is in real SI units. The rendering code compresses
## distances and exaggerates heights so things are visible on screen, but the
## numbers shown to the player (gravity, orbital periods, tide heights) come
## straight from these formulas.

const G := 6.674e-11                ## Gravitational constant (m^3 kg^-1 s^-2)
const PLANET_DENSITY := 5514.0      ## kg/m^3, Earth's mean density (rocky planet)
const MOON_DENSITY := 3344.0        ## kg/m^3, the Moon's mean density
const EARTH_MASS := 5.972e24
const LUNAR_MASS := 7.342e22
const ROCHE_FLUID_COEFF := 2.44     ## Roche limit coefficient for a fluid satellite
const MAX_MOONS := 4

const SOLAR_MASS := 1.989e30        ## kg
const SOLAR_LUMINOSITY := 3.828e26  ## W
const SOLAR_RADIUS := 6.957e8       ## m
const SUN_TEMPERATURE := 5772.0     ## K, the Sun's surface temperature
const SUN_LIFETIME_YR := 1.0e10     ## The Sun's main-sequence lifespan
const SUN_AGE_FRACTION := 0.457     ## The Sun is 4.57 billion years into it
const AU := 1.496e11                ## m, Earth's mean distance from the Sun
const EARTH_FLUX := 1361.0          ## W/m^2, sunlight at Earth (solar constant)
const YEAR_S := 365.25 * 86400.0
## Longitude of the perihelion measured from the northern spring equinox.
## Earth's is ~283°: closest to the Sun in early January.
const PERIHELION_LONGITUDE_DEG := 283.0

# --- Star -------------------------------------------------------------------
## A main-sequence star: its mass sets its brightness, size, colour and lifespan.
@export var star_mass_solar: float = 1.0
## How far through its main-sequence life the star is (0 = newborn, 1 = end).
@export var star_age_fraction: float = SUN_AGE_FRACTION
@export var orbit_au: float = 1.0             ## The planet's mean orbit radius
@export var eccentricity: float = 0.0167      ## 0 = circle

# --- Atmosphere -----------------------------------------------------------
## Nitrogen (plus a little argon) makes up whatever the other gases leave.
@export var pressure_atm: float = 1.0         ## Surface pressure
@export var co2_percent: float = 0.042
@export var o2_percent: float = 0.0     ## Always starts at 0: only life makes oxygen (no UI control)
@export var ch4_ppm: float = 1.9

# --- Planet ---------------------------------------------------------------
@export var diameter_km: float = 12742.0
@export var rotation_rpm: float = 1.0 / 1436.0
@export var water_percent: float = 71.0
@export var terrain_height_km: float = 20.0   ## Deepest trench to highest peak
@export var grouping: float = 35.0            ## 0 = one supercontinent, 100 = archipelago
@export var terrain_seed: int = 1337
@export var axial_tilt_deg: float = 23.44     ## Seasons come from this

# --- Moons ----------------------------------------------------------------
## Each entry: {"diameter_km": float, "distance_radii": float, "inclination_deg": float}
## distance_radii is the orbit radius measured in planet radii.
@export var moons: Array[Dictionary] = []

# --- Presentation (display only; locked in with the planet) ---------------
@export var vertical_exaggeration: float = 25.0 ## Terrain height multiplier for display
@export var tide_exaggeration: float = 10000.0  ## Extra multiplier on tides for display


func _init() -> void:
	reset_earth_like()


func reset_earth_like() -> void:
	diameter_km = 12742.0
	rotation_rpm = 1.0 / 1436.0
	water_percent = 71.0
	terrain_height_km = 20.0
	grouping = 35.0
	terrain_seed = 1337
	axial_tilt_deg = 23.44
	star_mass_solar = 1.0
	star_age_fraction = SUN_AGE_FRACTION
	orbit_au = 1.0
	eccentricity = 0.0167
	pressure_atm = 1.0
	co2_percent = 0.042
	o2_percent = 0.0
	ch4_ppm = 1.9
	vertical_exaggeration = 25.0
	tide_exaggeration = 10000.0
	moons.clear()
	moons.append(default_moon(0))


## Sunlight-blocking haze (optical depth) from volcanoes and impacts. Runtime
## state set by the life simulation; not a setting and not copied by clone().
var aerosol_tau := 0.0

## Ice-age state, set by scripts/glacial.gd while the planet runs (runtime, not a
## setting). glacial_ice: continental ice-sheet volume, 0 (none) .. 1 (full glacial
## maximum). perihelion_deg: where the orbit's closest point lies; it precesses.
var glacial_ice := 0.0
var perihelion_deg := PERIHELION_LONGITUDE_DEG


## Independent copy (moons included), used to remember the planet as it was locked in.
func clone() -> Resource:
	var c: Resource = get_script().new()
	c.diameter_km = diameter_km
	c.rotation_rpm = rotation_rpm
	c.water_percent = water_percent
	c.terrain_height_km = terrain_height_km
	c.grouping = grouping
	c.terrain_seed = terrain_seed
	c.axial_tilt_deg = axial_tilt_deg
	c.star_mass_solar = star_mass_solar
	c.star_age_fraction = star_age_fraction
	c.orbit_au = orbit_au
	c.eccentricity = eccentricity
	c.pressure_atm = pressure_atm
	c.co2_percent = co2_percent
	c.o2_percent = o2_percent
	c.ch4_ppm = ch4_ppm
	c.vertical_exaggeration = vertical_exaggeration
	c.tide_exaggeration = tide_exaggeration
	c.moons.clear()
	for m in moons:
		c.moons.append(m.duplicate())
	return c


## A random planet that stays familiar: every physical setting is drawn
## uniformly within ±50% of Earth's value, with 0–3 moons each within ±50% of
## the Moon, around a star within ±50% of the Sun. The orbit is the one
## exception: it gets sunlight within about ±30% of Earth's (distance ±15% of the
## Earth-like distance for that star), since ±50% would often boil or freeze the
## planet. Display settings are left at their defaults.
func randomize_earthlike() -> void:
	reset_earth_like()
	diameter_km = _vary(12742.0)
	rotation_rpm = _vary(1.0 / 1436.0)
	water_percent = minf(roundf(_vary(71.0)), 100.0)
	terrain_height_km = snappedf(_vary(20.0), 0.5)
	grouping = roundf(_vary(35.0))
	terrain_seed = randi() % 100000
	axial_tilt_deg = snappedf(_vary(23.44), 0.5)
	star_mass_solar = snappedf(_vary(1.0), 0.01)
	star_age_fraction = snappedf(_vary(SUN_AGE_FRACTION), 0.01)
	orbit_au = snappedf(earthlike_orbit_au() * randf_range(0.93, 1.07), 0.001)
	eccentricity = snappedf(_vary(0.0167), 0.001)
	pressure_atm = snappedf(_vary(1.0), 0.01)
	co2_percent = snappedf(_vary(0.042), 0.001)
	o2_percent = 0.0  # anoxic start: only life makes oxygen
	ch4_ppm = snappedf(_vary(1.9), 0.1)
	moons.clear()
	for i in randi_range(0, MAX_MOONS - 1):
		moons.append({
			"diameter_km": snappedf(_vary(3474.0), 10.0),
			"distance_radii": snappedf(_vary(60.3), 0.1),
			"inclination_deg": snappedf(_vary(5.1), 0.5),
		})


## Uniform random value within ±50% of v.
static func _vary(v: float) -> float:
	return v * randf_range(0.5, 1.5)


static func default_moon(index: int) -> Dictionary:
	var diameters := [3474.0, 1500.0, 900.0, 400.0]
	var distances := [60.3, 20.0, 35.0, 9.0]
	var inclinations := [5.1, 2.0, 8.0, 1.0]
	var i := clampi(index, 0, MAX_MOONS - 1)
	return {
		"diameter_km": diameters[i],
		"distance_radii": distances[i],
		"inclination_deg": inclinations[i],
	}


# --- Planet physics ---------------------------------------------------------

func radius_m() -> float:
	return diameter_km * 500.0


func mass_kg() -> float:
	return PLANET_DENSITY * 4.0 / 3.0 * PI * pow(radius_m(), 3.0)


func gm() -> float:
	return G * mass_kg()


## Surface gravity in m/s^2.
func surface_gravity() -> float:
	return gm() / pow(radius_m(), 2.0)


## Escape velocity in m/s.
func escape_velocity() -> float:
	return sqrt(2.0 * gm() / radius_m())


## Spin rate in rad/s.
func omega() -> float:
	return rotation_rpm * TAU / 60.0


func day_length_s() -> float:
	var w := omega()
	return INF if w <= 0.0 else TAU / w


## Spin rate at which the equator's centrifugal force equals gravity.
func breakup_omega() -> float:
	return sqrt(gm() / pow(radius_m(), 3.0))


## Radius (in planet radii) of the orbit whose period equals one planet day.
## Moons inside it are slowly dragged inward by tides; moons outside drift away.
func sync_orbit_radii() -> float:
	var w := omega()
	if w <= 0.0:
		return INF
	return pow(gm() / (w * w), 1.0 / 3.0) / radius_m()


# --- Moon physics ----------------------------------------------------------

static func moon_mass_kg(diameter: float) -> float:
	return MOON_DENSITY * 4.0 / 3.0 * PI * pow(diameter * 500.0, 3.0)


## Orbital period from Kepler's third law (two-body).
func moon_period_s(diameter: float, distance_radii: float) -> float:
	var a := distance_radii * radius_m()
	return TAU * sqrt(pow(a, 3.0) / (G * (mass_kg() + moon_mass_kg(diameter))))


## Amplitude (metres) of the equilibrium tide raised by one moon.
## Ocean height at angle theta from the sub-moon point is
##   h = A * (3 cos^2(theta) - 1) / 2,   A = (m/M) * R^4 / d^3
func tide_amplitude_m(diameter: float, distance_radii: float) -> float:
	var ratio := moon_mass_kg(diameter) / mass_kg()
	return ratio * radius_m() / pow(distance_radii, 3.0)


## Fluid-body Roche limit in planet radii: closer than this, tides tear a moon apart.
static func roche_limit_radii() -> float:
	return ROCHE_FLUID_COEFF * pow(PLANET_DENSITY / MOON_DENSITY, 1.0 / 3.0)


# --- Star physics ------------------------------------------------------------
# Standard main-sequence relations, normalised to the Sun.

## Brightness (in Suns) of a star of mass m halfway through its life, like the
## Sun today. Piecewise mass-luminosity relation.
static func reference_luminosity(m: float) -> float:
	if m < 0.43:
		return 0.23 * pow(m, 2.3)
	if m < 2.0:
		return pow(m, 4.0)
	return 1.4 * pow(m, 3.5)


## Brightness in Suns at the star's current age. Stars brighten as they burn
## hydrogen: the young Sun gave ~70% of today's light (Gough 1981), and it will
## give about twice as much at the end of its main-sequence life.
func star_luminosity_solar() -> float:
	var f := clampf(star_age_fraction, 0.0, 1.0)
	return reference_luminosity(star_mass_solar) / (1.0 + 0.4 * (1.0 - f / SUN_AGE_FRACTION))


func star_luminosity_w() -> float:
	return star_luminosity_solar() * SOLAR_LUMINOSITY


## Radius in solar radii (main-sequence mass-radius relation).
func star_radius_solar() -> float:
	var m := star_mass_solar
	return pow(m, 0.8) if m < 1.0 else pow(m, 0.57)


## Surface temperature (K), from L = 4πR²σT⁴. This sets the star's colour.
func star_temperature_k() -> float:
	var r := star_radius_solar()
	return SUN_TEMPERATURE * pow(star_luminosity_solar() / (r * r), 0.25)


## Main-sequence lifespan in seconds: fuel (mass) divided by burn rate.
func star_lifetime_s() -> float:
	return SUN_LIFETIME_YR * YEAR_S * star_mass_solar / reference_luminosity(star_mass_solar)


func star_age_s() -> float:
	return star_age_fraction * star_lifetime_s()


## Spectral class letter and a plain description, from surface temperature.
func star_class() -> Array:
	var t := star_temperature_k()
	if t >= 30000.0:
		return ["O", "blue"]
	if t >= 10000.0:
		return ["B", "blue-white"]
	if t >= 7500.0:
		return ["A", "white"]
	if t >= 6000.0:
		return ["F", "yellow-white"]
	if t >= 5200.0:
		return ["G", "yellow dwarf"]
	if t >= 3700.0:
		return ["K", "orange dwarf"]
	return ["M", "red dwarf"]


## Approximate colour of a black body at temperature t (K), as seen by eye.
static func blackbody_color(t: float) -> Color:
	var k := clampf(t, 1000.0, 40000.0) / 100.0
	var r: float
	var g: float
	var b: float
	if k <= 66.0:
		r = 255.0
		g = 99.4708025861 * log(k) - 161.1195681661
	else:
		r = 329.698727446 * pow(k - 60.0, -0.1332047592)
		g = 288.1221695283 * pow(k - 60.0, -0.0755148492)
	if k >= 66.0:
		b = 255.0
	elif k <= 19.0:
		b = 0.0
	else:
		b = 138.5177312231 * log(k - 10.0) - 305.0447927307
	return Color(clampf(r, 0.0, 255.0) / 255.0, clampf(g, 0.0, 255.0) / 255.0,
			clampf(b, 0.0, 255.0) / 255.0)


func star_color() -> Color:
	return blackbody_color(star_temperature_k())


# --- Planet orbit -------------------------------------------------------------

## Length of the planet's year (Kepler's third law around the star).
func year_s() -> float:
	var a := orbit_au * AU
	return TAU * sqrt(pow(a, 3.0) / (G * (star_mass_solar * SOLAR_MASS + mass_kg())))


## Sunlight at the planet's mean distance (W/m²).
func flux_at_mean_distance() -> float:
	var a := orbit_au * AU
	return star_luminosity_w() / (4.0 * PI * a * a)


## Sunlight averaged over a whole (possibly oval) orbit: L / (4π a² √(1−e²)).
func mean_flux() -> float:
	return flux_at_mean_distance() / sqrt(1.0 - eccentricity * eccentricity)


## Orbit radius at which the planet gets the same sunlight as Earth.
func earthlike_orbit_au() -> float:
	return sqrt(star_luminosity_solar())


## Conservative habitable zone (Kopparapu et al. 2013), in AU: inner edge where
## a wet planet would lose its oceans, outer edge where CO₂ can't keep it warm.
func habitable_zone_au() -> Vector2:
	var l := star_luminosity_solar()
	return Vector2(sqrt(l / 1.107), sqrt(l / 0.356))


## Angular diameter of the star as seen from the planet (radians).
func star_angular_diameter() -> float:
	return 2.0 * star_radius_solar() * SOLAR_RADIUS / (orbit_au * AU)


# --- Atmosphere ---------------------------------------------------------------

## Gas shares in percent, normalised to 100: {"n2", "o2", "co2", "ch4"}.
## Nitrogen takes whatever the others leave.
func atmosphere_mix() -> Dictionary:
	var co2 := maxf(co2_percent, 0.0)
	var o2 := maxf(o2_percent, 0.0)
	var ch4 := maxf(ch4_ppm, 0.0) / 1.0e4
	var others := co2 + o2 + ch4
	var k := 1.0 if others <= 100.0 else 100.0 / others
	return {"n2": maxf(100.0 - others, 0.0), "o2": o2 * k, "co2": co2 * k, "ch4": ch4 * k}


## Partial pressure (atm) of one gas from atmosphere_mix().
func partial_pressure(gas: String) -> float:
	return pressure_atm * float(atmosphere_mix()[gas]) / 100.0


## Boiling point of water (K) at the surface pressure (Clausius–Clapeyron).
func boiling_point_k() -> float:
	var p := maxf(pressure_atm, 1.0e-6)
	return 1.0 / (1.0 / 373.15 - 8.314 * log(p) / 40660.0)
