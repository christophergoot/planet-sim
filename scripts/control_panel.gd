extends CanvasLayer
## Left-hand panel. Two modes:
##  - Setup: sliders that edit the PlanetConfig in place, and a "Lock in" button.
##  - Running: the planet is frozen; timeline controls, event log and readouts.

signal terrain_changed   ## Planet mesh needs regenerating (debounced by main)
signal moons_changed     ## Moon orbits / sizes changed
signal climate_changed   ## Star, orbit, tilt or atmosphere changed
signal lock_requested    ## Setup finished: freeze the planet and start the clock
signal new_planet_requested
signal speed_changed(sim_seconds_per_second: float)
signal pause_toggled(paused: bool)
signal speed_stepped(direction: int)  ## -1 slower preset, +1 faster preset
signal skip_toggled(on: bool)          ## Skip ahead to the first creatures with limbs, or stop skipping
signal view_reset
signal follow_toggled(on: bool)
signal hazard_requested(kind: String, level: int)  ## "impact", "volcano", "tsunami", "wildfire", "hurricane", "flood", "drought", "blizzard" or "landslide": then click the planet
signal hazard_rate_changed(multiplier: float)      ## How often natural disasters happen (1 = Earth's rate)

signal index_requested     ## Open the creature index
signal collapsed_changed   ## The panel was hidden or shown again

const PlanetConfig = preload("res://scripts/planet_config.gd")
const TimeFormat = preload("res://scripts/time_format.gd")
const PANEL_WIDTH := 340.0
const COLLAPSED_WIDTH := 44.0  ## Room for the "show" button while the panel is hidden
const HEADER_COLOR := Color(0.55, 0.78, 1.0)
const VALUE_COLOR := Color(0.85, 0.88, 0.95)
const NOTE_COLOR := Color(1.0, 0.78, 0.45)

## Simulated seconds per real second for the preset buttons.
const SPEED_PRESETS := [1.0, 60.0, 3600.0, 86400.0, TimeFormat.YEAR,
		1000.0 * TimeFormat.YEAR, 1.0e6 * TimeFormat.YEAR, 5.0e6 * TimeFormat.YEAR, 20.0e6 * TimeFormat.YEAR]
const SPEED_PRESET_NAMES := ["1:1", "1 min/s", "1 h/s", "1 day/s", "1 yr/s", "1 kyr/s", "1 Myr/s", "5 Myr/s", "20 Myr/s"]
## Evolution takes 2 Myr ticks here, ten a second, or fewer and longer ones where the machine needs it.
const MAX_SPEED := 20.0e6 * TimeFormat.YEAR

var cfg  ## PlanetConfig
var follow_planet := true

var _root: PanelContainer
var _show_btn: Button       ## Only exists while running; visible while the panel is hidden
var _readout: Label
var _moons_box: VBoxContainer
var _seed_label: Label
var _moon_count := {"n": 0.0}
var _orbit_slider: HSlider

# Running-mode widgets
var _clock_label: Label
var _note_label: Label
var _speed_label: Label
var _speed_slider: HSlider
var _preset_buttons: Array = []
var _pause_btn: Button
var _skip_btn: Button
const IMPACT_SIZES := ["Small, 100 m", "City-killer, 500 m", "Large, 2 km", "Dinosaur-killer, 10 km", "Giant, 50 km"]
const VOLCANO_SIZES := ["VEI 4 (Eyjafjallajökull)", "VEI 5 (Mount St Helens)", "VEI 6 (Pinatubo)",
		"VEI 7 (Tambora)", "VEI 8 (Toba supervolcano)", "Flood basalt (Siberian Traps)"]
