extends CanvasLayer
## The creature index: a gallery of every creature the player has ever seen (see
## CreatureIndex), newest first, with the details of the one that is picked.
## Opens over the planet in both phases. Also saves the index every few seconds.

const CreatureIndex = preload("res://scripts/life/creature_index.gd")
const CreatureArt = preload("res://scripts/life/creature_art.gd")
const CreatureViewer = preload("res://scripts/life/creature_viewer.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")

const CARD := Vector2(136, 146)
const PICTURE := Vector2(116, 92)       ## Largest picture on a card
const DETAIL_WIDTH := 310.0
const MAX_THUMBS := 400
const DRAW_BUDGET_MS := 8               ## New pictures drawn per frame, at most this long
const SAVE_S := 2.0
const TEXT := Color(0.85, 0.88, 0.95)
const ACCENT := Color(0.55, 0.78, 1.0)

var index := CreatureIndex.new()

var _b                                  ## Biosphere being played (null during setup)
var _root: PanelContainer
var _count: Label
var _filter: OptionButton
var _scroll: ScrollContainer
var _grid: Control
var _empty: Label
var _detail: VBoxContainer
var _picture: TextureRect
var _name: Label
var _where: Label
var _text: RichTextLabel
var _viewer: CreatureViewer
var _shown: Array[int] = []             ## Entries in the gallery, as positions in index.entries
var _picked := -1                       ## Position in index.entries, or -1
var _thumbs := {}                       ## Position in index.entries -> ImageTexture
var _stale := true
var _save_in := SAVE_S


func _init() -> void:
	layer = 3
	visible = false
	index.changed.connect(func() -> void: _stale = true)


func _ready() -> void:
	# Tools run with a script as main loop must not add to the player's collection.
	if Engine.get_main_loop().get_script() == null:
		index.load_from(CreatureIndex.DEFAULT_PATH)
	_root = PanelContainer.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.offset_top = 46.0       # Below the music button
	_root.offset_right = -10.0
	_root.offset_bottom = -10.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12)
	_root.add_theme_stylebox_override("panel", style)
	add_child(_root)
	set_left_width(340.0)
	var col := VBoxContainer.new()
	_root.add_child(col)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 14)
	col.add_child(bar)
	bar.add_child(_label("Creature index", 18))
	_count = _label("", 13)
	_count.modulate = Color(1, 1, 1, 0.65)
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count.clip_text = true
	bar.add_child(_count)
	_filter = OptionButton.new()
	_filter.add_item("All planets")
	_filter.add_item("This planet")
	_filter.focus_mode = Control.FOCUS_NONE
	_filter.item_selected.connect(func(_i: int) -> void:
		_scroll.scroll_vertical = 0
		_refresh()
	)
	bar.add_child(_filter)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_index)
	bar.add_child(close)

	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 14)
	col.add_child(row)
	_empty = _label("", 15)
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(_empty)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(_scroll)
	# One control draws all the cards, and only those in sight: there can be thousands.
	_grid = Control.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_grid.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_grid.draw.connect(_draw_cards)
	_grid.gui_input.connect(_on_grid_input)
	_grid.resized.connect(_fit_grid)
	_scroll.add_child(_grid)
	_scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _grid.queue_redraw())

	_detail = VBoxContainer.new()
	_detail.custom_minimum_size = Vector2(DETAIL_WIDTH, 0)
	row.add_child(_detail)
	_picture = TextureRect.new()
	_picture.custom_minimum_size = Vector2(DETAIL_WIDTH, 220)
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_detail.add_child(_picture)
	_name = _label("", 18)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.add_child(_name)
	_where = _label("", 12)
	_where.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_where.modulate = Color(1, 1, 1, 0.65)
	_detail.add_child(_where)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.add_theme_font_size_override("normal_font_size", 13)
	_text.add_theme_font_size_override("bold_font_size", 13)
	_detail.add_child(_text)
	var turn := Button.new()
	turn.text = "3D picture"
	turn.focus_mode = Control.FOCUS_NONE
	turn.pressed.connect(func() -> void:
		if _picked >= 0:
			var e := index.entries[_picked]
			_viewer.show_species(CreatureIndex.registry_for(e), e["id"])
	)
	_detail.add_child(turn)

	_viewer = CreatureViewer.new()
	_viewer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_viewer.offset_left = _root.offset_left + 20.0
	_viewer.offset_right = -30.0
	_viewer.offset_top = 66.0
	_viewer.offset_bottom = -30.0
	add_child(_viewer)


