extends SceneTree
## Saves frames of the cell scene (double-click view) to watch creatures divide (run under xvfb-run):
##   xvfb-run godot -s tools/cell_division_shot.gd -- --out shot --frames 200 --count 6
## Saves <out>_0.png, <out>_1.png ... a second of animation apart.

var _main: Node
var _frames := 0
var _args := {}
var _shots := 0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for i in range(0, a.size() - 1):
		if a[i].begins_with("--"):
			_args[a[i].substr(2)] = a[i + 1]
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	var end := int(_args.get("frames", "200"))
	if _frames == 3:
		_main._bio_cfg = _main._bio_cfg.duplicate()
		_main._bio_cfg.origin_delay_years = 0.0
		_main._bio_cfg.origin_chance_per_myr = 1.0e6
		_main._lock_in()
		_main._set_speed(1.0e6 * 365.25 * 86400.0)
		_main._life_panel._mode.select(2)
	if _frames == end:
		_main._cycle_flat_view()
		_main._cycle_flat_view()
		var v = _main._flat_view
		var tb: PackedFloat32Array = _main._biosphere.tile_biomass()
		var best := 0
		for t in tb.size():
			if tb[t] > tb[best]:
				best = t
		v.open_cell(best)
		print("CREATURES ", v._orgs.size())
	if _frames > end and (_frames - end) % int(_args.get("step", "20")) == 0:
		root.get_viewport().get_texture().get_image().save_png("%s_%d.png" % [_args.get("out", "shot"), _shots])
		_shots += 1
		if _shots >= int(_args.get("count", "6")):
			quit()
	return false
