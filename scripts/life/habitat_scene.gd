extends Node3D
## Where the 3D picture of a species is taken: a dark blue plain at night, with a cyan
## light glowing on the ground, clumps of tube plants, rocks and pale fans around a
## clearing, and tall spires fading into the mist. Land has bare trunks, the sea floor
## kelp and coral. The creature stands at the origin.

const LowPoly = preload("res://scripts/life/low_poly.gd")
const CreatureModel = preload("res://scripts/life/creature_model.gd")

const MOON := Color("#c3d3ff")
const MOON_DIR := Vector3(0.62, 0.95, 0.42)  ## Towards the light
const GLOW := Color("#4fd0ff")
const GLOW_AT := Vector3(-1.25, 0.0, -0.95)  ## The light on the ground
const CLEARING := 5.2                    ## Nothing tall stands closer (the camera stays inside)

const NOISE := "
float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
"
const GROUND := "
shader_type spatial;
uniform vec4 haze : source_color;
uniform vec4 glow : source_color;
uniform vec3 glow_at;
varying vec3 at;
" + NOISE + "
float relief(vec2 p) {
	return noise(p * vec2(1.6, 3.4)) * 0.5 + noise(p * vec2(4.0, 9.0) + 7.0) * 0.3 + noise(p * vec2(13.0, 24.0)) * 0.2;
}
void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 p = at.xz;
	float h = relief(p);
	vec2 e = vec2(0.03, 0.0);
	vec3 n = normalize(vec3(h - relief(p + e.xy), 0.075, h - relief(p + e.yx)));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	float drift = noise(p * 0.45 + 3.0);
	vec3 col = mix(vec3(0.050, 0.075, 0.135), vec3(0.14, 0.195, 0.31), smoothstep(0.25, 0.8, drift * 0.6 + h * 0.5));
	// Pale grains of grit.
	vec2 g = p * vec2(9.0, 15.0);
	float r = length(fract(g) - 0.5 - (vec2(hash(floor(g)), hash(floor(g) + 5.0)) - 0.5) * 0.6);
	float grit = step(0.88, hash(floor(g) + 11.0)) * (1.0 - smoothstep(0.05, 0.17, r));
	col = mix(col, vec3(0.42, 0.50, 0.68), grit * 0.6);
	float d = length(p);
	float mist = smoothstep(4.0, 20.0, d);
	float pool = length((p - glow_at.xz) * vec2(0.8, 1.0));
	ALBEDO = col * (1.0 - mist);
	EMISSION = haze.rgb * mist + glow.rgb * (exp(-pool * pool * 3.2) * 0.75 + exp(-pool * 1.7) * 0.16) * (0.45 + 0.9 * h);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"
const SKY := "
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform vec4 haze : source_color;
varying vec3 dir;
" + NOISE + "
void vertex() {
	dir = normalize(VERTEX);
}
void fragment() {
	vec3 d = normalize(dir);
	float a = atan(d.z, d.x);
	// (cos and sin of the angle, so the mist has no seam)
	vec2 round = vec2(cos(a), sin(a)) * 2.2;
	float cloud = noise(round + vec2(0.0, d.y * 5.0)) * 0.65 + noise(round * 2.3 + vec2(d.y * 9.0, 4.0)) * 0.35;
	float height = clamp(d.y, 0.0, 1.0);
	vec3 col = mix(haze.rgb, vec3(0.0016, 0.0025, 0.009), smoothstep(0.0, 0.42, height));
	ALBEDO = col * mix(1.0, 0.35 + 1.3 * cloud, smoothstep(0.0, 0.06, height));
}
"
## Specks face the camera; those right in front of it are left out.
const SPECK := "
shader_type spatial;
render_mode unshaded, shadows_disabled;
void vertex() {
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float size = 0.010 * smoothstep(1.4, 2.6, -c.z);
	POSITION = PROJECTION_MATRIX * vec4(c + vec3(VERTEX.xy * size, 0.0), 1.0);
}
void fragment() {
	ALBEDO = vec3(0.27, 0.45, 0.72);
}
"

var _props: Node3D
var _kind := -1        ## What is standing there: 1 land, 0 sea


func _init() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = LowPoly.HAZE
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#6480c4")
	env.ambient_light_energy = 0.42
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var moon := DirectionalLight3D.new()
	moon.light_color = MOON
	moon.light_energy = 1.1
	moon.shadow_enabled = true
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	moon.directional_shadow_max_distance = 14.0
	moon.shadow_bias = 0.04
	moon.shadow_normal_bias = 1.2
	moon.shadow_blur = 2.0
	moon.transform = Transform3D(Basis.looking_at(-MOON_DIR.normalized(), Vector3.UP), Vector3.ZERO)
	add_child(moon)
	var lamp := OmniLight3D.new()
	lamp.light_color = GLOW
	lamp.light_energy = 2.2
	lamp.omni_range = 2.6
	lamp.position = GLOW_AT + Vector3(0, 0.35, 0)
	add_child(lamp)
	var plane := PlaneMesh.new()
	plane.size = Vector2(90, 90)
	add_child(_shaded(plane, GROUND, {"haze": LowPoly.HAZE, "glow": GLOW, "glow_at": GLOW_AT}))
	var dome := SphereMesh.new()
	dome.radius = 45.0
	dome.height = 90.0
	add_child(_shaded(dome, SKY, {"haze": LowPoly.HAZE}))
	add_child(_specks())


