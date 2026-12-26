extends RefCounted
## Builds low-poly meshes: icospheres, the planet's terrain and rocky moons.
##
## All meshes are "flat": every triangle gets its own three vertices and one
## face normal and colour, which gives the faceted low-poly look.

const HazardScars = preload("res://scripts/hazard_scars.gd")

const PLANET_SUBDIV := 5      ## 20,480 triangles
const MOON_SUBDIV := 2        ## 320 triangles

# Terrain colour bands (sRGB).
const C_DEEP := Color(0.13, 0.17, 0.28)
const C_SHELF := Color(0.32, 0.40, 0.44)
const C_SEABED_SAND := Color(0.66, 0.62, 0.46)
const C_BEACH := Color(0.88, 0.82, 0.58)
const C_GRASS := Color(0.36, 0.58, 0.24)
const C_FOREST := Color(0.22, 0.42, 0.18)
const C_ROCK := Color(0.48, 0.41, 0.34)
const C_HIGH_ROCK := Color(0.40, 0.36, 0.33)  ## Snow on top comes from the climate shader

static var _ico_cache: Dictionary = {}


## Unit icosphere. Returns {"verts": PackedVector3Array, "tris": PackedInt32Array}.
## Triangles are wound clockwise when seen from outside (Godot's front face).
static func icosphere(subdiv: int) -> Dictionary:
	if _ico_cache.has(subdiv):
		return _ico_cache[subdiv]

	var t := (1.0 + sqrt(5.0)) / 2.0
	var verts: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	for i in verts.size():
		verts[i] = verts[i].normalized()

	var tris := PackedInt32Array([
		0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11,
		1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9,
		4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
	])

	for _s in subdiv:
		var mid_cache: Dictionary = {}
		var next := PackedInt32Array()
		for i in range(0, tris.size(), 3):
			var a := tris[i]
			var b := tris[i + 1]
			var c := tris[i + 2]
			var ab := _midpoint(verts, mid_cache, a, b)
			var bc := _midpoint(verts, mid_cache, b, c)
			var ca := _midpoint(verts, mid_cache, c, a)
			next.append_array(PackedInt32Array([a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]))
		tris = next

	var packed := PackedVector3Array(verts)

	# Make every triangle clockwise as seen from outside.
	for i in range(0, tris.size(), 3):
		var pa := packed[tris[i]]
		var pb := packed[tris[i + 1]]
		var pc := packed[tris[i + 2]]
		if (pb - pa).cross(pc - pa).dot(pa + pb + pc) > 0.0:
			var tmp := tris[i + 1]
			tris[i + 1] = tris[i + 2]
			tris[i + 2] = tmp

	var result := {"verts": packed, "tris": tris}
	_ico_cache[subdiv] = result
	return result


static func _midpoint(verts: Array[Vector3], cache: Dictionary, a: int, b: int) -> int:
	var key := mini(a, b) * 1000000 + maxi(a, b)
	if cache.has(key):
		return cache[key]
	verts.append(((verts[a] + verts[b]) * 0.5).normalized())
	var idx := verts.size() - 1
	cache[key] = idx
	return idx


## Mesh arrays with one vertex per triangle corner and per-face normals.
## face_colors and face_uv may be empty (channel left out). face_uv puts one
## value per face into UV (the climate shaders read latitude and elevation).
static func flat_arrays(positions: PackedVector3Array, tris: PackedInt32Array,
		face_colors: PackedColorArray, face_uv := PackedVector2Array()) -> Array:
	var count := tris.size()
	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	out_v.resize(count)
	out_n.resize(count)
	var use_colors := not face_colors.is_empty()
	var out_c := PackedColorArray()
	if use_colors:
		out_c.resize(count)
	var use_uv := not face_uv.is_empty()
	var out_uv := PackedVector2Array()
	if use_uv:
		out_uv.resize(count)

	var face := 0
	for i in range(0, count, 3):
		var a := positions[tris[i]]
		var b := positions[tris[i + 1]]
		var c := positions[tris[i + 2]]
		# Triangles are clockwise from outside, so this cross product points
		# inward; negate it for the outward face normal.
		var n := -(b - a).cross(c - a).normalized()
		out_v[i] = a
		out_v[i + 1] = b
		out_v[i + 2] = c
		out_n[i] = n
		out_n[i + 1] = n
		out_n[i + 2] = n
		if use_colors:
			var col := face_colors[face]
			out_c[i] = col
			out_c[i + 1] = col
			out_c[i + 2] = col
		if use_uv:
			var uv := face_uv[face]
			out_uv[i] = uv
			out_uv[i + 1] = uv
			out_uv[i + 2] = uv
		face += 1

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out_v
	arrays[Mesh.ARRAY_NORMAL] = out_n
	if use_colors:
		arrays[Mesh.ARRAY_COLOR] = out_c
	if use_uv:
		arrays[Mesh.ARRAY_TEX_UV] = out_uv
	return arrays