## The planet being played, or null when there is none.
func set_biosphere(b) -> void:
	_b = b
	_stale = true
	if b == null:
		_filter.select(0)
		return
	index.begin_planet()
	b.reg.renamed.connect(func(id: int) -> void:
		if _b != null:
			index.rename(id, _b.reg.custom_name[id])
	)


## Adds species of the planet being played to the index.
func saw(ids: Array) -> void:
	if _b == null:
		return
	for id in ids:
		index.record(_b.reg, id, _b.year)


## Leaves room for the control panel at the left edge.
func set_left_width(w: float) -> void:
	_root.offset_left = w + 10.0
	if _viewer != null:
		_viewer.offset_left = w + 30.0


func open_index() -> void:
	visible = true
	_filter.visible = _b != null
	_scroll.scroll_vertical = 0
	_picked = index.entries.size() - 1
	_refresh()


func close_index() -> void:
	_viewer.close_viewer()
	visible = false


func _process(delta: float) -> void:
	_save_in -= delta
	if _save_in <= 0.0:
		_save_in = SAVE_S
		index.flush()
		if visible:
			_stale = true      # Species counts move on as life evolves
	if visible and _stale:
		_refresh()


func _exit_tree() -> void:
	index.flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		index.flush()


## Before main.gd sees the key, which would step out of the 2D view underneath.
func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if _viewer.visible:
			_viewer.close_viewer()
		else:
			close_index()
		get_viewport().set_input_as_handled()


# --- Gallery --------------------------------------------------------------------

func _refresh() -> void:
	_stale = false
	var here_only := _b != null and _filter.selected == 1
	_shown.clear()
	var planets := {}
	for i in range(index.entries.size() - 1, -1, -1):
		var p: int = index.entries[i]["planet"]
		planets[p] = true
		if not here_only or (index.planet > 0 and p == index.planet):
			_shown.append(i)
	_count.text = "%d creature%s seen on %d planet%s" % [index.entries.size(), "" if index.entries.size() == 1 else "s",
			planets.size(), "" if planets.size() == 1 else "s"]
	if _b != null:
		_count.text += "   ·   this planet: %d of %d species seen" % [index.seen_here(), _b.reg.count]
	if not _shown.has(_picked):
		_picked = _shown[0] if not _shown.is_empty() else -1
	_empty.visible = _shown.is_empty()
	_empty.text = "You haven't seen any creatures %s yet.\n\nOnce life has begun, press F until you reach the world map, then double-click a cell to step inside. Every creature you meet there is added here." % (
			"on this planet" if here_only else "")
	_empty.text = _empty.text.replace("  ", " ")
	_scroll.visible = not _shown.is_empty()
	_detail.visible = _picked >= 0
	_fit_grid()
	_show_detail()


func _columns() -> int:
	return maxi(1, int(_grid.size.x / CARD.x))


func _fit_grid() -> void:
	_grid.custom_minimum_size.y = ceilf(float(_shown.size()) / _columns()) * CARD.y
	_grid.queue_redraw()


func _card_rect(k: int) -> Rect2:
	var n := _columns()
	return Rect2(Vector2(k % n, k / n) * CARD, CARD).grow(-4.0)