const TSUNAMI_SIZES := ["Mw 7.5", "Mw 8.0", "Mw 8.5 (Chile 1960 was 9.5)", "Mw 9.0 (Tohoku)", "Mw 9.5"]
const WILDFIRE_SIZES := ["Wildfire, 20,000 km²", "Megafire, 150,000 km²", "Conflagration, 400,000 km²"]
const HURRICANE_SIZES := ["Category 1", "Category 2", "Category 3", "Category 4", "Category 5"]
const FLOOD_SIZES := ["River flood, 150 km", "Great flood, 500 km", "Megaflood, 1,500 km"]
const DROUGHT_SIZES := ["Drought, 2 years", "Megadrought, 30 years"]
const BLIZZARD_SIZES := ["Blizzard, 400 km", "Great blizzard, 1,000 km", "Polar outbreak, 2,500 km"]
const LANDSLIDE_SIZES := ["Landslide, 0.05 km³", "Rock avalanche, 1 km³", "Sector collapse, 30 km³",
		"Undersea slide, 1,500 km³"]
const HAZARD_RATES := [0.0, 0.3, 1.0, 3.0, 10.0]
const HAZARD_RATE_NAMES := ["Off", "Rare", "Earth's rate", "Frequent", "Extreme"]

var _events_label: Label
var _hazard_note: Label
var _confirm: ConfirmationDialog
var _footer: VBoxContainer
var _title_row: HBoxContainer


func setup(config) -> void:
	show_setup(config)


func set_readout(text: String) -> void:
	if is_instance_valid(_readout):
		_readout.text = text


func show_setup(config) -> void:
	cfg = config
	_build()


## initial: the PlanetConfig as it was locked in (for the summary).
func show_running(initial, speed: float, paused: bool) -> void:
	cfg = initial
	_build_running()
	set_time_state(speed, paused)


func set_clock(text: String, note: String) -> void:
	if is_instance_valid(_clock_label):
		_clock_label.text = text
		_note_label.text = note
		_note_label.visible = note != ""


func set_time_state(speed: float, paused: bool) -> void:
	if not is_instance_valid(_speed_slider):
		return
	_speed_slider.set_value_no_signal(log(speed) / log(10.0))
	_speed_label.text = TimeFormat.speed(speed)
	for i in _preset_buttons.size():
		var on := absf(speed / SPEED_PRESETS[i] - 1.0) < 0.02
		_preset_buttons[i].set_pressed_no_signal(on)
	_pause_btn.set_pressed_no_signal(paused)
	_pause_btn.text = "Resume" if paused else "Pause"


func set_skipping(on: bool) -> void:
	if is_instance_valid(_skip_btn):
		_skip_btn.set_pressed_no_signal(on)
		_skip_btn.text = "Stop skipping" if on else "Skip to creatures with limbs »"


## lines: newest last.
func set_events(lines: PackedStringArray) -> void:
	if not is_instance_valid(_events_label):
		return
	var shown := PackedStringArray()
	for i in range(lines.size() - 1, maxi(lines.size() - 5, 0) - 1, -1):
		shown.append(lines[i])
	_events_label.text = "\n".join(shown)


## Screen width the panel takes up at the left edge right now.
func occupied_width() -> float:
	if not is_instance_valid(_root):
		return PANEL_WIDTH
	return maxf(PANEL_WIDTH, _root.size.x) if _root.visible else COLLAPSED_WIDTH


## Hides the panel, leaving a small button at the screen edge to bring it back.
func set_collapsed(on: bool) -> void:
	_root.visible = not on
	_show_btn.visible = on
	collapsed_changed.emit()


func _make_panel() -> VBoxContainer:
	for c in get_children():
		c.queue_free()
	_preset_buttons.clear()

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
	_root = panel

	var outer := VBoxContainer.new()
	panel.add_child(outer)
	# Above the scrolling area, so the hide button never scrolls out of reach.
	_title_row = HBoxContainer.new()
	outer.add_child(_title_row)
	var index_btn := Button.new()
	index_btn.text = "Creature index…"
	index_btn.focus_mode = Control.FOCUS_NONE
	index_btn.tooltip_text = "Every creature you have ever seen, on any planet"
	index_btn.pressed.connect(func() -> void: index_requested.emit())
	outer.add_child(index_btn)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(scroll)
	# Always-visible strip under the scrolling area for the main action.
	_footer = VBoxContainer.new()
	outer.add_child(_footer)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	var gutter := MarginContainer.new()   # Keeps the scrollbar off the values
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_theme_constant_override("margin_right", 6)
	scroll.add_child(gutter)
	gutter.add_child(box)

	var title := Label.new()
	title.text = "Planet Simulator"
	title.add_theme_font_size_override("font_size", 22)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_row.add_child(title)
	return box


