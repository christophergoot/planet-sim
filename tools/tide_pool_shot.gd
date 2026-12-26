extends SceneTree
## Screenshots of the tide pool in a shore cell's scene, through one round of a thread
## copying itself (run under xvfb-run):
##   xvfb-run godot -s tools/tide_pool_shot.gd -- [out_prefix]
## Saves <out>_loose, _thread, _pairing, _copied and _life (with creatures) .png.

const STAGES := {"loose": 0.1, "thread": 0.43, "pairing": 0.6, "copied": 0.88, "life": 0.88}

var _main: Node
var _frames := 0
var _out := "tide_pool"


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	var v = _main._flat_view
	if _frames == 3:
		_main.cfg.reset_earth_like()
		_main._regenerate_planet()
		_main._lock_in()
		_main._set_speed(1.0)
	elif _frames == 8:
		_main._panel.visible = false
		var b = _main._biosphere
		var cell := 0
		for t in b.grid.count:
			if b.env.pool[t] > b.env.pool[cell]:
				cell = t
		print("pool strength %.2f, tide %.2f m" % [b.env.pool[cell], b.env.tide_m])
		v.open(b, false, v.Mode.MAP)
		v.open_cell(cell)
	elif _frames >= 10:
		var k := (_frames - 10) / 6
		if k >= STAGES.size():
			quit()
			return false
		var stage: String = STAGES.keys()[k]
		if stage == "life" and (_frames - 10) % 6 == 0:
			_settle(v)
		v._time = STAGES[stage] * v.THREAD_S
		if (_frames - 10) % 6 == 5:
			root.get_viewport().get_texture().get_image().save_png("%s_%s.png" % [_out, stage])
	return false


## Starts life in the cell shown.
func _settle(v) -> void:
	var b = _main._biosphere
	b.bio = b.bio.duplicate()
	b.bio.origin_delay_years = 0.0
	b.bio.origin_chance_per_myr = 1.0e12
	b.bio.origin_pool_weight = 1.0e9
	for t in b.grid.count:
		if t != v._cell:
			b.env.pool[t] = 0.0
	b._try_origin()
	v._refresh()
	for o in v._orgs:
		o[v.Org.ALPHA] = 1.0
