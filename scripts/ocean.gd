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
const SurfaceMesh = preload("res://scripts/surface_mesh.gd")  ## Same triangles as the terrain: a round horizon, exact coasts
const WAVE_TINT_FULL := 0.0064  ## Wave height (display units) drawn fully tinted

const OCEAN_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_back;
uniform vec4 water : source_color = vec4(0.07, 0.30, 0.55, 0.82);
uniform vec3 ice_color : source_color = vec3(0.86, 0.91, 0.96);
uniform float base_radius = 1.0;
uniform vec3 tide_dir[%d];
uniform float tide_amp[%d];
uniform float max_ebb = 0.0;   // Display units the tides may lower the sea
uniform bool has_wave = false;
uniform float wave_tint_full = 1.0;
uniform highp sampler2D wave_tex : filter_nearest, repeat_disable;
// The same at a triangle's three corners. Not declared flat: browsers emulate that, slowly.
varying vec2 wave_tint;       // Crest, trough
varying float latitude;       // Degrees
%s
%s
%s
void vertex() {
	life_dir = VERTEX;
	float h = 0.0;
	for (int k = 0; k < tide_amp.length(); k++) {
		float c = dot(VERTEX, tide_dir[k]);
		h += tide_amp[k] * (1.5 * c * c - 0.5);
	}
	h = max(h, -max_ebb);
	wave_tint = vec2(0.0);
	if (has_wave) {
		vec3 waves = vec3(vertex_value(wave_tex, CUSTOM0.x).r, vertex_value(wave_tex, CUSTOM0.y).r,
				vertex_value(wave_tex, CUSTOM0.z).r);
		h += dot(waves, unpack_weights(CUSTOM0.w));
		float w = dot(waves, unpack_weights(CUSTOM1.w));
		wave_tint = clamp(vec2(w, -w) / wave_tint_full, 0.0, 1.0);
	}
	latitude = degrees(asin(clamp(CUSTOM1.y, -1.0, 1.0)));
	NORMAL = CUSTOM1.xyz;   // One normal per triangle
	VERTEX *= base_radius + h;
}

void fragment() {
	if (has_wave) {
		// The slope of the lifted face, turned to the side its own normal is on.
		vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		NORMAL = dot(n, NORMAL) < 0.0 ? -n : n;
	}
	float ice = frozen(temp_at(latitude));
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
var _count := 0                     ## Simulated vertices, each with its own wave height
var _wave_tex: ImageTexture         ## Height per vertex, made when the first wave comes


## surface: SurfaceMesh.build(), shared with the terrain.
func _init(surface: ArrayMesh) -> void:
	mesh = surface
	_count = PlanetGenerator.icosphere(PlanetGenerator.PLANET_SUBDIV)["verts"].size()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var sh := Shader.new()
	sh.code = OCEAN_SHADER % [PlanetConfig.MAX_MOONS, PlanetConfig.MAX_MOONS, PlanetGenerator.TEMP_AT_GLSL,
			PlanetGenerator.LIFE_GLSL, SurfaceMesh.glsl()]
	shader_material = ShaderMaterial.new()
	shader_material.shader = sh
	shader_material.set_shader_parameter("wave_tint_full", WAVE_TINT_FULL)
	material_override = shader_material


func set_base_radius(radius: float) -> void:
	shader_material.set_shader_parameter("base_radius", radius)
	custom_aabb = SurfaceMesh.bounds(radius * 1.1)
	update_tides([])


## How far (display units) low tide may lower the sea. Tides are drawn thousands of times
## too high; unlimited, they would bare the dark deep-sea floor, mostly round the poles.
func set_max_ebb(ebb: float) -> void:
	shader_material.set_shader_parameter("max_ebb", ebb)


## A tsunami's water height per simulated vertex (display units), or an empty array for none.
func set_waves(heights: PackedFloat32Array) -> void:
	var on := heights.size() == _count
	shader_material.set_shader_parameter("has_wave", on)
	if not on:
		return
	_wave_tex = SurfaceMesh.to_texture(heights, Image.FORMAT_RF, _wave_tex)
	shader_material.set_shader_parameter("wave_tex", _wave_tex)


## Number of simulated vertices (the size set_waves wants).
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