## Solid light blue with dark text, to stand out from the panel's grey buttons.
func _style_accent(btn: Button) -> void:
	for state in ["normal", "hover", "pressed"]:
		var style := StyleBoxFlat.new()
		style.bg_color = HEADER_COLOR
		if state == "hover":
			style.bg_color = HEADER_COLOR.lightened(0.35)
		elif state == "pressed":
			style.bg_color = HEADER_COLOR.darkened(0.2)
		style.set_corner_radius_all(5)
		style.content_margin_left = 10
		style.content_margin_right = 10
		style.content_margin_top = 5
		style.content_margin_bottom = 5
		btn.add_theme_stylebox_override(state, style)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		btn.add_theme_color_override(c, Color(0.04, 0.07, 0.12))


func _collapse_controls() -> void:
	var hide_btn := Button.new()
	hide_btn.text = "« Hide panel"
	_style_accent(hide_btn)
	hide_btn.focus_mode = Control.FOCUS_NONE
	hide_btn.tooltip_text = "Hide this panel"
	hide_btn.pressed.connect(set_collapsed.bind(true))
	_title_row.add_child(hide_btn)

	_show_btn = Button.new()
	_show_btn.text = "»"
	_style_accent(_show_btn)
	_show_btn.focus_mode = Control.FOCUS_NONE
	_show_btn.tooltip_text = "Show the control panel"
	_show_btn.position = Vector2(8, 8)
	_show_btn.custom_minimum_size = Vector2(COLLAPSED_WIDTH - 12.0, 36)
	_show_btn.visible = false
	_show_btn.pressed.connect(set_collapsed.bind(false))
	add_child(_show_btn)


