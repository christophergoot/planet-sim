extends SceneTree
## Renders the 2D views (F key) after life has run a while (run under xvfb-run):
##   xvfb-run godot -s tools/flat_view_shot.gd -- --out shot --frames 200 --zoom 1 [--view 1|2] [--mx 700 --my 400]
## Saves <out>_side.png / <out>_map.png (or only the --view one).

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
		_main._flat_view.lat_deg = float(_args.get("lat", "0"))
		_main._flat_view._rebuild_tiles()
		_main._flat_view._zoom = float(_args.get("zoom", "1"))
		_main._flat_view._centre = Vector2(float(_args.get("cx", "0.5")), float(_args.get("cy", "0.5")))
		_main._flat_view._clamp_centre()
	if _frames == end + 2 and _args.has("life"):
		var v = _main._flat_view
		var tb: PackedFloat32Array = _main._biosphere.tile_biomass()
		var best := 0
		for t in tb.size():
			if tb[t] > tb[best]:
				best = t
		v._centre = v._uv_of(_main._biosphere.grid.dirs[best])
		v._clamp_centre()
	if _frames == end + 4:
		root.get_viewport().get_texture().get_image().save_png(_args.get("out", "shot") + "_side.png")
		_main._cycle_flat_view()
		_main._flat_view._zoom = float(_args.get("zoom", "1"))
		_main._flat_view._centre = Vector2(float(_args.get("cx", "0.5")), float(_args.get("cy", "0.5")))
		if _args.has("life"):
			var tb2: PackedFloat32Array = _main._biosphere.tile_biomass()
			var b2 := 0
			for t in tb2.size():
				if tb2[t] > tb2[b2]:
					b2 = t
			_main._flat_view._centre = _main._flat_view._uv_of(_main._biosphere.grid.dirs[b2])
		_main._flat_view._clamp_centre()
	if _frames == end + 8:
		root.get_viewport().get_texture().get_image().save_png(_args.get("out", "shot") + "_map.png")
		if not _args.has("cell"):
			return true
		# Step inside a cell: --cell life (most biomass) | vent (strongest vents) | N (a cell number)
		var b = _main._biosphere
		var pick := 0
		var arg: String = _args["cell"]
		if arg.is_valid_int():
			pick = int(arg)
		elif arg == "vent":
			for t in b.grid.count:
				if b.env.vent[t] * float(b.env.is_ocean[t]) > b.env.vent[pick] * float(b.env.is_ocean[pick]):
					pick = t
		elif arg == "land":
			for t in b.grid.count:
				if b.env.is_ocean[t] == 0 and b.env.ice[t] < 0.3 and (b.env.is_ocean[pick] == 1 or b.env.elev_km[t] > b.env.elev_km[pick]) and b.env.elev_km[t] < 1.0:
					pick = t
		else:
			var tb: PackedFloat32Array = b.tile_biomass()
			for t in tb.size():
				if tb[t] > tb[pick]:
					pick = t
		_main._flat_view.open_cell(pick)
	if _frames == end + 60 and _args.has("cell"):
		root.get_viewport().get_texture().get_image().save_png(_args.get("out", "shot") + "_cell.png")
		return true
	return false
