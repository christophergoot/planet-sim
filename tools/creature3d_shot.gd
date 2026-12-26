extends SceneTree
## Pictures of the 3D species viewer with made-up species, one of every body plan on
## land and in the sea, all on one sheet, and how long each took to build (run under
## xvfb-run):
##   xvfb-run godot -s tools/creature3d_shot.gd -- [out.png] [seed] [yaw]
## Exits 1 if a species gives an empty picture.

const AnimalSheet = preload("res://tools/animal_sheet.gd")
const CreatureViewer = preload("res://scripts/life/creature_viewer.gd")
const Genome = preload("res://scripts/life/genome.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")

const COLS := 4
const TILE := Vector2i(1000, 760)
## Genes of the armoured walkers.
const ARMOUR := {Genome.SHELL: 0.9, Genome.SPIKES: 0.5, Genome.HORNS: 0.2, Genome.LIMBS: 0.8, Genome.TAIL: 0.2,
		Genome.NECK: 0.0, Genome.WINGS: 0.0, Genome.SEGMENTS: 0.2}
## [body-scale tier, trophic mode, habitat gene, other genes]
const CAST := [[5, 2, 0.9, ARMOUR], [4, 2, 0.9, {Genome.LIMBS: 0.9, Genome.WINGS: 0.9}], [5, 2, 0.7, {Genome.LIMBS: 0.8}], [3, 2, 0.9], [4, 2, 0.1], [5, 2, 0.3], [4, 2, 0.1], [3, 2, 0.1],
		[2, 2, 0.1], [4, 1, 0.9], [3, 1, 0.1], [4, 0, 0.1], [0, 2, 0.1], [0, 1, 0.1], [1, 1, 0.1], [1, 2, 0.1]]

var _v: CreatureViewer
var _reg := SpeciesRegistry.new()
var _ids: Array[int] = []
var _sheet: Image
var _out := "creatures3d.png"
var _yaw := 0.0
var _frame := 0
var _failed := false


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	var rng := RandomNumberGenerator.new()
	rng.seed = int(a[1]) if a.size() > 1 else 1
	_yaw = float(a[2]) if a.size() > 2 else 0.0
	for c in CAST:
		var id := AnimalSheet.make(_reg, rng, c[0], c[1], c[2])
		if c.size() > 3:
			for g in c[3]:
				_reg.founder_genome[id * Genome.SIZE + g] = c[3][g]
			SpeciesTraits.derive(_reg, id)
		_ids.append(id)
	_v = CreatureViewer.new()
	root.add_child(_v)
	_v.size = TILE
	_sheet = Image.create(TILE.x * COLS, TILE.y * ceili(float(CAST.size()) / COLS), false, Image.FORMAT_RGB8)


func _process(_delta: float) -> bool:
	var i := _frame / 3
	if i >= _ids.size():
		_sheet.save_png(_out)
		quit(1 if _failed else 0)
		return true
	match _frame % 3:
		0:
			var t0 := Time.get_ticks_usec()
			_v.show_species(_reg, _ids[i])
			_v._yaw += _yaw
			print("species %d %s: %.0f ms" % [i, CAST[i].slice(0, 3), (Time.get_ticks_usec() - t0) / 1000.0])
		2:
			var img := root.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			_sheet.blit_rect(img, Rect2i(Vector2i.ZERO, TILE), Vector2i(i % COLS, i / COLS) * TILE)
			if _v._holder.get_child_count() == 0 or _v._holder.get_child(-1).get_child_count() == 0:
				printerr("FAIL: nothing drawn for species %d" % i)
				_failed = true
	_frame += 1
	return false