func _build() -> void:
	var box := _make_panel()
	var phase := Label.new()
	phase.text = "Step 1: design your planet. Once you lock it in, it can't be changed and time starts running."
	phase.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	phase.add_theme_font_size_override("font_size", 13)
	phase.add_theme_color_override("font_color", NOTE_COLOR)
	box.add_child(phase)
	var presets := HBoxContainer.new()
	var random_btn := Button.new()
	random_btn.text = "Randomize"
	random_btn.tooltip_text = "Random planet within ±50% of Earth, with 0–3 moons,\naround a star within ±50% of the Sun, getting sunlight close to Earth's"
	random_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	random_btn.pressed.connect(_on_randomize)
	presets.add_child(random_btn)
	var reset_btn := Button.new()
	reset_btn.text = "Earth-like"
	reset_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_btn.pressed.connect(_on_reset)
	presets.add_child(reset_btn)
	box.add_child(presets)

	# --- Planet ---
	_header(box, "Planet")
	_slider(box, "Diameter", 2000, 50000, 100, cfg, "diameter_km", false,
			_fmt_km, "terrain_moons")
	_slider(box, "Rotation", 0.00005, 0.05, 0.000001, cfg, "rotation_rpm", true,
			_fmt_rpm, "climate")  # The spin sets the wind and rain belts
	_slider(box, "Axial tilt (seasons)", 0, 90, 0.5, cfg, "axial_tilt_deg", false,
			_fmt_deg, "climate")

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

	# --- Atmosphere ---
	_header(box, "Atmosphere")
	_slider(box, "Surface pressure", 0.001, 100, 0.001, cfg, "pressure_atm", true,
			_fmt_atm, "climate")
	_slider(box, "Carbon dioxide (CO2)", 0.001, 100, 0.001, cfg, "co2_percent", true,
			_fmt_gas_percent, "climate")
	_slider(box, "Methane (CH4)", 0.1, 100000, 0.1, cfg, "ch4_ppm", true,
			_fmt_ppm, "climate")
	_hint(box, "Nitrogen fills the rest. Oxygen starts at 0: life\nhas to make it. Water vapour comes from the oceans.")

	# --- Moons ---
	_header(box, "Moons")
	_moon_count["n"] = float(cfg.moons.size())
	_slider(box, "Number of moons", 0, PlanetConfig.MAX_MOONS, 1, _moon_count, "n", false,
			_fmt_int, "moon_count")
	_moons_box = VBoxContainer.new()
	_moons_box.add_theme_constant_override("separation", 6)
	box.add_child(_moons_box)
	_rebuild_moon_controls()

	# --- Star ---
	_header(box, "Star")
	_slider(box, "Mass", 0.1, 3.0, 0.01, cfg, "star_mass_solar", true,
			_fmt_solar, "climate")
	_slider(box, "Age (share of its lifespan)", 0, 1, 0.01, cfg, "star_age_fraction", false,
			_fmt_life, "climate")
	_orbit_slider = _slider(box, "Orbit distance", 0.02, 20, 0.001, cfg, "orbit_au", true,
			_fmt_au, "climate")
	var hz_btn := Button.new()
	hz_btn.text = "Move to Earth-like sunlight"
	hz_btn.tooltip_text = "Sets the orbit distance so the planet gets as much light as Earth"
	hz_btn.pressed.connect(func() -> void: _orbit_slider.value = cfg.earthlike_orbit_au())
	box.add_child(hz_btn)
	_slider(box, "Orbit eccentricity", 0, 0.6, 0.001, cfg, "eccentricity", false,
			_fmt_ecc, "climate")

	# --- Display ---
	_header(box, "Display")
	_slider(box, "Terrain exaggeration", 1, 100, 1, cfg, "vertical_exaggeration", false,
			_fmt_times, "terrain")
	_slider(box, "Tide exaggeration", 0, 50000, 100, cfg, "tide_exaggeration", false,
			_fmt_times, "")


	_view_controls(box)

	var lock_btn := Button.new()
	lock_btn.text = "Lock in planet and start time"
	lock_btn.custom_minimum_size = Vector2(0, 44)
	lock_btn.add_theme_font_size_override("font_size", 16)
	lock_btn.pressed.connect(func() -> void: lock_requested.emit())
	_footer.add_child(HSeparator.new())
	_footer.add_child(lock_btn)

	# --- Readouts ---
	_header(box, "Physics")
	_readout = Label.new()
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_readout.add_theme_font_size_override("font_size", 13)
	box.add_child(_readout)
	_hint(box, "Drag: rotate view · Mouse wheel: zoom\nPreview runs at 4 h/s")


