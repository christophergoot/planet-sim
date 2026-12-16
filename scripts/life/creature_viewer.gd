extends PanelContainer
## A big 3D picture of one species, built from its trait sheet (the same traits
## CreatureArt draws in 2D). Drag to turn it around, wheel to zoom, and it
## slowly spins by itself until you take hold of it. Esc or Close dismisses it.

const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const Genome = preload("res://scripts/life/genome.gd")
const CreatureArt = preload("res://scripts/life/creature_art.gd")
const BodyFeatures = preload("res://scripts/life/body_features.gd")

signal closed

const VIEW := 640
const SPIN := 0.35                       ## Idle spin, radians per second

var _vp: SubViewport
var _holder: Node3D                      ## The model, turned by dragging
var _cam: Camera3D
var _title: Label
var _sub: Label
var _dist := 3.2
var _yaw := 0.6
var _pitch := 0.35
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
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.07, 0.09, 0.14)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -35, 0)
	sun.light_energy = 1.1
	_vp.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(30, 150, 0)
	fill.light_energy = 0.35
	_vp.add_child(fill)
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_vp.add_child(_cam)
	_holder = Node3D.new()
	_vp.add_child(_holder)
	visible = false
	set_process(false)


## Shows species `id` of registry `reg`.
func show_species(reg, id: int, note := "") -> void:
	for ch in _holder.get_children():
		ch.queue_free()
	_holder.add_child(build_model(reg, id))
	_title.text = reg.name_of(id)
	_sub.text = "drag: turn around   ·   wheel: zoom   ·   Esc: close" + (("   ·   " + note) if note != "" else "")
	_dist = 3.2
	_yaw = 0.6
	_pitch = 0.35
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
	_holder.rotation = Vector3(_pitch, _yaw, 0.0)
	_cam.position = Vector3(0, 0, _dist)
	_cam.look_at(Vector3.ZERO)


func _on_view_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_grabbed = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = clampf(_dist * 0.88, 1.2, 8.0)
			_apply()
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = clampf(_dist / 0.88, 1.2, 8.0)
			_apply()
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_grabbed = true
		_yaw += event.relative.x * 0.01
		_pitch = clampf(_pitch + event.relative.y * 0.01, -PI * 0.5 + 0.05, PI * 0.5 - 0.05)
		_apply()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close_viewer()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- model

static func _mat(c: Color, rough := 0.55, alpha := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, alpha)
	m.roughness = rough
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


