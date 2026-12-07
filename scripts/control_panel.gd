extends CanvasLayer
## Left-hand panel of sliders. Edits the PlanetConfig in place and emits
## signals so main.gd knows what to rebuild.

signal terrain_changed   ## Planet mesh needs regenerating (debounced by main)
signal moons_changed     ## Moon orbits / sizes changed
signal pause_toggled(paused: bool)

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PANEL_WIDTH := 340.0
const HEADER_COLOR := Color(0.55, 0.78, 1.0)
const VALUE_COLOR := Color(0.85, 0.88, 0.95)

var cfg  ## PlanetConfig
var paused := false

var _readout: Label
var _moons_box: VBoxContainer
var _seed_label: Label
var _moon_count := {"n": 0.0}


func setup(config) -> void:
	cfg = config
	_build()


func set_readout(text: String) -> void:
	if is_instance_valid(_readout):
		_readout.text = text


func _build() -> void:
	for c in get_children():
		c.queue_free()

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.11, 0.88)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)

	var title := Label.new()
	title.text = "Planet Simulator"
	title.add_theme_font_size_override("font_size", 22)
	box.add_child(title)

	# --- Planet ---
	_header(box, "Planet")
	_slider(box, "Diameter", 2000, 50000, 100, cfg, "diameter_km", false,
			_fmt_km, "terrain_moons")
	_slider(box, "Rotation", 0.00005, 0.05, 0.000001, cfg, "rotation_rpm", true,
			_fmt_rpm, "")

	# --- Terrain ---
	_header(box, "Terrain")
	_slider(box, "Surface water", 0, 100, 1, cfg, "water_percent", false,
			_fmt_percent, "terrain")
	_slider(box, "Terrain height (trench to peak)", 1, 60, 0.5, cfg, "terrain_height_km", false,
			_fmt_km1, "terrain")
	_slider(box, "Land grouping", 0, 100, 1, cfg, "grouping", false,
			_fmt_grouping, "terrain")

	var seed_row := HBoxContainer.new()
	_seed_label = Label.new()
	_seed_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_label.text = "Seed: %d" % cfg.terrain_seed
	seed_row.add_child(_seed_label)
	var seed_btn := Button.new()
	seed_btn.text = "New world"
	seed_btn.pressed.connect(_on_new_seed)
	seed_row.add_child(seed_btn)
	box.add_child(seed_row)

	# --- Moons ---
	_header(box, "Moons")
	_moon_count["n"] = float(cfg.moons.size())
	_slider(box, "Number of moons", 0, PlanetConfig.MAX_MOONS, 1, _moon_count, "n", false,
			_fmt_int, "moon_count")
	_moons_box = VBoxContainer.new()
	_moons_box.add_theme_constant_override("separation", 6)
	box.add_child(_moons_box)
	_rebuild_moon_controls()

	# --- Simulation ---
	_header(box, "Simulation")
	_slider(box, "Time speed", 0.05, 240, 0.01, cfg, "time_speed_hours", true,
			_fmt_speed, "")
	_slider(box, "Terrain exaggeration", 1, 100, 1, cfg, "vertical_exaggeration", false,
			_fmt_times, "terrain")
	_slider(box, "Tide exaggeration", 0, 50000, 100, cfg, "tide_exaggeration", false,
			_fmt_times, "")

	var buttons := HBoxContainer.new()
	var pause_btn := Button.new()
	pause_btn.toggle_mode = true
	pause_btn.button_pressed = paused
	pause_btn.text = "Resume" if paused else "Pause"
	pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pause_btn.toggled.connect(func(on: bool) -> void:
		paused = on
		pause_btn.text = "Resume" if on else "Pause"
		pause_toggled.emit(on)
	)
	buttons.add_child(pause_btn)
	var reset_btn := Button.new()
	reset_btn.text = "Reset (Earth-like)"
	reset_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_btn.pressed.connect(_on_reset)
	buttons.add_child(reset_btn)
	box.add_child(buttons)

	# --- Readouts ---
	_header(box, "Physics")
	_readout = Label.new()
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_readout.add_theme_font_size_override("font_size", 13)
	box.add_child(_readout)

	var hint := Label.new()
	hint.text = "Mouse wheel: zoom"
	hint.add_theme_font_size_override("font_size", 12)
	hint.modulate = Color(1, 1, 1, 0.5)
	box.add_child(hint)


