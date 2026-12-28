extends CanvasLayer
## Right-hand panel for the life simulation (running phase only).

signal overlay_mode_changed(mode: int)
signal species_view_requested(id: int)    ## Show this species in the 2D cell view
signal species_seen(id: int)              ## Its card or 3D picture was opened
signal index_requested                    ## Open the creature index

const BiosphereOverlay = preload("res://scripts/life/biosphere_overlay.gd")
const ClimateZones = preload("res://scripts/life/climate_zones.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")
const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const FamilyTreeView = preload("res://scripts/life/family_tree_view.gd")
const ExtinctView = preload("res://scripts/life/extinct_view.gd")
const CreatureViewer = preload("res://scripts/life/creature_viewer.gd")
const TREE_HINT := "newest at the top   ·   wheel: zoom, drag: pan, click: details & rename, double-click: see it in 2D, double-click a 3D picture: enlarge"
const DEAD_HINT := "latest first   ·   wheel: scroll, click: details & rename, double-click: 3D picture"
const TREE_REFRESH_S := 1.0
const TOP_SPECIES := 8
const PANEL_WIDTH := 300.0
const HEADER_COLOR := Color(0.55, 0.78, 1.0)
const VALUE_COLOR := Color(0.85, 0.88, 0.95)
const NOTE_COLOR := Color(1.0, 0.78, 0.45)

var _panel: PanelContainer
var _box: VBoxContainer
var _status: Label
var _note: Label
var _stats: Label
var _mode: OptionButton
var _limbs_btn: CheckButton
var _legend: Label
var _zone_legend: VBoxContainer   ## Colour key, shown with the climate-zone overlay
var _species_graph: HistoryGraph
var _biomass_graph: HistoryGraph
var _top_box: VBoxContainer
var _tree_popup: PanelContainer
var _tree: FamilyTreeView
var _dead: ExtinctView                    ## The dead creatures page, in place of the tree
var _dead_btn: Button
var _tree_title: Label
var _tree_hint: Label
var _viewer: CreatureViewer
var _tree_age := 0.0
var _rename_box: PanelContainer
var _rename_swatch: ColorRect
var _rename_title: Label
var _rename_edit: LineEdit
var _rename_id := -1
var _card_text: RichTextLabel
var _card_parent: Button
var _hover_box: PanelContainer
var _hover_swatch: ColorRect
var _hover_label: Label
var _b                     ## Biosphere shown


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_panel.offset_left = -PANEL_WIDTH
	_panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.11, 0.88)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	# The title stays put above the scrolling part: the Music button sits beside it.
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	_panel.add_child(outer)
	var title := Label.new()
	title.text = "Life"
	title.add_theme_font_size_override("font_size", 22)
	outer.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 6)
	var gutter := MarginContainer.new()   # Keeps the scrollbar off the text
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_theme_constant_override("margin_right", 6)
	scroll.add_child(gutter)
	gutter.add_child(_box)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", VALUE_COLOR)
	_box.add_child(_status)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", 12)
	_note.add_theme_color_override("font_color", NOTE_COLOR)
	_note.visible = false
	_box.add_child(_note)

	_header("Map overlay")
	_mode = OptionButton.new()
	for i in BiosphereOverlay.MODE_NAMES.size():
		_mode.add_item(BiosphereOverlay.MODE_NAMES[i], i)
	_mode.select(BiosphereOverlay.Mode.BIOMASS)
	_mode.focus_mode = Control.FOCUS_NONE
	_mode.item_selected.connect(func(i: int) -> void:
		_update_legend()
		overlay_mode_changed.emit(i)
	)
	_box.add_child(_mode)
	_limbs_btn = CheckButton.new()
	_limbs_btn.text = "Only limbed creatures & plants"
	_limbs_btn.tooltip_text = "Hide everything except plants and creatures that have grown limbs"
	_limbs_btn.focus_mode = Control.FOCUS_NONE
	_limbs_btn.visible = false  # Appears once some creature has limbs
	_limbs_btn.toggled.connect(func(_on: bool) -> void: overlay_mode_changed.emit(overlay_mode()))
	_box.add_child(_limbs_btn)
	_legend = Label.new()
	_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_legend.add_theme_font_size_override("font_size", 12)
	_legend.modulate = Color(1, 1, 1, 0.6)
	_box.add_child(_legend)
	_zone_legend = VBoxContainer.new()
	_zone_legend.add_theme_constant_override("separation", 1)
	for z in range(1, ClimateZones.INFO.size()):
		var zr := HBoxContainer.new()
		var sw := ColorRect.new()
		sw.custom_minimum_size = Vector2(12, 12)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.color = ClimateZones.zone_color(z)
		zr.add_child(sw)
		var zl := Label.new()
		zl.text = ClimateZones.zone_name(z)
		zl.add_theme_font_size_override("font_size", 12)
		zl.modulate = Color(1, 1, 1, 0.75)
		zr.add_child(zl)
		_zone_legend.add_child(zr)
	_zone_legend.visible = false
	_box.add_child(_zone_legend)
	_update_legend()

	var tree_btn := Button.new()
	tree_btn.text = "Family tree…"
	tree_btn.focus_mode = Control.FOCUS_NONE
	tree_btn.tooltip_text = "How the living species are related, and a page of the dead ones"
	tree_btn.pressed.connect(func() -> void: set_tree_visible(not _tree_popup.visible))
	_box.add_child(tree_btn)
	var index_btn := Button.new()
	index_btn.text = "Creature index…"
	index_btn.focus_mode = Control.FOCUS_NONE
	index_btn.tooltip_text = "Every creature you have ever seen, on any planet"
	index_btn.pressed.connect(func() -> void: index_requested.emit())
	_box.add_child(index_btn)

	_header("Biosphere")
	_stats = Label.new()
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats.add_theme_font_size_override("font_size", 13)
	_box.add_child(_stats)
	_species_graph = HistoryGraph.new()
	_species_graph.title = "Living species"
	_species_graph.value_unit = " species"
	_box.add_child(_species_graph)
	_biomass_graph = HistoryGraph.new()
	_biomass_graph.title = "Total biomass"
	_biomass_graph.value_format = "%.1f"
	_box.add_child(_biomass_graph)

	_header("Most abundant species")
	_top_box = VBoxContainer.new()
	_top_box.add_theme_constant_override("separation", 4)
	_box.add_child(_top_box)
	var tip := Label.new()
	tip.text = "Click a species (here or in the family tree) to rename it."
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.add_theme_font_size_override("font_size", 11)
	tip.modulate = Color(1, 1, 1, 0.5)
	_box.add_child(tip)
	_build_tree_popup()
	_build_rename_box()
	_build_hover_box()


