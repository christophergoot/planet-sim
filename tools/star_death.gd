extends Node3D
## The end of a Sun-like star, for the film (tools/movie_director.gd). The simulation stops
## when the star runs out of hydrogen; this plays what comes next as a script: red giant,
## helium flash, second red giant, planetary nebula, white dwarf. The star's brightness, size
## and temperature follow the Sun's future as modelled by Schröder & Smith (2008); they are
## drawn at true size in the planet's sky once the star is big.

const PlanetConfig = preload("res://scripts/planet_config.gd")

const LENGTH_S := 118.0
const NEBULA_S := 84.0          ## The view from outside ...
const CINDER_S := 102.0         ## ... and back to the planet
const SHED_S := 73.0            ## The envelope is gone: the bare core shines
## Seconds into the scene, billions of years after the hydrogen ran out (for the Sun),
## brightness, radius, surface temperature (K), mass left. All relative to the Sun.
const STAR := [
	[0.0, 0.0, 1.85, 1.4, 5750.0, 1.0],
	[10.0, 1.2, 2.7, 2.3, 4950.0, 1.0],
	[20.0, 2.0, 34.0, 9.5, 4550.0, 0.99],
	[30.0, 2.13, 400.0, 62.0, 3500.0, 0.92],
	[40.0, 2.167, 2730.0, 256.0, 2700.0, 0.67],
	[46.0, 2.1671, 2730.0, 256.0, 2700.0, 0.67],
	[50.0, 2.168, 54.0, 11.2, 4670.0, 0.67],
	[56.0, 2.27, 60.0, 12.0, 4600.0, 0.67],
	[64.0, 2.30, 3000.0, 170.0, 3100.0, 0.60],
	[71.0, 2.3001, 4200.0, 185.0, 3000.0, 0.56],
	[73.5, 2.30011, 4200.0, 1.5, 30000.0, 0.54],
	[77.0, 2.30012, 3500.0, 0.1, 100000.0, 0.54],
	[101.9, 2.3002, 200.0, 0.02, 100000.0, 0.54],
	[102.0, 4.3, 0.0005, 0.012, 7000.0, 0.54],
	[118.0, 4.3, 0.0005, 0.012, 7000.0, 0.54],
]

const NOISE := """
float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
			mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
			mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec3(3.1, 1.7, 5.3);
		a *= 0.5;
	}
	return s;
}
"""

