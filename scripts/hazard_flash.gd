extends Node3D
## What a disaster looks like on the globe. Each kind has its own animation, drawn
## on the planet's surface and in the air above it:
##   volcano   glowing vent, lava fountain, rising ash plume and a spreading ash fall
##   impact    white flash, shock rings, a burst of ejecta and a dust cloud
##   quake     rings of shaking spreading over the surface
##   wildfire  flickering flames spreading over the burn, under a column of smoke
##   storm     a spiral hurricane with an eye that turns and travels along its track
##   flood     a spreading blue wash with ripples, under rain
##   drought   baked, cracking ground with dust blowing over it
##   blizzard  whiteout streaks and blowing snow
##   landslide a slumping brown scar, tumbling debris and a dust cloud
## The surface patterns come from one shader on a spherical cap, so they follow
## the curve of the planet whatever their size.

## How much slower than its natural pace (LOOKS "life") a disaster plays out.
const SLOWDOWN := 30.0
## Flames, rain, smoke and spinning clouds keep moving, but gently: slowed by
## this much only, or they would look frozen.
const FLOW_SLOWDOWN := 4.0

const CAP_RINGS := 28
const CAP_SEGMENTS := 72
const SURFACE_LIFT := 1.012              ## Cap radius over the planet's (clears mountains)

## Per kind: life (s, before SLOWDOWN), surface pattern mode, colour, additive blending.
## Modes: 0 glow, 1 rings, 2 spiral, 3 flames, 4 snow streaks, 5 cracked ground.
const LOOKS := {
	"volcano": {"life": 7.0, "mode": 0, "color": Color(1.0, 0.35, 0.08, 0.9), "add": true},
	"impact": {"life": 5.5, "mode": 1, "color": Color(1.0, 0.85, 0.5, 0.95), "add": true},
	"quake": {"life": 4.5, "mode": 1, "color": Color(0.5, 0.9, 1.0, 0.9), "add": true},
	"wildfire": {"life": 10.0, "mode": 3, "color": Color(1.0, 0.4, 0.05, 1.0), "add": true},
	"storm": {"life": 11.0, "mode": 2, "color": Color(0.92, 0.96, 1.0, 0.95), "add": false},
	"flood": {"life": 8.0, "mode": 0, "color": Color(0.3, 0.62, 1.0, 0.7), "add": false},
	"drought": {"life": 10.0, "mode": 5, "color": Color(0.8, 0.6, 0.28, 0.85), "add": false},
	"blizzard": {"life": 9.0, "mode": 4, "color": Color(0.95, 0.98, 1.0, 0.9), "add": false},
	"landslide": {"life": 6.0, "mode": 0, "color": Color(0.5, 0.33, 0.18, 0.85), "add": false},
}

const SURFACE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, BLEND;

uniform float reach = 0.1;
uniform float radius = 6.4;
uniform vec4 col : source_color = vec4(1.0);
uniform float prog = 0.0;
uniform float t = 0.0;
uniform int mode = 0;
uniform float seed = 0.0;
varying vec2 uvv;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	float a = UV.x * reach;
	float az = UV.y * 6.2831853;
	VERTEX = vec3(sin(a) * cos(az), cos(a), sin(a) * sin(az)) * radius;
	uvv = UV;
}

