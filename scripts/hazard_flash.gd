extends MeshInstance3D
## A short-lived glowing ball where something just happened (an impact, an
## eruption, a great earthquake, a hurricane, a wildfire). It grows and fades over a couple of real
## seconds, so events are easy to find even at high clock speeds.

const COLORS := {
	"impact": Color(1.0, 0.82, 0.45),
	"volcano": Color(1.0, 0.32, 0.08),
	"quake": Color(0.45, 0.85, 1.0),
	"wildfire": Color(1.0, 0.5, 0.1),
	"storm": Color(0.75, 0.9, 1.0),
	"flood": Color(0.2, 0.45, 1.0),
	"drought": Color(0.85, 0.65, 0.25),
	"blizzard": Color(0.9, 0.95, 1.0),
	"landslide": Color(0.7, 0.5, 0.3),
}

var _age := 0.0
var _life := 2.5
var _max_radius := 0.2
var _mat := StandardMaterial3D.new()
var _color := Color.WHITE


## dir: unit vector in the planet's frame; radius: planet radius (display units);
## size 0..1 scales the ball (1 = about 1,500 km across at Earth's size).
func setup(dir: Vector3, planet_radius: float, kind: String, size: float) -> void:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 24
	sphere.rings = 12
	mesh = sphere
	_color = COLORS.get(kind, Color.WHITE)
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mat.cull_mode = BaseMaterial3D.CULL_BACK
	_mat.render_priority = 10
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	position = dir * planet_radius * 1.01
	_max_radius = planet_radius * (0.012 + 0.11 * size)
	_life = 1.8 + 1.8 * size
	scale = Vector3.ONE * 0.01


func _process(delta: float) -> void:
	_age += delta
	var t := _age / _life
	if t >= 1.0:
		queue_free()
		return
	var grow := 1.0 - pow(1.0 - t, 3.0)
	scale = Vector3.ONE * maxf(_max_radius * grow, 0.001)
	var c := _color
	c.a = pow(1.0 - t, 1.5) * 0.9
	_mat.albedo_color = c