func _build_running() -> void:
	var box := _make_panel()
	_collapse_controls()

	# --- Timeline ---
	_header(box, "Timeline")
	_clock_label = Label.new()
	_clock_label.add_theme_font_size_override("font_size", 20)
	_clock_label.add_theme_color_override("font_color", VALUE_COLOR)
	box.add_child(_clock_label)

	var speed_row := HBoxContainer.new()
	var speed_name := Label.new()
	speed_name.text = "Speed"
	speed_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed_row.add_child(speed_name)
	_speed_label = Label.new()
	_speed_label.add_theme_color_override("font_color", VALUE_COLOR)
	speed_row.add_child(_speed_label)
	box.add_child(speed_row)

	_speed_slider = HSlider.new()
	_speed_slider.min_value = 0.0
	_speed_slider.max_value = log(MAX_SPEED) / log(10.0)
	_speed_slider.step = 0.01
	_speed_slider.focus_mode = Control.FOCUS_NONE
	_speed_slider.scrollable = false
	_speed_slider.value_changed.connect(func(v: float) -> void:
		speed_changed.emit(minf(pow(10.0, v), MAX_SPEED))
	)
	box.add_child(_speed_slider)

	var grid := GridContainer.new()
	grid.columns = 4
	for i in SPEED_PRESETS.size():
		var b := Button.new()
		b.text = SPEED_PRESET_NAMES[i]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v: float = SPEED_PRESETS[i]
		b.pressed.connect(func() -> void: speed_changed.emit(v))
		grid.add_child(b)
		_preset_buttons.append(b)
	box.add_child(grid)

	var transport := HBoxContainer.new()
	var slower := Button.new()
	slower.text = "« Slower"
	slower.focus_mode = Control.FOCUS_NONE
	slower.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slower.pressed.connect(func() -> void: speed_stepped.emit(-1))
	transport.add_child(slower)
	_pause_btn = Button.new()
	_pause_btn.toggle_mode = true
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pause_btn.toggled.connect(func(on: bool) -> void: pause_toggled.emit(on))
	transport.add_child(_pause_btn)
	var faster := Button.new()
	faster.text = "Faster »"
	faster.focus_mode = Control.FOCUS_NONE
	faster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	faster.pressed.connect(func() -> void: speed_stepped.emit(1))
	transport.add_child(faster)
	box.add_child(transport)

	_skip_btn = Button.new()
	_skip_btn.toggle_mode = true
	_skip_btn.focus_mode = Control.FOCUS_NONE
	_skip_btn.tooltip_text = "Runs evolution as fast as this machine can until an animal with a body and limbs lives, then pauses and shows it.\nIf that takes too long, evolution gets a helping hand (the event log says so)."
	_skip_btn.toggled.connect(func(on: bool) -> void: skip_toggled.emit(on))
	box.add_child(_skip_btn)
	set_skipping(false)

	_note_label = Label.new()
	_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note_label.add_theme_font_size_override("font_size", 12)
	_note_label.add_theme_color_override("font_color", NOTE_COLOR)
	_note_label.visible = false
	box.add_child(_note_label)
	_hint(box, "Space: pause · [ and ]: slower / faster")

	_view_controls(box)

	_disaster_controls(box)

	# --- Events ---
	_header(box, "Events")
	_events_label = Label.new()
	_events_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_events_label.add_theme_font_size_override("font_size", 11)
	box.add_child(_events_label)

	# --- Readouts ---
	_header(box, "Physics (live)")
	_readout = Label.new()
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_readout.add_theme_font_size_override("font_size", 13)
	box.add_child(_readout)

	# --- Locked settings ---
	_header(box, "Planet as locked in")
	var summary := Label.new()
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.add_theme_font_size_override("font_size", 13)
	summary.modulate = Color(1, 1, 1, 0.75)
	summary.text = _summary_text()
	box.add_child(summary)

	var new_btn := Button.new()
	new_btn.text = "New planet…"
	new_btn.focus_mode = Control.FOCUS_NONE
	new_btn.pressed.connect(func() -> void: _confirm.popup_centered())
	# Pinned below the scrolling part, where the changing event log can't push it around.
	_footer.add_child(HSeparator.new())
	_footer.add_child(new_btn)

	_confirm = ConfirmationDialog.new()
	_confirm.title = "Start a new planet?"
	_confirm.dialog_text = "This discards the running planet and its history.\nSetup starts with a new random planet."
	_confirm.ok_button_text = "Discard and set up"
	_confirm.confirmed.connect(func() -> void: new_planet_requested.emit())
	add_child(_confirm)


func _view_controls(box: VBoxContainer) -> void:
	_header(box, "View")
	var row := HBoxContainer.new()
	var follow := CheckBox.new()
	follow.text = "Rotate with planet"
	follow.button_pressed = follow_planet
	follow.focus_mode = Control.FOCUS_NONE
	follow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	follow.tooltip_text = "On: geosynchronous view, the surface stays still and the sun and moons move.\nOff: fixed view, the planet turns beneath you."
	follow.toggled.connect(func(on: bool) -> void:
		follow_planet = on
		follow_toggled.emit(on)
	)
	row.add_child(follow)
	var reset := Button.new()
	reset.text = "Reset view"
	reset.focus_mode = Control.FOCUS_NONE
	reset.tooltip_text = "Poles at top and bottom"
	reset.pressed.connect(func() -> void: view_reset.emit())
	row.add_child(reset)
	box.add_child(row)


