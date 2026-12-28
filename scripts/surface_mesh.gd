extends RefCounted
## The fine triangles the planet and its sea are drawn with.
##
## The simulation (plates, tsunamis, life) works on the terrain icosphere: 10,242
## vertices, 20,480 triangles, here called cells. For drawing, every cell is cut
## into SPLIT x SPLIT smaller triangles. That mesh is a unit sphere that never
## changes: the shaders (SURFACE_GLSL) lift it to the terrain or the sea level
## from one value per simulated vertex, so new terrain costs almost no script time.
##
## Every triangle has its own three corners, so it can have one flat colour.

const PlanetGenerator = preload("res://scripts/planet_generator.gd")

const SPLIT := 4                ## Small triangles along each edge of a cell: 16 per cell, 327,680 in all
const SPLIT_WEB := 2            ## In the browser: 81,920 in all (WebGL redraws them all every frame)
const TEX_WIDTH := 128          ## The shaders find vertex i at (i % width, i / width)
const DETAIL_FREQ := 22.0       ## Bumps of the added detail: about as wide as a cell
const DETAIL_SEED := 7717

## Reads the mesh. Attributes:
##   VERTEX   the corner, a unit vector
##   CUSTOM0  the cell's three vertex indices; the corner's weights, packed
##   CUSTOM1  the centre of the small triangle, a unit vector; its weights, packed,
##            with a random number per triangle as the fraction
##   UV       fine detail (about -1..1) at the corner and at the centre
## A cell's vertices come in ascending order, so two cells add up the points on
## their shared edge in the same order and no cracks open between them.
const SURFACE_GLSL := """
const float WEIGHT_UNIT = 1.0 / %d.0;

// Weights of the cell's three vertices: whole numbers of WEIGHT_UNIT, packed.
vec3 unpack_weights(float code) {
	float c = floor(code + 0.001);
	float a = floor(c / 64.0);
	float b = c - a * 64.0;
	return vec3(a, b, %d.0 - a - b) * WEIGHT_UNIT;
}

vec4 vertex_value(highp sampler2D tex, float index) {
	int i = int(index + 0.5);
	int w = textureSize(tex, 0).x;
	return texelFetch(tex, ivec2(i %% w, i / w), 0);
}
"""


static func glsl() -> String:
	return SURFACE_GLSL % [SPLIT * 3, SPLIT * 3]


## The unit sphere with every cell cut into split x split triangles. Takes a moment
## (about 0.3 s at SPLIT), so build it once and share it.
## split: must divide SPLIT * 3, the unit the weights are packed in.
static func build(split := SPLIT) -> ArrayMesh:
	var ico := PlanetGenerator.icosphere(PlanetGenerator.PLANET_SUBDIV)
	var unit: PackedVector3Array = ico["verts"]
	var cells: PackedInt32Array = ico["tris"]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = DETAIL_SEED
	noise.frequency = DETAIL_FREQ
	noise.fractal_octaves = 3

	# How one cell is cut: points on a triangular grid, then three points per small triangle.
	var weights := PackedVector3Array()
	var point_code := PackedFloat32Array()
	var row_start := PackedInt32Array()
	var whole := SPLIT * 3
	for r in split + 1:
		row_start.append(weights.size())
		for k in r + 1:
			var w := Vector3(split - r, r - k, k) / split
			weights.append(w)
			point_code.append(roundf(w.x * whole) * 64.0 + roundf(w.y * whole))
	var parts := PackedInt32Array()
	for r in split:
		for k in r + 1:
			var a := row_start[r] + k
			var b := row_start[r + 1] + k
			parts.append_array(PackedInt32Array([a, b, b + 1]))
			if k < r:
				parts.append_array(PackedInt32Array([a, b + 1, a + 1]))
	var centre_w := PackedVector3Array()
	var centre_code := PackedFloat32Array()
	for i in range(0, parts.size(), 3):
		var w := (weights[parts[i]] + weights[parts[i + 1]] + weights[parts[i + 2]]) / 3.0
		centre_w.append(w)
		centre_code.append(roundf(w.x * whole) * 64.0 + roundf(w.y * whole))

	var count := cells.size() / 3 * parts.size()
	var out_v := PackedVector3Array()
	var out_uv := PackedVector2Array()
	var out_c0 := PackedFloat32Array()
	var out_c1 := PackedFloat32Array()
	out_v.resize(count)
	out_uv.resize(count)
	out_c0.resize(count * 4)
	out_c1.resize(count * 4)
	var points := PackedVector3Array()
	points.resize(weights.size())
	var detail := PackedFloat32Array()
	detail.resize(weights.size())
	var o := 0
	var face := 0
	for i in range(0, cells.size(), 3):
		var ia := mini(cells[i], mini(cells[i + 1], cells[i + 2]))
		var ic := maxi(cells[i], maxi(cells[i + 1], cells[i + 2]))
		var ib := cells[i] + cells[i + 1] + cells[i + 2] - ia - ic
		var va := unit[ia]
		var vb := unit[ib]
		var vc := unit[ic]
		for p in weights.size():
			var w := weights[p]
			points[p] = (va * w.x + vb * w.y + vc * w.z).normalized()
			detail[p] = noise.get_noise_3dv(points[p]) * 2.0
		# Clockwise as seen from outside (Godot's front face).
		var flip := (vb - va).cross(vc - va).dot(va) > 0.0
		for f in centre_w.size():
			var cw := centre_w[f]
			var c := (va * cw.x + vb * cw.y + vc * cw.z).normalized()
			var c_detail := noise.get_noise_3dv(c) * 2.0
			var code := centre_code[f] + 0.1 + 0.8 * fposmod(sin(float(face) * 12.9898) * 43758.5453, 1.0)
			for k in 3:
				var p := parts[f * 3 + ((3 - k) % 3 if flip else k)]
				out_v[o] = points[p]
				out_uv[o] = Vector2(detail[p], c_detail)
				var q := o * 4
				out_c0[q] = ia
				out_c0[q + 1] = ib
				out_c0[q + 2] = ic
				out_c0[q + 3] = point_code[p]
				out_c1[q] = c.x
				out_c1[q + 1] = c.y
				out_c1[q + 2] = c.z
				out_c1[q + 3] = code
				o += 1
			face += 1

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out_v
	arrays[Mesh.ARRAY_TEX_UV] = out_uv
	arrays[Mesh.ARRAY_CUSTOM0] = out_c0
	arrays[Mesh.ARRAY_CUSTOM1] = out_c1
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT))
	return mesh


## Puts one value (FORMAT_RF) or four (FORMAT_RGBAF) per simulated vertex into a
## texture for vertex_value(). Reuses `tex` if there is one.
static func to_texture(values: PackedFloat32Array, format: Image.Format, tex: ImageTexture) -> ImageTexture:
	var channels := 4 if format == Image.FORMAT_RGBAF else 1
	var rows := ceili(float(values.size()) / (TEX_WIDTH * channels))
	var data := values.duplicate()
	data.resize(TEX_WIDTH * rows * channels)
	var img := Image.create_from_data(TEX_WIDTH, rows, false, format, data.to_byte_array())
	if tex == null:
		return ImageTexture.create_from_image(img)
	tex.update(img)
	return tex


## The shaders swell the unit sphere, so the renderer must be told its real size.
static func bounds(radius: float) -> AABB:
	return AABB(-Vector3.ONE * radius, Vector3.ONE * radius * 2.0)