## Lets the family tree and 3D picture use the space the left panel leaves free.
func set_left_width(w: float) -> void:
	_tree_popup.offset_left = w + 10.0
	_viewer.offset_left = w + 30.0


## The family tree opens over the planet, between the two side panels.
func _build_tree_popup() -> void:
	_tree_popup = PanelContainer.new()
	_tree_popup.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tree_popup.offset_left = 350.0
	_tree_popup.offset_right = -PANEL_WIDTH - 10.0
	_tree_popup.offset_top = 10.0
	_tree_popup.offset_bottom = -10.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08, 0.97)
	style.set_corner_radius_all(6)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	_tree_popup.add_theme_stylebox_override("panel", style)
	_tree_popup.visible = false
	add_child(_tree_popup)
	var col := VBoxContainer.new()
	_tree_popup.add_child(col)
	var bar := HBoxContainer.new()
	col.add_child(bar)
	var title := Label.new()
	_tree_title = title
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(title)
	_dead_btn = Button.new()
	_dead_btn.focus_mode = Control.FOCUS_NONE
	_dead_btn.pressed.connect(func() -> void: show_dead(not _dead.visible))
	bar.add_child(_dead_btn)
	var hint := Label.new()
	_tree_hint = hint
	hint.add_theme_font_size_override("font_size", 12)
	hint.modulate = Color(1, 1, 1, 0.55)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # Or it stretches the tree over the right panel
	col.add_child(hint)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func() -> void: set_tree_visible(false))
	bar.add_child(close)
	_tree = FamilyTreeView.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.species_clicked.connect(open_rename)
	_tree.species_opened.connect(_on_species_opened)
	_tree.picture_opened.connect(_on_picture_opened)
	col.add_child(_tree)
	_dead = ExtinctView.new()
	_dead.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dead.species_clicked.connect(open_rename)
	_dead.picture_opened.connect(_on_picture_opened)
	col.add_child(_dead)
	show_dead(false)
	# The big 3D picture sits over the tree.
	_viewer = CreatureViewer.new()
	_viewer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_viewer.offset_left = 370.0
	_viewer.offset_right = -PANEL_WIDTH - 30.0
	_viewer.offset_top = 30.0
	_viewer.offset_bottom = -30.0
	add_child(_viewer)


