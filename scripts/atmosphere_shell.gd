extends MeshInstance3D
## A glowing shell just above the mountains that shows the atmosphere.
##
## Thin air shows as a coloured rim on the day side (blue for nitrogen and
## oxygen, which scatter blue light; tan for CO₂; orange for methane haze).
## Very thick or steamy atmospheres become an opaque haze that hides the
## surface, like Venus or Titan.

const Climate = preload("res://scripts/climate.gd")

const SHELL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;
uniform vec3 sun_dir = vec3(1.0, 0.0, 0.0);
uniform vec4 tint : source_color = vec4(0.3, 0.55, 1.0, 1.0);
uniform float density = 0.6;  // Glow strength
uniform float haze = 0.0;     // 0 = clear, 1 = opaque
uniform float inner = 0.95;   // Planet radius / shell radius

void fragment() {
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float sun = dot(n, normalize(sun_dir));
	float day = smoothstep(-0.3, 0.3, sun);
	// x: how far from the centre of the disc this point is (1 = outer edge).
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float x = sqrt(1.0 - ndv * ndv);
	float glow;
	float cover;
	if (x > inner) {
		// Beyond the planet's edge: a halo thinning out to nothing.
		glow = (1.0 - x * x) / (1.0 - inner * inner);
		cover = glow;
	} else {
		// In front of the planet: thin air only shows toward the edge.
		glow = pow(x / inner, 6.0);
		cover = 1.0;
	}
	float lit = clamp(sun * 0.9 + 0.1, 0.03, 1.0);
	ALBEDO = tint.rgb * mix(lit, 1.0, glow * day) * 1.3;
	ALPHA = clamp(glow * density * day + haze * cover, 0.0, 1.0);
}
"""

const RAYLEIGH := Color(0.30, 0.55, 1.0)
const CO2_TINT := Color(0.95, 0.82, 0.60)
const METHANE_HAZE := Color(0.88, 0.55, 0.22)
const STEAM := Color(0.95, 0.96, 1.0)

var _sphere := SphereMesh.new()
var _mat := ShaderMaterial.new()


func _init() -> void:
	name = "Atmosphere"
	_sphere.radial_segments = 96
	_sphere.rings = 48
	mesh = _sphere
	var sh := Shader.new()
	sh.code = SHELL_SHADER
	_mat.shader = sh
	# The ocean, the clouds and this shell are transparent and share a centre, so
	# force the shell to draw last (over the ocean at 0 and the clouds at 1).
	_mat.render_priority = 2
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## planet_r: the planet's radius; r: the shell's (above the highest peaks).
func set_radius(planet_r: float, r: float) -> void:
	_sphere.radius = r
	_sphere.height = 2.0 * r
	_mat.set_shader_parameter("inner", planet_r / r)


## cfg: PlanetConfig; tau: optical depths from Climate.optical_depths().
func configure(cfg, tau: Dictionary) -> void:
	var p: float = cfg.pressure_atm
	var mix: Dictionary = cfg.atmosphere_mix()

	var col := RAYLEIGH.lerp(CO2_TINT, clampf(float(mix["co2"]) / 100.0, 0.0, 1.0))
	var methane: float = Climate.methane_haze(cfg)
	col = col.lerp(METHANE_HAZE, methane)
	var steam := clampf(float(tau["h2o"]) / 20.0, 0.0, 1.0)
	col = col.lerp(STEAM, steam)

	var log_p := log(maxf(p, 1.0e-6)) / log(10.0)
	var density := clampf(0.6 + 0.3 * log_p, 0.0, 1.2)
	if p > 0.003:
		density = maxf(density, 0.08)
	# Optically thick air (τ ≳ 5) starts to hide the ground; methane makes smog.
	var log_tau := log(maxf(float(tau["total"]), 1.0e-6)) / log(10.0)
	var haze := clampf((log_tau - 0.7) / 1.4, 0.0, 0.92)
	haze = clampf(haze + methane * 0.6, 0.0, 0.95)

	visible = p > 0.002
	_mat.set_shader_parameter("tint", col)
	_mat.set_shader_parameter("density", density)
	_mat.set_shader_parameter("haze", haze)


func set_sun_direction(dir: Vector3) -> void:
	_mat.set_shader_parameter("sun_dir", dir)
