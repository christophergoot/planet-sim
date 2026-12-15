extends MeshInstance3D
## Sea-level shell whose vertices bulge toward and away from each moon.
##
## The ocean does not rotate with the planet: the tidal bulges stay lined up
## with the moons while the continents turn underneath them, so coastlines
## flood and drain twice a day. Where the climate is below freezing it turns
## to sea ice (latitude bands don't change as the planet turns).

const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const SUBDIV := 4  ## 5,120 triangles
const WAVE_TINT_FULL := 0.02  ## Wave height (display units) drawn fully tinted

const OCEAN_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_back;
uniform vec4 water : source_color = vec4(0.07, 0.30, 0.55, 0.82);
uniform vec3 ice_color : source_color = vec3(0.86, 0.91, 0.96);
%s
%s
void vertex() {
	life_dir = VERTEX;
}

void fragment() {
	float ice = frozen(temp_at(UV.x));
	ALBEDO = mix(water.rgb, ice_color, ice);
	// A tsunami passing: crests (COLOR.r) glow pale, troughs (COLOR.g) darken.
	ALBEDO = mix(ALBEDO, vec3(0.75, 0.92, 1.0), clamp(COLOR.r, 0.0, 1.0) * 0.85);
	ALBEDO *= 1.0 - clamp(COLOR.g, 0.0, 1.0) * 0.6;
	ALPHA = mix(water.a, 1.0, ice);
	ROUGHNESS = mix(0.15, 0.75, ice);
	SPECULAR = mix(0.7, 0.3, ice);
	if (life_mix > 0.0) {
		vec4 life = life_at(life_dir);
		ALBEDO = mix(ALBEDO, life.rgb, life.a * life_mix);
		ALPHA = mix(ALPHA, 1.0, life.a * life_mix);
	}
}
"""

var _unit: PackedVector3Array
var _tris: PackedInt32Array
var _face_lat: PackedVector2Array
var shader_material: ShaderMaterial
var _base_radius := 1.0
var _mesh := ArrayMesh.new()
var _wave := PackedFloat32Array()   ## Extra height per vertex (display units): a tsunami passing


func _init() -> void:
	var ico := PlanetGenerator.icosphere(SUBDIV)
	_unit = ico["verts"]
	_tris = ico["tris"]
	_face_lat = PlanetGenerator.face_latitudes(_unit, _tris)
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var sh := Shader.new()
	sh.code = OCEAN_SHADER % [PlanetGenerator.TEMP_AT_GLSL, PlanetGenerator.LIFE_GLSL]
	shader_material = ShaderMaterial.new()
	shader_material.shader = sh
	material_override = shader_material


func set_base_radius(radius: float) -> void:
	_base_radius = radius
	update_tides([])


## A tsunami's water height per ocean vertex (display units), or an empty array for none.
func set_waves(heights: PackedFloat32Array) -> void:
	_wave = heights


## Number of vertices of the sea shell (the size set_waves wants).
func vertex_count() -> int:
	return _unit.size()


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
	var has_wave := _wave.size() == n
	var pos := PackedVector3Array()
	pos.resize(n)
	for i in n:
		var u := _unit[i]
		var h := 0.0
		for k in nb:
			var c := u.dot(dirs[k])
			h += amps[k] * (1.5 * c * c - 0.5)
		if has_wave:
			h += _wave[i]
		pos[i] = u * (_base_radius + h)

	# Per-face colour carries the wave tint (zero when the sea is calm).
	var tint := PackedColorArray()
	tint.resize(_tris.size() / 3)
	tint.fill(Color(0, 0, 0, 1))
	if has_wave:
		for f in tint.size():
			var w := (_wave[_tris[f * 3]] + _wave[_tris[f * 3 + 1]] + _wave[_tris[f * 3 + 2]]) / 3.0
			var a := absf(w) / WAVE_TINT_FULL
			tint[f] = Color(a if w > 0.0 else 0.0, a if w < 0.0 else 0.0, 0.0, 1.0)
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,
			PlanetGenerator.flat_arrays(pos, _tris, tint, _face_lat))