static func _ball(parent: Node3D, pos: Vector3, scl: Vector3, c: Color, rough := 0.5, alpha := 1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 32
	s.rings = 16
	mi.mesh = s
	mi.material_override = _mat(c, rough, alpha)
	mi.position = pos
	mi.scale = scl
	parent.add_child(mi)
	return mi


## A rod between two points.
static func _rod(parent: Node3D, a: Vector3, b: Vector3, thick: float, c: Color) -> void:
	var dist := a.distance_to(b)
	if dist < 0.001:
		return
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = thick * 0.6
	cm.bottom_radius = thick
	cm.height = dist
	cm.radial_segments = 12
	mi.mesh = cm
	mi.material_override = _mat(c, 0.6)
	parent.add_child(mi)
	mi.position = (a + b) * 0.5
	var up := (b - a).normalized()
	var ax := Vector3.UP.cross(up)
	if ax.length() > 0.0001:
		mi.basis = Basis(ax.normalized(), Vector3.UP.angle_to(up))
	elif up.y < 0.0:
		mi.basis = Basis(Vector3.RIGHT, PI)


## The 3D body of a species, roughly one unit across, centred on the origin.
static func build_model(reg, id: int) -> Node3D:
	var root := Node3D.new()
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var base: Color = reg.color(id, 1.0)
	if sh.is_empty():
		_ball(root, Vector3.ZERO, Vector3.ONE * 0.8, base)
		return root
	var t: Dictionary = sh["tiers"]
	var rng := RandomNumberGenerator.new()
	var rt := id
	while reg.parent[rt] >= 0:
		rt = reg.parent[rt]
	rng.seed = hash([rt, "art"])
	var gv := CreatureArt.gene_view(reg, id)
	base = base.lightened(0.25 - 0.5 * float(gv["pig"]))
	var dark := Color(base.r * 0.55, base.g * 0.55, base.b * 0.55)
	var light := base.lightened(0.35)
	var scale_t := int(t["scale"])
	var trophic := int(t["trophic"])
	var land := int(t["medium"]) >= 2
	if scale_t == 0:
		_model_cell(root, base, dark, light, trophic, gv, rng)
	elif scale_t == 1:
		_model_colony(root, base, dark, light, trophic, rng)
	elif trophic == 1:
		_model_plant(root, base, dark, light, int(t["symmetry"]), int(t["segments"]), rng, gv)
	elif int(t["symmetry"]) == 1:
		_model_radial(root, base, dark, light, int(t["limbs"]), rng)
	elif int(t["symmetry"]) == 2:
		_model_bilateral(root, base, dark, light, int(t["segments"]), int(t["limbs"]), land, scale_t, trophic, gv)
	else:
		_model_blob(root, base, dark, light, int(t["segments"]), rng, gv)
	return root


static func _model_cell(root: Node3D, base: Color, dark: Color, light: Color, trophic: int,
		gv: Dictionary, rng: RandomNumberGenerator) -> void:
	var k := 0.6 + 0.8 * clampf(float(gv["size"]) * 4.0, 0.0, 1.0)
	var r := 0.45 * clampf(k, 0.7, 1.2)
	# Translucent membrane, with the insides showing through.
	_ball(root, Vector3.ZERO, Vector3(1.0, 0.88, 0.92) * r * 2.0, base, 0.25, 0.55)
	_ball(root, Vector3(0.06, 0.02, 0.0), Vector3.ONE * r * 0.7, dark, 0.5)           # Nucleus
	_ball(root, Vector3(0.1, 0.1, 0.12) * r * 2.0, Vector3.ONE * r * 0.22, light, 0.3)  # Nucleolus
	for i in 5:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		var green := trophic == 1
		_ball(root, d * r * 0.62, Vector3.ONE * r * 0.2,
				Color(0.4, 0.8, 0.35) if green else light.darkened(0.1), 0.4)
	if trophic == 2:     # A wavy flagellum
		var prev := Vector3(-r * 0.9, 0, 0)
		for s in range(1, 13):
			var u := s / 12.0
			var p := Vector3(-r * (0.9 + u * 1.5), sin(u * 9.0) * r * 0.22, cos(u * 9.0) * r * 0.22)
			_rod(root, prev, p, 0.012 * (1.4 - u), dark)
			prev = p
	root.scale = Vector3.ONE * 1.5


static func _model_colony(root: Node3D, base: Color, dark: Color, light: Color, trophic: int,
		rng: RandomNumberGenerator) -> void:
	for k in 7:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		var p := d * 0.3 if k > 0 else Vector3.ZERO
		_ball(root, p, Vector3.ONE * 0.4, base, 0.3, 0.8)
		_ball(root, p, Vector3.ONE * 0.16, dark, 0.5)
		if trophic == 1:
			_ball(root, p + d * 0.1, Vector3.ONE * 0.07, Color(0.4, 0.8, 0.35))


static func _model_blob(root: Node3D, base: Color, dark: Color, light: Color, segments: int,
		rng: RandomNumberGenerator, gv: Dictionary) -> void:
	var s := 0.75 + 0.5 * clampf(float(gv["size"]) * 2.0, 0.0, 1.0)
	_ball(root, Vector3.ZERO, Vector3.ONE * 0.75 * s, base, 0.7)
	for k in 6:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		_ball(root, d * 0.28 * s, Vector3.ONE * rng.randf_range(0.28, 0.42) * s, base, 0.7)
	for k in segments * 2 + 2:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		_ball(root, d * 0.4 * s, Vector3.ONE * 0.07 * s, light, 0.4)


static func _model_radial(root: Node3D, base: Color, dark: Color, light: Color, limbs: int,
		rng: RandomNumberGenerator) -> void:
	var arms := 5 + (rng.randi() % 3) * (1 if limbs > 0 else 0)
	_ball(root, Vector3.ZERO, Vector3(0.5, 0.22, 0.5), base, 0.7)
	for k in arms:
		var a := TAU * k / arms
		var d := Vector3(cos(a), 0, sin(a))
		_rod(root, d * 0.1, d * 0.55 + Vector3(0, -0.05, 0), 0.07, base)
		_ball(root, d * 0.57 + Vector3(0, -0.05, 0), Vector3.ONE * 0.08, light, 0.4)
		_rod(root, d * 0.1 + Vector3(0, 0.1, 0), d * 0.4 + Vector3(0, 0.1, 0), 0.015, light)
	_ball(root, Vector3(0, 0.1, 0), Vector3.ONE * 0.12, dark, 0.5)


static func _model_bilateral(root: Node3D, base: Color, dark: Color, light: Color, segments: int,
		limbs: int, land: bool, scale_t: int, trophic: int, gv: Dictionary) -> void:
	var len_x := 0.45 + 0.35 * clampf(float(gv["size"]), 0.0, 1.0)
	var hgt := 0.32 - 0.12 * clampf(float(gv["seg"]), 0.0, 1.0)
	var limb_k := 0.5 + clampf(float(gv["limb"]), 0.0, 1.0)
	var bone := Color(0.93, 0.9, 0.8)
	var words: Dictionary = gv.get("words", {})
	var fe := func(slot: String) -> int: return CreatureArt.feat(gv, slot)
	# Head to +x. Body first; a long neck lifts the head up and forward.
	_ball(root, Vector3.ZERO, Vector3(len_x * 2.0, hgt * 2.0, hgt * 1.7), base, 0.6)
	var ho := Vector3.ZERO
	if fe.call("neck") > 0:
		var nk := 0.2 + 0.5 * clampf(float(gv["neck"]), 0.0, 1.0)
		ho = Vector3(nk * 0.45, nk, 0)
		_rod(root, Vector3(len_x * 0.6, hgt * 0.2, 0), Vector3(len_x * 0.85, hgt * 0.1, 0) + ho, hgt * 0.4, base)
	var head := Vector3(len_x * 0.85, hgt * 0.1, 0) + ho
	_ball(root, head, Vector3(len_x * 0.8, hgt * 1.4, hgt * 1.3), base, 0.6)
	# Tail: stub, or fan / whip / club by its wording.
	var tail_t: int = fe.call("tail")
	var tail_w := String(words.get("tail", ""))
	var tl := 0.2 + 0.6 * clampf(float(gv["tail"]), 0.0, 1.0)
	var tail_end := Vector3(-len_x - 0.3, 0, 0) if tail_t == 0 or tail_w == "" else Vector3(-len_x - tl, 0, 0)
	if tail_t == 0 or tail_w == "":
		var tail := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = hgt * 0.45
		cone.height = 0.35
		tail.mesh = cone
		tail.material_override = _mat(dark, 0.6)
		tail.position = Vector3(-len_x - 0.12, 0, 0)
		tail.rotation = Vector3(0, 0, PI * 0.5)
		root.add_child(tail)
	elif tail_w.contains("fan") or tail_w.contains("fin") or tail_w.contains("paddle"):
		_ball(root, Vector3(-len_x - tl * 0.45, 0, 0), Vector3(tl, hgt * 2.2, 0.03), dark, 0.6)
	elif tail_w.contains("club"):
		_rod(root, Vector3(-len_x, 0, 0), Vector3(-len_x - tl, -hgt * 0.3, 0), hgt * 0.25, dark)
		_ball(root, Vector3(-len_x - tl, -hgt * 0.3, 0), Vector3.ONE * hgt * 0.7, dark, 0.6)
	elif tail_w.contains("whip"):
		var prev := Vector3(-len_x, 0, 0)
		for k in range(1, 9):
			var u := k / 8.0
			var p := Vector3(-len_x - tl * u, sin(u * 4.0) * hgt * 0.4, 0)
			_rod(root, prev, p, 0.03 * (1.2 - u), dark)
			prev = p
	else:
		_rod(root, Vector3(-len_x, 0, 0), Vector3(-len_x - tl, 0, 0), hgt * 0.5, dark)
	if segments > 0:
		var cuts := 3 if segments == 1 else 6
		for k in cuts:
			var x := -len_x * 0.7 + len_x * 1.3 * (k + 0.5) / cuts
			var half := hgt * sqrt(maxf(1.0 - pow(x / len_x, 2.0), 0.0))
			_ball(root, Vector3(x, half * 0.9, 0), Vector3(0.05, 0.05, hgt * 0.9) * 1.0, dark, 0.6)
	# Limbs: legs on land, fins in water, in pairs left and right.
	if limbs > 0:
		var pairs := 1 if limbs == 1 else 2
		for k in pairs:
			var x := len_x * (0.35 - 0.8 * k)
			for side in [-1.0, 1.0]:
				if land:
					var ll := 0.3 * limb_k
					var hip := Vector3(x, -hgt * 0.7, side * hgt * 0.7)
					_rod(root, hip, hip + Vector3(-0.06, -ll, side * 0.08), 0.03, dark)
				else:
					var fl := 0.28 * limb_k
					var fin := _ball(root, Vector3(x - 0.04, -hgt * 0.5, side * (hgt * 0.8 + fl * 0.3)),
							Vector3(0.18, 0.04, fl), dark, 0.6)
					fin.rotation = Vector3(side * 0.4, 0, 0)
	# Coat: scales, feathers or fur as small bumps over the body.
	var coat: int = fe.call("coat")
	if coat > 0:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([len_x, hgt, "coat"])
		for k in 36:
			var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 1), rng.randf_range(-1, 1)).normalized()
			var pos := Vector3(d.x * len_x * 0.98, d.y * hgt * 0.98, d.z * hgt * 0.85)
			if coat == 2:
				_rod(root, pos, pos + d * 0.05, 0.008, dark)
			else:
				_ball(root, pos, Vector3(0.07, 0.03, 0.07) if String(words.get("covering", "")).contains("feather") \
						else Vector3.ONE * 0.05, light, 0.4)
	# Shell: a dome over the back.
	var shell_t: int = fe.call("shell")
	var top := hgt
	if shell_t > 0:
		var sk := 0.9 + 0.5 * clampf(float(gv["shell"]), 0.0, 1.0)
		_ball(root, Vector3(-len_x * 0.1, hgt * 0.35, 0), Vector3(len_x * 1.8, hgt * 2.3 * sk, hgt * 1.95), dark.lightened(0.15), 0.5)
		top = hgt * (0.35 + 1.15 * sk)
		for k in (2 if shell_t == 1 else 4):
			var x := -len_x * 0.6 + len_x * 1.1 * (k + 0.5) / (2.0 if shell_t == 1 else 4.0)
			_ball(root, Vector3(x, top * 0.97, 0), Vector3(0.03, 0.03, hgt * 1.2), Color(0.03, 0.04, 0.07), 0.6)
	# Spikes along the back.
	var spike_t: int = fe.call("spikes")
	if spike_t > 0:
		var n := 3 if spike_t == 1 else 7
		var sp := 0.08 + 0.2 * clampf(float(gv["spikes"]), 0.0, 1.0)
		var rows := [0.0] if spike_t == 1 else [-0.4, 0.4]
		for z in rows:
			for k in n:
				var x := -len_x * 0.65 + len_x * 1.2 * (k + 0.5) / n
				var yb := top * sqrt(maxf(1.0 - pow(x / len_x, 2.0), 0.0)) * 0.95
				_rod(root, Vector3(x, yb, z * hgt), Vector3(x + sp * 0.2, yb + sp, z * hgt), 0.025, bone)
	# Wings: flaps or fins up to full wings.
	var wing_t: int = fe.call("wings")
	if wing_t > 0:
		var wl := (0.15 + 0.4 * clampf(float(gv["wings"]), 0.0, 1.0)) * (1.0 if wing_t == 2 else 0.6)
		for side in [-1.0, 1.0]:
			var wing := _ball(root, Vector3(-len_x * 0.1, top * 0.8 + wl * 0.35, side * (hgt * 0.5 + wl * 0.6)),
					Vector3(wl * 1.1, 0.03, wl * 1.3), light if land else dark.lightened(0.2), 0.5)
			wing.rotation = Vector3(side * -0.7, 0, 0)
	# Horns on the head, branching when large.
	var horn_t: int = fe.call("horns")
	if horn_t > 0:
		var hl := 0.1 + 0.25 * clampf(float(gv["horns"]), 0.0, 1.0)
		for side in [-1.0, 1.0]:
			var hb := head + Vector3(-len_x * 0.05, hgt * 0.65, side * hgt * 0.35)
			var mid := hb + Vector3(hl * 0.15, hl * 0.6, side * hl * 0.25)
			_rod(root, hb, mid, 0.022, bone)
			_rod(root, mid, mid + Vector3(hl * 0.35, hl * 0.4, side * hl * 0.1), 0.014, bone)
			if horn_t == 2:
				_rod(root, mid, mid + Vector3(-hl * 0.3, hl * 0.35, side * hl * 0.2), 0.014, bone)
	_table_features(root, gv, len_x, hgt, head, top, tail_end, base, dark, light)
	# Eyes
	for side in [-1.0, 1.0]:
		var e := Vector3(len_x * 1.1, hgt * 0.25, side * hgt * 0.5) + ho
		_ball(root, e, Vector3.ONE * 0.09, Color.WHITE, 0.2)
		_ball(root, e + Vector3(0.03, 0, side * 0.02), Vector3.ONE * 0.045, Color(0.03, 0.04, 0.07), 0.2)
	# Mouth: fangs, or a toothy row on larger consumers.
	var fang_t: int = fe.call("fangs")
	if fang_t > 0:
		var fl := 0.04 + 0.12 * clampf(float(gv["fangs"]), 0.0, 1.0)
		for side in [-1.0, 1.0]:
			var f0 := Vector3(len_x * 1.2, -hgt * 0.1, side * hgt * 0.3) + ho
			_rod(root, f0, f0 + Vector3(0.0, -fl, 0.0), 0.014, Color.WHITE)
	elif trophic == 2 and scale_t >= 4:
		for k in 4:
			_ball(root, Vector3(len_x * 1.2, -hgt * 0.1, (k - 1.5) * 0.04) + ho, Vector3(0.02, 0.05, 0.02), Color.WHITE, 0.3)
	root.scale = Vector3.ONE * 0.95