## Volcano, asteroid and tsunami buttons: pick a size, press the button, then
## click the planet where it should happen.
func _disaster_controls(box: VBoxContainer) -> void:
	_header(box, "Disasters")
	_hazard_row(box, "Asteroid", "impact", IMPACT_SIZES, 2)
	_hazard_row(box, "Volcano", "volcano", VOLCANO_SIZES, 2)
	_hazard_row(box, "Tsunami", "tsunami", TSUNAMI_SIZES, 3)
	_hazard_row(box, "Wildfire", "wildfire", WILDFIRE_SIZES, 1)
	_hazard_row(box, "Hurricane", "hurricane", HURRICANE_SIZES, 3)
	_hazard_row(box, "Flood", "flood", FLOOD_SIZES, 1)
	_hazard_row(box, "Drought", "drought", DROUGHT_SIZES, 0)
	_hazard_row(box, "Blizzard", "blizzard", BLIZZARD_SIZES, 1)
	_hazard_row(box, "Landslide", "landslide", LANDSLIDE_SIZES, 1)
	_hazard_note = Label.new()
	_hazard_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hazard_note.add_theme_font_size_override("font_size", 12)
	_hazard_note.add_theme_color_override("font_color", NOTE_COLOR)
	_hazard_note.visible = false
	box.add_child(_hazard_note)
	_hint(box, "Press a button, then click the planet. Tsunamis start at the spot (click the sea). Hurricanes form over the sea and run their course.")

	var rate_row := HBoxContainer.new()
	var rate_name := Label.new()
	rate_name.text = "Natural disasters"
	rate_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rate_name.add_theme_font_size_override("font_size", 14)
	rate_row.add_child(rate_name)
	var rate_val := Label.new()
	rate_val.add_theme_color_override("font_color", VALUE_COLOR)
	rate_val.add_theme_font_size_override("font_size", 14)
	rate_val.text = HAZARD_RATE_NAMES[2]
	rate_row.add_child(rate_val)
	box.add_child(rate_row)
	var rate := HSlider.new()
	rate.min_value = 0
	rate.max_value = HAZARD_RATES.size() - 1
	rate.step = 1
	rate.value = 2
	rate.focus_mode = Control.FOCUS_NONE
	rate.scrollable = false
	rate.tooltip_text = "How often volcanoes erupt, asteroids hit, great earthquakes strike and fires, storms, floods, droughts, blizzards and landslides happen by themselves."
	rate.value_changed.connect(func(v: float) -> void:
		rate_val.text = HAZARD_RATE_NAMES[int(v)]
		hazard_rate_changed.emit(HAZARD_RATES[int(v)])
	)
	box.add_child(rate)


func _hazard_row(box: VBoxContainer, title: String, kind: String, sizes: Array, default_level: int) -> void:
	var row := HBoxContainer.new()
	var pick := OptionButton.new()
	for name in sizes:
		pick.add_item(name)
	pick.select(default_level)
	pick.focus_mode = Control.FOCUS_NONE
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.clip_text = true
	pick.add_theme_font_size_override("font_size", 13)   # The longest size name must fit
	row.add_child(pick)
	var go := Button.new()
	go.text = title
	go.focus_mode = Control.FOCUS_NONE
	go.custom_minimum_size = Vector2(84, 0)
	go.pressed.connect(func() -> void: hazard_requested.emit(kind, pick.selected))
	row.add_child(go)
	box.add_child(row)


## Shows (or, with "", hides) what the disaster buttons are waiting for.
func set_hazard_note(text: String) -> void:
	if not is_instance_valid(_hazard_note):
		return
	_hazard_note.text = text
	_hazard_note.visible = text != ""


func _hint(box: VBoxContainer, text: String) -> void:
	var hint := Label.new()
	hint.text = text
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # Or a long hint stretches the whole panel
	hint.add_theme_font_size_override("font_size", 12)
	hint.modulate = Color(1, 1, 1, 0.5)
	box.add_child(hint)


