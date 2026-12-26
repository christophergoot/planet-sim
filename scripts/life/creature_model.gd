extends RefCounted
## The 3D body of a species, built from its trait sheet (the same traits
## CreatureArt draws in 2D) for the 3D picture (creature_viewer.gd). Animals face +x
## and stand on y = 0; swimmers and cells float a little above it.
##
## Everything is slate grey with ochre blotches, made for the dark of habitat_scene.gd:
## the pigment gene makes a species paler or darker. Animals have a folded hide, a pink
## belly and eyes that shine.

const CreatureArt = preload("res://scripts/life/creature_art.gd")
const BodyFeatures = preload("res://scripts/life/body_features.gd")
const LowPoly = preload("res://scripts/life/low_poly.gd")

const BONE := Color("#a9a894")
const EYE := Color("#f4fbff")
const GLOW := Color("#59d8ff")
const FOLDED := 0.12           ## Colour alpha of thick, folded hide (see LowPoly)
const CREASED := 0.45

static var _halo_tex: GradientTexture2D

var _art := LowPoly.new()       ## The solid parts
var _glass := LowPoly.new()     ## See-through skin (cells)
var _gv: Dictionary
var _rng := RandomNumberGenerator.new()
var _halos := []                ## [position, size, colour] of what shines
var _float := 0.0               ## Height above the ground
# The coat
var _back: Color
var _limb: Color
var _dark: Color                ## Feet, muzzle, stripes
var _patch: Color


## Builds species `id` of registry `reg`.
static func build(reg, id: int) -> Node3D:
	return new()._build(reg, id)


## True if the species lives on land.
static func on_land(reg, id: int) -> bool:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	return int(sh.get("tiers", {}).get("medium", 0)) >= 2


func _build(reg, id: int) -> Node3D:
	var root := id
	while reg.parent[root] >= 0:
		root = reg.parent[root]
	_rng.seed = hash([root, "art"])
	_gv = CreatureArt.gene_view(reg, id)
	var pig := _gene("pig")
	_back = Color("#b5b0a4").lerp(Color("#76736f"), pig)
	_limb = Color("#a19c92").lerp(Color("#6a6765"), pig)
	_dark = Color("#66646a").lerp(Color("#494a52"), pig)
	_patch = Color("#c3c8c9").lerp(Color("#959ca4"), pig)
	var t: Dictionary = _gv["tiers"]
	var scale_t := int(t.get("scale", 0))
	var trophic := int(t.get("trophic", 2))
	var land := int(t.get("medium", 0)) >= 2
	if scale_t == 0:
		_cell(trophic)
	elif scale_t == 1:
		_colony(trophic)
	elif trophic == 1:
		_plant(int(t["symmetry"]), int(t["segments"]))
	elif int(t["symmetry"]) == 1:
		_star(int(t["limbs"]))
	elif int(t["symmetry"]) == 2:
		_beast(int(t["segments"]), int(t["limbs"]), land, scale_t, trophic)
	else:
		_blob(int(t["segments"]))
	var model := Node3D.new()
	_art.add_to(model)
	_glass.add_to(model, true)
	for hl in _halos:
		model.add_child(halo(hl[0], hl[1] * 5.0, hl[2]))
	var box := _art.bounds()
	if not _glass.is_empty():
		box = box.merge(_glass.bounds())
	# Stand it on the ground, in the middle.
	for ch in model.get_children():
		ch.position += Vector3(-box.get_center().x, _float - box.position.y, -box.get_center().z)
	model.set_meta("size", box.size)
	model.set_meta("floats", _float > 0.0)
	return model


## A soft shine around something bright.
static func halo(at: Vector3, size: float, col: Color) -> MeshInstance3D:
	if _halo_tex == null:
		var g := Gradient.new()
		g.colors = PackedColorArray([Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.14), Color(1, 1, 1, 0)])
		g.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
		_halo_tex = GradientTexture2D.new()
		_halo_tex.gradient = g
		_halo_tex.fill = GradientTexture2D.FILL_RADIAL
		_halo_tex.fill_from = Vector2(0.5, 0.5)
		_halo_tex.fill_to = Vector2(1.0, 0.5)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_texture = _halo_tex
	mat.albedo_color = col
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * size
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = mat
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _gene(key: String) -> float:
	return clampf(float(_gv.get(key, 0.0)), 0.0, 1.0)


func _feat(slot: String) -> int:
	return CreatureArt.feat(_gv, slot)


func _any_dir(low := -1.0) -> Vector3:
	return Vector3(_rng.randf_range(-1, 1), _rng.randf_range(low, 1), _rng.randf_range(-1, 1)).normalized()


# ---------------------------------------------------------------- simple bodies