# --- Table-driven body features (BodyFeatures.LIST) ------------------------------------

static func _fcolour(name: String, dark: Color, light: Color) -> Color:
	match name:
		"bone": return Color(0.93, 0.9, 0.8)
		"dark": return dark
		"light": return light
		"red": return Color(0.85, 0.25, 0.2)
		"orange": return Color(0.95, 0.55, 0.15)
		"green": return Color(0.45, 0.85, 0.3)
		"cyan": return Color(0.4, 0.9, 0.95)
		"yellow": return Color(0.95, 0.85, 0.25)
		"pink": return Color(0.95, 0.65, 0.7)
	return Color.WHITE


## Copies of a feature at its anchor: [position, outward direction] pairs. Anchors
## that exist on both sides come mirrored.
static func _spots3(anchor: String, n: int, len_x: float, hgt: float, head: Vector3, top: float,
		tail_end: Vector3, frng: RandomNumberGenerator) -> Array:
	var out: Array = []
	match anchor:
		"head_top":
			return [[head + Vector3(0, hgt * 0.7, 0), Vector3(0.3, 1, 0).normalized()]]
		"head_front":
			return [[head + Vector3(len_x * 0.4, 0, 0), Vector3.RIGHT]]
		"jaw":
			return [[head + Vector3(len_x * 0.3, -hgt * 0.5, 0), Vector3(0.2, -1, 0).normalized()]]
		"tail_end":
			return [[tail_end, Vector3.LEFT]]
		"head_back", "eye", "front", "flank":
			for side in [-1.0, 1.0]:
				match anchor:
					"head_back":
						out.append([head + Vector3(-len_x * 0.2, 0, side * hgt * 0.55), Vector3(0, 0, side)])
					"eye":
						out.append([head + Vector3(len_x * 0.25, hgt * 0.25, side * hgt * 0.55), Vector3(0, 0, side)])
					"front":
						out.append([Vector3(len_x * 0.3, -hgt * 0.8, side * hgt * 0.7), Vector3(0.2, -1, 0).normalized()])
					"flank":
						out.append([Vector3(len_x * 0.1, 0, side * hgt * 0.85), Vector3(0, 0, side)])
			return out
		"back", "belly":
			var up := 1.0 if anchor == "back" else -1.0
			for i in n:
				var x := len_x * (-0.5 + (i + 0.5) / n) * 1.1
				var yb := (top if anchor == "back" else hgt) * sqrt(maxf(1.0 - pow(x / len_x, 2.0), 0.0)) * 0.95
				out.append([Vector3(x, up * yb, 0), Vector3(0, up, 0)])
			return out
	# Anywhere on the body surface
	for i in n:
		var dv := Vector3(frng.randf_range(-1, 1), frng.randf_range(-0.4, 1), frng.randf_range(-1, 1)).normalized()
		out.append([Vector3(dv.x * len_x * 0.97, dv.y * hgt * 0.97, dv.z * hgt * 0.85), dv])
	return out


