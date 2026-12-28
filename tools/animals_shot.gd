extends SceneTree
## Screenshots of the 2D cell scene stocked with made-up evolved species, and of the
## close-up opened by a real mouse click on one (run under xvfb-run):
##   xvfb-run godot -s tools/animals_shot.gd -- [out_prefix] [seed]
## Saves <out>_sea.png, _close.png, _land.png and _cell.png; exits 1 if a check fails.

const AnimalSheet = preload("res://tools/animal_sheet.gd")
const AnimalArt = preload("res://scripts/life/animal_art.gd")
const Genome = preload("res://scripts/life/genome.gd")

var _main: Node
var _frames := 0
var _out := "animals"
var _rng := RandomNumberGenerator.new()
var _failed := false


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_rng.seed = int(a[1]) if a.size() > 1 else 1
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
			_stock(true, [[1, 2], [2, 2], [3, 2], [4, 2], [4, 2, Genome.Role.LONE_HUNTER], [3, 1]])
		50:
			_shot("sea")
			_check(v._hits.size() > 0, "creatures are drawn")
			_check(v._orgs.filter(func(o: Array) -> bool: return AnimalArt.is_lone(_main._biosphere.reg, o[0])).size() == 1,
					"exactly one lone hunter")
			_click(_front(v))
		54:
			_check(v.close_up_species >= 0, "a click on a creature opens the close-up")
			_shot("close")
			_key(KEY_ESCAPE)
		57:
			_check(v.close_up_species < 0 and v.mode == v.Mode.CELL, "Esc closes the close-up, not the scene")
			_key(KEY_ESCAPE)
		60:
			_check(v.mode == v.Mode.MAP, "a second Esc goes back to the map")
			v.close()
			_stock(false, [[2, 2], [3, 2], [4, 2], [5, 2], [4, 1], [0, 2]])
		100:
			_shot("land")
			for o in v._orgs:
				if o[4] == 0:
					v.show_close_up(o[0])
		104:
			_shot("cell")
			quit(1 if _failed else 0)
	return false


## Fills a sea or land cell with one species per [body-scale tier, trophic mode]
## or [tier, mode, Genome.Role].
func _stock(sea: bool, kinds: Array) -> void:
	var b = _main._biosphere
	var cell := -1
	for t in b.grid.count:
		if (b.env.is_ocean[t] == 1) == sea and (cell < 0 or b.env.ice[t] < b.env.ice[cell]):
			cell = t
	_check(cell >= 0, "found a %s cell" % ("sea" if sea else "land"))
	cell = maxi(cell, 0)
	for k in b.slots:
		var i: int = cell * b.slots + k
		b.slot_species[i] = -1
		if k < kinds.size():
			var id: int = AnimalSheet.make(b.reg, _rng, kinds[k][0], kinds[k][1], 0.1 if sea else 0.7,
					kinds[k][2] if kinds[k].size() > 2 else Genome.Role.PREY)
			b.slot_species[i] = id
			b.slot_biomass[i] = 0.2
	var v = _main._flat_view
	v.open(b, false, v.Mode.MAP)
	v.open_cell(cell)


func _front(v) -> Vector2:
	return (v._hits[v._hits.size() / 2][0] as Rect2).get_center()


func _click(p: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = p
		e.global_position = p
		root.push_input(e, true)


func _key(k: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = k
	e.pressed = true
	root.push_input(e, true)


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAILED: ") + what)
	_failed = _failed or not ok


func _shot(name: String) -> void:
	root.get_viewport().get_texture().get_image().save_png("%s_%s.png" % [_out, name])
