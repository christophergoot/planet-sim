extends CanvasLayer
## Right-hand panel for the life simulation (running phase only).

signal overlay_mode_changed(mode: int)

const BiosphereOverlay = preload("res://scripts/life/biosphere_overlay.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")
const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const FamilyTreeView = preload("res://scripts/life/family_tree_view.gd")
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
var _legend: Label
var _species_graph: HistoryGraph
var _biomass_graph: HistoryGraph
var _top_box: VBoxContainer
var _tree_popup: PanelContainer
var _tree: FamilyTreeView
var _tree_age := 0.0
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

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_panel.add_child(scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 6)
	scroll.add_child(_box)

	var title := Label.new()
	title.text = "Life"
	title.add_theme_font_size_override("font_size", 22)
	_box.add_child(title)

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
	_legend = Label.new()
	_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_legend.add_theme_font_size_override("font_size", 12)
	_legend.modulate = Color(1, 1, 1, 0.6)
	_box.add_child(_legend)
	_update_legend()

	var tree_btn := Button.new()
	tree_btn.text = "Family tree…"
	tree_btn.focus_mode = Control.FOCUS_NONE
	tree_btn.tooltip_text = "Every species that ever lived, branching over time"
	tree_btn.pressed.connect(func() -> void: set_tree_visible(not _tree_popup.visible))
	_box.add_child(tree_btn)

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
	_build_tree_popup()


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
	title.text = "Family tree of life"
	title.add_theme_font_size_override("font_size", 18)
	bar.add_child(title)
	var hint := Label.new()
	hint.text = "   time →   ·   faded: extinct   ·   wheel: zoom, drag: pan, hover: details"
	hint.add_theme_font_size_override("font_size", 12)
	hint.modulate = Color(1, 1, 1, 0.55)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(hint)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func() -> void: set_tree_visible(false))
	bar.add_child(close)
	_tree = FamilyTreeView.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_tree)


func set_tree_visible(on: bool) -> void:
	_tree_popup.visible = on
	if on and _b != null:
		_tree.refresh(_b)
		_tree_age = 0.0


func _process(delta: float) -> void:
	if _tree_popup != null and _tree_popup.visible and _b != null:
		_tree_age += delta
		if _tree_age >= TREE_REFRESH_S:
			_tree_age = 0.0
			_tree.refresh(_b)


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
	_b = b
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
		(row.get_child(0) as ColorRect).color = b.reg.color(id)
		var share: float = 100.0 * b.reg.biomass[id] / maxf(b.total_biomass, 1.0e-9)
		(row.get_child(1) as Label).text = "%s · %.0f%% of biomass, %d populations\n%s" % [
				SpeciesRegistry.name_of(id), share, b.reg.tiles[id],
				Genome.describe(b.reg.mean_genome, id * Genome.SIZE)]


func _species_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	var sw := ColorRect.new()
	sw.custom_minimum_size = Vector2(12, 12)
	sw.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(sw)
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 12)
	row.add_child(l)
	return row


func _update_legend() -> void:
	match overlay_mode():
		BiosphereOverlay.Mode.BIOMASS:
			_legend.text = "Light orange: little life · dark orange: dense life (log scale). Uncoloured: lifeless."
		BiosphereOverlay.Mode.DOMINANT:
			_legend.text = "Each tile shows its most abundant species. Related species have similar colours; the list below names the largest."
		BiosphereOverlay.Mode.PLATES:
			_legend.text = "Each colour is a tectonic plate. White: active vents at mid-ocean ridges and volcanic arcs."
		_:
			_legend.text = ""


func _header(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", HEADER_COLOR)
	_box.add_child(l)