## Everything in the sky but the stars: drawn on the inside of a big sphere around the camera.
const SKY := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 star_dir = vec3(1.0, 0.0, 0.0);
uniform vec3 side = vec3(0.0, 0.0, 1.0);
uniform vec3 up = vec3(0.0, 1.0, 0.0);
uniform vec3 star_color = vec3(1.0);
uniform float ang = 0.01;       // The star's radius in the sky (radians)
uniform float giant = 0.0;      // 0 = sharp and even, 1 = boiling, ragged and dim at the edge
uniform float glare = 1.0;
uniform float clock = 0.0;
uniform float flash = 0.0;
uniform float shell[3];         // Radius of each gas shell in the sky (radians), 0 = none
uniform float shell_light[3];
uniform float veil = 0.0;       // Glowing gas all round
varying vec3 dir;
%s
void vertex() {
	dir = VERTEX;
}
void fragment() {
	vec3 d = normalize(dir);
	float theta = acos(clamp(dot(d, star_dir), -1.0, 1.0));
	vec2 flat_d = vec2(dot(d, side), dot(d, up));
	vec2 az = flat_d / max(length(flat_d), 1.0e-5);
	vec3 light = vec3(0.0);
	float cover = 0.0;
	float r = theta / ang;
	if (giant > 0.01 && r < 1.3) {
		r += giant * 0.035 * (fbm(vec3(az * 5.0, clock * 0.25)) - 0.47);
	}
	float soft = max(0.0015 / ang, 0.008 + 0.02 * giant);
	float disc = 1.0 - smoothstep(1.0 - soft, 1.0 + soft, r);
	if (disc > 0.0) {
		float mu = sqrt(max(1.0 - r * r, 0.0));
		vec3 c = star_color * mix(1.25, 0.45 + 0.85 * pow(mu, 0.7), giant);
		if (giant > 0.01) {
			vec3 p = vec3(az * r, mu);
			float cells = fbm(p * 3.2 + vec3(0.0, clock * 0.07, clock * 0.05));
			float fine = fbm(p * 11.0 + vec3(clock * 0.12, cells * 2.0, 0.0));
			float heat = smoothstep(0.28, 0.68, cells * 0.7 + fine * 0.3);
			c *= mix(1.0, 0.45 + 1.0 * heat, giant);
			c += giant * vec3(0.42, 0.12, 0.012) * pow(heat, 3.0) * mu;
		}
		light += c * disc;
		cover = disc;
	}
	// Glare and streamers
	float out_r = max(theta - ang, 0.0);
	float g = glare * (0.55 * exp(-out_r / (0.02 + 0.10 * ang)) + 0.28 * exp(-out_r / (0.07 + 0.35 * ang)));
	if (giant > 0.01 && out_r < 1.2) {
		float wisp = fbm(vec3(az * 3.0, theta * 3.0 - clock * 0.18));
		g *= mix(1.0, 0.35 + 1.5 * wisp, giant);
	}
	light += star_color * g * (1.0 - disc);
	// Shells of gas on their way out
	for (int i = 0; i < 3; i++) {
		if (shell[i] > 0.0 && shell_light[i] > 0.001) {
			float w = 0.05 + 0.16 * shell[i];
			float x = (theta - shell[i]) / w;
			if (abs(x) < 3.0) {
				float n = fbm(d * 5.0 + vec3(float(i) * 7.0, 0.0, clock * 0.05));
				float lines = fbm(vec3(az * 9.0, theta * 2.0 + float(i) * 3.0));
				float body = exp(-x * x * 1.6) * smoothstep(0.25, 0.75, n * 0.6 + lines * 0.45);
				vec3 tone = mix(vec3(0.15, 0.75, 0.72), vec3(1.0, 0.28, 0.16), smoothstep(-0.9, 0.7, x));
				light += tone * body * shell_light[i] * 1.5;
			}
		}
	}
	if (veil > 0.001) {
		float a = fbm(d * 2.6 + vec3(0.0, clock * 0.02, 0.0));
		float b = fbm(d * 6.5 + vec3(a * 2.5, 3.0, clock * 0.03));
		float body = smoothstep(0.34, 0.78, a * 0.55 + b * 0.5);
		light += veil * body * mix(vec3(0.95, 0.24, 0.20), vec3(0.16, 0.72, 0.74), smoothstep(0.35, 0.6, a));
	}
	light += vec3(0.86, 0.93, 1.0) * flash * (0.02 + 1.4 * exp(-theta / 0.38));
	float m = max(light.r, max(light.g, light.b));
	cover = clamp(max(cover, m), 0.0, 1.0);
	ALBEDO = light / max(cover, 1.0e-4);
	ALPHA = cover;
}
"""

## The nebula from a light year or so away.
const NEBULA := """
shader_type canvas_item;
uniform float grow = 1.0;
uniform float clock = 0.0;
uniform float aspect = 1.7778;
%s
void fragment() {
	vec2 p = (UV - 0.5) * vec2(aspect, 1.0) * 2.0;
	float turn = 0.45;
	p = mat2(vec2(cos(turn), -sin(turn)), vec2(sin(turn), cos(turn))) * p;
	vec3 c = vec3(0.004, 0.006, 0.013);
	// Stars
	for (int k = 0; k < 3; k++) {
		float f = 16.0 + 15.0 * float(k);
		vec2 q = p * f;
		vec2 cell = floor(q);
		float h = hash(vec3(cell, float(k) * 3.7));
		if (h > 0.72) {
			vec2 at = vec2(hash(vec3(cell, 1.3)), hash(vec3(cell, 2.9))) * 0.7 + 0.15;
			float l = length(q - cell - at) / f;
			float size = 0.0011 + 0.0016 * pow(hash(vec3(cell, 5.1)), 6.0);
			c += mix(vec3(1.0, 0.8, 0.6), vec3(0.7, 0.82, 1.0), hash(vec3(cell, 8.8))) * exp(-l * l / (size * size)) * (h - 0.6) * 2.4;
		}
	}
	vec2 e = p * vec2(0.86, 1.06) / grow;
	float r = length(e);
	vec2 az = e / max(r, 1.0e-4);
	float warp = fbm(vec3(e * 2.4, 4.0)) - 0.47;
	float rr = r + warp * 0.26;
	float thread = fbm(vec3(az * 15.0, rr * 2.2));
	float knots = fbm(vec3(az * 5.0, rr * 6.0 + 2.0));
	float clumps = fbm(vec3(e * 7.0, 9.0));
	float fine = fbm(vec3(e * 19.0, 1.0));
	float tex = 0.35 + 1.1 * smoothstep(0.25, 0.75, thread * 0.45 + clumps * 0.35 + fine * 0.3);
	float inside = exp(-pow(rr / 0.40, 2.0) * 1.2) * 0.34;
	float ring = exp(-pow((rr - 0.43) / 0.115, 2.0));
	float rim = exp(-pow((rr - 0.56) / 0.085, 2.0));
	float halo = exp(-pow((rr - 0.80) / 0.17, 2.0)) * smoothstep(0.38, 0.72, knots * 0.6 + thread * 0.5);
	vec3 gas = vec3(0.10, 0.42, 0.62) * inside * (0.6 + 0.8 * clumps);
	gas += vec3(0.16, 0.80, 0.72) * ring * tex * 0.85;
	gas += vec3(1.00, 0.50, 0.16) * exp(-pow((rr - 0.51) / 0.06, 2.0)) * tex * 0.45;
	gas += vec3(0.98, 0.16, 0.13) * rim * tex * 0.85;
	gas += vec3(0.62, 0.10, 0.16) * halo * 0.55;
	// Dark threads pointing at the star
	gas *= 1.0 - 0.55 * smoothstep(0.55, 0.72, fbm(vec3(az * 26.0, rr * 1.4))) * smoothstep(0.25, 0.45, rr);
	c += gas * (1.05 - 0.12 * grow);
	float s = length(p);
	c += vec3(0.75, 0.88, 1.0) * (1.6 * exp(-s * s / 0.00004) + 0.35 * exp(-s / 0.018));
	c += vec3(0.6, 0.8, 1.0) * 0.28 * (exp(-abs(p.x) / 0.0016) * exp(-abs(p.y) / 0.05) + exp(-abs(p.y) / 0.0016) * exp(-abs(p.x) / 0.05));
	COLOR = vec4(pow(1.0 - exp(-c * 1.35), vec3(0.86)), 1.0);
}
"""

## Added to the planet's own shader: scorched rock, and lava in the low ground and the cracks.
const MOLTEN_UNIFORMS := """
uniform float scorch = 0.0;
uniform float molten = 0.0;
uniform vec3 star_local = vec3(1.0, 0.0, 0.0);
"""
const MOLTEN_BODY := """
	if (scorch > 0.0) {
		vec3 md = normalize(life_dir);
		ALBEDO = mix(ALBEDO, vec3(0.045, 0.036, 0.034) * (0.6 + 1.6 * fbm(md * 9.0)), scorch * 0.9);
		if (molten > 0.0) {
			float n1 = fbm(md * 7.0);
			float crack = 1.0 - smoothstep(0.0, 0.07, abs(fbm(md * 13.0 + n1) - 0.47));
			float low = 1.0 - smoothstep(-0.55 * depth_km, 0.5 * peak_km, lat_elev.y + (n1 - 0.5) * 0.8 * depth_km);
			float noon = smoothstep(-0.7, 0.6, dot(md, star_local));
			float heat = clamp(molten * (0.55 + 0.75 * noon), 0.0, 1.2);
			float lava = clamp(max(smoothstep(1.0 - heat, 1.25 - heat, low), crack * heat * 0.8), 0.0, 1.0);
			EMISSION += mix(vec3(0.55, 0.035, 0.004), vec3(1.0, 0.36, 0.05), lava * heat) * lava * (0.6 + 0.6 * fbm(md * 23.0));
		}
	}