## Switches the popup between the tree of the living and the page of the dead.
func show_dead(on: bool) -> void:
	if _rename_box != null and _rename_box.visible:
		close_rename()
	_dead.visible = on
	_tree.visible = not on
	_dead.scroll_vertical = 0
	_tree_title.text = "Dead creatures" if on else "Family tree of life"
	_tree_hint.text = DEAD_HINT if on else TREE_HINT
	_dead_btn.text = "Back to tree" if on else "Dead creatures"
	_refresh_tree()


func _refresh_tree() -> void:
	_tree_age = 0.0
	if _b == null:
		return
	if _dead.visible:
		_dead.refresh(_b)
	else:
		_tree.refresh(_b)


## Double click on a branch: close the tree and look at the species in 2D. A
## species that has died out has nowhere to be seen, so it opens in 3D instead.
func _on_species_opened(id: int) -> void:
	if _b == null or id < 0 or id >= _b.reg.count:
		return
	close_rename()
	if _b.reg.is_alive(id):
		set_tree_visible(false)
		species_view_requested.emit(id)
	else:
		species_seen.emit(id)
		_viewer.show_species(_b.reg, id, "extinct: no living population to visit")


func _on_picture_opened(id: int) -> void:
	if _b == null or id < 0 or id >= _b.reg.count:
		return
	close_rename()
	species_seen.emit(id)
	_viewer.show_species(_b.reg, id)


## A small box for naming a species; opens next to where it was clicked.
func _build_rename_box() -> void:
	_rename_box = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.12, 0.18, 0.98)
	style.border_color = Color(0.55, 0.78, 1.0, 0.6)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	_rename_box.add_theme_stylebox_override("panel", style)
	_rename_box.custom_minimum_size = Vector2(400, 0)
	_rename_box.visible = false
	add_child(_rename_box)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_rename_box.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	_rename_swatch = ColorRect.new()
	_rename_swatch.custom_minimum_size = Vector2(12, 12)
	_rename_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_rename_swatch)
	_rename_title = Label.new()
	_rename_title.add_theme_font_size_override("font_size", 13)
	_rename_title.add_theme_color_override("font_color", HEADER_COLOR)
	head.add_child(_rename_title)
	_card_parent = Button.new()
	_card_parent.focus_mode = Control.FOCUS_NONE
	_card_parent.flat = true
	_card_parent.add_theme_font_size_override("font_size", 12)
	_card_parent.add_theme_color_override("font_color", HEADER_COLOR)
	_card_parent.pressed.connect(func() -> void:
		var p: int = _b.reg.parent[_rename_id] if _b != null and _rename_id >= 0 else -1
		if p >= 0:
			open_rename(p, _rename_box.position + _rename_box.size * 0.5 - Vector2(0, 14))
	)
	col.add_child(_card_parent)
	_card_text = RichTextLabel.new()
	_card_text.bbcode_enabled = true
	_card_text.fit_content = false
	_card_text.scroll_active = true
	_card_text.custom_minimum_size = Vector2(376, 270)
	_card_text.add_theme_font_size_override("normal_font_size", 12)
	_card_text.add_theme_font_size_override("bold_font_size", 12)
	col.add_child(_card_text)
	_rename_edit = LineEdit.new()
	_rename_edit.max_length = SpeciesRegistry.MAX_NAME
	_rename_edit.select_all_on_focus = true
	_rename_edit.text_submitted.connect(func(_t: String) -> void: _commit_rename())
	_rename_edit.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
			close_rename()
			_rename_edit.accept_event()
	)
	col.add_child(_rename_edit)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(buttons)
	var reset := Button.new()
	reset.text = "Default name"
	reset.focus_mode = Control.FOCUS_NONE
	reset.tooltip_text = "Go back to the automatic name"
	reset.pressed.connect(func() -> void:
		_rename_edit.text = ""
		_commit_rename()
	)
	buttons.add_child(reset)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(close_rename)
	buttons.add_child(cancel)
	var save := Button.new()
	save.text = "Save"
	save.focus_mode = Control.FOCUS_NONE
	save.pressed.connect(_commit_rename)
	buttons.add_child(save)


