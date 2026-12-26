extends SceneTree
## Causes one disaster of every kind on land in view of the camera in the real
## scene, prints the event log, and saves pictures of the globe as they play out.
## Needs a display: run under xvfb-run.
##   xvfb-run godot -s tools/disasters_shot.gd -- --out shot [--speed-yr 1] [--skip 30] [--water 20]
## --skip: seconds the animations are moved on between the pictures (shot_0.png, ...).

const KINDS := [["volcano", 3], ["impact", 2], ["wildfire", 2], ["flood", 1], ["drought", 1],
		["blizzard", 1], ["landslide", 2], ["hurricane", 4], ["tsunami", 4]]
const SHOTS := 5

var _main: Node
var _frames := 0
var _shot := 0
var _args := {}


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for i in range(0, a.size() - 1):
		if a[i].begins_with("--"):
			_args[a[i].substr(2)] = a[i + 1]
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 3:
		_main._bio_cfg = _main._bio_cfg.duplicate()
		_main._bio_cfg.origin_delay_years = 0.0
		_main._bio_cfg.origin_chance_per_myr = 1.0e6
		_main._panel._on_reset()
		if _args.has("water"):
			_main.cfg.water_percent = float(_args["water"])
			_main._regenerate_planet()
		_main._lock_in()
		_main._set_speed(5.0e6 * 365.25 * 86400.0)
	elif _frames == 60:
		_main._set_speed(float(_args.get("speed-yr", "0.0001")) * 365.25 * 86400.0)
		_main._life_panel._mode.select(0)
		_face_the_sun()
	elif _frames == 62:
		_cause()
		_main._paused = true   # Disasters play on; the daylight stays
	elif _frames > 62 and (_frames - 62) % 8 == 0:
		root.get_viewport().get_texture().get_image().save_png("%s_%d.png" % [_args.get("out", "user://shot"), _shot])
		_shot += 1
		if _shot >= SHOTS:
			for e in _main._events:
				print(e)
			return true
		var skip := float(_args.get("skip", "30"))
		for p in _main._playing:
			p["node"]._process(skip)
		_main._scars.advance(skip, _main._planet_mat)
	return false


## Turns the planet (the camera goes with it) so the side in view is in daylight.
func _face_the_sun() -> void:
	var best := 0.0
	var best_dot := -INF
	for i in 36:
		_main._spin_angle = TAU * i / 36.0
		_main._update_camera()
		var lit: float = _main._camera.global_position.normalized().dot(_main._sun.light.global_transform.basis.z)
		if lit > best_dot:
			best_dot = lit
			best = _main._spin_angle
	_main._spin_angle = best
	_main._planet_pivot.rotation.y = best
	_main._update_camera()


## Spreads the disasters over the land that faces the camera, far apart.
func _cause() -> void:
	var b = _main._biosphere
	var view: Vector3 = _main._planet_pivot.global_transform.basis.inverse() * _main._camera.global_position.normalized()
	var used: Array = []
	for k in KINDS:
		var best := Vector3.ZERO
		var best_score := -INF
		for t in b.grid.count:
			var d: Vector3 = b.grid.dirs[t]
			if d.dot(view) < 0.6 or (b.env.is_ocean[t] == 1) != (k[0] == "tsunami"):
				continue
			var near := 1.0
			for u in used:
				near = minf(near, d.angle_to(u))
			if near > best_score:
				best_score = near
				best = d
		used.append(best)
		_main._hazard_armed = {"kind": k[0], "level": k[1]}
		_main._fire_hazard(_main._camera.unproject_position(_main._planet_pivot.global_transform * (best * _main._vis_radius())))
