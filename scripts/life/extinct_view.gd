extends ScrollContainer
## The dead creatures page of the family tree: a gallery of every species that is
## gone, the latest to go first. Clicking a card opens the species' details,
## double-clicking it the big 3D picture.

signal species_clicked(id: int, at: Vector2)
signal picture_opened(id: int)

const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")
const CreatureArt = preload("res://scripts/life/creature_art.gd")

const CARD := Vector2(152, 146)
const PICTURE := Vector2(132, 92)       ## Largest picture on a card
const MAX_THUMBS := 400
const DRAW_BUDGET_MS := 8               ## New pictures drawn per frame, at most this long
const TEXT := Color(0.85, 0.88, 0.95)

var _reg: SpeciesRegistry
var _shown := PackedInt32Array()        ## Species ids, in the order of the cards
var _thumbs := {}                       ## Species id -> ImageTexture
var _grid: Control                      ## Draws all the cards in sight: there can be thousands
var _hover := -1
var _swallow := false                   ## The release after a double click is not a click
var _pressed := -1                      ## Species the mouse button went down on


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_grid = Control.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_grid.draw.connect(_draw_cards)
	_grid.gui_input.connect(_on_grid_input)
	_grid.resized.connect(_fit_grid)
	_grid.mouse_exited.connect(func() -> void: _set_hover(-1))
	add_child(_grid)
	get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _grid.queue_redraw())


## Lists the dead of the biosphere's registry. While the player is scrolled down
## the list stays as it is, so the cards don't move under the pointer.
func refresh(biosphere) -> void:
	if biosphere.reg != _reg:
		_reg = biosphere.reg
		_thumbs.clear()
		scroll_vertical = 0
	elif scroll_vertical > 0:
		_grid.queue_redraw()
		return
	var gone := []
	for id in _reg.count:
		if not _reg.is_alive(id):
			gone.append(id)
	gone.sort_custom(func(a: int, b: int) -> bool:
		if _reg.extinct_year[a] != _reg.extinct_year[b]:
			return _reg.extinct_year[a] > _reg.extinct_year[b]
		return a > b
	)
	_shown = PackedInt32Array(gone)
	_fit_grid()


func _columns() -> int:
	return maxi(1, int(_grid.size.x / CARD.x))


func _fit_grid() -> void:
	_grid.custom_minimum_size.y = ceilf(float(_shown.size()) / _columns()) * CARD.y
	_grid.queue_redraw()


func _card_rect(k: int) -> Rect2:
	var n := _columns()
	return Rect2(Vector2(k % n, k / n) * CARD, CARD).grow(-4.0)


## The species whose card is at `pos`, or -1.
func _card_at(pos: Vector2) -> int:
	var n := _columns()
	var col := int(pos.x / CARD.x)
	var k := int(pos.y / CARD.y) * n + col
	return _shown[k] if pos.x >= 0.0 and pos.y >= 0.0 and col < n and k < _shown.size() else -1


func _set_hover(id: int) -> void:
	if id == _hover:
		return
	_hover = id
	_grid.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if id >= 0 else Control.CURSOR_ARROW
	_grid.queue_redraw()


func _on_grid_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_set_hover(_card_at(event.position))
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var id := _card_at(event.position)
		if event.pressed:
			_pressed = id
			if event.double_click and id >= 0:
				_swallow = true
				picture_opened.emit(id)
		else:
			if id >= 0 and id == _pressed and not _swallow:
				species_clicked.emit(id, _grid.get_global_transform_with_canvas() * event.position)
			_pressed = -1
			_swallow = false


func _draw_cards() -> void:
	var font := ThemeDB.fallback_font
	if _shown.is_empty():
		_grid.draw_string(font, Vector2(8, 24), "No creature has died out yet.", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(TEXT, 0.65))
		return
	var n := _columns()
	var first := int(scroll_vertical / CARD.y) * n
	var last := mini((int((scroll_vertical + size.y) / CARD.y) + 1) * n, _shown.size())
	var until := Time.get_ticks_msec() + DRAW_BUDGET_MS
	var missing := false
	for k in range(first, last):
		var id := _shown[k]
		var r := _card_rect(k)
		_grid.draw_rect(r, Color(0.12, 0.17, 0.26) if id == _hover else Color(0.08, 0.1, 0.16))
		if not _thumbs.has(id) and Time.get_ticks_msec() < until:
			if _thumbs.size() >= MAX_THUMBS:
				_thumbs.clear()
			_thumbs[id] = ImageTexture.create_from_image(CreatureArt.portrait(_reg, id, 24.0))
		if _thumbs.has(id):
			var tex: ImageTexture = _thumbs[id]
			var sz := tex.get_size()
			sz *= minf(minf(PICTURE.x / sz.x, PICTURE.y / sz.y), 2.0)
			_grid.draw_texture_rect(tex, Rect2(r.position + Vector2(r.size.x, PICTURE.y + 8.0) * 0.5 - sz * 0.5, sz), false)
		else:
			missing = true
		var x := r.position.x + 6.0
		var w := r.size.x - 12.0
		_line(font, _reg.name_of(id), Vector2(x, r.end.y - 23.0), w, 13, TEXT)
		_line(font, _fate(id), Vector2(x, r.end.y - 8.0), w, 11, Color(TEXT, 0.55))
	if missing:
		_grid.queue_redraw.call_deferred()


func _fate(id: int) -> String:
	var into := _reg.merged_into[id]
	if into >= 0:
		return "merged into %s" % _reg.name_of(into)
	return "died out %s" % HistoryGraph.fmt_years(_reg.extinct_year[id])


## One centred line of text, cut off with "…" when it is too long.
func _line(font: Font, text: String, at: Vector2, w: float, fs: int, c: Color) -> void:
	var tl := TextLine.new()
	tl.add_string(text, font, fs)
	tl.width = w
	tl.alignment = HORIZONTAL_ALIGNMENT_CENTER
	tl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	tl.draw(_grid.get_canvas_item(), at - Vector2(0, tl.get_line_ascent()), c)