"""

var main: Node
var cfg
var years_scale := 1.0           ## This star's lifespan over the Sun's
var nebula: CanvasLayer
var _nebula_mat := ShaderMaterial.new()
var _sky := MeshInstance3D.new()
var _mat := ShaderMaterial.new()
var _keys: Array = []
var _ready_for_end := false
var state := {}


func _init() -> void:
	var ball := SphereMesh.new()
	ball.radius = 2400.0
	ball.height = 4800.0
	_sky.mesh = ball
	var sh := Shader.new()
	sh.code = SKY % NOISE
	_mat.shader = sh
	_mat.render_priority = -10
	_sky.material_override = _mat
	_sky.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sky.visible = false
	add_child(_sky)
	nebula = CanvasLayer.new()
	nebula.layer = 19
	nebula.visible = false
	add_child(nebula)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var ns := Shader.new()
	ns.code = NEBULA % NOISE
	_nebula_mat.shader = ns
	rect.material = _nebula_mat
	nebula.add_child(rect)


## Gives the planet's ground its lava. The app's shader stays as it is.
func prepare(main_scene: Node) -> void:
	main = main_scene
	cfg = main.cfg
	years_scale = cfg.star_lifetime_s() / (PlanetConfig.SUN_LIFETIME_YR * PlanetConfig.YEAR_S)
	var code: String = main._planet_mat.shader.code
	var at := code.find("void fragment()")
	code = code.insert(at, MOLTEN_UNIFORMS + NOISE)
	code = code.insert(code.rfind("}"), MOLTEN_BODY)
	var sh := Shader.new()
	sh.code = code
	main._planet_mat.shader = sh
	_keys = STAR.duplicate(true)


## Film seconds into the scene -> the star and what it does to the planet.
func at(t: float) -> Dictionary:
	if state.is_empty():     # Start from the star the simulation left
		_keys[0][2] = cfg.star_luminosity_solar()
		_keys[0][3] = cfg.star_radius_solar()
		_keys[0][4] = cfg.star_temperature_k()
		_keys[1][2] = maxf(_keys[1][2], _keys[0][2] * 1.4)
	var i := 0
	while i < _keys.size() - 2 and t >= _keys[i + 1][0]:
		i += 1
	var a: Array = _keys[i]
	var b: Array = _keys[i + 1]
	var f := clampf((t - a[0]) / (b[0] - a[0]), 0.0, 1.0)
	var s := {"gyr": lerpf(a[1], b[1], f) * years_scale}
	s["light"] = exp(lerpf(log(a[2]), log(b[2]), f))
	s["radius"] = exp(lerpf(log(a[3]), log(b[3]), f))
	s["temp"] = exp(lerpf(log(a[4]), log(b[4]), f))
	# The dying star throbs
	var throb := smoothstep(62.0, 66.0, t) * (1.0 - smoothstep(71.0, 72.0, t)) * sin((t - 62.0) * 2.6)
	s["radius"] *= 1.0 + 0.09 * throb
	s["light"] *= 1.0 + 0.25 * throb
	# A lighter star holds its planets less tightly: the orbit widens
	s["orbit"] = cfg.orbit_au / lerpf(a[5], b[5], f)
	s["planet_k"] = 278.5 * pow(s["light"] * 0.9, 0.25) / sqrt(s["orbit"])
	# Until the air is gone it keeps the ground as hot as the simulation left it
	s["felt_k"] = lerpf(maxf(main._climate["t_global"], s["planet_k"]), s["planet_k"], smoothstep(16.0, 29.0, t))
	state = s
	return s


## Sets the scene for film second t. Call before the globe is posed.
func play(t: float) -> void:
	var s := at(t)
	var outside := t >= NEBULA_S and t < CINDER_S
	nebula.visible = outside
	_sky.visible = not outside
	main._sun._disc.visible = false
	if outside:
		var f := (t - NEBULA_S) / (CINDER_S - NEBULA_S)
		_nebula_mat.set_shader_parameter("grow", lerpf(0.42, 1.12, 1.0 - pow(1.0 - f, 1.7)))
		_nebula_mat.set_shader_parameter("clock", t)


## The sky and the light, once the camera stands where it should.
func light_up(t: float) -> void:
	var s := state
	var dir: Vector3 = main._sun._disc.position.normalized()
	var side := dir.cross(Vector3.UP).normalized()
	_sky.position = main._camera.global_position
	var real := asin(clampf(float(s["radius"]) * PlanetConfig.SOLAR_RADIUS / (float(s["orbit"]) * PlanetConfig.AU), 0.0, 1.0))
	var ang := maxf(real * lerpf(4.0, 1.0, smoothstep(0.02, 0.35, real)), 0.0035)
	var giant := smoothstep(4.0, 60.0, s["radius"])
	var c := PlanetConfig.blackbody_color(float(s["temp"]) * lerpf(1.0, 0.8, giant)).srgb_to_linear()
	var col := Vector3(c.r, c.g, c.b) / maxf(c.r, maxf(c.g, c.b))
	_mat.set_shader_parameter("star_dir", dir)
	_mat.set_shader_parameter("side", side)
	_mat.set_shader_parameter("up", side.cross(dir).normalized())
	_mat.set_shader_parameter("star_color", col)
	_mat.set_shader_parameter("ang", ang)
	_mat.set_shader_parameter("giant", giant)
	_mat.set_shader_parameter("clock", t)
	var bare := smoothstep(SHED_S, SHED_S + 3.0, t)
	_mat.set_shader_parameter("glare", lerpf(1.0, 1.5, bare) if t < CINDER_S else 0.55)
	_mat.set_shader_parameter("flash", 1.1 * exp(-pow((t - SHED_S) / (0.45 if t < SHED_S else 0.75), 2.0)))
	var r := PackedFloat32Array()
	var l := PackedFloat32Array()
	for start: float in [65.5, 69.0, SHED_S - 0.3]:
		var age := t - start
		r.append(0.0 if age <= 0.0 else ang * 0.6 + 0.04 + 0.22 * age + 0.018 * age * age)
		l.append(smoothstep(0.0, 1.0, age) * (1.0 - smoothstep(7.0, 11.0, age)) * (1.3 if start > 70.0 else 0.8))
	_mat.set_shader_parameter("shell", r)
	_mat.set_shader_parameter("shell_light", l)
	_mat.set_shader_parameter("veil", 0.42 * smoothstep(SHED_S + 1.0, SHED_S + 7.0, t) if t < CINDER_S else 0.0)
	var k: float = s["planet_k"]
	main._planet_mat.set_shader_parameter("scorch", smoothstep(550.0, 1100.0, k) if t < 46.0 else 1.0)
	main._planet_mat.set_shader_parameter("molten", maxf(smoothstep(850.0, 1750.0, k), 0.38 * smoothstep(38.0, 42.0, t) * (1.0 - smoothstep(60.0, 66.0, t))))
	var hot := PackedFloat32Array()      # No snow any more
	hot.resize(18)
	hot.fill(1000.0)
	if t > 6.0:
		main._planet_mat.set_shader_parameter("band_temp", hot)
	main._planet_mat.set_shader_parameter("star_local", main._planet_pivot.global_basis.inverse() * dir)
	var sun: DirectionalLight3D = main._sun.light
	sun.light_color = Color(col.x, col.y, col.z).linear_to_srgb()
	sun.light_energy = 1.3 * clampf(pow(float(s["light"]), 0.16), 0.55, 2.6) if t < CINDER_S else 2.2
