extends SceneTree
## Screenshots of the vent mat in the 2D cell scene, half grown and full
## (run under xvfb-run):
##   xvfb-run godot -s tools/vent_mat_shot.gd -- [out_prefix]
## Saves <out>_half.png and <out>_full.png.

var _main: Node
var _frames := 0
var _out := "vent_mat"


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	var v = _main._flat_view
	match _frames:
		3:
			_main._lock_in()
			_main._set_speed(1.0)
		8:
			_main._panel.visible = false
			var b = _main._biosphere
			var cell := 0
			for t in b.grid.count:
				if b.env.is_ocean[t] == 1 and b.env.vent[t] > b.env.vent[cell]:
					cell = t
			v.open(b, false, v.Mode.MAP)
			v.open_cell(cell)
		10, 30:
			# Held there: the simulation would let it wither before life starts.
			_main._biosphere.vent_mat[v._cell] = 0.4 if _frames == 10 else 1.0
			v._mat = _main._biosphere.vent_mat[v._cell]
		14:
			_shot("half")
		34:
			_shot("full")
			quit()
	return false


func _shot(name: String) -> void:
	root.get_viewport().get_texture().get_image().save_png("%s_%s.png" % [_out, name])
