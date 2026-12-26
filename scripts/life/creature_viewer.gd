extends PanelContainer
## A big 3D picture of one species: its body (creature_model.gd) standing in
## a small piece of its habitat (habitat_scene.gd). Drag to look around it, wheel to
## zoom; the view slowly circles it until you take hold. Esc or Close dismisses it.

const CreatureModel = preload("res://scripts/life/creature_model.gd")
const HabitatScene = preload("res://scripts/life/habitat_scene.gd")

signal closed

const VIEW := 640
const SPIN := 0.12                       ## Idle circling, radians per second
const NEAR := 1.6                        ## Closest and furthest the camera goes (it
const FAR := 4.8                         ## stays inside the habitat's clearing)
const LOW := 0.04                        ## Lowest and highest it looks from
const HIGH := 1.35
const YAW := -0.75
const PITCH := 0.13

var _vp: SubViewport
var _holder: Node3D                      ## Holds the model
var _cam: Camera3D
var _title: Label
var _sub: Label
var _habitat: HabitatScene
var _dist := 3.2
var _yaw := YAW
var _pitch := PITCH
var _middle := 0.4                       ## Height the camera looks at
var _grabbed := false
var _idle := 0.0


func _init() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08, 0.98)
	style.border_color = Color(0.55, 0.78, 1.0, 0.6)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	add_theme_stylebox_override("panel", style)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var col := VBoxContainer.new()
	add_child(col)
	var bar := HBoxContainer.new()
	col.add_child(bar)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 18)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_title)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_viewer)
	bar.add_child(close)
	_sub = Label.new()
	_sub.add_theme_font_size_override("font_size", 12)
	_sub.modulate = Color(1, 1, 1, 0.6)
	_sub.text = "drag: turn around   ·   wheel: zoom   ·   Esc: close"
	col.add_child(_sub)
	var box := SubViewportContainer.new()
	box.stretch = true
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.custom_minimum_size = Vector2(VIEW, VIEW)
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	box.gui_input.connect(_on_view_input)
	col.add_child(box)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.handle_input_locally = false
	box.add_child(_vp)
	_habitat = HabitatScene.new()
	_vp.add_child(_habitat)
	_cam = Camera3D.new()
	_cam.fov = 30.0
	_vp.add_child(_cam)
	_holder = Node3D.new()
	_vp.add_child(_holder)
	visible = false
	set_process(false)


## Shows species `id` of registry `reg`.
func show_species(reg, id: int, note := "") -> void:
	for ch in _holder.get_children():
		ch.queue_free()
	var model := CreatureModel.build(reg, id)
	_holder.add_child(model)
	_habitat.dress(CreatureModel.on_land(reg, id))
	_title.text = reg.name_of(id)
	_sub.text = "drag: turn around   ·   wheel: zoom   ·   Esc: close" + (("   ·   " + note) if note != "" else "")
	var size: Vector3 = model.get_meta("size")
	_middle = size.y * 0.55
	_dist = clampf(maxf(size.y * 2.7, Vector2(size.x, size.z).length() * 1.7) + size.z * 0.5, 2.4, FAR)
	_yaw = YAW
	_pitch = PITCH
	_idle = 0.0
	_grabbed = false
	_apply()
	visible = true
	set_process(true)


func close_viewer() -> void:
	if not visible:
		return
	visible = false
	set_process(false)
	for ch in _holder.get_children():
		ch.queue_free()
	closed.emit()


func _process(delta: float) -> void:
	if not _grabbed:
		_idle += delta
		_yaw += SPIN * delta
		_apply()


func _apply() -> void:
	var at := Vector3(0, _middle, 0)
	var from := Vector3(0, 0, 1).rotated(Vector3.RIGHT, -_pitch).rotated(Vector3.UP, -_yaw)
	_cam.look_at_from_position(at + from * _dist, at)


func _on_view_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_grabbed = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = clampf(_dist * 0.88, NEAR, FAR)
			_apply()
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = clampf(_dist / 0.88, NEAR, FAR)
			_apply()
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_grabbed = true
		_yaw += event.relative.x * 0.01
		_pitch = clampf(_pitch + event.relative.y * 0.01, LOW, HIGH)
		_apply()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close_viewer()
		get_viewport().set_input_as_handled()
