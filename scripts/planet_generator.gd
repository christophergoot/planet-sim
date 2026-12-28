extends RefCounted
## Builds icospheres, the planet's terrain and rocky moons.
##
## All meshes are "flat": every triangle gets its own three vertices and one
## face normal and colour, which gives the faceted look. The planet is drawn with
## much smaller triangles than the terrain is simulated on (see surface_mesh.gd).

const HazardScars = preload("res://scripts/hazard_scars.gd")

const PLANET_SUBDIV := 5      ## The simulated terrain: 10,242 vertices, 20,480 cells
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
static func flat_arrays(positions: PackedVector3Array, tris: PackedInt32Array,
		face_colors: PackedColorArray) -> Array:
	var count := tris.size()
	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	out_v.resize(count)
	out_n.resize(count)
	var out_c := PackedColorArray()
	out_c.resize(count)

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
		var col := face_colors[face]
		out_c[i] = col
		out_c[i + 1] = col
		out_c[i + 2] = col
		face += 1

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out_v
	arrays[Mesh.ARRAY_NORMAL] = out_n
	arrays[Mesh.ARRAY_COLOR] = out_c
	return arrays


static func flat_mesh(positions: PackedVector3Array, tris: PackedInt32Array,
		face_colors: PackedColorArray) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,
			flat_arrays(positions, tris, face_colors))
	return mesh


## Makes the planet's terrain from noise. cfg is a PlanetConfig. Returns the real
## elevation (km) of every icosphere vertex; the life grid reads the first 2,562.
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


## Share of the vertices above sea level.
static func land_fraction(elev: PackedFloat32Array) -> float:
	var land := 0
	for e in elev:
		if e >= 0.0:
			land += 1
	return float(land) / float(elev.size())


## Terrain for the planet shader: per vertex the slope (km per planet radius, along
## the surface) and the elevation (km), so the small triangles can follow a smooth
## surface through the simulated points.
static func slopes_and_elevation(elev: PackedFloat32Array) -> PackedFloat32Array:
	var ico := icosphere(PLANET_SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]
	var n := unit.size()
	var slope := PackedVector3Array()
	slope.resize(n)
	var spread := PackedFloat32Array()
	spread.resize(n)
	# Going round every triangle visits each vertex's neighbours exactly once.
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var ab := unit[b] - unit[a]
		var bc := unit[c] - unit[b]
		var ca := unit[a] - unit[c]
		slope[a] += ab * (elev[b] - elev[a])
		slope[b] += bc * (elev[c] - elev[b])
		slope[c] += ca * (elev[a] - elev[c])
		spread[a] += ab.length_squared()
		spread[b] += bc.length_squared()
		spread[c] += ca.length_squared()
	var out := PackedFloat32Array()
	out.resize(n * 4)
	for i in n:
		var up := unit[i]
		var g := slope[i] * (2.0 / spread[i])   # Least squares fit of a plane
		g -= up * g.dot(up)
		out[i * 4] = g.x
		out[i * 4 + 1] = g.y
		out[i * 4 + 2] = g.z
		out[i * 4 + 3] = elev[i]
	return out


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