static func _table_features(root: Node3D, gv: Dictionary, len_x: float, hgt: float, head: Vector3, top: float,
		tail_end: Vector3, base: Color, dark: Color, light: Color) -> void:
	var tiers: Dictionary = gv.get("tiers", {})
	var fx: PackedFloat32Array = gv.get("fx", PackedFloat32Array())
	if fx.is_empty():
		return
	for k in BodyFeatures.COUNT:
		var tt := int(tiers.get(BodyFeatures.slot(k), 0))
		if tt == 0:
			continue
		var row: Array = BodyFeatures.LIST[k]
		var gene := clampf(fx[k], 0.0, 1.0)
		var sz := (0.06 + 0.12 * gene) * float(row[BodyFeatures.SIZE_K]) * (1.0 if tt == 2 else 0.75)
		var col := _fcolour(String(row[BodyFeatures.COLOUR]), dark, light)
		var shape := String(row[BodyFeatures.SHAPE])
		var anchor := String(row[BodyFeatures.ANCHOR])
		var frng := RandomNumberGenerator.new()
		frng.seed = hash([k, snappedf(len_x, 0.01)])
		var n := 1
		match shape:
			"spike": n = 2 if tt == 1 else 3
			"dots": n = 8 if tt == 1 else 16
			"whisker": n = 2 if tt == 1 else 3
		if anchor in ["back", "belly"] and shape == "spike":
			n = 3 if tt == 1 else 6
		for sp in _spots3(anchor, n, len_x, hgt, head, top, tail_end, frng):
			_feature_shape3(root, shape, sp[0], sp[1], sz, col, dark, tt, anchor, frng)


