extends SceneTree
## Screenshots of single cells feeding in the 2D cell scene (run under xvfb-run):
##   xvfb-run godot -s tools/feeding_shot.gd --fixed-fps 30 -- [out_prefix] [mat|open|land]
## mat: a vent with a full mat; open: the sea cell with the weakest vent, without one; land: a land cell. Prey and
## predator cells are put there by hand. Saves <out>_<scene>_NN.png every 3 seconds, and
## fails if a kind of meal that belongs there was never seen.

const Genome = preload("res://scripts/life/genome.gd")
const Feeding = preload("res://scripts/life/feeding.gd")
const SHOTS := 14
const EVERY := 90

var _main: Node
var _frames := 0
var _out := "feeding"
var _kind := "mat"
var _seen := {}
var _jump := 0.0
var _last := {}


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_kind = a[1] if a.size() > 1 else _kind
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	var v = _main._flat_view
	if _frames == 3:
		_main.cfg.reset_earth_like()   # Random planets are often too cold or dry for life
		_main._regenerate_planet()
		_main._lock_in()
		_main._set_speed(1.0)
	elif _frames == 8:
		_main._panel.visible = false
		var b = _main._biosphere
		var cell := -1
		for t in b.grid.count:
			var sea: bool = b.env.is_ocean[t] == 1
			if sea == (_kind == "land"):
				continue
			if cell < 0 or (b.env.vent[t] < b.env.vent[cell] if _kind == "open" else b.env.vent[t] > b.env.vent[cell]):
				cell = t
		v.open(b, false, v.Mode.MAP)
		v.open_cell(cell)
		_settle(v)
	elif _frames > 8:
		# Only the frames just before a picture are drawn; needs --fixed-fps.
		RenderingServer.render_loop_enabled = (_frames - 8) % EVERY > EVERY - 8 or (_frames - 8) % EVERY == 0
		_main._biosphere.vent_mat[v._cell] = 1.0 if _kind == "mat" else 0.0
		v._mat = _main._biosphere.vent_mat[v._cell]
		v._timer = 1.0e9   # Keep the creatures put there
		for id in v._feeding.cells:
			var c = v._feeding.cells[id]
			_seen[c.state] = _seen.get(c.state, 0) + 1
			if _last.has(id) and not Feeding.is_hidden(c) and c.alpha > 0.1:
				_jump = maxf(_jump, _last[id].distance_to(c.pos))
			_last[id] = c.pos
		if (_frames - 8) % EVERY == 0:
			var n := (_frames - 8) / EVERY
			root.get_viewport().get_texture().get_image().save_png("%s_%s_%02d.png" % [_out, _kind, n])
			if n >= SHOTS:
				_report()
	return false


## Puts growers, prey and predators in the cell shown.
func _settle(v) -> void:
	var b = _main._biosphere
	b.bio = b.bio.duplicate()
	b.bio.origin_delay_years = 0.0
	b.bio.origin_chance_per_myr = 1.0e12
	for i in 200:   # Chance decides each try
		if b.reg.living.is_empty():
			b._try_origin()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var first: int = b.reg.living[0]
	var g: PackedFloat32Array = b.reg.founder_genome.slice(first * Genome.SIZE, (first + 1) * Genome.SIZE)
	g[Genome.EUKARYOTE] = 1.0
	for t in b.slots:
		b.slot_species[v._cell * b.slots + t] = -1
	var k := 0
	for role in [Genome.Role.NONE, Genome.Role.PREY, Genome.Role.PREDATOR]:
		var mine := g.duplicate()
		if role != Genome.Role.NONE:
			mine[Genome.HETERO] = 1.0
			Genome.set_role(mine, 0, role)
		var id: int = b.reg.add(first, b.year, mine, 0, rng)
		b._record_birth(id, v._cell)
		var s: int = v._cell * b.slots + k
		b.slot_species[s] = id
		b.slot_biomass[s] = [0.006, 0.01, 0.003][k]
		k += 1
	v._clear_creatures()
	v._refresh()
	print("roles: ", v._orgs.map(func(o: Array): return v.AnimalArt.tiers(b.reg, o[0]).get("role")))


func _report() -> void:
	print("frames seen per state: ", _seen, "; largest step in a frame %.2f px" % _jump)
	var need := [Feeding.State.SWALLOW, Feeding.State.DIGEST, Feeding.State.GRAZE if _kind == "mat" else Feeding.State.TO_MICROBE]
	var ok := need.all(func(s: int) -> bool: return _seen.has(s)) and _jump < 3.0
	print("OK" if ok else "FAILED")
	quit(0 if ok else 1)