## Terrain: lifts the small triangles (surface_mesh.gd) to the simulated elevation plus
## fine detail, colours each by the elevation of its centre and turns it to snow where
## the climate is below freezing; air cools 6.5 K per km.
## The detail never moves a simulated vertex, nor turns a cell's land to sea or back
## unless the cell has both, so the picture agrees with the simulation.
const PLANET_SHADER := """
shader_type spatial;
uniform highp sampler2D terrain_tex : filter_nearest, repeat_disable;
uniform float base_radius = 1.0;
uniform float height_scale = 0.0;   // Display units per km
uniform float depth_km = 1.0;       // Deepest trench
uniform float peak_km = 1.0;        // Highest mountain
uniform float sink = 0.0;           // Display units; keeps the rough shadow caster below the ground
uniform vec3 land_colors[8];        // Linear
// The same at a triangle's three corners. Not declared flat: browsers emulate that, slowly.
varying vec3 ground_color;
varying vec2 lat_elev;              // Latitude (degrees) and elevation (km)
uniform float lapse_k_per_km = 6.5;
uniform vec3 snow_color : source_color = vec3(0.93, 0.95, 0.98);
%s
%s
%s
%s
// Elevation (km) at unit vector d inside a cell. Only vertices with a weight count, so
// a point on an edge comes out the same in both cells.
float elevation_at(vec3 d, vec3 w, float detail, vec4 pa, vec4 pb, vec4 pc) {
	vec3 e = vec3(pa.w, pb.w, pc.w);
	vec3 off = step(w, vec3(0.0));
	vec3 low = e + off * 1.0e6;
	vec3 high = e - off * 1.0e6;
	float lo = min(low.x, min(low.y, low.z));
	float hi = max(high.x, max(high.y, high.z));
	float range = hi - lo;
	// Blend the sloping planes through the three vertices.
	vec3 s = w * w * (3.0 - 2.0 * w);
	vec3 planes = e + vec3(dot(pa.xyz, d), dot(pb.xyz, d), dot(pc.xyz, d));
	float h = (s.x * planes.x + s.y * planes.y + s.z * planes.z) / (s.x + s.y + s.z);
	h = clamp(h, lo - 0.25 * range, hi + 0.25 * range);
	float room = 1.0 - (w.x * w.x + w.y * w.y + w.z * w.z);   // 0 at the vertices
	h += detail * room * (0.45 * range + 0.006 * (depth_km + peak_km));
	if (lo >= 0.0) {
		h = max(h, 0.0);
	} else if (hi < 0.0) {
		h = min(h, -0.001 * depth_km);
	}
	return h;
}

vec3 color_at(float e) {
	if (e < 0.0) {
		float t = -e / max(depth_km, 1.0e-6);
		return t < 0.06 ? land_colors[2] : (t < 0.35 ? land_colors[1] : land_colors[0]);
	}
	float h = e / max(peak_km, 1.0e-6);
	if (h < 0.03) {
		return land_colors[3];
	}
	return h < 0.30 ? land_colors[4] : (h < 0.55 ? land_colors[5] : (h < 0.78 ? land_colors[6] : land_colors[7]));
}

void vertex() {
	life_dir = VERTEX;
	vec4 pa = vertex_value(terrain_tex, CUSTOM0.x);
	vec4 pb = vertex_value(terrain_tex, CUSTOM0.y);
	vec4 pc = vertex_value(terrain_tex, CUSTOM0.z);
	float centre = elevation_at(CUSTOM1.xyz, unpack_weights(CUSTOM1.w), UV.y, pa, pb, pc);
	// A little brightness variation, so flat areas still read as faceted.
	ground_color = color_at(centre) * (0.88 + 0.24 * fract(CUSTOM1.w));
	lat_elev = vec2(degrees(asin(clamp(CUSTOM1.y, -1.0, 1.0))), centre);
	float h = elevation_at(VERTEX, unpack_weights(CUSTOM0.w), UV.x, pa, pb, pc);
	NORMAL = VERTEX;
	VERTEX *= base_radius + h * height_scale - sink;
}

void fragment() {
	// One normal per triangle, turned to the viewer.
	vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	NORMAL = dot(n, VIEW) < 0.0 ? -n : n;
	float t = temp_at(lat_elev.x) - lapse_k_per_km * max(lat_elev.y, 0.0);
	float snow = frozen(t);
	ALBEDO = mix(ground_color, snow_color, snow);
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


## surface_glsl: SurfaceMesh.glsl(), which reads the mesh.
static func planet_material(surface_glsl: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = PLANET_SHADER % [TEMP_AT_GLSL, LIFE_GLSL, HazardScars.SCAR_GLSL, surface_glsl]
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var colors := PackedVector3Array()
	for c: Color in [C_DEEP, C_SHELF, C_SEABED_SAND, C_BEACH, C_GRASS, C_FOREST, C_ROCK, C_HIGH_ROCK]:
		var lin := c.srgb_to_linear()   # The hint source_color doesn't convert arrays
		colors.append(Vector3(lin.r, lin.g, lin.b))
	mat.set_shader_parameter("land_colors", colors)
	return mat


static func vertex_color_material(roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = roughness
	return mat
