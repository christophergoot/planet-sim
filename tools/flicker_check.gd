extends SceneTree
## Counts how often life vanishes and returns within a few seconds on the globe and in
## the 2D views while it evolves quickly:
##   godot --headless --fixed-fps 60 -s tools/flicker_check.gd -- --view globe|map|cell [--warmup 600 --frames 900 --seed 7]
## In a cell it also counts every creature that comes or goes, slow fades included, and
## the ups and downs of the vent mat's grazers.

const SOON := 3.0   ## Seconds: gone for less than this and back again is a blink

var _main: Node
var _n := 0
var _args := {}
var _had := PackedByteArray()
var _gone_at := PackedFloat32Array()
var _blinks := 0
var _shown := {}
var _jumps := 0
var _came := 0
var _left := 0
var _grazers := -1
var _grazer_steps := 0
var _crowds := PackedInt32Array()
var _t := 0.0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for i in range(0, a.size() - 1):
		if a[i].begins_with("--"):
			_args[a[i].substr(2)] = a[i + 1]
	seed(int(_args.get("seed", "7")))
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(delta: float) -> bool:
	_n += 1
	_t += delta
	var warm := int(_args.get("warmup", "600"))
	var span := int(_args.get("frames", "900"))
	var view: String = _args.get("view", "map")
	var v = _main._flat_view
	if _n == 3:
		_main._bio_cfg = _main._bio_cfg.duplicate()
		_main._bio_cfg.origin_delay_years = 0.0
		_main._bio_cfg.origin_chance_per_myr = 1.0e6
		_main._lock_in()
		_main._set_speed(2.0e7 * 365.25 * 86400.0)
	if _n == warm and view != "globe":
		v.open(_main._biosphere, false, v.Mode.MAP)
	if _n > warm and view == "map":
		_watch_map(v._dominant)
	if _n > warm and view == "globe" and _main._overlay != null:
		# Painted or not, per cell (the default overlay is the biomass one)
		var rgba: PackedByteArray = _main._overlay._tile_rgba
		var painted := PackedInt32Array()
		painted.resize(rgba.size() / 4)
		for t in painted.size():
			painted[t] = 0 if rgba[t * 4 + 3] > 0 else -1
		_watch_map(painted)
	if _n == warm + 1 and view == "cell":
		var tb: PackedFloat32Array = _main._biosphere.tile_biomass()
		var best := 0
		for t in tb.size():
			if tb[t] > tb[best]:
				best = t
		v.open_cell(best)
	if _n > warm + 1 and view == "cell":
		var now := {}
		for o in v._orgs:
			now[o[1] if o.size() > 5 else o[0] * 131 + o[1]] = o[6] if o.size() > 5 else 1.0
		# Sudden changes only: a creature that fades in or out does not count.
		if _n > warm + 2:
			for k in now:
				if not _shown.has(k) and now[k] > 0.2:
					_jumps += 1
				_came += int(not _shown.has(k))
			for k in _shown:
				_left += int(not now.has(k))
				if not now.has(k) and _shown[k] > 0.2:
					_jumps += 1
		_shown = now
		var g := clampi(int(v._mat * 14.0) + 1, 1, 14) if v._mat >= 0.02 and not v._vent_feet.is_empty() else 0
		if _grazers >= 0:
			_grazer_steps += absi(g - _grazers)
		_grazers = g
		if _n % 150 == 0:
			_crowds.append(now.size())
	if _n == warm + span:
		print("year %.0f, %d living species, %d creatures drawn" % [_main._biosphere.year, _main._biosphere.living_species(), v._orgs.size()])
		print("%s: %d blinks or sudden changes" % [view, _blinks + _jumps])
		if view == "cell":
			print("cell: %d creatures came, %d left, %d grazer changes; crowd every 2.5 s: %s" % [_came, _left, _grazer_steps, _crowds])
		quit()
	return false


func _watch_map(dom: PackedInt32Array) -> void:
	if _had.size() != dom.size():
		_had.resize(dom.size())
		_gone_at.resize(dom.size())
		_gone_at.fill(-99.0)
		for t in dom.size():
			_had[t] = int(dom[t] >= 0)
		return
	for t in dom.size():
		var has := int(dom[t] >= 0)
		if has == _had[t]:
			continue
		if has == 0:
			_gone_at[t] = _t
		elif _t - _gone_at[t] < SOON:
			_blinks += 1
		_had[t] = has