static func _shaded(mesh: Mesh, code: String, params: Dictionary) -> MeshInstance3D:
	var sh := Shader.new()
	sh.code = code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	for k in params:
		mat.set_shader_parameter(k, params[k])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Dresses the scene for a land or a sea species.
func dress(land: bool) -> void:
	if _kind == int(land):
		return
	_kind = int(land)
	if _props != null:
		_props.queue_free()
	_props = Node3D.new()
	add_child(_props)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11 if land else 7
	var art := LowPoly.new()
	var placed: Array[Vector2] = []
	for i in 300:
		if placed.size() >= 30:
			break
		var p := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(CLEARING, 13.0)
		if placed.any(func(o: Vector2) -> bool: return o.distance_to(p) < 1.7):
			continue
		placed.append(p)
		var at := Vector3(p.x, 0, p.y)
		match placed.size() % 5:
			0, 1:
				_tubes(art, at, rng)
			2:
				_fans(art, at, rng)
			3:
				if land:
					_trunk(art, at, rng)
				else:
					_kelp(art, at, rng)
			_:
				_mound(art, at, rng)
	# Spires, no more than shapes in the mist.
	for k in 17:
		var p := Vector2.from_angle(TAU * (k + rng.randf() * 0.7) / 17.0) * rng.randf_range(14.0, 19.0)
		var h := rng.randf_range(3.0, 9.0)
		var w := rng.randf_range(0.7, 1.4)
		var at := Vector3(p.x, -0.2, p.y)
		var lean := Vector3(rng.randf_range(-0.5, 0.5), 0, rng.randf_range(-0.5, 0.5))
		art.bent([at, at + lean * 0.4 + Vector3(0, h * 0.45, 0), at + lean + Vector3(0, h * 0.85, 0), at + lean * 1.4 + Vector3(0, h, 0)],
				w, w * 0.2, Color("#05070f"), 7)
	for i in 34:      # Loose stones
		var p := Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.5, 8.0)
		var s := rng.randf_range(0.03, 0.13)
		art.ball(Vector3(p.x, s * 0.1, p.y), Vector3(s * 1.7, s * 0.8, s * 1.2), Color(0.24, 0.28, 0.42, 0.6), 8,
				Basis(Vector3.UP, rng.randf() * TAU))
	# The glowing sprig that lights the ground.
	for k in 7:
		var d := Vector3(cos(k * 2.4), 0, sin(k * 2.4)) * (0.03 + 0.012 * k)
		var tip := GLOW_AT + d * 2.2 + Vector3(0, 0.34 - 0.025 * k, 0)
		art.bent([GLOW_AT + d * 0.3, GLOW_AT + d + Vector3(0, 0.17, 0), tip], 0.012, 0.007, Color("#5f86b8"), 5)
		art.glowing(true)
		art.ball(tip, Vector3.ONE * 0.045, Color("#c8f4ff"), 7)
		art.glowing(false)
	_props.add_child(CreatureModel.halo(GLOW_AT + Vector3(0, 0.25, 0), 1.5, Color(GLOW, 0.8)))
	art.add_to(_props)


## A clump of banded tubes, some with a feathery crown.
static func _tubes(art: LowPoly, p: Vector3, rng: RandomNumberGenerator) -> void:
	for k in rng.randi_range(6, 11):
		var d := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1))
		var from := p + d * 0.28
		var h := rng.randf_range(0.7, 1.9)
		var tip := from + d * h * 0.35 + Vector3(0, h, 0)
		var r := rng.randf_range(0.06, 0.1)
		var rings := int(h / 0.13)
		for i in rings:      # Each band flares over the next
			var a := from.lerp(tip, float(i) / rings) + d * 0.08 * sin(PI * i / rings)
			var b := from.lerp(tip, (i + 1.0) / rings) + d * 0.08 * sin(PI * (i + 1.0) / rings)
			art.cone(a, b, r * 0.86, r * 1.08, Color("#41597c") if i % 2 == 0 else Color("#2d4164"), 8)
		if k % 3 == 0:
			for j in 6:
				var e := Vector3(cos(j * 1.05), 0.8, sin(j * 1.05)) * 0.13
				art.cone(tip, tip + e, 0.018, 0.006, Color("#a9c6e0"), 4)
		else:
			art.cone(tip, tip + Vector3(0, 0.006, 0), r * 0.8, r * 0.8, Color("#0c1428"), 8)


