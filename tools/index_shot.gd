extends SceneTree
## Checks the creature index: creatures met in a cell are added, once; the index is
## saved, survives a new planet and a damaged file, and old creatures look the same.
##   xvfb-run godot -s tools/index_shot.gd -- [out_prefix]
## Saves <out>_empty.png, _index.png, _3d.png and _setup.png; exits 1 if a check fails.

const AnimalSheet = preload("res://tools/animal_sheet.gd")
const CreatureIndex = preload("res://scripts/life/creature_index.gd")
const CreatureArt = preload("res://scripts/life/creature_art.gd")
const FILE := "user://index_shot_test.dat"

var _main: Node
var _frames := 0
var _out := "index"
var _rng := RandomNumberGenerator.new()
var _failed := false
var _cell := 0
var _looks := {}


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_rng.seed = 4
	DirAccess.remove_absolute(FILE)
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	var iv = _main._index_view
	var v = _main._flat_view
	match _frames:
		3:
			_check(iv.index._path == "", "a tool does not touch the player's own index")
			iv.index.load_from(FILE)
			_main._lock_in()
			_main._set_speed(1.0)
			_main._toggle_index()
		8:
			_shot("empty")
			_key(KEY_ESCAPE)
			_check(not iv.visible, "Esc closes the index")
			_stock()
		20:
			var reg = _main._biosphere.reg
			_check(iv.index.entries.size() == 6 and iv.index.seen_here() == 6, "the six species in the cell are in, the unseen one is not")
			reg.rename(1, "Wobbler with a very long name")
			_main._life_panel.open_rename(6, Vector2(500, 300))
			_main._life_panel.close_rename()
			_check(iv.index.has(1, 6), "opening a species' card adds it")
			for id in 7:
				_looks[id] = CreatureArt.portrait(reg, id, 24.0).get_data()
			for k in 60:
				AnimalSheet.make(reg, _rng, k % 6, 2 if k % 3 else k % 2)
			iv.saw(range(7, 67))
			_main._toggle_index()
		60:
			_shot("index")
			_click(iv._grid.global_position + iv.CARD * Vector2(1.5, 0.5))
			_check(iv._picked == 65, "a click picks a creature")
			iv._viewer.show_species(CreatureIndex.registry_for(iv.index.entries[iv._picked]), iv.index.entries[iv._picked]["id"])
		66:
			_shot("3d")
			_key(KEY_ESCAPE)
			_check(iv.visible and not iv._viewer.visible, "Esc closes the 3D picture first")
			_key(KEY_ESCAPE)
			_check(not iv.visible and v.mode == v.Mode.CELL, "then the index, and not the cell scene")
			iv.index.flush()
			_check_file()
			_main._new_planet()
			_main._toggle_index()
		90:
			_shot("setup")
			_check(iv.index.entries.size() == 67, "the index survives a new planet")
			_main._toggle_index()
			_main._lock_in()
			AnimalSheet.make(_main._biosphere.reg, _rng, 4, 2)
			iv.saw([0])
			_check(iv.index.has(2, 0) and iv.index.entries.size() == 68, "the new planet's species 1 is another creature")
			DirAccess.remove_absolute(FILE)
			iv.index._path = ""
			quit(1 if _failed else 0)
	return false


func _check_file() -> void:
	var again := CreatureIndex.new()
	again.load_from(FILE)
	_check(again.entries.size() == 67, "all creatures are read back")
	_check(CreatureIndex.name_of(again.entries[again._index_of[Vector2i(1, 1)]]).begins_with("Wobbler"), "with their new names")
	var same := true
	for id in _looks:
		var e: Dictionary = again.entries[again._index_of[Vector2i(1, id)]]
		same = same and CreatureArt.portrait(CreatureIndex.registry_for(e), id, 24.0).get_data() == _looks[id]
	_check(same, "and look exactly as they did")
	# Cut the last record short, as a crash while saving would.
	var bytes := FileAccess.get_file_as_bytes(FILE)
	print("%d bytes per creature" % (bytes.size() / 67))
	var cut := CreatureIndex.new()
	var f := FileAccess.open(FILE, FileAccess.WRITE)
	f.store_buffer(bytes.slice(0, bytes.size() - 50))
	f.close()
	cut.load_from(FILE)
	_check(cut.entries.size() == 66, "a damaged last record costs only itself")
	cut.record(_main._biosphere.reg, 20, 5.0)   # On a new planet number
	cut.flush()
	again.load_from(FILE)
	_check(again.entries.size() == 67 and again.has(2, 20), "and new ones can still be added")
	f = FileAccess.open(FILE, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


## A sea cell with six species, and a seventh that lives nowhere.
func _stock() -> void:
	var b = _main._biosphere
	for t in b.grid.count:
		if b.env.is_ocean[t] == 1 and b.env.ice[t] < 0.1:
			_cell = t
			break
	var kinds := [[1, 2], [0, 2], [2, 2], [3, 2], [4, 2], [3, 1]]
	for k in b.slots:
		var i: int = _cell * b.slots + k
		b.slot_species[i] = -1
		if k < kinds.size():
			b.slot_species[i] = AnimalSheet.make(b.reg, _rng, kinds[k][0], kinds[k][1], 0.1)
			b.slot_biomass[i] = 0.2
	AnimalSheet.make(b.reg, _rng, 4, 2, 0.1)
	var v = _main._flat_view
	v.open(b, false, v.Mode.MAP)
	v.open_cell(_cell)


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