static func _feature_shape3(root: Node3D, shape: String, p: Vector3, d: Vector3, sz: float, col: Color,
		dark: Color, tt: int, anchor: String, frng: RandomNumberGenerator) -> void:
	var side := d.cross(Vector3.UP)
	if side.length() < 0.01:
		side = d.cross(Vector3.RIGHT)
	side = side.normalized()
	match shape:
		"spike":
			_rod(root, p - side * sz * 0.0, p + d * sz * 1.4, sz * 0.18, col)
		"blob":
			_ball(root, p + d * sz * 0.3, Vector3.ONE * sz * 1.1, col, 0.5)
		"fin":
			var w := sz * (2.6 if anchor == "back" else 1.4)
			var fin := _ball(root, p + d * sz * 0.5, Vector3(0.03, sz * 1.5, w), col, 0.5)
			fin.basis = Basis.looking_at(d.cross(side) if d.cross(side).length() > 0.01 else Vector3.FORWARD, d) \
					* Basis.from_scale(Vector3(0.03, sz * 1.5, w))
		"whisker":
			var dd := (d + side * frng.randf_range(-0.5, 0.5)).normalized()
			var mid := p + dd * sz * 0.9 + Vector3(0, sz * 0.15, 0)
			_rod(root, p, mid, sz * 0.05, col)
			_rod(root, mid, p + dd * sz * 1.7 + Vector3(0, sz * 0.1, 0), sz * 0.04, col)
		"dots":
			_ball(root, p, Vector3.ONE * maxf(sz * 0.4, 0.025), col, 0.35)
		"ring":
			if anchor != "body":   # (a sealed skin is only a texture: nothing to add in 3D)
				for i in (2 if tt == 1 else 3):
					var ring := _ball(root, p + d * sz * (0.5 + 0.6 * i), Vector3(0.02, sz * (1.0 + 0.6 * i), sz * (1.0 + 0.6 * i)), col, 0.4, 0.35)
					ring.basis = Basis.looking_at(Vector3.UP, d) * Basis.from_scale(Vector3(0.02, sz * (1.0 + 0.6 * i), sz * (1.0 + 0.6 * i)))
		"comb":
			for i in 5:
				var q := p + Vector3(-sz * 0.25 * i, 0, (i - 2) * sz * 0.2)
				_rod(root, q, q + Vector3(0, -sz * 0.6, 0), sz * 0.04, col)
		"zig":
			var prev := p + side * sz * -1.0
			for i in 1 + 5:
				var q := p + side * sz * (-1.0 + 0.4 * i) + Vector3(0, sz * 0.25 * (1.0 if i % 2 == 0 else -1.0), 0) + d * sz * 0.05
				_rod(root, prev, q, sz * 0.05, col)
				prev = q
		"curl":
			var prev := p
			for i in 1 + 9:
				var u := i / 9.0
				var a := PI + u * 3.6
				var q := p + Vector3(-sz * 0.4, 0, 0) + Vector3(cos(a), sin(a), 0) * sz * (0.9 - 0.7 * u)
				_rod(root, prev, q, sz * 0.12, col)
				prev = q
		"trunk":
			var prev := p
			for i in 1 + 5:
				var u := i / 5.0
				var q := p + Vector3(sz * 0.5 * u, -(sz * 1.6 * u * u + sz * 0.3 * u), 0)
				_rod(root, prev, q, sz * 0.22 * (1.2 - 0.5 * u), col)
				prev = q
		"pincer":
			for sd in [-1.0, 1.0]:
				var b := p + Vector3(0, 0, sd * sz * 0.3)
				_rod(root, b, b + Vector3(sz * 0.7, 0, sd * sz * 0.2), sz * 0.08, col)
				_rod(root, b + Vector3(sz * 0.7, 0, sd * sz * 0.2), b + Vector3(sz * 1.1, 0, sd * sz * 0.05), sz * 0.06, col)
		"slits":
			for i in 3:
				_ball(root, p + Vector3(-sz * 0.2 * i, 0, 0) + d * 0.01, Vector3(0.015, sz * 0.8, sz * 0.5), col, 0.6)