## Opens the rename box for a species, near screen position `at`.
func open_rename(id: int, at: Vector2) -> void:
	if _b == null or id < 0 or id >= _b.reg.count:
		return
	_rename_id = id
	species_seen.emit(id)
	_tree.selected = id
	_tree.queue_redraw()
	_rename_swatch.color = _b.reg.color(id)
	_rename_title.text = _b.reg.name_of(id)
	var par: int = _b.reg.parent[id]
	_card_parent.visible = par >= 0
	_card_parent.text = "Descended from %s  ›" % _b.reg.name_of(par) if par >= 0 else ""
	_card_text.text = _card_bbcode(id)
	_card_text.scroll_to_line(0)
	_rename_edit.text = _b.reg.name_of(id)
	_rename_edit.placeholder_text = SpeciesRegistry.default_name(id)
	_rename_box.visible = true
	_rename_box.reset_size()
	var view := get_viewport().get_visible_rect().size
	var box := _rename_box.get_combined_minimum_size()
	_rename_box.position = Vector2(clampf(at.x - box.x * 0.5, 8.0, view.x - box.x - 8.0),
			clampf(at.y + 14.0, 8.0, view.y - box.y - 8.0))
	_rename_edit.grab_focus()
	_rename_edit.select_all()


## The species card text: written profile (or the AI one if present), the
## procedural sections, what is new against the parent, and how it is doing now.
func _card_bbcode(id: int) -> String:
	var reg = _b.reg
	var pr := SpeciesTraits.profile(reg, id)
	var out := ""
	if reg.ai_prose[id] != "":
		out += "%s\n\n" % reg.ai_prose[id]
	var inn := SpeciesTraits.innovation_line(reg, id)
	if inn != "":
		out += "[color=#b4ebb8]%s[/color]\n\n" % inn
	for k in [["appearance", "Appearance"], ["life", "Way of life"], ["habitat", "Habitat"], ["origin", "Origin"]]:
		if pr[k[0]] != "":
			out += "[b]%s[/b]\n%s\n\n" % [k[1], pr[k[0]]]
	var share: float = 100.0 * reg.biomass[id] / maxf(_b.total_biomass, 1.0e-9)
	var now := "alive: %.0f%% of biomass in %d populations" % [share, reg.tiles[id]] if reg.is_alive(id) \
			else "extinct %s" % HistoryGraph.fmt_years(reg.extinct_year[id])
	out += "[color=#9ca0ad]Now: %s. Average genome: %s[/color]" % [now, Genome.describe(reg.mean_genome, id * Genome.SIZE)]
	return out


func close_rename() -> void:
	_rename_box.visible = false
	_rename_edit.release_focus()
	_rename_id = -1
	_tree.selected = -1
	_tree.queue_redraw()


func _commit_rename() -> void:
	if _b != null and _rename_id >= 0:
		_b.reg.rename(_rename_id, _rename_edit.text)
	close_rename()


## Refreshes every place a name is shown.
func _on_renamed(_id: int) -> void:
	if _b != null:
		show_biosphere(_b)
		_tree.queue_redraw()
		if _dead.visible:
			_dead.refresh(_b)


## Tooltip for the planet: the species under the mouse (shown by main).
func _build_hover_box() -> void:
	_hover_box = PanelContainer.new()
	_hover_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.12, 0.18, 0.92)
	style.set_corner_radius_all(4)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	_hover_box.add_theme_stylebox_override("panel", style)
	_hover_box.visible = false
	add_child(_hover_box)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_box.add_child(row)
	_hover_swatch = ColorRect.new()
	_hover_swatch.custom_minimum_size = Vector2(10, 10)
	_hover_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_hover_swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_hover_swatch)
	_hover_label = Label.new()
	_hover_label.add_theme_font_size_override("font_size", 12)
	_hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_hover_label)


## Shows the species `id` at screen position `at` (id < 0 hides the tooltip).
func show_planet_hover(id: int, share: float, at: Vector2) -> void:
	if _b == null or id < 0 or id >= _b.reg.count:
		_hover_box.visible = false
		return
	_hover_swatch.color = _b.reg.color(id)
	_hover_label.text = "%s\n%.0f%% of the life here" % [_b.reg.name_of(id), 100.0 * share]
	_hover_box.visible = true
	_hover_box.reset_size()
	var view := get_viewport().get_visible_rect().size
	var box := _hover_box.get_combined_minimum_size()
	_hover_box.position = Vector2(minf(at.x + 16.0, view.x - box.x - 4.0), minf(at.y + 16.0, view.y - box.y - 4.0))


func tree_visible() -> bool:
	return _tree_popup.visible


func set_tree_visible(on: bool) -> void:
	_tree_popup.visible = on
	if not on and _viewer != null:
		_viewer.close_viewer()
	if not on and _rename_box.visible:
		close_rename()
	if on:
		show_dead(false)