func _draw_cards() -> void:
	var n := _columns()
	var top := _scroll.scroll_vertical
	var first := maxi(int(top / CARD.y), 0) * n
	var last := mini((int((top + _scroll.size.y) / CARD.y) + 1) * n, _shown.size())
	var font := ThemeDB.fallback_font
	var until := Time.get_ticks_msec() + DRAW_BUDGET_MS
	var missing := false
	for k in range(first, last):
		var i := _shown[k]
		var e := index.entries[i]
		var r := _card_rect(k)
		_grid.draw_rect(r, Color(0.12, 0.17, 0.26) if i == _picked else Color(0.08, 0.1, 0.16))
		if i == _picked:
			_grid.draw_rect(r, ACCENT, false, 1.5)
		if not _thumbs.has(i) and Time.get_ticks_msec() < until:
			if _thumbs.size() >= MAX_THUMBS:
				_thumbs.clear()
			var pic := _picture_of(e, 24.0)
			_thumbs[i] = [pic, CreatureArt.card_size(CreatureIndex.registry_for(e), e["id"], pic.get_size(), PICTURE)]
		if _thumbs.has(i):
			var tex: ImageTexture = _thumbs[i][0]
			var sz: Vector2 = _thumbs[i][1]
			_grid.draw_texture_rect(tex, Rect2(r.position + Vector2(r.size.x, PICTURE.y + 8.0) * 0.5 - sz * 0.5, sz), false)
		else:
			missing = true
		var x := r.position.x + 6.0
		var w := r.size.x - 12.0
		_line(font, CreatureIndex.name_of(e), Vector2(x, r.end.y - 23.0), w, 13, TEXT)
		_line(font, "Planet %d" % e["planet"], Vector2(x, r.end.y - 8.0), w, 11, Color(TEXT, 0.55))
	if missing:
		_grid.queue_redraw.call_deferred()


## One centred line of text, cut off with "…" when it is too long.
func _line(font: Font, text: String, at: Vector2, w: float, fs: int, c: Color) -> void:
	var tl := TextLine.new()
	tl.add_string(text, font, fs)
	tl.width = w
	tl.alignment = HORIZONTAL_ALIGNMENT_CENTER
	tl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	tl.draw(_grid.get_canvas_item(), at - Vector2(0, tl.get_line_ascent()), c)


func _on_grid_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var n := _columns()
	var col := int(event.position.x / CARD.x)
	var k := int(event.position.y / CARD.y) * n + col
	if col < n and k >= 0 and k < _shown.size():
		_picked = _shown[k]
		_grid.queue_redraw()
		_show_detail()


# --- Details --------------------------------------------------------------------

var _detail_of := -1                    ## Entry whose picture is in the details


func _show_detail() -> void:
	if _picked < 0:
		return
	var e := index.entries[_picked]
	var id: int = e["id"]
	var here: bool = _b != null and e["planet"] == index.planet
	_name.text = CreatureIndex.name_of(e)
	_where.text = "Planet %d%s  ·  first seen at %s" % [e["planet"], " (this planet)" if here else "", HistoryGraph.fmt_years(e["year"])]
	if here:
		_where.text += "  ·  " + ("alive" if _b.reg.is_alive(id) else "extinct since %s" % HistoryGraph.fmt_years(_b.reg.extinct_year[id]))
	if _detail_of == _picked:
		return
	_detail_of = _picked
	_picture.texture = _picture_of(e, 60.0)
	var pr := SpeciesTraits.profile(CreatureIndex.registry_for(e), id)
	var out := ""
	if e["news"] != "":
		out += "[color=#b4ebb8]%s[/color]\n\n" % e["news"]
	for s in [["Appearance", pr["appearance"]], ["Way of life", pr["life"]], ["Habitat", pr["habitat"]], ["Origin", e["origin"]]]:
		if s[1] != "":
			out += "[b]%s[/b]\n%s\n\n" % s
	_text.text = out
	_text.scroll_to_line(0)


static func _picture_of(e: Dictionary, len: float) -> ImageTexture:
	return ImageTexture.create_from_image(CreatureArt.portrait(CreatureIndex.registry_for(e), e["id"], len))


static func _label(text: String, fs: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", TEXT)
	return l