## Lacy pale fans on short stalks.
static func _fans(art: LowPoly, p: Vector3, rng: RandomNumberGenerator) -> void:
	for f in rng.randi_range(2, 4):
		var from := p + Vector3(rng.randf_range(-0.8, 0.8), 0, rng.randf_range(-0.8, 0.8))
		var across := Vector3.RIGHT.rotated(Vector3.UP, rng.randf() * PI)
		var h := rng.randf_range(0.35, 0.8)
		var col := Color("#8d9cc0")
		art.cone(from, from + Vector3(0, h * 0.3, 0), 0.02, 0.014, col, 5)
		for j in 9:
			var u := (j - 4) / 4.0
			var tip := from + across * u * h * 0.42 + Vector3(0, h * (1.0 - 0.45 * u * u), 0)
			art.bent([from + Vector3(0, h * 0.25, 0), from + across * u * h * 0.36 + Vector3(0, h * 0.55, 0), tip], 0.009, 0.006, col, 4)
			art.ball(tip, Vector3.ONE * 0.03, Color("#c4d2ea"), 6)


## Low slabs of rock with coral lumps.
static func _mound(art: LowPoly, p: Vector3, rng: RandomNumberGenerator) -> void:
	for k in 4:
		var q := p + Vector3(rng.randf_range(-0.7, 0.7), 0.05 * k, rng.randf_range(-0.7, 0.7))
		art.ball(q, Vector3(rng.randf_range(0.6, 1.3), rng.randf_range(0.18, 0.4), rng.randf_range(0.5, 1.0)),
				Color(0.19, 0.22, 0.36, 0.3), 11, Basis(Vector3.UP, rng.randf() * TAU))
	for k in 3:
		var q := p + Vector3(rng.randf_range(-0.9, 0.9), 0.1, rng.randf_range(-0.9, 0.9))
		var s := rng.randf_range(0.15, 0.36)
		art.ball(q, Vector3(s * 1.4, s, s * 1.2), Color(0.55, 0.42, 0.66, 0.7), 10)


static func _trunk(art: LowPoly, p: Vector3, rng: RandomNumberGenerator) -> void:
	var r := rng.randf_range(0.12, 0.2)
	var top := p + Vector3(rng.randf_range(-0.8, 0.8), rng.randf_range(2.4, 4.5), rng.randf_range(-0.8, 0.8))
	var bark := Color(0.17, 0.21, 0.34, 0.4)
	art.bent([p + Vector3(0, -0.05, 0), p.lerp(top, 0.12), p.lerp(top, 0.6), top], r * 1.5, r * 0.3, bark, 8)
	for k in 4:
		var from := p.lerp(top, rng.randf_range(0.35, 0.95))
		var d := Vector3.RIGHT.rotated(Vector3.UP, rng.randf() * TAU) * rng.randf_range(0.4, 1.0)
		art.bent([from, from + d * 0.6 + Vector3(0, 0.12, 0), from + d + Vector3(0, 0.5, 0)], r * 0.4, 0.01, bark, 6)


static func _kelp(art: LowPoly, p: Vector3, rng: RandomNumberGenerator) -> void:
	var weed := Color("#2c4666")
	for s in 3:
		var pts := []
		var h := rng.randf_range(1.8, 4.2)
		var phase := rng.randf() * TAU
		var from := p + Vector3(rng.randf_range(-0.4, 0.4), 0, rng.randf_range(-0.4, 0.4))
		for i in 9:
			pts.append(from + Vector3(sin(phase + i * 0.8) * 0.12, h * i / 8.0, cos(phase + i * 0.7) * 0.12))
		art.bent(pts, 0.035, 0.015, weed, 5)
		for i in range(1, 9):
			var d := Vector3(cos(phase + i * 2.1), 0.0, sin(phase + i * 2.1))
			var at: Vector3 = pts[i]
			var w := d.cross(Vector3.UP) * 0.07
			art.plate([at, at + d * 0.2 + w + Vector3(0, 0.12, 0), at + d * 0.55 + Vector3(0, 0.08, 0),
					at + d * 0.2 - w + Vector3(0, 0.12, 0)], 0.012, weed)


## Dust, or marine snow, drifting in the dark.
static func _specks() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = 60
	p.lifetime = 16.0
	p.preprocess = 16.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(4, 1.2, 4)
	p.position = Vector3(0, 1.8, 0)
	p.direction = Vector3(0.6, -0.5, 0.3)
	p.spread = 40.0
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = 0.03
	p.initial_velocity_max = 0.1
	p.mesh = QuadMesh.new()
	var sh := Shader.new()
	sh.code = SPECK
	var mat := ShaderMaterial.new()
	mat.shader = sh
	p.material_override = mat
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p
