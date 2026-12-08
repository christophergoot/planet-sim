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

# --- Planet ---------------------------------------------------------------
@export var diameter_km: float = 12742.0
@export var rotation_rpm: float = 1.0 / 1436.0
@export var water_percent: float = 71.0
@export var terrain_height_km: float = 20.0   ## Deepest trench to highest peak
@export var grouping: float = 35.0            ## 0 = one supercontinent, 100 = archipelago
@export var terrain_seed: int = 1337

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
	vertical_exaggeration = 25.0
	tide_exaggeration = 10000.0
	moons.clear()
	moons.append(default_moon(0))


## Independent copy (moons included), used to remember the planet as it was locked in.
func clone() -> Resource:
	var c: Resource = get_script().new()
	c.diameter_km = diameter_km
	c.rotation_rpm = rotation_rpm
	c.water_percent = water_percent
	c.terrain_height_km = terrain_height_km
	c.grouping = grouping
	c.terrain_seed = terrain_seed
	c.vertical_exaggeration = vertical_exaggeration
	c.tide_exaggeration = tide_exaggeration
	c.moons.clear()
	for m in moons:
		c.moons.append(m.duplicate())
	return c


## A random planet that stays familiar: every physical setting is drawn
## uniformly within ±50% of Earth's value, with 0–3 moons each within ±50% of
## the Moon. Display settings are left at their defaults.
func randomize_earthlike() -> void:
	reset_earth_like()
	diameter_km = _vary(12742.0)
	rotation_rpm = _vary(1.0 / 1436.0)
	water_percent = minf(roundf(_vary(71.0)), 100.0)
	terrain_height_km = snappedf(_vary(20.0), 0.5)
	grouping = roundf(_vary(35.0))
	terrain_seed = randi() % 100000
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
