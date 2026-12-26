extends SceneTree
## Checks "Skip to creatures with limbs" in the real scene: locks in a random planet, skips,
## and fails unless it ends paused on a living animal with a body and limbs, with
## the clock level with life. Then runs on and reports how long the animal lasts.
##   godot --headless -s tools/skip_check.gd -- [planet seed] [help after s] [png to save (needs a display)]

const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const YEAR := 365.25 * 86400.0

var _main: Node
var _frames := 0
var _help_s := -1.0
var _shot := ""
var _planet := 1
var _t0 := 0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_planet = int(a[0]) if a.size() > 0 else 1
	_help_s = float(a[1]) if a.size() > 1 else -1.0
	_shot = a[2] if a.size() > 2 else ""
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 3:
		seed(_planet)
		_main.cfg.randomize_earthlike()
		_main._regenerate_planet()
		_main._bio_cfg = _main._bio_cfg.duplicate()
		_main._bio_cfg.rng_seed = _planet
		_main._lock_in()
		if _shot != "":
			RenderingServer.render_loop_enabled = false   # Nothing to see until the skip ends
		_t0 = Time.get_ticks_msec()
		_main._panel._skip_btn.button_pressed = true
		if _help_s >= 0.0:
			_main._skip_s = _main.SKIP_HELP_S - _help_s
	if _frames < 5 or _main._skipping:
		return false
	if _shot != "" and not _main.has_meta("wait"):
		_main.set_meta("wait", _frames)
		RenderingServer.render_loop_enabled = true
	if _shot != "" and _frames < int(_main.get_meta("wait")) + 12:
		return false
	var b = _main._biosphere
	var id: int = b.limbed_animal()
	var gap: float = _main._sim_time / YEAR - b.year
	var ok: bool = id >= 0 and _main._paused and _main._flat_view.visible \
			and _main._flat_view.focus_species == id and absf(gap - b.lag_years()) < 1.0 \
			and not _main._panel._skip_btn.button_pressed and _main._time_scale == _main.START_SPEED
	print("planet %d: %.1f s, year %.0f Myr, clock - life %.0f yr, backlog %.0f yr" % [_planet, (Time.get_ticks_msec() - _t0) / 1000.0,
			b.year / 1.0e6, gap, b.lag_years()])
	for e in _main._events.slice(-2):
		print("  ", e)
	if id >= 0:
		print("  ", SpeciesTraits.summary(b.reg, id))
	if _shot != "":
		root.get_texture().get_image().save_png(_shot)
	var line := "  limbed species / their populations after"
	for k in 20:
		b.advance(1.0e6, 1.0e6, 1.0e6)
		if k in [0, 4, 9, 19]:
			var n := 0
			var tl := 0
			for s in b.reg.living:
				if SpeciesTraits.is_limbed_animal(b.reg.traits[s]["tiers"]):
					n += 1
					tl += b.reg.tiles[s]
			line += "  %d Myr: %d/%d" % [k + 1, n, tl]
	print(line)
	print("  OK" if ok else "  FAILED")
	quit(0 if ok else 1)
	return true