func _cell(trophic: int) -> void:
	_float = 0.16
	var r := 0.5 * clampf(0.6 + 0.8 * clampf(_gene("size") * 4.0, 0.0, 1.0), 0.75, 1.1)
	_glass.ball(Vector3.ZERO, Vector3(2.3, 1.7, 1.85) * r, _back, 28)
	_art.ball(Vector3(0.1, 0.02, 0) * r, Vector3.ONE * r * 0.75, _limb, 18)
	_art.ball(Vector3(0.3, 0.25, 0.2) * r, Vector3.ONE * r * 0.26, _dark, 10)
	for i in 6:
		_art.ball(_any_dir() * Vector3(0.8, 0.55, 0.6) * r, Vector3(0.3, 0.18, 0.18) * r,
				Color("#7d9a86") if trophic == 1 else _patch, 6, Basis(Vector3.UP, _rng.randf() * TAU))
	if trophic == 2:     # A wavy flagellum
		var pts := []
		for s in 13:
			var u := s / 12.0
			pts.append(Vector3(-r * (1.1 + u * 1.6), sin(u * 9.0) * r * 0.24 * minf(u * 4.0, 1.0),
					cos(u * 9.0) * r * 0.24 * minf(u * 4.0, 1.0)))
		_art.bent(pts, 0.03, 0.008, _dark)


func _colony(trophic: int) -> void:
	_float = 0.05
	var spots: Array[Vector3] = [Vector3.ZERO]
	for i in 200:
		if spots.size() >= 9:
			break
		var p := _any_dir() * 0.36
		if spots.all(func(q: Vector3) -> bool: return q.distance_to(p) > 0.25):
			spots.append(p)
	for p in spots:
		_glass.ball(p, Vector3.ONE * 0.4, _back, 20)
		_art.ball(p, Vector3.ONE * 0.15, _limb, 10)
		if trophic == 1:
			_art.ball(p + _any_dir() * 0.11, Vector3.ONE * 0.08, Color("#7d9a86"), 9)


func _blob(segments: int) -> void:
	_back.a = CREASED
	var s := 0.75 + 0.5 * clampf(_gene("size") * 2.0, 0.0, 1.0)
	var rods := [[Vector3(-0.12, 0, 0) * s, Vector3(0.12, 0, 0) * s, 0.36 * s, 0.33 * s, _back]]
	for k in 7:
		var p := _any_dir(-0.3) * Vector3(0.34, 0.24, 0.3) * s
		var r := _rng.randf_range(0.15, 0.22) * s
		rods.append([p, p, r, r, _back])
	for k in 6:       # A skirt it creeps on
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * (k + _rng.randf() * 0.5) / 6.0)
		rods.append([Vector3(0, -0.27, 0) * s, (d * 0.52 + Vector3(0, -0.31, 0)) * s, 0.12 * s, 0.07 * s, _limb])
	_art.skin(rods, 0.09 * s, 0.05 * s)
	for k in segments * 2 + 4:
		var d := _any_dir(0.0)
		_art.ball(LowPoly.surface(rods, Vector3.ZERO, d), Vector3.ONE * _rng.randf_range(0.08, 0.15) * s, _patch, 10)


func _star(limbs: int) -> void:
	_back.a = CREASED
	_limb.a = CREASED
	var arms := 5 + (_rng.randi() % 3) * (1 if limbs > 0 else 0)
	var rods := [[Vector3(0, 0.02, 0), Vector3(0, 0.08, 0), 0.2, 0.15, _back]]
	for k in arms:
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * k / arms)
		var knee := d * 0.36 + Vector3(0, 0.03, 0)
		var tip := d * 0.68 + Vector3(0, -0.07, 0) + d.cross(Vector3.UP) * 0.09
		rods.append([d * 0.1, knee, 0.12, 0.095, _back])
		rods.append([knee, tip, 0.09, 0.05, _limb])
	_art.skin(rods, 0.07, 0.036)
	for k in arms:
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * k / arms)
		for u in [0.18, 0.31, 0.44]:
			_art.ball(LowPoly.surface(rods, d * u, Vector3.UP), Vector3.ONE * (0.11 - u * 0.1), _patch, 10)
		_art.ball(d * 0.7 + Vector3(0, -0.07, 0) + d.cross(Vector3.UP) * 0.095, Vector3.ONE * 0.09, _dark, 10)
	_art.ball(Vector3(0, 0.21, 0), Vector3(0.13, 0.08, 0.13), _dark, 10)