void fragment() {
	float u = uvv.x;
	float az = uvv.y * 6.2831853;
	vec2 q = vec2(cos(az), sin(az)) * u * 9.0;
	float a = 0.0;
	vec3 c = col.rgb;
	if (mode == 0) {
		// A glow that swells and fades, with a ragged edge.
		float edge = 1.0 - smoothstep(0.55 + 0.4 * prog, 1.0, u + 0.18 * (noise(q + seed) - 0.5));
		a = edge * (0.55 + 0.45 * pow(1.0 - u, 2.0));
		c = mix(c, vec3(1.0, 0.85, 0.5), pow(1.0 - u, 3.0) * (1.0 - prog) * float(col.r > 0.9));
	} else if (mode == 1) {
		// Rings of shaking or shock racing outwards.
		float f = 0.0;
		for (int i = 0; i < 3; i++) {
			float p = prog * 1.5 - float(i) * 0.2;
			float r = clamp(p, 0.0, 1.0);
			float w = 0.035 + 0.05 * r;
			f += exp(-pow((u - r) / w, 2.0)) * (1.0 - r) * step(0.0, p);
		}
		f += pow(max(1.0 - u * 4.0, 0.0), 2.0) * (1.0 - smoothstep(0.0, 0.25, prog));   // The first flash
		a = f;
		c = mix(c, vec3(1.0), clamp(f * 0.6, 0.0, 1.0));
	} else if (mode == 2) {
		// A hurricane: spiral arms around a clear eye.
		float r = u;
		float ang = az + r * 8.0 - t * 2.2 * (1.2 - 0.6 * r);
		float arms = 0.5 + 0.5 * cos(ang * 2.0 + 2.5 * noise(vec2(r * 5.0, seed)));
		float body = pow(1.0 - r, 0.7) * smoothstep(0.05, 0.14, r);
		float wall = exp(-pow((r - 0.1) / 0.04, 2.0));
		float ragged = 0.6 + 0.4 * noise(vec2(az * 3.0 + t, r * 9.0));
		// Dark rain bands between bright cloud arms, so it shows up even over snow and cloud.
		float shade = 0.35 + 0.65 * arms;
		a = (shade * body * ragged + 0.8 * wall) * 0.95;
		c = mix(vec3(0.16, 0.22, 0.36), vec3(1.0), pow(arms, 1.5));
		c = mix(c, vec3(0.05, 0.07, 0.12), wall * 0.8);   // The dark, clear eye wall
	} else if (mode == 3) {
		// Flames: flickering patches in a burn that grows outwards.
		float limit = 0.25 + 0.7 * smoothstep(0.0, 0.5, prog);
		float edge = 1.0 - smoothstep(limit - 0.15, limit, u + 0.15 * (noise(q * 1.3 + seed) - 0.5));
		float n = noise(q * 1.6 + vec2(t * 1.3, -t * 2.1));
		float n2 = noise(q * 3.7 - vec2(t * 2.6, t * 1.7));
		float flame = smoothstep(0.35, 0.75, 0.6 * n + 0.4 * n2 + (1.0 - u) * 0.35);
		a = edge * flame + edge * 0.25;
		c = mix(vec3(0.9, 0.12, 0.0), vec3(1.0, 0.85, 0.25), pow(flame, 2.0) * n2);
	} else if (mode == 4) {
		// Whiteout: streaks of snow streaming across the ground.
		float edge = 1.0 - smoothstep(0.6, 1.0, u);
		// Wind-blown streaks, all running the same way across the patch.
		vec2 w = vec2(q.x * 0.55 - t * 3.0, q.y * 2.6);
		float streak = smoothstep(0.5, 0.85, noise(w) * 0.7 + noise(w * 2.3 + 5.0) * 0.4);
		a = edge * (0.3 + 0.7 * streak);
		c = mix(vec3(0.7, 0.8, 0.95), vec3(1.0), streak);
	} else {
		// Cracked, baked ground: dark crack lines in a dry tan wash.
		float edge = 1.0 - smoothstep(0.65, 1.0, u + 0.12 * (noise(q + seed) - 0.5));
		float n = noise(q * 2.2 + seed);
		float crack = 1.0 - smoothstep(0.0, 0.05, abs(n - 0.5));
		float n3 = noise(q * 5.0 + seed * 3.0);
		crack += (1.0 - smoothstep(0.0, 0.04, abs(n3 - 0.5))) * 0.6;
		a = edge * (0.55 + 0.45 * clamp(crack, 0.0, 1.0));
		c = mix(c, vec3(0.18, 0.1, 0.04), clamp(crack, 0.0, 1.0));
	}
	float fade = 1.0 - smoothstep(0.65, 1.0, prog);
	float rise = smoothstep(0.0, 0.015, prog);
	ALBEDO = c;
	ALPHA = clamp(a * fade * rise * col.a, 0.0, 1.0);
}
"""

static var _shaders := {}          ## "add" / "mix" -> Shader
static var _cap_mesh: ArrayMesh
static var _soft_tex: ImageTexture

var _kind := "volcano"
var _life := 6.0
var _age := 0.0
var _mats: Array = []                  ## Surface-pattern materials (animated by time)
var _planet_r := 6.4
var _emitters: Array = []              ## {"node": CPUParticles3D, "stop": 0..1, "one_shot": bool}
var _path: Array = []                  ## Directions the effect travels along (storms)
var _seed := 0.0


## dir: unit vector in the planet's frame; planet_radius: display radius;
## size 0..1 is the event's strength; info: optional {"angle": reach in radians,
## "path": [dirs]} from the simulation.
func setup(dir: Vector3, planet_radius: float, kind: String, size: float, info := {}) -> void:
	_kind = kind if LOOKS.has(kind) else "volcano"
	_planet_r = planet_radius
	var look: Dictionary = LOOKS[_kind]
	size = clampf(size, 0.05, 1.0)
	_life = float(look["life"]) * (0.8 + 0.5 * size) * SLOWDOWN
	_seed = randf() * 50.0
	var reach := drawn_reach(float(info.get("angle", 0.012 + 0.11 * size)))
	_path = info.get("path", [])
	_orient(dir)
	_add_cap(reach, look["color"], int(look["mode"]), bool(look["add"]), 8, 1.0, 0.0)
	if _kind == "impact":
		_add_cap(reach * 1.4, Color(1.0, 0.45, 0.1, 0.5), 0, true, 7, 0.9995, 3.0)   # Scorched glow under the rings
	elif _kind == "flood":
		_add_cap(reach, Color(0.75, 0.9, 1.0, 0.8), 1, false, 9, 0.9995, 3.0)        # Ripples over the wash
	_add_particles(reach, size)


## Reach (radians) an event is drawn with: bigger than the real extent, so it
## can be seen from afar.
static func drawn_reach(angle: float) -> float:
	return clampf(angle * 1.6, 0.11, 1.2)


## Real seconds the event takes to play out.
func life_s() -> float:
	return _life


func _process(delta: float) -> void:
	_age += delta
	if _age >= _life + 7.0 * FLOW_SLOWDOWN:
		queue_free()
		return
	var p := clampf(_age / _life, 0.0, 1.0)
	for m in _mats:
		m.set_shader_parameter("prog", p)
		m.set_shader_parameter("t", _age / FLOW_SLOWDOWN)
	for e in _emitters:
		if p >= float(e["stop"]) and not e["one_shot"] and e["node"].emitting:
			e["node"].emitting = false
	if _path.size() >= 2:
		_follow_path(p)


## Basis whose +Y axis points at dir (the effect is built around +Y).
func _orient(dir: Vector3) -> void:
	var up := dir.normalized()
	var ref := Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD
	var x := up.cross(ref).normalized()
	basis = Basis(x, up, x.cross(up))


## A storm drifts along its track over most of its life.
func _follow_path(p: float) -> void:
	var f := clampf(p / 0.85, 0.0, 1.0) * float(_path.size() - 1)
	var i := mini(int(f), _path.size() - 2)
	_orient((_path[i] as Vector3).slerp(_path[i + 1], f - float(i)))


# --- Surface patterns ----------------------------------------------------------------

func _add_cap(reach: float, color: Color, mode: int, additive: bool, priority: int, lift: float, seed_shift: float) -> void:
	var cap := MeshInstance3D.new()
	cap.mesh = _get_cap_mesh()
	cap.custom_aabb = AABB(Vector3.ONE * -_planet_r * 2.0, Vector3.ONE * _planet_r * 4.0)
	cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = _get_shader(additive)
	mat.render_priority = priority
	mat.set_shader_parameter("reach", reach)
	mat.set_shader_parameter("radius", _planet_r * SURFACE_LIFT * lift)
	mat.set_shader_parameter("col", color)
	mat.set_shader_parameter("mode", mode)
	mat.set_shader_parameter("seed", _seed + seed_shift)
	cap.material_override = mat
	add_child(cap)
	_mats.append(mat)


# --- Particles -----------------------------------------------------------------------

func _add_particles(reach: float, size: float) -> void:
	var span := reach * _planet_r                       # Surface radius of the event (display units)
	var foot := minf(span, 0.2 * _planet_r) * 0.8       # Flat emission footprint (keeps it near the ground)
	var h := _planet_r * (0.07 + 0.3 * size)            # How high plumes climb
	match _kind:
		"volcano":
			_emit({"amount": 70, "life": 2.0, "vel": h / 1.6, "spread": 24.0, "size": 0.05 + 0.1 * size,
					"grow": 0.4, "ramp": [Color(1.0, 0.95, 0.5, 1.0), Color(1.0, 0.35, 0.05, 0.9), Color(0.4, 0.05, 0.0, 0.0)],
					"add": true, "radius": foot * 0.15, "stop": 0.55})
			_emit({"amount": 60, "life": 5.0, "vel": h / 4.0, "spread": 14.0, "size": 0.18 + 0.3 * size,
					"grow": 2.2, "ramp": [Color(0.22, 0.2, 0.2, 0.0), Color(0.28, 0.26, 0.25, 0.8), Color(0.5, 0.48, 0.46, 0.0)],
					"add": false, "radius": foot * 0.2, "stop": 0.6, "delay": 0.4})
		"impact":
			_emit({"amount": 120, "life": 2.4, "vel": h * 0.9, "spread": 85.0, "size": 0.04 + 0.06 * size,
					"grow": 0.5, "ramp": [Color(1.0, 0.95, 0.7, 1.0), Color(1.0, 0.5, 0.1, 0.8), Color(0.3, 0.1, 0.0, 0.0)],
					"add": true, "radius": foot * 0.05, "one_shot": true, "explosive": 0.95})
			_emit({"amount": 50, "life": 6.0, "vel": h / 5.0, "spread": 70.0, "size": 0.25 + 0.4 * size,
					"grow": 2.5, "ramp": [Color(0.4, 0.33, 0.28, 0.0), Color(0.45, 0.38, 0.32, 0.7), Color(0.5, 0.45, 0.4, 0.0)],
					"add": false, "radius": foot * 0.5, "one_shot": true, "explosive": 0.7})
		"wildfire":
			_emit({"amount": 140, "life": 1.1, "vel": h * 0.5, "spread": 12.0, "size": 0.07 + 0.08 * size,
					"grow": 0.3, "ramp": [Color(1.0, 0.85, 0.3, 0.9), Color(1.0, 0.3, 0.02, 0.8), Color(0.3, 0.05, 0.0, 0.0)],
					"add": true, "radius": foot, "stop": 0.75})
			_emit({"amount": 90, "life": 5.0, "vel": h * 0.4, "spread": 10.0, "size": 0.2 + 0.3 * size,
					"grow": 2.5, "ramp": [Color(0.12, 0.1, 0.1, 0.0), Color(0.2, 0.18, 0.17, 0.75), Color(0.42, 0.4, 0.4, 0.0)],
					"add": false, "radius": foot * 0.8, "stop": 0.8, "delay": 0.3})
		"flood":
			_emit({"amount": 220, "life": 0.7, "vel": -h * 1.1, "spread": 4.0, "size": 0.035,
					"grow": 0.0, "ramp": [Color(0.75, 0.9, 1.0, 0.0), Color(0.75, 0.9, 1.0, 0.8), Color(0.6, 0.8, 1.0, 0.0)],
					"add": true, "radius": foot, "stop": 0.8, "height": h * 0.8})
		"drought":
			_emit({"amount": 70, "life": 4.0, "vel": h * 0.08, "spread": 90.0, "size": 0.15 + 0.2 * size,
					"grow": 2.0, "ramp": [Color(0.75, 0.58, 0.32, 0.0), Color(0.78, 0.6, 0.34, 0.55), Color(0.8, 0.65, 0.4, 0.0)],
					"add": false, "radius": foot, "stop": 0.8, "sideways": 0.18})
		"blizzard":
			_emit({"amount": 220, "life": 2.2, "vel": h * 0.2, "spread": 30.0, "size": 0.045,
					"grow": 0.0, "ramp": [Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.95), Color(0.9, 0.95, 1.0, 0.0)],
					"add": false, "radius": foot, "stop": 0.8, "sideways": 0.45, "height": h * 0.3})
		"landslide":
			_emit({"amount": 70, "life": 2.2, "vel": h * 0.5, "spread": 55.0, "size": 0.05 + 0.07 * size,
					"grow": 0.6, "ramp": [Color(0.55, 0.4, 0.24, 1.0), Color(0.4, 0.28, 0.16, 0.9), Color(0.25, 0.18, 0.1, 0.0)],
					"add": false, "radius": foot * 0.3, "one_shot": true, "explosive": 0.75, "sideways": 0.12})
			_emit({"amount": 40, "life": 4.5, "vel": h / 5.0, "spread": 60.0, "size": 0.2 + 0.25 * size,
					"grow": 2.2, "ramp": [Color(0.45, 0.38, 0.3, 0.0), Color(0.5, 0.42, 0.33, 0.6), Color(0.55, 0.5, 0.45, 0.0)],
					"add": false, "radius": foot * 0.5, "one_shot": true, "explosive": 0.6})
		"storm":
			# Spray and cloud thrown off the spinning storm.
			_emit({"amount": 60, "life": 4.0, "vel": h * 0.08, "spread": 80.0, "size": 0.3 + 0.35 * size,
					"grow": 1.6, "ramp": [Color(1.0, 1.0, 1.0, 0.0), Color(0.95, 0.97, 1.0, 0.35), Color(0.9, 0.93, 1.0, 0.0)],
					"add": false, "radius": foot, "stop": 0.85})
		_:
			pass   # quake: the rings say it all


## One particle emitter, standing on the surface point (local +Y is up).
func _emit(o: Dictionary) -> void:
	var p := CPUParticles3D.new()
	p.amount = int(o["amount"])
	p.lifetime = float(o["life"])
	var one_shot: bool = o.get("one_shot", false)
	p.one_shot = one_shot
	p.speed_scale = 1.0 / (SLOWDOWN if one_shot else FLOW_SLOWDOWN)
	p.explosiveness = float(o.get("explosive", 0.0))
	p.randomness = 0.6
	p.local_coords = true
	p.position = Vector3(0.0, _planet_r * SURFACE_LIFT + float(o.get("height", 0.0)), 0.0)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = maxf(float(o["radius"]), 0.005)
	var v: float = o["vel"]
	var side: float = o.get("sideways", 0.0)
	p.direction = Vector3(side, 1.0 if v >= 0.0 else -1.0, 0.0).normalized()
	p.spread = float(o["spread"])
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = absf(v) * 0.5
	p.initial_velocity_max = absf(v) * 1.3
	p.scale_amount_min = float(o["size"]) * 1.2
	p.scale_amount_max = float(o["size"]) * 2.4
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.3))
	curve.add_point(Vector2(1.0, 0.3 + float(o["grow"])))
	p.scale_amount_curve = curve
	var grad := Gradient.new()
	var ramp: Array = o["ramp"]
	grad.set_color(0, ramp[0])
	grad.set_color(1, ramp[ramp.size() - 1])
	grad.add_point(0.4, ramp[1])
	p.color_ramp = grad
	var qm := QuadMesh.new()
	qm.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if o.get("add", false) else BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _get_soft_tex()
	mat.render_priority = 12
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	qm.material = mat
	p.mesh = qm
	add_child(p)
	var delay: float = o.get("delay", 0.0)
	if delay > 0.0:
		p.emitting = false
		get_tree().create_timer(delay).timeout.connect(func() -> void:
			if is_instance_valid(p):
				p.emitting = true)
	else:
		p.emitting = true
	_emitters.append({"node": p, "stop": float(o.get("stop", 1.0)), "one_shot": one_shot})


# --- Shared resources ----------------------------------------------------------------------

## A cap of the sphere around +Y: u (UV.x) is the angle from the pole as a share of
## the cap's reach, v (UV.y) the turn around it. The shader places the vertices.
static func _get_cap_mesh() -> ArrayMesh:
	if _cap_mesh != null:
		return _cap_mesh
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in range(CAP_RINGS + 1):
		for j in range(CAP_SEGMENTS + 1):
			var u := float(i) / float(CAP_RINGS)
			var v := float(j) / float(CAP_SEGMENTS)
			verts.append(Vector3(u, 0.0, v))   # Placeholder: the shader sets the position
			uvs.append(Vector2(u, v))
	for i in range(CAP_RINGS):
		for j in range(CAP_SEGMENTS):
			var a := i * (CAP_SEGMENTS + 1) + j
			var b := a + CAP_SEGMENTS + 1
			idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	_cap_mesh = ArrayMesh.new()
	_cap_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _cap_mesh


static func _get_shader(additive: bool) -> Shader:
	var key := "add" if additive else "mix"
	if not _shaders.has(key):
		var s := Shader.new()
		s.code = SURFACE_SHADER.replace("BLEND", "blend_add" if additive else "blend_mix")
		_shaders[key] = s
	return _shaders[key]


## A soft round blob for the particles.
static func _get_soft_tex() -> ImageTexture:
	if _soft_tex != null:
		return _soft_tex
	var n := 32
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5 - n * 0.5, y + 0.5 - n * 0.5).length() / (n * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	_soft_tex = ImageTexture.create_from_image(img)
	return _soft_tex
