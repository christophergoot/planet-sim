extends Node3D
## The star: the sunlight (a directional light tinted by the star's colour)
## and a glowing disc in the sky in the same direction.
##
## The disc is drawn far away at its true angular size times SIZE_EXAGGERATION,
## so a big red dwarf seen from a close orbit really does look bigger than the
## Sun seen from Earth.

const DISTANCE := 2500.0          ## Display units; inside the camera's far plane
const SIZE_EXAGGERATION := 4.0
const MIN_DIAMETER_DEG := 0.4     ## Keep a distant star visible
const MAX_DIAMETER_DEG := 30.0
const CORE := 0.2                 ## Disc radius as a share of the glow quad's

const STAR_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec4 star_color : source_color = vec4(1.0);
uniform float core = 0.2;

void vertex() {
	// Billboard: always face the camera.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1],
			INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float disc = 1.0 - smoothstep(core * 0.85, core, d);
	float glow = pow(clamp(1.0 - d, 0.0, 1.0), 4.0) * 0.7;
	// Normalised so the brightest channel is 1: keeps red stars red.
	vec3 c = star_color.rgb / max(max(star_color.r, star_color.g), max(star_color.b, 0.001));
	ALBEDO = c * (disc + glow * (1.0 - disc));
	ALPHA = 1.0;
}
"""

var light := DirectionalLight3D.new()
var _disc := MeshInstance3D.new()
var _quad := QuadMesh.new()
var _mat := ShaderMaterial.new()


func _init() -> void:
	name = "Sun"
	light.name = "Sunlight"
	light.shadow_enabled = true  # Moons cast eclipse shadows
	light.directional_shadow_max_distance = 500.0
	light.light_energy = 1.3
	if OS.has_feature("web"):
		# One shadow map instead of four: the planet is drawn once for it, not four times.
		light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	add_child(light)

	var sh := Shader.new()
	sh.code = STAR_SHADER
	_mat.shader = sh
	_mat.set_shader_parameter("core", CORE)
	_quad.material = _mat
	_disc.mesh = _quad
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_disc)
	set_direction(Vector3(0.94, 0.26, 0.34).normalized())


## color: the star's colour; angular_diameter: its true size in the sky (rad);
## flux_ratio: sunlight relative to Earth's (brightens/dims the light a little).
func configure(color: Color, angular_diameter: float, flux_ratio: float) -> void:
	light.light_color = color
	light.light_energy = 1.3 * clampf(pow(maxf(flux_ratio, 1.0e-6), 0.2), 0.6, 1.5)
	_mat.set_shader_parameter("star_color", color)
	var deg := clampf(rad_to_deg(angular_diameter) * SIZE_EXAGGERATION,
			MIN_DIAMETER_DEG, MAX_DIAMETER_DEG)
	var disc_size := 2.0 * DISTANCE * tan(deg_to_rad(deg) * 0.5)
	var size := disc_size / CORE
	_quad.size = Vector2(size, size)


## In the browser the one shadow map is spread over what lies within `reach` of the camera.
func fit_shadow(reach: float) -> void:
	if light.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL:
		light.directional_shadow_max_distance = reach


## The glowing disc in the sky.
func disc() -> MeshInstance3D:
	return _disc


## dir: unit vector from the planet towards the star.
func set_direction(dir: Vector3) -> void:
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD
	light.transform = Transform3D(Basis.looking_at(-dir, up), Vector3.ZERO)
	_disc.position = dir * DISTANCE