func _plant(symmetry: int, segments: int) -> void:
	if symmetry == 1:        # Rosette / flower
		for ring in 2:
			for k in 8:
				var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * (k + 0.5 * ring) / 8.0)
				var long := 0.62 - 0.22 * ring
				_leaf(Vector3(0, 0.05 + 0.06 * ring, 0), d, long, 0.13, 0.13 + 0.16 * ring, _limb if ring == 0 else _back)
		_art.ball(Vector3(0, 0.18, 0), Vector3(0.24, 0.2, 0.24), _dark, 11)
		for k in 6:
			_art.ball(Vector3(0, 0.23, 0) + Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 6.0) * 0.08, Vector3.ONE * 0.05, _patch, 9)
		return
	var stem := []
	for i in 6:
		stem.append(Vector3(sin(i * 1.1) * 0.03, i * 0.24, cos(i * 1.3) * 0.03))
	_art.bent(stem, 0.055, 0.025, _limb)
	for k in 5:
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 5.0)
		_art.cone(Vector3(0, 0.08, 0), d * 0.17, 0.035, 0.01, _dark)
	var pairs := 3 + segments * 2 + int(4.0 * _gene("seg"))
	for k in pairs:
		var u := (k + 0.5) / pairs
		var at := Vector3(0, lerpf(0.18, 1.12, u), 0)
		for side in 2:
			var d := Vector3.RIGHT.rotated(Vector3.UP, k * 1.9 + PI * side)
			_leaf(at, d, 0.58 - 0.34 * u, 0.12 - 0.05 * u, 0.12, _back if k % 2 == 0 else _limb)
	_art.ball(Vector3(0, 1.24, 0), Vector3(0.13, 0.18, 0.13), _patch, 10)


## A leaf growing from `at` along d, arching up by `lift`.
func _leaf(at: Vector3, d: Vector3, long: float, wide: float, lift: float, col: Color) -> void:
	var w := d.cross(Vector3.UP).normalized() * wide
	_art.plate([at, at + d * long * 0.4 + w + Vector3(0, lift, 0), at + d * long * 0.8 + w * 0.6 + Vector3(0, lift * 0.9, 0),
			at + d * long + Vector3(0, lift * 0.4, 0), at + d * long * 0.8 - w * 0.6 + Vector3(0, lift * 0.9, 0),
			at + d * long * 0.4 - w + Vector3(0, lift, 0)], 0.018, col)


# ---------------------------------------------------------------- animals

