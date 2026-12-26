extends MeshInstance3D
## Sea-level shell whose vertices bulge toward and away from each moon.
##
## The ocean does not rotate with the planet: the tidal bulges stay lined up
## with the moons while the continents turn underneath them, so coastlines
## flood and drain twice a day. Where the climate is below freezing it turns
## to sea ice (latitude bands don't change as the planet turns).
##
## The mesh never changes: the shader lifts its vertices by the tides and by a
## passing tsunami, so a fine, round sea costs no script time.

const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const PlanetConfig = preload("res://scripts/planet_config.gd")
const SUBDIV := PlanetGenerator.PLANET_SUBDIV  ## As fine as the terrain: a round horizon, exact coasts
const WAVE_TEX_WIDTH := 128     ## The shader finds vertex i at (i % width, i / width)
const WAVE_TINT_FULL := 0.0064  ## Wave height (display units) drawn fully tinted

const OCEAN_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_back;
uniform vec4 water : source_color = vec4(0.07, 0.30, 0.55, 0.82);
uniform vec3 ice_color : source_color = vec3(0.86, 0.91, 0.96);
uniform float base_radius = 1.0;
uniform vec3 tide_dir[%d];
uniform float tide_amp[%d];
uniform bool has_wave = false;
uniform float wave_tint_full = 1.0;
uniform highp sampler2D wave_tex : filter_nearest, repeat_disable;
varying flat vec2 wave_tint;  // Crest, trough
%s
%s
float wave_at(float index) {
	int i = int(index + 0.5);
	int w = textureSize(wave_tex, 0).x;
	return texelFetch(wave_tex, ivec2(i %% w, i / w), 0).r;
}

void vertex() {
	life_dir = VERTEX;
	float h = 0.0;
	for (int k = 0; k < tide_amp.length(); k++) {
		float c = dot(VERTEX, tide_dir[k]);
		h += tide_amp[k] * (1.5 * c * c - 0.5);
	}
	wave_tint = vec2(0.0);
	if (has_wave) {
		h += wave_at(UV2.x);
		float w = (wave_at(CUSTOM0.x) + wave_at(CUSTOM0.y) + wave_at(CUSTOM0.z)) / 3.0;
		wave_tint = clamp(vec2(w, -w) / wave_tint_full, 0.0, 1.0);
	}
	VERTEX *= base_radius + h;
}

void fragment() {
	if (has_wave) {
		// The slope of the lifted face, turned to the side its own normal is on.
		vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		NORMAL = dot(n, NORMAL) < 0.0 ? -n : n;
	}
	float ice = frozen(temp_at(UV.x));
	ALBEDO = mix(water.rgb, ice_color, ice);
	// A tsunami passing: crests glow pale, troughs darken.
	ALBEDO = mix(ALBEDO, vec3(0.75, 0.92, 1.0), wave_tint.x * 0.85);
	ALBEDO *= 1.0 - wave_tint.y * 0.6;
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

var shader_material: ShaderMaterial
var _count := 0                     ## Vertices of the sea shell
var _wave_tex: ImageTexture         ## Height per vertex, made when the first wave comes


func _init() -> void:
	var ico := PlanetGenerator.icosphere(SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]
	_count = unit.size()
	mesh = _build_mesh(unit, tris)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var sh := Shader.new()
	sh.code = OCEAN_SHADER % [PlanetConfig.MAX_MOONS, PlanetConfig.MAX_MOONS, PlanetGenerator.TEMP_AT_GLSL,
			PlanetGenerator.LIFE_GLSL]
	shader_material = ShaderMaterial.new()
	shader_material.shader = sh
	shader_material.set_shader_parameter("wave_tint_full", WAVE_TINT_FULL)
	material_override = shader_material


## The unit sphere. Every corner carries its own vertex index (UV2.x) and those
## of its whole face (CUSTOM0), so the shader can look up the wave heights.
static func _build_mesh(unit: PackedVector3Array, tris: PackedInt32Array) -> ArrayMesh:
	var arrays := PlanetGenerator.flat_arrays(unit, tris, PackedColorArray(),
			PlanetGenerator.face_latitudes(unit, tris))
	var own := PackedVector2Array()
	own.resize(tris.size())
	var face := PackedFloat32Array()
	face.resize(tris.size() * 3)
	for i in tris.size():
		own[i] = Vector2(tris[i], 0.0)
		var first := i - i % 3
		for k in 3:
			face[i * 3 + k] = tris[first + k]
	arrays[Mesh.ARRAY_TEX_UV2] = own
	arrays[Mesh.ARRAY_CUSTOM0] = face
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return out


func set_base_radius(radius: float) -> void:
	shader_material.set_shader_parameter("base_radius", radius)
	# The shader swells the unit sphere, so tell the renderer its real size.
	var r := radius * 1.1
	custom_aabb = AABB(Vector3(-r, -r, -r), Vector3(r, r, r) * 2.0)
	update_tides([])


## A tsunami's water height per ocean vertex (display units), or an empty array for none.
func set_waves(heights: PackedFloat32Array) -> void:
	var on := heights.size() == _count
	shader_material.set_shader_parameter("has_wave", on)
	if not on:
		return
	var rows := ceili(float(_count) / WAVE_TEX_WIDTH)
	var data := heights.duplicate()
	data.resize(WAVE_TEX_WIDTH * rows)
	var img := Image.create_from_data(WAVE_TEX_WIDTH, rows, false, Image.FORMAT_RF, data.to_byte_array())
	if _wave_tex == null:
		_wave_tex = ImageTexture.create_from_image(img)
		shader_material.set_shader_parameter("wave_tex", _wave_tex)
	else:
		_wave_tex.update(img)


## Number of vertices of the sea shell (the size set_waves wants).
func vertex_count() -> int:
	return _count


## bulges: Array of {"dir": Vector3 (unit, toward the moon), "amp": float (display units)}.
## Each moon raises the equilibrium tide h = amp * (3cos^2(theta) - 1) / 2:
## high water under the moon and on the far side, low water in between.
func update_tides(bulges: Array) -> void:
	var dirs := PackedVector3Array()
	var amps := PackedFloat32Array()
	dirs.resize(PlanetConfig.MAX_MOONS)
	amps.resize(PlanetConfig.MAX_MOONS)
	for i in mini(bulges.size(), PlanetConfig.MAX_MOONS):
		dirs[i] = bulges[i]["dir"]
		amps[i] = bulges[i]["amp"]
	shader_material.set_shader_parameter("tide_dir", dirs)
	shader_material.set_shader_parameter("tide_amp", amps)
