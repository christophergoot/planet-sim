extends MeshInstance3D
## Sea-level shell whose vertices bulge toward and away from each moon.
##
## The ocean does not rotate with the planet: the tidal bulges stay lined up
## with the moons while the continents turn underneath them, so coastlines
## flood and drain twice a day.

const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const SUBDIV := 4  ## 5,120 triangles

var _unit: PackedVector3Array
var _tris: PackedInt32Array
var _base_radius := 1.0
var _mesh := ArrayMesh.new()


func _init() -> void:
	var ico := PlanetGenerator.icosphere(SUBDIV)
	_unit = ico["verts"]
	_tris = ico["tris"]
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.07, 0.30, 0.55, 0.82)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.15
	mat.metallic_specular = 0.7
	material_override = mat


func set_base_radius(radius: float) -> void:
	_base_radius = radius
	update_tides([])


## bulges: Array of {"dir": Vector3 (unit, toward the moon), "amp": float (display units)}.
## Each moon raises the equilibrium tide h = amp * (3cos^2(theta) - 1) / 2:
## high water under the moon and on the far side, low water in between.
func update_tides(bulges: Array) -> void:
	var dirs := PackedVector3Array()
	var amps := PackedFloat32Array()
	for b in bulges:
		dirs.append(b["dir"])
		amps.append(b["amp"])
	var nb := dirs.size()

	var n := _unit.size()
	var pos := PackedVector3Array()
	pos.resize(n)
	for i in n:
		var u := _unit[i]
		var h := 0.0
		for k in nb:
			var c := u.dot(dirs[k])
			h += amps[k] * (1.5 * c * c - 0.5)
		pos[i] = u * (_base_radius + h)

	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,
			PlanetGenerator.flat_arrays(pos, _tris, PackedColorArray()))