func _beast(segments: int, limbs: int, land: bool, scale_t: int, trophic: int) -> void:
	_back.a = FOLDED
	_limb.a = CREASED
	var words: Dictionary = _gv.get("words", {})
	var ln := 0.42 + 0.26 * _gene("size")                # Half the body's length
	var h := 0.34 - 0.10 * _gene("seg")                  # Its radius
	var arch := h * (0.45 if land and limbs > 0 else 0.15)
	var rods := []
	# Backbone, highest over the shoulders. Ringed bodies are a row of beads.
	var beads := 5 if segments == 0 else (6 if segments == 1 else 8)
	var spine := []
	var fat := []
	for i in beads:
		var u := float(i) / (beads - 1)
		spine.append(Vector3(lerpf(-ln * 0.8, ln * 0.62, u), arch * sin(PI * lerpf(0.12, 0.9, u)), 0))
		fat.append(h * lerpf(0.72, 1.0, sin(PI * lerpf(0.15, 0.85, u))))
	for i in beads:
		if segments == 0 and i < beads - 1:
			rods.append([spine[i], spine[i + 1], fat[i], fat[i + 1], _back])
		elif segments > 0:
			rods.append([spine[i], spine[i], fat[i], fat[i], _back if i % 2 == 0 or segments == 1 else _back.lerp(_limb, 0.55)])
			if i < beads - 1:
				rods.append([spine[i], spine[i + 1], fat[i] * 0.78, fat[i + 1] * 0.78, _limb])
	# Head, hung low in front; a long neck lifts it.
	var chest: Vector3 = spine[beads - 1]
	var head := chest + Vector3(ln * 0.36 + h * 0.3, -h * 0.12, 0)
	if _feat("neck") > 0:
		var nk := 0.22 + 0.45 * _gene("neck")
		head = chest + Vector3(ln * 0.25 + nk * 0.55, nk, 0)
		var bend := chest.lerp(head, 0.5) + Vector3(nk * 0.12, -nk * 0.08, 0)
		rods.append([chest, bend, h * 0.62, h * 0.42, _back])
		rods.append([bend, head, h * 0.42, h * 0.38, _back])
	var hr := h * 0.6
	var nose := head + Vector3(hr * 1.25, -hr * 0.42, 0)
	rods.append([head, head, hr, hr, _back])
	rods.append([head, nose, hr * 0.8, hr * 0.5, _back])
	rods.append([nose, nose + Vector3(hr * 0.22, -hr * 0.05, 0), hr * 0.44, hr * 0.36, _dark])
	# Tail
	var rump: Vector3 = spine[0]
	var tail_t := _feat("tail")
	var tail_w := String(words.get("tail", "")) if tail_t > 0 else ""
	var tl := 0.2 + 0.5 * _gene("tail")
	var tail_end := rump + Vector3(-h * 1.5, -h * 0.35, 0)
	if tail_w != "":
		tail_end = rump + Vector3(-h * 0.6 - tl, -h * (0.5 if land else 0.0), 0)
	var tail_mid := rump.lerp(tail_end, 0.55) + Vector3(0, h * 0.12, 0)
	var thin := h * (0.12 if tail_w.contains("whip") else 0.2)
	rods.append([rump, tail_mid, h * 0.5, maxf(thin * 1.4, 0.05), _back])
	if tail_w.contains("whip"):
		_art.bent([tail_mid, tail_mid.lerp(tail_end, 0.5) + Vector3(0, 0.05, 0.05), tail_end + Vector3(-0.1, 0.1, -0.03)],
				0.05, 0.008, _dark)
	else:
		rods.append([tail_mid, tail_end, maxf(thin * 1.4, 0.05), maxf(thin, 0.045), _limb])
	if tail_w.contains("club"):
		rods.append([tail_end, tail_end, h * 0.42, h * 0.42, _dark])
	# Limbs: sturdy legs on land, fins in water.
	var feet: Array[Vector3] = []
	var pairs := mini(limbs, 2)
	var claw := 1.0 + 0.55 * maxi(_feat("f_claws"), _feat("f_digging"))
	if land and pairs > 0:
		var leg := (0.30 + 0.26 * _gene("limb")) * (1.0 if pairs == 2 else 1.1)
		var ground := -h * 0.55 - leg
		for k in pairs:
			var x: float = ln * ([0.5, -0.62][k] if pairs == 2 else 0.12)
			var bend := -0.10 if k == 0 else 0.09
			for side in [-1.0, 1.0]:
				var stride: float = side * 0.07 * (1.0 if k == 0 else -1.0)
				var hip := Vector3(x, arch * 0.6, side * h * 0.52)
				var knee := Vector3(x - bend * 0.6, ground + leg * 0.55, side * h * 0.95)
				var ankle := Vector3(x + stride + bend * 0.4, ground + h * 0.3, side * h * 0.98)
				var toe := ankle + Vector3(h * 0.3, -h * 0.05, side * h * 0.04)
				rods.append([hip, knee, h * 0.48, h * 0.37, _limb])
				rods.append([knee, ankle, h * 0.35, h * 0.3, _limb])
				rods.append([ankle, toe, h * 0.31, h * 0.24, _limb])
				feet.append(toe)
				for c in 3:       # Blunt toenails, or claws
					var spread := (c - 1) * 0.75
					var from := toe + Vector3(cos(spread) * h * 0.2, -h * 0.13, sin(spread) * h * 0.24)
					if claw > 1.0:
						_art.cone(from, from + Vector3(cos(spread) * h * 0.36 * claw, -h * 0.1, sin(spread) * h * 0.36 * claw), h * 0.1, 0.0, BONE)
					else:
						_art.ball(from, Vector3(h * 0.2, h * 0.17, h * 0.17), BONE, 9)
	elif pairs > 0:
		var fl := 0.22 + 0.24 * _gene("limb")
		for k in pairs:
			var x := ln * (0.42 - 0.95 * k)
			for side in [-1.0, 1.0]:
				var at := LowPoly.surface(rods, Vector3(x, 0, 0), Vector3(0, -0.5, side).normalized())
				var out := Vector3(-0.45, -0.4, side).normalized()
				_fin(at - out * 0.03, out, Vector3.RIGHT, fl * (1.0 if k == 0 else 0.75), fl * 0.32, _limb)
				feet.append(at)
	if not land:
		_float = 0.12 + (0.14 if limbs > 0 else 0.0)
	# Everything soft is one skin.
	_art.skin(rods, h * 0.32, h * 0.15)

	var mid_of := func(x: float) -> Vector3:      # The backbone at x
		var u := clampf(inverse_lerp(spine[0].x, chest.x, x), 0.0, 1.0) * (beads - 1)
		var i := mini(int(u), beads - 2)
		return spine[i].lerp(spine[i + 1], u - i)
	if tail_w.contains("fan") or tail_w.contains("fin") or tail_w.contains("paddle"):
		_art.plate([tail_end + Vector3(0.05, 0, 0), tail_end + Vector3(-tl * 0.45, h * 1.0, 0), tail_end + Vector3(-tl * 0.75, h * 0.8, 0),
				tail_end + Vector3(-tl * 0.5, 0, 0), tail_end + Vector3(-tl * 0.75, -h * 0.6, 0), tail_end + Vector3(-tl * 0.45, -h * 0.75, 0)],
				0.025, _dark)
	var shell_t := _feat("shell")
	_coat(words, rods, mid_of, ln, h)
	# Shell: a dome of plates over the back. `skin_of` finds the outside, shell and all.
	var outer := rods.duplicate()
	if shell_t > 0:
		var tall := h * (1.2 + 0.4 * _gene("shell"))
		var c: Vector3 = mid_of.call(-ln * 0.06) + Vector3(0, -h * 0.1, 0)
		var size := Vector3(ln * 2.05 + h * 0.9, tall * 2.0, h * 2.75)
		_art.ridged_dome(c, size, 6 + shell_t, 0.5 + 0.07 * shell_t, Color(_back.lightened(0.05), CREASED))
		for u in [-0.5, 0.0, 0.5]:      # Roughly the dome, for what grows on it
			var hu := tall * sqrt(1.0 - u * u * 0.8)
			outer.append([c + Vector3(size.x * 0.4 * u, hu - h, -h * 0.25), c + Vector3(size.x * 0.4 * u, hu - h, h * 0.25), h, h, _dark])
		if shell_t == 2:                # Stubby knobs along its rim
			for k in 14:
				var a := TAU * (k + 0.5) / 14.0
				var d := Vector3(cos(a), 0.75, sin(a))
				var at := c + Vector3(cos(a) * size.x * 0.40, tall * 0.62, sin(a) * size.z * 0.40)
				_art.cone(at, at + d.normalized() * h * 0.3, h * 0.17, h * 0.1, _limb)
	# Spikes along the back.
	var spike_t := _feat("spikes")
	if spike_t > 0:
		var n := 4 if spike_t == 1 else 7
		var tall := 0.09 + 0.2 * _gene("spikes")
		for z in ([0.0] if spike_t == 1 else [-0.45, 0.45]):
			for k in n:
				var o: Vector3 = mid_of.call(lerpf(-ln * 0.75, ln * 0.55, k / (n - 1.0)))
				var d := Vector3(-0.2, 1, z).normalized()
				var at := LowPoly.surface(outer, o, d)
				_art.cone(at - d * 0.03, at + d * tall * (0.6 + 0.4 * sin(PI * (k + 0.5) / n)), h * 0.16, 0.0, BONE)
	# Wings, raised.
	var wing_t := _feat("wings")
	if wing_t > 0:
		var wl := (0.3 + 0.5 * _gene("wings")) * (1.0 if wing_t == 2 else 0.6)
		for side in [-1.0, 1.0]:
			var at := LowPoly.surface(outer, mid_of.call(ln * 0.2), Vector3(0, 0.8, side).normalized())
			var tip := at + Vector3(-wl * 0.25, wl * 0.75, side * wl * 0.95)
			var wrist := at + Vector3(wl * 0.2, wl * 0.6, side * wl * 0.4)
			_art.plate([at + Vector3(0.05, -0.03, 0), wrist, tip, at + Vector3(-wl * 0.55, wl * 0.42, side * wl * 0.7),
					at + Vector3(-wl * 0.62, wl * 0.18, side * wl * 0.36), at + Vector3(-wl * 0.45, -0.02, 0)], 0.022, _limb.lightened(0.15))
			_art.bent([at, wrist, tip], 0.03, 0.012, _dark)
	# Horns, branching when large.
	var horn_t := _feat("horns")
	if horn_t > 0:
		var hl := 0.14 + 0.28 * _gene("horns")
		for side in [-1.0, 1.0]:
			var at := LowPoly.surface(rods, head, Vector3(-0.25, 1, side * 0.6).normalized())
			var mid := at + Vector3(-hl * 0.15, hl * 0.6, side * hl * 0.35)
			_art.cone(at - Vector3(0, 0.03, 0), mid, hr * 0.2, hr * 0.13, BONE)
			_art.cone(mid, mid + Vector3(hl * 0.35, hl * 0.5, side * hl * 0.1), hr * 0.13, 0.0, BONE)
			if horn_t == 2:
				_art.cone(mid, mid + Vector3(-hl * 0.35, hl * 0.35, side * hl * 0.25), hr * 0.11, 0.0, BONE)
	_table(rods, outer, mid_of, feet, ln, h, head, hr, nose, tail_end)
	# Eyes that shine in the dark, under a heavy brow
	if _feat("f_compound_eyes") == 0:
		for side in [-1.0, 1.0]:
			var at := LowPoly.surface(rods, head, Vector3(0.75, 0.4, side * 0.8).normalized())
			_art.ball(at - Vector3(0.12, 0.0, side * 0.1) * hr, Vector3(0.62, 0.55, 0.5) * hr, Color(_limb, 1.0), 10)
			_glowing_ball(at + Vector3(0.12, 0.05, side * 0.13) * hr, hr * 0.22, EYE)
	# Mouth: fangs, or a toothy row on larger consumers.
	var fang_t := _feat("fangs")
	if fang_t > 0:
		var fl := 0.05 + 0.12 * _gene("fangs")
		for side in [-1.0, 1.0]:
			var at := nose + Vector3(hr * 0.15, -hr * 0.3, side * hr * 0.27)
			_art.cone(at, at + Vector3(-0.01, -fl, 0), hr * 0.1, 0.0, BONE)
	elif trophic == 2 and scale_t >= 4:
		for k in 4:
			var at := nose + Vector3(hr * 0.25, -hr * 0.28, (k - 1.5) * hr * 0.17)
			_art.cone(at, at + Vector3(0, -hr * 0.2, 0), hr * 0.07, 0.0, BONE)


