extends RefCounted
## The marks disasters leave on the land: scorched ground, ash and lava, craters,
## mud, cracked earth, snow. Drawn by the terrain shader (SCAR_GLSL) from a short
## list of places. A mark spreads while its disaster plays out, then heals over
## several minutes of viewing. The newest MAX_SCARS are kept.

const MAX_SCARS := 32
const HEAL_S := 900.0              ## Real seconds until a mark has healed
const COOL_S := 180.0              ## Real seconds until lava and embers stop glowing

## Disaster kind -> ground pattern in the shader, how dark it gets, how long it lasts
## (share of HEAL_S) and how much of it glows.
const LOOKS := {
	"wildfire": {"mode": 0, "strength": 0.92, "lasts": 0.7, "heat": 0.8},
	"volcano": {"mode": 1, "strength": 0.95, "lasts": 1.3, "heat": 1.0},
	"impact": {"mode": 2, "strength": 0.95, "lasts": 1.5, "heat": 1.0},
	"flood": {"mode": 3, "strength": 0.85, "lasts": 0.4, "heat": 0.0},
	"drought": {"mode": 4, "strength": 0.85, "lasts": 0.6, "heat": 0.0},
	"blizzard": {"mode": 5, "strength": 0.9, "lasts": 0.25, "heat": 0.0},
	"landslide": {"mode": 6, "strength": 0.9, "lasts": 1.0, "heat": 0.0},
	"quake": {"mode": 6, "strength": 0.7, "lasts": 0.8, "heat": 0.0},
	"storm": {"mode": 7, "strength": 0.75, "lasts": 0.6, "heat": 0.0},
}

## Added to the terrain shader. d: unit direction in the planet's own frame.
const SCAR_GLSL := """
uniform int scar_count = 0;
uniform vec4 scar_place[32];   // xyz = centre (unit vector), w = reach (radians)
uniform vec4 scar_look[32];    // x = pattern, y = strength, z = how far it has spread, w = heat

float scar_hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float scar_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(scar_hash(i), scar_hash(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(scar_hash(i + vec3(0.0, 1.0, 0.0)), scar_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
			mix(mix(scar_hash(i + vec3(0.0, 0.0, 1.0)), scar_hash(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(scar_hash(i + vec3(0.0, 1.0, 1.0)), scar_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

void add_scars(vec3 d, inout vec3 ground, inout vec3 glow) {
	for (int i = 0; i < scar_count; i++) {
		vec4 place = scar_place[i];
		float u = length(d - place.xyz) / place.w;
		if (u > 1.2) {
			continue;
		}
		vec4 look = scar_look[i];
		vec3 q = (d + 3.0) * (4.0 / place.w);
		float n = scar_noise(q);
		float fine = scar_noise(q * 3.7);
		float a = 1.0 - smoothstep(look.z - 0.25, look.z, u + 0.4 * (n - 0.5));
		a *= smoothstep(0.0, 0.1, look.z) * look.y;
		float crack = 1.0 - smoothstep(0.02, 0.07, abs(n - 0.5));
		vec3 c;
		vec3 hot = vec3(0.0);
		int mode = int(look.x + 0.5);
		if (mode == 0) {          // Burnt: soot with embers
			c = mix(vec3(0.012, 0.01, 0.009), vec3(0.07, 0.055, 0.045), fine);
			hot = vec3(1.0, 0.25, 0.03) * smoothstep(0.68, 0.85, fine) * 0.9;
		} else if (mode == 1) {   // Ash, with lava running from the vent
			c = mix(vec3(0.03, 0.028, 0.03), vec3(0.11, 0.105, 0.105), fine);
			float lava = max(crack * (1.0 - smoothstep(0.35, 0.65, u)), 1.0 - smoothstep(0.05, 0.13, u));
			c = mix(c, vec3(0.02, 0.012, 0.01), lava);
			hot = vec3(1.0, 0.22, 0.02) * lava * 1.6;
		} else if (mode == 2) {   // Crater: molten floor, pale rim, scorched ejecta
			c = mix(vec3(0.03, 0.022, 0.018), vec3(0.16, 0.12, 0.09), fine * smoothstep(0.35, 0.9, u));
			float rim = exp(-pow((u - 0.33) / 0.05, 2.0));
			c = mix(c, vec3(0.4, 0.34, 0.27), rim * 0.8);
			hot = vec3(1.0, 0.3, 0.05) * (1.0 - smoothstep(0.1, 0.28, u)) * (0.4 + 0.8 * fine);
		} else if (mode == 3) {   // Mud with standing water
			c = mix(vec3(0.13, 0.085, 0.045), vec3(0.03, 0.09, 0.15), smoothstep(0.45, 0.6, n));
		} else if (mode == 4) {   // Baked, cracked earth
			c = mix(vec3(0.42, 0.28, 0.13), vec3(0.09, 0.05, 0.025), crack);
		} else if (mode == 5) {   // Deep snow
			c = mix(vec3(0.72, 0.78, 0.86), vec3(0.9), fine);
		} else if (mode == 6) {   // Torn-up ground and fissures
			c = mix(vec3(0.17, 0.1, 0.055), vec3(0.02, 0.013, 0.01), crack);
		} else {                  // Flattened forest
			c = mix(vec3(0.12, 0.1, 0.05), vec3(0.2, 0.16, 0.09), fine);
		}
		ground = mix(ground, c, a);
		glow = glow * (1.0 - a) + hot * a * look.w;
	}
}
"""

var _list: Array = []      ## {"dir","reach","look","wait","grow","age"}


## A disaster of `kind` marks the ground within `reach` radians of dir, spreading
## over `grow` real seconds after waiting `wait`.
func add(dir: Vector3, reach: float, kind: String, grow: float, wait := 0.0) -> void:
	if not LOOKS.has(kind):
		return
	if _list.size() >= MAX_SCARS:
		_list.pop_front()
	_list.append({"dir": dir.normalized(), "reach": maxf(reach, 0.01), "look": LOOKS[kind],
			"wait": wait, "grow": maxf(grow, 0.1), "age": 0.0})


func clear(mat: ShaderMaterial) -> void:
	_list.clear()
	mat.set_shader_parameter("scar_count", 0)


func count() -> int:
	return _list.size()


## Spreads and heals the marks (delta: real seconds) and hands them to the terrain shader.
func advance(delta: float, mat: ShaderMaterial) -> void:
	if _list.is_empty():
		return
	var place := PackedVector4Array()
	var looks := PackedVector4Array()
	var kept: Array = []
	for s in _list:
		s["age"] += delta
		var t: float = s["age"] - s["wait"]
		var look: Dictionary = s["look"]
		var after := maxf(t - float(s["grow"]), 0.0)
		var heal := after / (HEAL_S * float(look["lasts"]))
		if heal >= 1.0:
			continue
		kept.append(s)
		var grown := sqrt(clampf(t / float(s["grow"]), 0.0, 1.0))   # Fast at first, then creeping
		var d: Vector3 = s["dir"]
		place.append(Vector4(d.x, d.y, d.z, s["reach"]))
		looks.append(Vector4(look["mode"], float(look["strength"]) * (1.0 - heal * heal), grown,
				float(look["heat"]) * clampf(1.0 - after / COOL_S, 0.0, 1.0)))
	_list = kept
	var n := place.size()
	place.resize(MAX_SCARS)
	looks.resize(MAX_SCARS)
	mat.set_shader_parameter("scar_place", place)
	mat.set_shader_parameter("scar_look", looks)
	mat.set_shader_parameter("scar_count", n)
