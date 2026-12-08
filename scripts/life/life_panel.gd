extends CanvasLayer
## Right-hand panel for the life simulation (running phase only).

signal overlay_mode_changed(mode: int)

const BiosphereOverlay = preload("res://scripts/life/biosphere_overlay.gd")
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
	_mode.item_selected.connect(func(i: int) -> void: overlay_mode_changed.emit(i))
	_box.add_child(_mode)

	_header("Biosphere")
	_stats = Label.new()
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats.add_theme_font_size_override("font_size", 13)
	_box.add_child(_stats)


func overlay_mode() -> int:
	return _mode.get_selected_id() if is_instance_valid(_mode) else BiosphereOverlay.Mode.BIOMASS


## status: one line on what life is doing; note: a warning (empty hides it).
func set_status(status: String, note: String, stats: String) -> void:
	_status.text = status
	_note.text = note
	_note.visible = note != ""
	_stats.text = stats


func _header(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", HEADER_COLOR)
	_box.add_child(l)