func _glowing_ball(at: Vector3, size: float, col: Color) -> void:
	_art.glowing(true)
	_art.ball(at, Vector3.ONE * size, col, 9)
	_art.glowing(false)
	_halos.append([at, size, col])


## A swept-back fin from `at` along `out`; `fore` points to its leading edge.
func _fin(at: Vector3, out: Vector3, fore: Vector3, long: float, wide: float, col: Color) -> void:
	var f := (fore - out * fore.dot(out)).normalized()
	_art.plate([at + f * wide * 0.7, at + out * long * 0.6 + f * wide * 0.6, at + out * long - f * wide * 0.3,
			at + out * long * 0.65 - f * wide * 0.9, at - f * wide * 0.6], 0.028, col)


## Scales, feathers or fur over the back and sides.
func _coat(words: Dictionary, rods: Array, mid_of: Callable, ln: float, h: float) -> void:
	var coat := _feat("coat")
	if coat == 0:
		return
	var feathers := String(words.get("covering", "")).contains("feather")
	for k in 60:
		var o: Vector3 = mid_of.call(_rng.randf_range(-ln * 0.8, ln * 0.6))
		var d := Vector3(0, _rng.randf_range(-0.2, 1), _rng.randf_range(-1, 1)).normalized()
		var at := LowPoly.surface(rods, o, d)
		var col := _back.lerp(_limb, _rng.randf() * 0.6)
		if coat == 2:         # Shaggy tufts, lying backwards
			_art.cone(at - d * 0.02, at + (d * 0.55 + Vector3(-1, -0.25, 0)).normalized() * h * 0.5, h * 0.15, 0.0, col)
		elif feathers:
			var w := d.cross(Vector3.RIGHT).normalized() * h * 0.12
			var tip := at + Vector3(-h * 0.5, 0, 0) + d * h * 0.16
			_art.plate([at, at.lerp(tip, 0.6) + w, tip, at.lerp(tip, 0.6) - w], 0.012, col)
		else:
			_art.ball(at, Vector3(h * 0.34, h * 0.1, h * 0.28), col, 10, Basis(Quaternion(Vector3.UP, d)))


