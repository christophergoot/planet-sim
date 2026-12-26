extends RefCounted
## Builds creature and scenery meshes in code, with soft night-time shading and a dark
## outline. Rounded bodies are made by melting tapered rods together (skin()), so legs,
## neck and tail grow out of the body; shells are ridged domes; thin parts are cones,
## balls and plates.
##
## A colour's alpha says how wrinkled that surface is: 1 smooth ... 0 deeply folded and
## mottled. Colours made with glowing() shine by themselves.

const OUTLINE := Color("#04060f")
const FAR := 1000.0
const HAZE := Color("#0b1c46")       ## What distant things fade into

const SKIN := "
shader_type spatial;
render_mode %s;
uniform vec4 haze : source_color;
varying vec3 at;
varying vec3 up_n;
varying float glow;
varying float far;
float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
// Folds of hide: wavy, nearly level creases.
float folds(vec3 p) {
	float y = p.y * 15.0 + sin(p.x * 13.0) * 0.35 + sin(p.z * 15.0 + p.x * 4.0) * 0.35 + noise(p * 6.0) * 1.6;
	float s = fract(y);
	return smoothstep(0.0, 0.22, s) * smoothstep(0.0, 0.14, 1.0 - s) * (1.0 - 0.5 * s);
}
void vertex() {
	at = VERTEX;
	up_n = NORMAL;
	glow = CUSTOM0.w;
	far = length((MODEL_MATRIX * vec4(VERTEX, 1.0)).xz);
}
void fragment() {
	float rough = 1.0 - COLOR.a;
	vec3 col = COLOR.rgb;
	float f = 1.0;
	if (rough > 0.01) {
		f = folds(at);
		// Bump the normal along the folds.
		vec3 n = normalize(up_n);
		const vec2 e = vec2(0.004, 0.0);
		vec3 g = vec3(folds(at + e.xyy), folds(at + e.yxy), folds(at + e.yyx)) - f;
		n = normalize(n - (g - n * dot(g, n)) * 2.6 * rough);
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		// Blotches of ochre, and a pink belly.
		float blotch = smoothstep(0.52, 0.72, noise(at * 5.5) * 0.7 + noise(at * 14.0) * 0.3);
		col = mix(col, vec3(0.27, 0.17, 0.07), blotch * 0.7 * rough);
		col = mix(col, vec3(0.50, 0.22, 0.24), smoothstep(0.55, 0.9, -up_n.y) * 0.8 * rough);
		col *= mix(1.0, 0.30 + 0.70 * f, rough);
	}
	float mist = smoothstep(4.5, 22.0, far);
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	ALBEDO = col * (1.0 - mist) * (1.0 - glow);
	EMISSION = haze.rgb * mist + COLOR.rgb * glow * 1.6
			+ vec3(0.05, 0.11, 0.26) * rim * (0.55 + 0.45 * dot(NORMAL, up)) * (1.0 - mist);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	%s
}
void light() {
	// Soft light that wraps a little way round the body.
	float d = clamp((dot(NORMAL, LIGHT) + 0.25) / 1.25, 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * d * d * ATTENUATION / PI;
}
"
const HULL := "
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform vec4 colour : source_color;
uniform vec4 haze : source_color;
uniform float width = 0.0016;
varying float far;
void vertex() {
	// The body again, a little fatter and inside out: only its rim shows.
	far = length((MODEL_MATRIX * vec4(VERTEX, 1.0)).xz);
	float dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	VERTEX += CUSTOM0.xyz * width * min(dist, 5.0) * (1.0 - CUSTOM0.w);
}
void fragment() {
	ALBEDO = mix(colour.rgb, haze.rgb, smoothstep(4.5, 22.0, far));
}
"

static var _mats := {}

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _smooth := PackedFloat32Array()   ## CUSTOM0: rounded normal (for the outline) and glow
var _part := 0                        ## First vertex of the part being built
var _glow := 0.0                      ## Glow of the parts added next (0 or 1)


static func skin_material() -> ShaderMaterial:
	return _material("skin", SKIN % ["cull_back", ""])


## See-through, for the skin of cells: clearer in the middle than at the rim.
static func glass_material() -> ShaderMaterial:
	return _material("glass", SKIN % ["cull_back, depth_draw_never",
			"ALPHA = mix(0.28, 0.95, pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0));"])


static func outline_material() -> ShaderMaterial:
	var m := _material("hull", HULL)
	m.set_shader_parameter("colour", OUTLINE)
	return m


static func _material(key: String, code: String) -> ShaderMaterial:
	if not _mats.has(key):
		var sh := Shader.new()
		sh.code = code
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("haze", HAZE)
		_mats[key] = m
	return _mats[key]


# ---------------------------------------------------------------- parts

## Parts added after glowing(true) shine by themselves, until glowing(false).
func glowing(on: bool) -> void:
	_glow = 1.0 if on else 0.0

## One triangle whose front faces roughly along `out`.
func _tri(a: Vector3, b: Vector3, c: Vector3, out: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-14:
		return
	if n.dot(out) > 0.0:      # Godot's front faces run clockwise
		var t := b
		b = c
		c = t
	else:
		n = -n
	n = n.normalized()
	var lin := col.srgb_to_linear()
	for p in [a, b, c]:
		_v.append(p)
		_n.append(n)
		_c.append(lin)


## Ends a part: neighbouring facets of it share a rounded normal, for the outline and
## (if `round`) for the shading too.
func _end_part(round := true) -> void:
	var sum := {}
	for i in range(_part, _v.size()):
		var key := Vector3i((_v[i] * 5000.0).round())
		sum[key] = sum.get(key, Vector3.ZERO) + _n[i]
	for i in range(_part, _v.size()):
		var s: Vector3 = sum[Vector3i((_v[i] * 5000.0).round())]
		s = s.normalized() if s.length() > 0.01 else _n[i]
		_smooth.append_array([s.x, s.y, s.z, _glow])
		if round:
			_n[i] = s
	_part = _v.size()


## A rod from a to b, ra thick at a and rb at b (0: pointed).
func cone(a: Vector3, b: Vector3, ra: float, rb: float, col: Color, sides := 7) -> void:
	var axis := b - a
	if axis.length() < 0.0005:
		return
	axis = axis.normalized()
	var u := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var w := axis.cross(u)
	for i in sides:
		var d0 := u * cos(TAU * i / sides) + w * sin(TAU * i / sides)
		var d1 := u * cos(TAU * (i + 1) / sides) + w * sin(TAU * (i + 1) / sides)
		var out := d0 + d1
		_tri(a + d0 * ra, a + d1 * ra, b + d0 * rb, out, col)
		_tri(a + d1 * ra, b + d1 * rb, b + d0 * rb, out, col)
		_tri(a, a + d0 * ra, a + d1 * ra, -axis, col)
		_tri(b, b + d0 * rb, b + d1 * rb, axis, col)
	_end_part()


## A rod through several points, thinning from ra to rb.
func bent(pts: Array, ra: float, rb: float, col: Color, sides := 7) -> void:
	var n := pts.size() - 1
	for i in n:
		cone(pts[i], pts[i + 1], lerpf(ra, rb, float(i) / n), lerpf(ra, rb, float(i + 1) / n), col, sides)


## A ball (`scl`: its size along each axis), optionally turned.
func ball(pos: Vector3, scl: Vector3, col: Color, seg := 10, turn := Basis.IDENTITY) -> void:
	var rings := maxi(3, seg / 2 + 1)
	var at := func(i: int, j: int) -> Vector3:
		var th := PI * i / rings
		var ph := TAU * (j + 0.5 * (i % 2)) / seg
		return Vector3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
	for i in rings:
		for j in seg:
			var q := [at.call(i, j), at.call(i, j + 1), at.call(i + 1, j), at.call(i + 1, j + 1)]
			var order := [0, 1, 2, 1, 3, 2] if i % 2 == 1 else [0, 1, 3, 0, 3, 2]
			for t in [0, 3]:
				var a: Vector3 = q[order[t]]
				var b: Vector3 = q[order[t + 1]]
				var c: Vector3 = q[order[t + 2]]
				_tri(pos + turn * (a * scl * 0.5), pos + turn * (b * scl * 0.5), pos + turn * (c * scl * 0.5),
						turn * ((a + b + c) / scl), col)
	_end_part()


## The upper part of a ball as overlapping, wavy ridges of armour, like roof tiles.
## `drop` is how far down it hangs (0.5: to the middle).
func ridged_dome(c: Vector3, scl: Vector3, rows: int, drop: float, col: Color) -> void:
	const SEG := 40
	var at := func(row: float, j: int, out: float) -> Vector3:
		var ph := TAU * j / SEG
		var sag := (sin(ph * 9.0) * 0.6 + sin(ph * 4.0 + 1.0) * 0.4) * 0.16 * minf(row, 1.0)
		var th := PI * drop * clampf((row + sag) / rows, 0.0, 1.1)
		# Squarer than a ball, so the sides hang down like a coat.
		var s := pow(sin(minf(th, PI * 0.5)), 0.85)
		return c + Vector3(s * cos(ph), cos(th), s * sin(ph)) * scl * 0.5 * out
	for i in rows:
		for j in SEG:
			var a: Vector3 = at.call(i, j, 0.955 if i > 0 else 1.0)
			var b: Vector3 = at.call(i, j + 1, 0.955 if i > 0 else 1.0)
			var d: Vector3 = at.call(i + 1, j, 1.015)
			var e: Vector3 = at.call(i + 1, j + 1, 1.015)
			var f: Vector3 = at.call(i + 1, j, 0.955)
			var g: Vector3 = at.call(i + 1, j + 1, 0.955)
			var out := (d + e) * 0.5 - c
			_tri(a, b, d, out, col)
			_tri(b, e, d, out, col)
			var under := col.darkened(0.7)       # The dark step below each ridge
			under.a = 1.0
			_tri(d, e, f, Vector3.DOWN, under)
			_tri(e, g, f, Vector3.DOWN, under)
		_end_part(false)


## A flat plate (fin, wing, leaf): its outline as points around the first one.
func plate(pts: Array, thick: float, col: Color, back := Color.TRANSPARENT) -> void:
	var mid := Vector3.ZERO
	for p in pts:
		mid += p / pts.size()
	var n := Vector3.ZERO
	for i in pts.size():
		n += (pts[i] - mid).cross(pts[(i + 1) % pts.size()] - mid)
	n = n.normalized()
	var h := n * thick * 0.5
	for i in pts.size():
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[(i + 1) % pts.size()]
		_tri(mid + h, a + h, b + h, n, col)
		_tri(mid - h, a - h, b - h, -n, col if back.a == 0.0 else back)
		var side := (a + b) * 0.5 - mid
		_tri(a + h, b + h, a - h, side, col)
		_tri(b + h, b - h, a - h, side, col)
	_end_part(false)


# ---------------------------------------------------------------- melted rods

## Distance from p to the rod r = [a, b, radius at a, radius at b, colour].
static func rod_distance(p: Vector3, r: Array) -> float:
	var a: Vector3 = r[0]
	var ab: Vector3 = r[1] - a
	var l2 := ab.length_squared()
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
	return p.distance_to(a + ab * t) - lerpf(r[2], r[3], t)


## Where a line from `from` (inside the rods) along `dir` leaves them.
static func surface(rods: Array, from: Vector3, dir: Vector3) -> Vector3:
	var p := from
	for i in 24:
		var d := FAR
		for r in rods:
			d = minf(d, rod_distance(p, r))
		if d > -0.002:
			break
		p += dir * maxf(-d, 0.004)
	return p


## The rods melted into one skin (surface nets on a coarse grid). `blend` is
## how far joints are filled in, `cell` the size of a facet.
func skin(rods: Array, blend: float, cell: float) -> void:
	var pad := blend + cell * 2.0
	var box := AABB(rods[0][0], Vector3.ZERO)
	for r in rods:
		for e in 2:
			var rad: float = r[2 + e] + pad
			box = box.merge(AABB(r[e] - Vector3.ONE * rad, Vector3.ONE * rad * 2.0))
	var o := box.position
	var nx := ceili(box.size.x / cell) + 1
	var ny := ceili(box.size.y / cell) + 1
	var nz := ceili(box.size.z / cell) + 1
	var sy := nx
	var sz := nx * ny
	var f := PackedFloat32Array()
	f.resize(nx * ny * nz)
	f.fill(FAR)
	for r in rods:      # Each rod only touches the grid points near it
		var a: Vector3 = r[0]
		var b: Vector3 = r[1]
		var ra: float = r[2]
		var rb: float = r[3]
		var ab := b - a
		var inv := 1.0 / maxf(ab.length_squared(), 1e-9)
		var reach := Vector3.ONE * (maxf(ra, rb) + pad)
		var lo := Vector3i(((a.min(b) - reach - o) / cell).floor()).clamp(Vector3i.ZERO, Vector3i(nx - 1, ny - 1, nz - 1))
		var hi := Vector3i(((a.max(b) + reach - o) / cell).ceil()).clamp(Vector3i.ZERO, Vector3i(nx - 1, ny - 1, nz - 1))
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var i := lo.x + y * sy + z * sz
				var p := o + Vector3(lo.x, y, z) * cell
				for x in range(lo.x, hi.x + 1):
					var t := clampf((p - a).dot(ab) * inv, 0.0, 1.0)
					var d := p.distance_to(a + ab * t) - ra - (rb - ra) * t
					var g := f[i]
					var h := maxf(blend - absf(d - g), 0.0)
					f[i] = minf(d, g) - h * h * 0.25 / blend
					p.x += cell
					i += 1
	# One corner per grid cube the skin passes through.
	var corner := {}
	var offs := [0, 1, sy, sy + 1, sz, sz + 1, sz + sy, sz + sy + 1]
	var edges := [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]
	for z in nz - 1:
		for y in ny - 1:
			for x in nx - 1:
				var i := x + y * sy + z * sz
				if f[i] > cell * 2.0:
					continue
				var inside := 0
				for k in 8:
					if f[i + offs[k]] < 0.0:
						inside += 1
				if inside == 0 or inside == 8:
					continue
				var sum := Vector3.ZERO
				var cnt := 0
				for e in edges:
					var d0 := f[i + offs[e[0]]]
					var d1 := f[i + offs[e[1]]]
					if (d0 < 0.0) == (d1 < 0.0):
						continue
					var p0 := Vector3(e[0] & 1, (e[0] >> 1) & 1, e[0] >> 2)
					var p1 := Vector3(e[1] & 1, (e[1] >> 1) & 1, e[1] >> 2)
					sum += p0.lerp(p1, d0 / (d0 - d1))
					cnt += 1
				corner[i] = o + (Vector3(x, y, z) + sum / cnt) * cell
	# A patch of two facets across every grid line the skin crosses.
	var step := [1, sy, sz]
	for i in corner:
		for ax in 3:
			var s0 := f[i] < 0.0
			if s0 == (f[i + step[ax]] < 0.0):
				continue
			var u: int = step[(ax + 1) % 3]
			var w: int = step[(ax + 2) % 3]
			if not (corner.has(i - u) and corner.has(i - w) and corner.has(i - u - w)):
				continue
			var q := [corner[i], corner[i - u], corner[i - u - w], corner[i - w]]
			var out := Vector3.ZERO
			out[ax] = 1.0 if s0 else -1.0
			if q[0].distance_squared_to(q[2]) > q[1].distance_squared_to(q[3]):
				q = [q[1], q[2], q[3], q[0]]
			for t in [[0, 1, 2], [0, 2, 3]]:
				var a: Vector3 = q[t[0]]
				var b: Vector3 = q[t[1]]
				var c: Vector3 = q[t[2]]
				var m := (a + b + c) / 3.0
				var best := FAR
				var col := Color.WHITE
				for r in rods:
					var d := rod_distance(m, r)
					if d < best:
						best = d
						col = r[4]
				_tri(a, b, c, out, col)
	_end_part()


# ---------------------------------------------------------------- result

func is_empty() -> bool:
	return _v.is_empty()


func bounds() -> AABB:
	var box := AABB(_v[0], Vector3.ZERO)
	for p in _v:
		box = box.expand(p)
	return box


func mesh() -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = _v
	arr[Mesh.ARRAY_NORMAL] = _n
	arr[Mesh.ARRAY_COLOR] = _c
	arr[Mesh.ARRAY_CUSTOM0] = _smooth
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return m


## Adds the mesh to `parent`, with its outline.
func add_to(parent: Node3D, glass := false) -> void:
	if is_empty():
		return
	var m := mesh()
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = glass_material() if glass else skin_material()
	parent.add_child(mi)
	if glass:
		return
	var rim := MeshInstance3D.new()
	rim.mesh = m
	rim.material_override = outline_material()
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(rim)