func _rebuild_moon_controls() -> void:
	for c in _moons_box.get_children():
		c.queue_free()
	for i in cfg.moons.size():
		var m: Dictionary = cfg.moons[i]
		var label := Label.new()
		label.text = "Moon %d" % (i + 1)
		label.add_theme_color_override("font_color", VALUE_COLOR)
		_moons_box.add_child(label)
		_slider(_moons_box, "  Diameter", 50, 6000, 10, m, "diameter_km", false,
				_fmt_km, "moons")
		_slider(_moons_box, "  Distance", 2, 100, 0.1, m, "distance_radii", true,
				_fmt_radii, "moons")
		_slider(_moons_box, "  Orbit tilt", 0, 30, 0.5, m, "inclination_deg", false,
				_fmt_deg, "moons")


func _header(parent: Control, text: String) -> void:
	var sep := HSeparator.new()
	parent.add_child(sep)
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_color_override("font_color", HEADER_COLOR)
	l.add_theme_font_size_override("font_size", 13)
	parent.add_child(l)


## A labelled slider bound to target[key] (target is a Dictionary or an Object).
## kind: "terrain", "moons", "terrain_moons", "moon_count" or "" (read live, no rebuild).
func _slider(parent: Control, title: String, min_v: float, max_v: float, step: float,
		target, key: String, exp_edit: bool, fmt: Callable, kind: String) -> HSlider:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 0)

	var head := HBoxContainer.new()
	var name_l := Label.new()
	name_l.text = title
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.add_theme_font_size_override("font_size", 14)
	var val_l := Label.new()
	val_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_l.add_theme_color_override("font_color", VALUE_COLOR)
	val_l.add_theme_font_size_override("font_size", 14)
	head.add_child(name_l)
	head.add_child(val_l)
	row.add_child(head)

	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.exp_edit = exp_edit
	s.value = float(_get_val(target, key))
	val_l.text = fmt.call(s.value)
	s.value_changed.connect(func(v: float) -> void:
		_set_val(target, key, v)
		val_l.text = fmt.call(v)
		_emit(kind)
	)
	row.add_child(s)
	parent.add_child(row)
	return s


func _get_val(target, key: String) -> Variant:
	if target is Dictionary:
		return target[key]
	return target.get(key)


func _set_val(target, key: String, v: float) -> void:
	if target is Dictionary:
		target[key] = v
	else:
		target.set(key, v)


func _emit(kind: String) -> void:
	match kind:
		"terrain":
			terrain_changed.emit()
		"moons":
			moons_changed.emit()
		"terrain_moons":
			terrain_changed.emit()
			moons_changed.emit()
		"moon_count":
			_resize_moons(int(_moon_count["n"]))


func _resize_moons(count: int) -> void:
	while cfg.moons.size() < count:
		cfg.moons.append(PlanetConfig.default_moon(cfg.moons.size()))
	while cfg.moons.size() > count:
		cfg.moons.pop_back()
	_rebuild_moon_controls()
	moons_changed.emit()


func _on_new_seed() -> void:
	cfg.terrain_seed = randi() % 100000
	_seed_label.text = "Seed: %d" % cfg.terrain_seed
	terrain_changed.emit()


func _on_reset() -> void:
	cfg.reset_earth_like()
	_build()
	terrain_changed.emit()
	moons_changed.emit()


# --- Value formatters -------------------------------------------------------

func _fmt_km(v: float) -> String:
	return "%s km" % _thousands(v)


func _fmt_km1(v: float) -> String:
	return "%.1f km" % v


func _fmt_rpm(v: float) -> String:
	return "%.5f rpm (day %s)" % [v, fmt_hours(1.0 / v / 60.0)]


func _fmt_percent(v: float) -> String:
	return "%d%%" % int(v)


func _fmt_grouping(v: float) -> String:
	var label := "Archipelago"
	if v < 20.0:
		label = "Supercontinent"
	elif v < 55.0:
		label = "Continents"
	elif v < 85.0:
		label = "Islands"
	return "%s (%d)" % [label, int(v)]


func _fmt_int(v: float) -> String:
	return str(int(v))


func _fmt_radii(v: float) -> String:
	return "%.1f × radius" % v


func _fmt_deg(v: float) -> String:
	return "%.1f°" % v


func _fmt_speed(v: float) -> String:
	return "%s / sec" % fmt_hours(v)


func _fmt_times(v: float) -> String:
	return "×%s" % _thousands(v)


static func fmt_hours(h: float) -> String:
	if h < 1.0:
		return "%.0f min" % (h * 60.0)
	if h < 72.0:
		return "%.1f h" % h
	return "%.1f days" % (h / 24.0)


static func _thousands(v: float) -> String:
	var s := str(int(round(v)))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		count += 1
		if count % 3 == 0 and i > 0 and s[i - 1] != "-":
			out = "," + out
	return out