# ---------------------------------------------------------------- table-driven features (BodyFeatures.LIST)

func _colour(key: String) -> Color:
	match key:
		"bone", "white": return BONE
		"dark": return _dark
		"light": return _patch
		"red": return Color("#a8485a")
		"orange": return Color("#cf8463")
		"green": return Color("#7d9a86")
		"cyan": return Color("#a8dbe6")
		"yellow": return Color("#dcb872")
		"pink": return Color("#cf919b")
	return _patch


func _table(rods: Array, outer: Array, mid_of: Callable, feet: Array[Vector3], ln: float, h: float,
		head: Vector3, hr: float, nose: Vector3, tail_end: Vector3) -> void:
	var fx: PackedFloat32Array = _gv["fx"]
	for k in BodyFeatures.COUNT:
		var tt := _feat(BodyFeatures.slot(k))
		var row: Array = BodyFeatures.LIST[k]
		var key := String(row[BodyFeatures.KEY])
		if tt == 0 or (key in ["claws", "digging"] and _float == 0.0 and not feet.is_empty()):
			continue      # (claws are drawn on the feet)
		var sz := (0.07 + 0.12 * clampf(fx[k], 0.0, 1.0)) * float(row[BodyFeatures.SIZE_K]) * (1.0 if tt == 2 else 0.8)
		var col := _colour(String(row[BodyFeatures.COLOUR]))
		var shape := String(row[BodyFeatures.SHAPE])
		var spots := []       # [position, outward direction]
		match String(row[BodyFeatures.ANCHOR]):
			"head_top":
				if key == "crest":
					spots.append([LowPoly.surface(rods, head, Vector3.UP), Vector3(-0.3, 1, 0).normalized()])
				else:
					for side in [-1.0, 1.0]:
						var d := Vector3(-0.1, 1, side * 0.75).normalized()
						spots.append([LowPoly.surface(rods, head, d), d])
			"head_front":
				spots.append([nose + Vector3(hr * 0.5, 0, 0), Vector3.RIGHT])
			"jaw":
				for side in [-1.0, 1.0]:
					var d := Vector3(0.5, -0.7, side * 0.55).normalized()
					spots.append([LowPoly.surface(rods, head.lerp(nose, 0.6), d), d])
			"tail_end":
				spots.append([tail_end, Vector3(-1, 0.25, 0).normalized()])
			"head_back", "eye", "flank":
				for side in [-1.0, 1.0]:
					match String(row[BodyFeatures.ANCHOR]):
						"head_back":
							var d := Vector3(-0.35, 0, side).normalized()
							spots.append([LowPoly.surface(rods, head - Vector3(hr * 0.4, 0, 0), d), d])
						"eye":
							var d := Vector3(0.75, 0.35, side * 0.8).normalized()
							spots.append([LowPoly.surface(rods, head, d), d])
						_:
							var d := Vector3(0, -0.15, side).normalized()
							spots.append([LowPoly.surface(rods, mid_of.call(-ln * 0.1), d), d])
			"front":
				if feet.is_empty():
					for side in [-1.0, 1.0]:
						var d := Vector3(0.3, -0.7, side * 0.7).normalized()
						spots.append([LowPoly.surface(rods, mid_of.call(ln * 0.5), d), d])
				for f in feet:
					spots.append([f, Vector3(1, -0.12, signf(f.z) * 0.2).normalized()])
			"back", "belly":
				var up := Vector3.UP if String(row[BodyFeatures.ANCHOR]) == "back" else Vector3.DOWN
				var n := (3 + tt * 2) if shape == "spike" else 1
				for i in n:
					var o: Vector3 = mid_of.call(ln * (-0.1 if n == 1 else lerpf(-0.7, 0.5, i / (n - 1.0))))
					spots.append([LowPoly.surface(outer if up.y > 0.0 else rods, o, up), up])
			_:
				for i in 9 * tt:
					var d := Vector3(0, _rng.randf_range(-0.3, 1), _rng.randf_range(-1, 1)).normalized()
					spots.append([LowPoly.surface(rods, mid_of.call(_rng.randf_range(-ln * 0.8, ln * 0.6)), d), d])
		for i in spots.size():
			_feature(key, shape, spots[i][0], spots[i][1], sz, col, tt, h)


