extends RefCounted
## The look of a predator cell: a big, soft, solid blob in its species' colour, with a dark
## outline, dithered shading lit from the top left and one large nucleus. In the cell scene
## a shader draws it, so that its skin can wobble, fold in round a prey cell, close over it
## and pinch in two; image() is the same cell at rest, for portraits.

const Genome = preload("res://scripts/life/genome.gd")

const SIZE := 2.5                ## Body radius, in those of the cells it hunts
const LOBE := 0.78               ## Size of each daughter relative to the mother
const ROOM := 10.0               ## Scene pixels round the body that its folds may need

## All lengths are picture pixels from the middle of the rectangle it is drawn on.
const SHADER := "
shader_type canvas_item;
render_mode unshaded;
uniform float half_size = 32.0;
uniform float radius = 24.0;
uniform float wobble = 0.0;      // Its own clock
uniform vec2 drift = vec2(0.0);  // Which way it swims, longer when faster (0..1)
uniform vec2 split = vec2(0.0);  // From the middle to one daughter
uniform float lobe = 1.0;        // Size of the daughters
uniform vec2 prey = vec2(0.0);
uniform float fold = 0.0;        // Radius of the skin round the prey
uniform float mouth = 0.0;       // Half width of the gap the prey came in by
uniform vec4 tint : source_color = vec4(1.0);
uniform float shown = 1.0;

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x * 7.13);
}

float smin(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

float blob(vec2 p, float r, float phase) {
	float a = atan(p.y, p.x);
	float w = wobble + phase;
	float s = 1.0 + 0.045 * sin(2.0 * a + w * 0.9) + 0.035 * sin(3.0 * a - w * 0.7 + 1.0);
	// Longer along its way, blunter at the front
	float along = length(p) > 0.01 ? dot(normalize(p), drift) : 0.0;
	s += 0.16 * along * along - 0.07 * dot(drift, drift) - 0.04 * along;
	return length(p) - r * s;
}

vec3 shade(vec2 p, float d, vec3 mid) {
	vec3 light = mix(mid, vec3(1.0, 0.95, 0.75), 0.33);
	vec3 dark = mid * 0.74;
	float s = dot(p / radius, vec2(-0.707)) ;
	if (d > -1.5) {
		return mid * 0.36;
	}
	if (d > -2.5 && s > 0.3) {
		return mix(light, vec3(1.0, 1.0, 0.85), 0.5);
	}
	float n = hash(p + 200.0);
	float t = s + (n - 0.5) * 0.42;
	vec3 c = t > 0.3 ? light : (t < -0.42 ? dark : mid);
	return n > 0.994 ? light : c;
}

void fragment() {
	vec2 p = floor(UV * half_size * 2.0) - half_size + 0.5;
	float gap = length(split);
	float d;
	vec2 near = p;
	if (gap > 0.1) {
		float side = dot(p, split) < 0.0 ? -1.0 : 1.0;
		near = p - split * side;
		float a = blob(p - split, radius * lobe, 0.0);
		float b = blob(p + split, radius * lobe, 2.0 * smoothstep(0.0, radius * 0.3, gap));
		d = smin(a, b, max(radius * 0.7 * (1.0 - smoothstep(radius * 0.5, radius * 0.95, gap)), 0.01));
	} else {
		d = blob(p, radius, 0.0);
	}
	if (fold > 0.5) {
		d = smin(d, length(p - prey) - fold, radius * 0.5);
	}
	if (mouth > 0.0) {
		// The way in: a groove from the prey straight out through the skin.
		vec2 out_dir = normalize(prey);
		vec2 q = p - prey;
		float groove = length(q - out_dir * max(dot(q, out_dir), 0.0)) - mouth;
		d = -smin(-d, groove, radius * 0.5);   // Rounded lips
	}
	if (d > 0.0) {
		discard;
	}
	vec3 mid = tint.rgb;
	vec3 c = shade(near, d, mid);
	// The nucleus hangs back a little as it swims.
	vec2 core = near + drift * radius * 0.16 - vec2(0.0, radius * 0.08);
	float r = radius * lobe * 0.27;
	float l = length(core);
	if (l < r && d < -2.5) {
		c = l > r - 1.0 ? mid * 0.36 : (core.x + core.y < 0.0 ? mid * 0.68 : mid * 0.5);
	}
	COLOR = vec4(c, shown);
}
"

static var _shader: Shader


## Whether a species is drawn as a soft cell: single cells that hunt other cells.
static func is_soft(reg, id: int) -> bool:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var t: Dictionary = sh.get("tiers", {})
	return not t.is_empty() and int(t.get("scale", 0)) == 0 and int(t.get("role", 0)) == Genome.Role.PREDATOR


static func material() -> ShaderMaterial:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	var m := ShaderMaterial.new()
	m.shader = _shader
	return m


## The body's colour: the species' own, a little calmer.
static func body_color(col: Color) -> Color:
	return Color.from_hsv(col.h, col.s * 0.82, col.v * 0.97)


## Distance of its outline at an angle, in body radii, at rest.
static func outline(a: float) -> float:
	return 1.0 + 0.045 * sin(2.0 * a) + 0.035 * sin(3.0 * a + 1.0)


## The cell at rest, (2r+3) pixels square.
static func image(r: int, col: Color) -> Image:
	var d := 2 * r + 3
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var mid := body_color(col)
	var light := mid.lerp(Color(1.0, 0.95, 0.75), 0.33)
	var line := Color(mid.r * 0.36, mid.g * 0.36, mid.b * 0.36)
	var rad := r * 0.94
	var edge := maxf(r / 20.0, 1.0)
	for y in d:
		for x in d:
			var p := Vector2(x, y) + Vector2(0.5, 0.5) - Vector2(d, d) * 0.5
			var gap := rad * outline(p.angle()) - p.length()
			if gap < 0.0:
				continue
			var s := (-p.x - p.y) * 0.707 / rad
			var t := s + (float(absi(hash(Vector2i(x, y))) % 100) / 100.0 - 0.5) * 0.42
			var c := light if t > 0.3 else (mid.darkened(0.26) if t < -0.42 else mid)
			var core := p - Vector2(0.0, rad * 0.08)
			if gap < edge:
				c = line
			elif gap < edge * 2.0 and s > 0.3:
				c = light.lerp(Color(1.0, 1.0, 0.85), 0.5)
			elif core.length() < rad * 0.27:
				c = line if core.length() > rad * 0.27 - edge * 0.7 else mid.darkened(0.32 if core.x + core.y < 0.0 else 0.5)
			img.set_pixel(x, y, c)
	return img