## Closes whatever is open on top (species card, 3D picture, dead creatures, family tree), one per
## call. Returns false if nothing was.
func close_top() -> bool:
	if _rename_box.visible:
		close_rename()
	elif _viewer.visible:
		_viewer.close_viewer()
	elif _tree_popup.visible and _dead.visible:
		show_dead(false)
	elif _tree_popup.visible:
		set_tree_visible(false)
	else:
		return false
	return true


## For a new planet: closes everything and drops the limbs filter, which would hide
## all of its (limbless) early life.
func reset() -> void:
	set_tree_visible(false)
	_limbs_btn.set_pressed_no_signal(false)
	_limbs_btn.visible = false


func _process(delta: float) -> void:
	if _tree_popup != null and _tree_popup.visible and _b != null:
		_tree_age += delta
		if _tree_age >= TREE_REFRESH_S:
			_refresh_tree()


## Whether the map shows only plants and limbed creatures.
func limbs_only() -> bool:
	return is_instance_valid(_limbs_btn) and _limbs_btn.visible and _limbs_btn.button_pressed


## Shows the limbs filter once limbed creatures exist (and keeps it while it is on).
func set_limbs_available(available: bool) -> void:
	if is_instance_valid(_limbs_btn):
		_limbs_btn.visible = available or _limbs_btn.button_pressed


func overlay_mode() -> int:
	return _mode.get_selected_id() if is_instance_valid(_mode) else BiosphereOverlay.Mode.BIOMASS


## status: one line on what life is doing; note: a warning (empty hides it).
func set_status(status: String, note: String, stats: String) -> void:
	_status.text = status
	_note.text = note
	_note.visible = note != ""
	_stats.text = stats


## Pulls the graphs and the species list from the biosphere.
func show_biosphere(b) -> void:
	if _b != b and _rename_box.visible:
		close_rename()
	_b = b
	if not b.reg.renamed.is_connected(_on_renamed):
		b.reg.renamed.connect(_on_renamed)
	_update_legend()
	_species_graph.set_data(b.hist_year, Array(b.hist_species))
	_biomass_graph.set_data(b.hist_year, Array(b.hist_biomass))
	var ids := Array(b.reg.living)
	ids.sort_custom(func(a: int, c: int) -> bool: return b.reg.biomass[a] > b.reg.biomass[c])
	ids = ids.slice(0, TOP_SPECIES)
	while _top_box.get_child_count() < ids.size():
		_top_box.add_child(_species_row())
	for k in _top_box.get_child_count():
		var row: HBoxContainer = _top_box.get_child(k)
		row.visible = k < ids.size()
		if not row.visible:
			continue
		var id: int = ids[k]
		row.set_meta("species", id)
		(row.get_child(0) as ColorRect).color = b.reg.color(id)
		var share: float = 100.0 * b.reg.biomass[id] / maxf(b.total_biomass, 1.0e-9)
		(row.get_child(1) as Label).text = "%s · %.0f%% of biomass, %d populations\n%s" % [
				b.reg.name_of(id), share, b.reg.tiles[id],
				Genome.describe(b.reg.mean_genome, id * Genome.SIZE)]


func _species_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	row.tooltip_text = "Click to rename"
	row.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			open_rename(row.get_meta("species", -1), row.get_global_rect().get_center())
			row.accept_event()
	)
	var sw := ColorRect.new()
	sw.custom_minimum_size = Vector2(12, 12)
	sw.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(sw)
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 12)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	return row


func _update_legend() -> void:
	if _zone_legend != null:
		_zone_legend.visible = overlay_mode() == BiosphereOverlay.Mode.CLIMATE
	match overlay_mode():
		BiosphereOverlay.Mode.BIOMASS:
			_legend.text = "Light orange: little life · dark orange: dense life (log scale). Uncoloured: lifeless."
		BiosphereOverlay.Mode.DOMINANT:
			_legend.text = "Each tile shows its most abundant species. Related species have similar colours; the list below names the largest."
		BiosphereOverlay.Mode.PLATES:
			_legend.text = "Each colour is a tectonic plate. White: active vents at mid-ocean ridges and volcanic arcs."
		BiosphereOverlay.Mode.CLIMATE:
			_legend.text = "Köppen-style climate zones on land, from temperature, seasons and rainfall."
		_:
			_legend.text = ""


func _header(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", HEADER_COLOR)
	_box.add_child(l)