func _feature(key: String, shape: String, p: Vector3, d: Vector3, sz: float, col: Color, tt: int, h: float) -> void:
	var side := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var face := Basis(Quaternion(Vector3.UP, d)) if d.y > -0.999 else Basis(Vector3.RIGHT, PI)
	match shape:
		"spike":
			if key == "tusks":     # Curving forwards and up
				_art.bent([p - d * 0.02, p + d * sz * 0.6 + Vector3(sz * 0.3, 0, 0), p + d * sz * 0.8 + Vector3(sz * 1.1, sz * 0.35, 0)],
						sz * 0.2, 0.004, col)
			else:
				_art.cone(p - d * 0.02, p + d * sz * 1.5, sz * 0.24, 0.0, col)
		"blob":
			if key == "hump":      # Lumps along the back
				for i in 1 + tt * 2:
					var x := (i - tt) * h * 0.62
					_art.ball(p + Vector3(x, -sz * 0.15 - absf(x) * 0.12, (i % 2) * h * 0.3 - h * 0.15), Vector3(1.0, 0.95, 1.0) * (sz * 1.8 + h * 0.3), _back.lightened(0.06), 12)
			elif key == "blubber":
				_art.ball(p, Vector3(h * 2.4, h * 0.7, h * 1.5), col, 13)
			elif key == "ears":
				_art.plate([p - d * 0.03, p + d * sz * 0.9 + Vector3(-sz * 0.55, 0, 0), p + d * sz * 1.7, p + d * sz * 0.9 + Vector3(sz * 0.45, 0, 0)],
						0.03, _back, col)
			else:
				_art.ball(p, Vector3(sz, sz * 0.8, sz), col, 8, face)
		"fin":
			if key == "sail":
				var pts := [p + Vector3(h * 1.7, -h * 0.35, 0)]
				for i in 6:
					var u := i / 5.0
					pts.append(p + Vector3(lerpf(h * 1.5, -h * 1.6, u), sz * 2.2 * sin(PI * lerpf(0.2, 0.9, u)), 0))
				pts.append(p + Vector3(-h * 1.9, -h * 0.45, 0))
				_art.plate(pts, 0.03, col)
			elif key == "crest":
				_art.plate([p + Vector3(sz * 0.9, -0.03, 0), p + Vector3(sz * 0.5, sz * 1.1, 0), p + Vector3(-sz * 0.2, sz * 1.6, 0),
						p + Vector3(-sz * 1.1, sz * 1.2, 0), p + Vector3(-sz * 0.8, -0.05, 0)], 0.03, col)
			elif key == "webbed":
				_art.plate([p, p + Vector3(sz * 1.3, -h * 0.12, -sz * 0.8), p + Vector3(sz * 1.6, -h * 0.12, 0),
						p + Vector3(sz * 1.3, -h * 0.12, sz * 0.8)], 0.02, col)
			else:
				_fin(p - d * 0.03, (d + Vector3(-0.6, -0.3, 0)).normalized(), Vector3.RIGHT, sz * 2.6, sz * 0.8, col)
		"whisker":
			for i in 1 + tt:
				var dd := (d + side * (i - tt * 0.5) * 0.7 + Vector3(0.35, 0, 0)).normalized()
				var mid := p + dd * sz * 1.2
				var tip := mid + (dd + Vector3(0.5, -0.5 if key == "antennae" else -0.8, 0)).normalized() * sz
				_art.bent([p - dd * 0.02, mid, tip], sz * 0.13, sz * 0.04, col)
				if key == "antennae":
					_art.ball(tip, Vector3.ONE * sz * 0.28, col, 9)
		"dots":
			if key == "glow":
				_glowing_ball(p, maxf(sz * 0.4, 0.035), GLOW)
				return
			_art.ball(p, Vector3(1.0, 0.45, 1.0) * maxf(sz * 0.6, 0.045), col, 6, face)
		"ring":
			if key != "sealed":    # (a sealed skin is only a texture: nothing to add in 3D)
				_art.ball(p - d * sz * 0.6 + Vector3(-h * 0.35, h * 0.35, 0), Vector3.ONE * (h * 0.5 + sz * 0.5), _back.lerp(col, 0.4), 12)
		"comb":
			for i in 4:
				var q := p + Vector3((i - 1.5) * sz * 0.3, 0, 0)
				_art.cone(q, q + Vector3(0, -sz * 0.9, 0), sz * 0.07, sz * 0.03, col)
		"zig":
			var pts := []
			for i in 6:
				pts.append(p + Vector3((i - 2.5) * sz * 0.5, sz * 0.3 * (1.0 if i % 2 == 0 else -1.0), 0) + d * 0.01)
			_art.bent(pts, sz * 0.12, sz * 0.12, col)
		"curl":
			var pts := []
			for i in 10:
				var u := i / 9.0
				var a := -PI * 0.5 - u * 4.6
				var rad := sz * (1.0 - 0.65 * u)
				pts.append(p + Vector3(0, sz, 0) + Vector3(cos(a), sin(a), 0) * rad)
			_art.bent(pts, 0.05, 0.02, _limb)
		"trunk":
			var pts := []
			for i in 6:
				var u := i / 5.0
				pts.append(p + Vector3(-0.03 + sz * 0.9 * sin(u * 2.4), -sz * 1.5 * u, 0))
			_art.bent(pts, h * 0.24, h * 0.1, _limb)
		"pincer":
			for sd in [-1.0, 1.0]:
				var b := p + Vector3(-h * 0.1, -h * 0.1, sd * h * 0.2)
				var elbow := b + Vector3(sz * 0.6, 0, sd * sz * 0.5)
				_art.cone(b, elbow, sz * 0.12, sz * 0.12, _limb)
				_art.ball(elbow, Vector3(sz * 0.6, sz * 0.35, sz * 0.4), col, 10)
				for j in [-1.0, 1.0]:
					_art.cone(elbow + Vector3(sz * 0.1, 0, j * sz * 0.1), elbow + Vector3(sz * 0.85, 0, j * sz * 0.1 - sd * sz * 0.1), sz * 0.12, 0.0, col)
		"slits":
			for i in 3:
				var q := p + Vector3(-sz * 0.35 * i, 0, 0)
				_art.cone(q + Vector3(0, sz * 0.5, 0), q + Vector3(-sz * 0.2, -sz * 0.5, 0) + d * sz * 0.25, sz * 0.12, sz * 0.05, col)