static func _model_plant(root: Node3D, base: Color, dark: Color, light: Color, symmetry: int,
		segments: int, rng: RandomNumberGenerator, gv: Dictionary) -> void:
	if symmetry == 1:        # Rosette / flower
		for k in 8:
			var a := TAU * k / 8.0
			var d := Vector3(cos(a), 0, sin(a))
			var petal := _ball(root, d * 0.28 + Vector3(0, 0.05 * (k % 2), 0), Vector3(0.5, 0.05, 0.2), base, 0.6)
			petal.rotation = Vector3(0, -a, 0.2)
		_ball(root, Vector3(0, 0.04, 0), Vector3.ONE * 0.2, light, 0.4)
		return
	_rod(root, Vector3(0, -0.5, 0), Vector3(0, 0.5, 0), 0.03, dark)
	var pairs := 2 + segments * 2 + int(4.0 * clampf(float(gv.get("seg", 0.0)), 0.0, 1.0))
	for k in pairs:
		var y := lerpf(-0.4, 0.4, (k + 0.5) / pairs)
		var ll := 0.5 - 0.28 * float(k) / pairs
		var turn := k * 1.9
		for side in [-1.0, 1.0]:
			var a := turn + (PI if side > 0.0 else 0.0)
			var d := Vector3(cos(a), 0.25, sin(a)).normalized()
			var leaf := _ball(root, d * ll * 0.5 + Vector3(0, y, 0), Vector3(ll, 0.035, ll * 0.4), base, 0.6)
			leaf.basis = Basis.looking_at(d, Vector3.UP) * Basis(Vector3.UP, PI * 0.5) \
					* Basis.from_scale(Vector3(ll, 0.035, ll * 0.4))
	_ball(root, Vector3(0, 0.52, 0), Vector3.ONE * 0.1, light, 0.4)
