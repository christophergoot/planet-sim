extends MeshInstance3D
## Clouds, rain storms and snow squalls drawn over the planet.
##
## A thin sphere that turns with the planet. Each latitude band has a cloud
## cover and a storm strength (Weather.sky_at); a noise field breaks them into
## cloud banks that drift east or west with the trade winds and westerlies.
## Where the storm is strong the clouds turn dark and heavy, rain (or snow)
## streaks fall from them, and lightning flickers in the warm ones.

const Weather = preload("res://scripts/weather.gd")

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

uniform vec3 sun_dir = vec3(1.0, 0.0, 0.0);   // World space
uniform float band_cover[18];
uniform float band_storm[18];
uniform float band_snow[18];
uniform float drift = 0.0;     // Cloud drift clock (radians of wind)
uniform float clock = 0.0;     // Seconds, for rain and lightning
uniform float bright = 1.0;    // Cloud brightness (thick air: whiter)
uniform vec3 rain_tint : source_color = vec3(0.42, 0.45, 0.53);

varying vec3 local_pos;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i + vec3(0, 0, 0)), hash(i + vec3(1, 0, 0)), f.x),
			mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
			mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float a = 0.5;
	float s = 0.0;
	for (int k = 0; k < 5; k++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec3(7.1, 3.3, 5.7);
		a *= 0.5;
	}
	return s;
}

// A band array value at a latitude (radians), smoothly between band centres.
float band_value(float arr[18], float lat) {
	float x = clamp(degrees(lat) / 10.0 + 8.5, 0.0, 17.0);
	int i = int(floor(x));
	int j = min(i + 1, 17);
	return mix(arr[i], arr[j], x - float(i));
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 p = normalize(local_pos);
	float lat = asin(clamp(p.y, -1.0, 1.0));
	float cover = band_value(band_cover, lat);
	float storm = band_value(band_storm, lat);
	float snow = band_value(band_snow, lat);

	// Winds blow clouds west in the tropics and east in mid-latitudes.
	float wind = -cos(lat * 3.0) * drift;
	float c = cos(wind);
	float s = sin(wind);
	vec3 q = vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);

	// Cloud banks, stretched along the wind.
	float n = cover > 0.0 ? fbm(q * vec3(5.0, 8.0, 5.0)) : 0.0;
	float edge = 1.0 - cover;
	float cloud = smoothstep(edge - 0.02, edge + 0.22, n + 0.12);
	cloud *= smoothstep(0.0, 0.12, cover);

	// Storm cells: big swirls, a few hundred km across.
	float cell = storm > 0.0 ? fbm(q * 3.2 + vec3(2.0)) : 0.0;
	float cell_mask = smoothstep(0.46, 0.60, cell) * storm;
	cloud = max(cloud, cell_mask);

	// Lighting from the star, plus a faint glow on the night side.
	vec3 nw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float sun = dot(nw, normalize(sun_dir));
	float lit = clamp(sun * 0.9 + 0.15, 0.04, 1.0);

	vec3 white = vec3(0.98, 0.99, 1.0) * bright;
	vec3 dark = rain_tint;
	vec3 col = mix(white, dark, clamp(cell_mask * 1.3, 0.0, 1.0));
	col = mix(col, vec3(0.88, 0.92, 0.98), cell_mask * snow * 0.7);
	col *= lit;

	// Rain: thin streaks falling under the storm cell, easier to see near the limb.
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float limb = 1.0 - ndv;
	float streak = 0.0;
	if (cell_mask > 0.0) {
		vec3 sp = q * 260.0;
		streak = vnoise(vec3(sp.x, sp.y * 0.12 + clock * 2.4 * (1.0 - 0.5 * snow), sp.z));
		streak = smoothstep(0.78, 0.95, streak);
	}
	float rain = streak * cell_mask * (0.25 + 0.75 * limb);
	col = mix(col, mix(vec3(0.62, 0.70, 0.85), vec3(1.0), snow) * max(lit, 0.2), rain * 0.8);

	// Lightning in warm storms: flickers in a cell for a moment, then moves on.
	float slot = floor(clock * 2.0);
	vec3 cellid = floor(q * 14.0);
	float bolt = step(0.985, hash(cellid + vec3(slot * 0.37, 0.0, slot * 0.11)))
			* step(0.5, fract(clock * 2.0 * 3.0)) * cell_mask * (1.0 - snow);
	// A soft glow within the cell (it ends before the cell's sides, which would show as a square).
	bolt *= 1.0 - smoothstep(0.05, 0.5, length(fract(q * 14.0) - 0.5));
	col += vec3(0.9, 0.9, 1.0) * bolt * 1.5;

	ALBEDO = col;
	ALPHA = clamp(cloud * 0.9 + rain * 0.5 + bolt, 0.0, 0.95);
}
"""

var _sphere := SphereMesh.new()
var _mat := ShaderMaterial.new()
var _clock := 0.0
var _drift := 0.0


func _init() -> void:
	name = "Clouds"
	_sphere.radial_segments = 128
	_sphere.rings = 64
	mesh = _sphere
	var sh := Shader.new()
	sh.code = SHADER
	_mat.shader = sh
	# The sea is transparent too and shares this centre, so force the clouds over it.
	_mat.render_priority = 1
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for key in ["band_cover", "band_storm", "band_snow"]:
		var z := PackedFloat32Array()
		z.resize(Weather.BANDS)
		_mat.set_shader_parameter(key, z)


## r: the shell's radius, just above the highest peak.
func set_radius(r: float) -> void:
	_sphere.radius = r
	_sphere.height = 2.0 * r


## sky: Weather.sky_at(). cfg: PlanetConfig, for brightness and visibility.
func configure(cfg, sky: Dictionary) -> void:
	_mat.set_shader_parameter("band_cover", sky["cover"])
	_mat.set_shader_parameter("band_storm", sky["storm"])
	_mat.set_shader_parameter("band_snow", sky["snow"])
	# Thick air makes whiter clouds; thin air has barely any.
	_mat.set_shader_parameter("bright", clampf(0.85 + 0.2 * log(maxf(cfg.pressure_atm, 0.01)) / log(10.0), 0.6, 1.1))
	var any := false
	for v in sky["cover"]:
		if v > 0.01:
			any = true
			break
	visible = any and cfg.pressure_atm > 0.00604


func set_sun_direction(dir: Vector3) -> void:
	_mat.set_shader_parameter("sun_dir", dir)


## dt: real seconds since the last frame. Clouds drift slowly in real time.
func advance(dt: float) -> void:
	_clock = fmod(_clock + dt, 1000.0)
	_drift = fmod(_drift + dt * 0.012, TAU * 1000.0)
	_mat.set_shader_parameter("clock", _clock)
	_mat.set_shader_parameter("drift", _drift)
