extends Node3D
## One moon: a circular Kepler orbit with a period from real gravity, drawn at a
## compressed distance so it stays on screen. Tidally locked (one face to the planet).

const PlanetGenerator = preload("res://scripts/planet_generator.gd")

var index := 0
var angle := 0.0           ## Orbital phase (radians)
var period_s := 1.0        ## Real orbital period (seconds)
var tide_amp_m := 0.0      ## Real tide amplitude this moon raises (metres)
var vis_distance := 5.0    ## Orbit radius on screen (display units)
var inclination := 0.0     ## Orbit tilt (radians)

var _mesh_inst := MeshInstance3D.new()
var _mesh_radius := -1.0


func _init() -> void:
	add_child(_mesh_inst)
	_mesh_inst.material_override = PlanetGenerator.vertex_color_material(1.0)


func setup_index(i: int) -> void:
	index = i
	angle = float(i) * 2.4  # Spread moons out so they don't start lined up.
	name = "Moon%d" % (i + 1)


## data: one entry of PlanetConfig.moons; cfg: the PlanetConfig.
func configure(data: Dictionary, cfg, planet_vis_radius: float, km_per_unit: float) -> void:
	var diameter := float(data.get("diameter_km", 1000.0))
	var distance_r := float(data.get("distance_radii", 10.0))
	period_s = cfg.moon_period_s(diameter, distance_r)
	tide_amp_m = cfg.tide_amplitude_m(diameter, distance_r)
	inclination = deg_to_rad(float(data.get("inclination_deg", 0.0)))

	# Size is true to scale (with a minimum so tiny moons stay visible).
	var vis_r := maxf(diameter * 0.5 / km_per_unit, planet_vis_radius * 0.015)
	vis_distance = maxf(planet_vis_radius * compress_distance(distance_r),
			planet_vis_radius * 1.15 + vis_r)

	if not is_equal_approx(vis_r, _mesh_radius):
		_mesh_radius = vis_r
		_mesh_inst.mesh = PlanetGenerator.build_rock(vis_r, 4242 + index * 7919)
	_place()


## Maps real orbit radius (in planet radii) to on-screen radius (in planet radii).
## 2 R -> 2 R, 10 R -> ~5.2 R, 60 R -> ~15 R, 100 R -> ~20 R.
static func compress_distance(distance_radii: float) -> float:
	return 1.0 + pow(maxf(distance_radii - 1.0, 0.0), 0.65)


## Moves the moon along its orbit. The step is capped at max_angle radians so
## very fast time speeds don't turn the orbit into a random flicker; returns
## true when the cap kicked in (motion on screen is slower than real).
func advance(dt_sim: float, max_angle: float = INF) -> bool:
	var capped := false
	if period_s > 0.0:
		var step := TAU * dt_sim / period_s
		if step > max_angle:
			step = max_angle
			capped = true
		angle = fposmod(angle + step, TAU)
	_place()
	return capped


func _place() -> void:
	# Prograde orbit: same direction as the planet's spin (+Y rotation).
	var p := Vector3(cos(angle), 0.0, -sin(angle)) * vis_distance
	position = p.rotated(Vector3.RIGHT, inclination)
	rotation = Vector3(0.0, angle, 0.0)
