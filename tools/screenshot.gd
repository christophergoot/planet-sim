extends SceneTree
## Renders the real scene (needs a display: run under xvfb-run) and saves a
## screenshot after life has run for a while.
##   xvfb-run godot -s tools/screenshot.gd -- --out shot.png [--frames N] [--mode 1|2] [--delay-myr 0] [--tree 1|dead] [--card 1] [--earth 1] [--speed-myr 1]
## --card opens the species card for the living species with the longest ancestry (use with --tree).

var _main: Node
var _frames := 0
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
		_main._bio_cfg.origin_delay_years = float(_args.get("delay-myr", "0")) * 1.0e6
		_main._bio_cfg.origin_chance_per_myr = 1.0e6
		if _args.has("earth"):
			_main._panel._on_reset()
		_main._lock_in()
		_main._set_speed(float(_args.get("speed-myr", "1")) * 1.0e6 * 365.25 * 86400.0)
		_main._life_panel._mode.select(int(_args.get("mode", "1")))
	if _frames == int(_args.get("frames", "300")) - 5 and _args.has("tree"):
		_main._life_panel.set_tree_visible(true)
		var tree = _main._life_panel._tree
		var rect: Rect2 = tree.get_global_rect()
		var ev := InputEventMouseMotion.new()
		ev.position = rect.size * Vector2(0.97, 0.4)
		tree._gui_input(ev)
		if _args["tree"] == "dead":
			_main._life_panel._dead_btn.pressed.emit()
	if _frames == int(_args.get("frames", "300")) - 2 and _args.has("card"):
		var b = _main._life_panel._b
		var best := -1
		var best_d := -1
		for id in b.reg.living:
			var d := 0
			var c: int = b.reg.parent[id]
			while c >= 0:
				d += 1
				c = b.reg.parent[c]
			if d > best_d:
				best_d = d
				best = id
		_main._life_panel.open_rename(best, Vector2(500, 200))
	if _frames == int(_args.get("frames", "300")):
		var img := root.get_viewport().get_texture().get_image()
		img.save_png(_args.get("out", "user://shot.png"))
		print("saved ", _args.get("out"), " at ", _main._life_panel._status.text)
		return true
	return false