static func flat_mesh(positions: PackedVector3Array, tris: PackedInt32Array,
		face_colors: PackedColorArray, face_uv := PackedVector2Array()) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,
			flat_arrays(positions, tris, face_colors, face_uv))
	return mesh


## Latitude (degrees) of each face's centre on a unit icosphere, in UV.x.
static func face_latitudes(unit: PackedVector3Array, tris: PackedInt32Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(tris.size() / 3)
	var face := 0
	for i in range(0, tris.size(), 3):
		var c := (unit[tris[i]] + unit[tris[i + 1]] + unit[tris[i + 2]]).normalized()
		out[face] = Vector2(rad_to_deg(asin(clampf(c.y, -1.0, 1.0))), 0.0)
		face += 1
	return out


## Builds the planet's terrain.
## cfg is a PlanetConfig. Returns {"mesh": ArrayMesh, "land_fraction": float,
## "elev": PackedFloat32Array (real elevation in km of every icosphere vertex;
## the life grid reads the first 2,562)}.
static func build_planet(cfg, vis_radius: float, km_per_unit: float) -> Dictionary:
	return build_mesh_from_elevation(cfg, generate_elevation(cfg), vis_radius, km_per_unit)


## Real elevation (km) of every vertex of the planet's icosphere, from noise.
static func generate_elevation(cfg) -> PackedFloat32Array:
	var ico := icosphere(PLANET_SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var n := unit.size()

	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = cfg.terrain_seed
	noise.frequency = 1.0
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5
	noise.fractal_lacunarity = 2.0
	noise.fractal_gain = 0.5

	# Low frequency = a few huge landmasses, high frequency = many islands.
	var freq := 0.5 * pow(9.0, clampf(cfg.grouping / 100.0, 0.0, 1.0))

	var raw := PackedFloat32Array()
	raw.resize(n)
	for i in n:
		raw[i] = noise.get_noise_3dv(unit[i] * freq)

	# Sea level is the noise value below which exactly water_percent of the
	# vertices fall, so the slider maps directly to ocean coverage.
	var sorted := raw.duplicate()
	sorted.sort()
	var water := clampf(cfg.water_percent / 100.0, 0.0, 1.0)
	var lo := sorted[0]
	var hi := sorted[n - 1]
	var sea: float
	if water <= 0.0:
		sea = lo - 0.001
	elif water >= 1.0:
		sea = hi + 0.001
	else:
		sea = sorted[int(water * (n - 1))]

	# Roughly Earth's split: oceans ~55% of total relief deep, mountains ~45% high.
	var depth: float = cfg.terrain_height_km * 0.55
	var peak: float = cfg.terrain_height_km * 0.45
	var below := maxf(sea - lo, 1e-6)
	var above := maxf(hi - sea, 1e-6)

	var elev := PackedFloat32Array()
	elev.resize(n)
	for i in n:
		var v := raw[i]
		if v >= sea:
			# Flatter lowlands, steeper mountains.
			elev[i] = peak * pow((v - sea) / above, 1.6)
		else:
			# Steep continental shelf, then wide abyssal plains.
			elev[i] = -depth * pow((sea - v) / below, 0.7)
	return elev


## The terrain mesh for a given elevation (km per icosphere vertex), e.g.
## after plates have moved the crust.
static func build_mesh_from_elevation(cfg, elev: PackedFloat32Array, vis_radius: float,
		km_per_unit: float) -> Dictionary:
	var ico := icosphere(PLANET_SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]
	var n := unit.size()
	var depth: float = cfg.terrain_height_km * 0.55
	var peak: float = cfg.terrain_height_km * 0.45
	var height_scale: float = cfg.vertical_exaggeration / km_per_unit

	var positions := PackedVector3Array()
	positions.resize(n)
	var land := 0
	for i in n:
		var e := elev[i]
		if e >= 0.0:
			land += 1
		positions[i] = unit[i] * (vis_radius + e * height_scale)

	var face_colors := PackedColorArray()
	face_colors.resize(tris.size() / 3)
	# Per face: latitude (degrees) and real elevation (km), for snow and ice.
	var face_uv := face_latitudes(unit, tris)
	var face := 0
	for i in range(0, tris.size(), 3):
		var avg := (elev[tris[i]] + elev[tris[i + 1]] + elev[tris[i + 2]]) / 3.0
		face_colors[face] = _jitter(_terrain_color(avg, depth, peak), face)
		face_uv[face] = Vector2(face_uv[face].x, avg)
		face += 1

	return {
		"mesh": flat_mesh(positions, tris, face_colors, face_uv),
		"land_fraction": float(land) / float(n),
		"elev": elev,
	}


static func _terrain_color(e: float, depth: float, peak: float) -> Color:
	if e < 0.0:
		var t := -e / maxf(depth, 1e-6)
		if t < 0.06:
			return C_SEABED_SAND
		if t < 0.35:
			return C_SHELF
		return C_DEEP
	var h := e / maxf(peak, 1e-6)
	if h < 0.03:
		return C_BEACH
	if h < 0.30:
		return C_GRASS
	if h < 0.55:
		return C_FOREST
	if h < 0.78:
		return C_ROCK
	return C_HIGH_ROCK


## Small per-face brightness variation so flat areas still read as faceted.
static func _jitter(c: Color, face: int) -> Color:
	var r := fposmod(sin(float(face) * 12.9898) * 43758.5453, 1.0)
	var k := 0.94 + r * 0.12
	return Color(c.r * k, c.g * k, c.b * k, 1.0)


## A lumpy grey low-poly moon.
static func build_rock(radius: float, seed_value: int) -> ArrayMesh:
	var ico := icosphere(MOON_SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]

	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = seed_value
	noise.frequency = 1.0
	noise.fractal_octaves = 3

	var positions := PackedVector3Array()
	positions.resize(unit.size())
	for i in unit.size():
		var u := unit[i]
		positions[i] = u * radius * (1.0 + 0.10 * noise.get_noise_3dv(u * 2.0))

	var face_colors := PackedColorArray()
	face_colors.resize(tris.size() / 3)
	var face := 0
	for i in range(0, tris.size(), 3):
		var center := (unit[tris[i]] + unit[tris[i + 1]] + unit[tris[i + 2]]).normalized()
		var shade := 0.62 + 0.30 * noise.get_noise_3dv(center * 3.0 + Vector3(7, 7, 7))
		face_colors[face] = Color(shade, shade * 0.98, shade * 0.95)
		face += 1

	return flat_mesh(positions, tris, face_colors)


## Linear interpolation of the per-band temperatures (K) at latitude lat
## (degrees). Shared by the planet and ocean shaders.
const TEMP_AT_GLSL := """
uniform float band_temp[18];
uniform float freeze_k = 271.0;

float temp_at(float lat) {
	float x = clamp((lat + 85.0) / 10.0, 0.0, 17.0);
	int i = int(floor(x));
	int j = min(i + 1, 17);
	return mix(band_temp[i], band_temp[j], x - float(i));
}

float frozen(float t) {
	return 1.0 - smoothstep(freeze_k - 1.5, freeze_k + 1.5, t);
}
"""

## Terrain: vertex colours, turned to snow where the climate is below freezing.
## UV.x = latitude (degrees), UV.y = elevation (km); air cools 6.5 K per km.
## Life overlay: an equirectangular texture (latitude/longitude in the
## planet's own frame) blended over the surface by life_mix (0 = off).
## life_frame turns the mesh's model space into the planet frame (identity
## for the planet itself; the ocean shell doesn't rotate, so it gets the spin).
const LIFE_GLSL := """
uniform sampler2D life_tex : source_color, filter_linear, repeat_enable;
uniform float life_mix = 0.0;
uniform mat3 life_frame = mat3(1.0);
varying vec3 life_dir;

vec4 life_at(vec3 d) {
	vec3 n = normalize(life_frame * d);
	float lat = asin(clamp(n.y, -1.0, 1.0));
	float lon = atan(n.z, n.x);
	return texture(life_tex, vec2(lon / 6.2831853 + 0.5, 0.5 - lat / 3.1415927));
}
"""

const PLANET_SHADER := """
shader_type spatial;
uniform float lapse_k_per_km = 6.5;
uniform vec3 snow_color : source_color = vec3(0.93, 0.95, 0.98);
%s
%s
%s
void vertex() {
	life_dir = VERTEX;
}

void fragment() {
	vec3 c = COLOR.rgb;
	c = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
	float t = temp_at(UV.x) - lapse_k_per_km * max(UV.y, 0.0);
	float snow = frozen(t);
	ALBEDO = mix(c, snow_color, snow);
	ROUGHNESS = mix(0.95, 0.7, snow);
	if (scar_count > 0) {
		vec3 ground = ALBEDO;
		vec3 glow = vec3(0.0);
		add_scars(normalize(life_dir), ground, glow);
		ALBEDO = ground;
		EMISSION = glow;
	}
	if (life_mix > 0.0) {
		vec4 life = life_at(life_dir);
		ALBEDO = mix(ALBEDO, life.rgb, life.a * life_mix);
	}
}
"""


static func planet_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = PLANET_SHADER % [TEMP_AT_GLSL, LIFE_GLSL, HazardScars.SCAR_GLSL]
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat


static func vertex_color_material(roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = roughness
	return mat
