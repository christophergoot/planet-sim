extends SceneTree
## Smoke test of the real scene: lock in a planet, run at top speed for a few
## hundred frames with life starting at once, print events and the life status.
##   godot --headless -s tools/scene_smoke.gd

var _main: Node
var _frames := 0


func _init() -> void:
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 3:
		_main._bio_cfg = _main._bio_cfg.duplicate()
		_main._bio_cfg.origin_delay_years = 0.0
		_main._bio_cfg.origin_chance_per_myr = 1.0e6
		_main._lock_in()
		_main._set_speed(1.0e6 * 365.25 * 86400.0)
		_main._life_panel._mode.select(2)
	if _frames == 400:
		for e in _main._events:
			print(e)
		print("status: ", _main._life_panel._status.text)
		print("stats: ", _main._life_panel._stats.text.replace("\n", " | "))
		print("clock note: ", _main._panel._note_label.text)
		# Family tree: open it and check that hovering finds species.
		_main._life_panel.set_tree_visible(true)
		var tree = _main._life_panel._tree
		tree.size = Vector2(900, 700)
		var hits := 0
		for x in range(20, 880, 20):
			for y in range(10, 680, 10):
				if tree._pick(Vector2(x, y)) >= 0:
					hits += 1
		print("tree columns: %d, hover hits on a 43x67 grid: %d" % [tree._ncols, hits])
		# The tree holds the living only; the dead are on their own page.
		var reg = _main._life_panel._b.reg
		var wrong := 0
		for id in reg.count:
			if tree._in_tree(id) != reg.is_alive(id):
				wrong += 1
		_main._life_panel._dead_btn.pressed.emit()
		var dead = _main._life_panel._dead
		print("dead page: %d of %d species, %d wrongly in or out of the tree" % [dead._shown.size(), reg.count, wrong])
		var ok: bool = wrong == 0 and dead.visible and not tree.visible and dead._shown.size() == reg.count - reg.living.size()
		_main._life_panel.close_top()
		ok = ok and tree.visible and not dead.visible and _main._life_panel.tree_visible()
		if not ok:
			printerr("family tree check failed")
			quit(1)
		return true
	return false