func _summary_text() -> String:
	var lines := PackedStringArray()
	lines.append("Diameter: %s" % _fmt_km(cfg.diameter_km))
	lines.append("Day length: %s" % TimeFormat.duration(cfg.day_length_s()))
	lines.append("Surface water: %s" % _fmt_percent(cfg.water_percent))
	lines.append("Terrain height: %s" % _fmt_km1(cfg.terrain_height_km))
	lines.append("Land grouping: %s" % _fmt_grouping(cfg.grouping))
	lines.append("Seed: %d" % cfg.terrain_seed)
	lines.append("Axial tilt: %s" % _fmt_deg(cfg.axial_tilt_deg))
	lines.append("Air: %s, CO2 %s, O2 %s, CH4 %s" % [_fmt_atm(cfg.pressure_atm),
			_fmt_gas_percent(cfg.co2_percent), _fmt_gas_percent(cfg.o2_percent), _fmt_ppm(cfg.ch4_ppm)])
	lines.append("Star: %s, %s" % [_fmt_solar(cfg.star_mass_solar), _fmt_life(cfg.star_age_fraction)])
	lines.append("Orbit: %s, eccentricity %s" % [_fmt_au(cfg.orbit_au), _fmt_ecc(cfg.eccentricity)])
	for i in cfg.moons.size():
		var m: Dictionary = cfg.moons[i]
		lines.append("Moon %d: %s, %s, tilt %s" % [i + 1, _fmt_km(m["diameter_km"]),
				_fmt_radii(m["distance_radii"]), _fmt_deg(m["inclination_deg"])])
	lines.append("Terrain ×%s, tides ×%s" % [TimeFormat.thousands(cfg.vertical_exaggeration),
			TimeFormat.thousands(cfg.tide_exaggeration)])
	return "\n".join(lines)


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
## kind: "terrain", "moons", "terrain_moons", "moon_count", "climate" or "" (read live, no rebuild).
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
	s.scrollable = false  # The wheel scrolls the panel instead of changing the planet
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
		"climate":
			climate_changed.emit()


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
	_rebuild_all()


func _on_randomize() -> void:
	cfg.randomize_earthlike()
	_rebuild_all()


func _rebuild_all() -> void:
	_build()
	terrain_changed.emit()
	moons_changed.emit()
	climate_changed.emit()


# --- Value formatters -------------------------------------------------------

func _fmt_km(v: float) -> String:
	return "%s km" % _thousands(v)


func _fmt_km1(v: float) -> String:
	return "%.1f km" % v


func _fmt_rpm(v: float) -> String:
	return "%.5f rpm (day %s)" % [v, TimeFormat.duration(60.0 / v)]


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


func _fmt_atm(v: float) -> String:
	if v < 0.01:
		return "%.3f atm" % v
	if v < 10.0:
		return "%.2f atm" % v
	return "%.0f atm" % v


## v in percent; small amounts in ppm.
func _fmt_gas_percent(v: float) -> String:
	if v < 0.1:
		return "%s ppm" % _thousands(v * 1.0e4)
	if v < 10.0:
		return "%.2f%%" % v
	return "%.1f%%" % v


func _fmt_ppm(v: float) -> String:
	if v < 100.0:
		return "%.1f ppm" % v
	if v < 1000.0:
		return "%d ppm" % int(v)
	return "%.2f%%" % (v / 1.0e4)


func _fmt_solar(v: float) -> String:
	return "%.2f × Sun" % v


func _fmt_life(v: float) -> String:
	return "%d%%" % roundi(v * 100.0)


func _fmt_au(v: float) -> String:
	return "%.3f AU" % v if v < 0.1 else "%.2f AU" % v


func _fmt_ecc(v: float) -> String:
	return "%.3f" % v


func _fmt_times(v: float) -> String:
	return "×%s" % TimeFormat.thousands(v)


static func _thousands(v: float) -> String:
	return TimeFormat.thousands(v)
