extends RefCounted
## Procedural 2D pictures of species, drawn from their trait sheet (body scale,
## symmetry, segments, limbs, body features, medium, trophic mode) in the species' tree colour.
## Cosmetic details (wobble, spot positions) are seeded by the lineage's root species,
## so daughters look like their mothers; the proportions follow the species' own
## genes continuously (body size, segmentation, limb length, pigment), so a lineage
## visibly changes, step by step, as it evolves.
##
## Usage (inside a CanvasItem's _draw): CreatureArt.draw(self, reg, id, centre, radius, alpha)

const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const Genome = preload("res://scripts/life/genome.gd")

const OUTLINE := Color(0.03, 0.04, 0.07)


static func draw(ci: CanvasItem, reg, id: int, c: Vector2, r: float, alpha := 1.0) -> void:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var base: Color = reg.color(id, alpha)
	var dark := Color(base.r * 0.55, base.g * 0.55, base.b * 0.55, alpha)
	var light := base.lightened(0.35)
	if sh.is_empty():
		ci.draw_circle(c, r * 0.6, base)
		return
	var t: Dictionary = sh["tiers"]
	var rng := RandomNumberGenerator.new()
	var root := id
	while reg.parent[root] >= 0:
		root = reg.parent[root]
	rng.seed = hash([root, "art"])
	var gv := gene_view(reg, id)
	# Pigment deepens or pales the body.
	base = base.lightened(0.25 - 0.5 * float(gv["pig"]))
	dark = Color(base.r * 0.55, base.g * 0.55, base.b * 0.55, alpha)
	light = base.lightened(0.35)
	var scale_t := int(t["scale"])
	var trophic := int(t["trophic"])
	var land := int(t["medium"]) >= 2
	if scale_t == 0:
		r *= 0.6 + 0.8 * clampf(float(gv["size"]) * 4.0, 0.0, 1.0)
		_cell(ci, c, r, base, dark, light, trophic, rng)
	elif scale_t == 1:
		for k in 5:
			var a := TAU * k / 5.0 + rng.randf() * 0.5
			_cell(ci, c + Vector2.from_angle(a) * r * 0.42, r * 0.36, base, dark, light, trophic, rng)
		_cell(ci, c, r * 0.4, base, dark, light, trophic, rng)
	elif trophic == 1:
		_plant(ci, c, r, base, dark, light, int(t["symmetry"]), int(t["segments"]), rng, gv)
	elif int(t["symmetry"]) == 1:
		_radial(ci, c, r, base, dark, light, int(t["limbs"]), rng)
	elif int(t["symmetry"]) == 2:
		_bilateral(ci, c, r, base, dark, light, int(t["segments"]), int(t["limbs"]), land,
				scale_t, trophic, alpha, rng, gv)
	else:
		_blob(ci, c, r, base, dark, light, int(t["segments"]), rng, gv)


## The genes the pictures follow continuously (0..1), plus the tier sheet and
## wording they are drawn from. Shared with the 3D viewer.
static func gene_view(reg, id: int) -> Dictionary:
	var gv := {"size": 0.5, "seg": 0.0, "limb": 0.0, "pig": 0.5,
			"spikes": 0.0, "wings": 0.0, "fangs": 0.0, "neck": 0.0,
			"shell": 0.0, "horns": 0.0, "tail": 0.0, "coat": 0.0}
	if id * Genome.SIZE + Genome.SIZE <= reg.founder_genome.size():
		var o := id * Genome.SIZE
		var fg: PackedFloat32Array = reg.founder_genome
		gv = {"size": fg[o + Genome.BODY_SIZE], "seg": fg[o + Genome.SEGMENTS],
				"limb": fg[o + Genome.LIMBS], "pig": fg[o + Genome.PIGMENT],
				"spikes": fg[o + Genome.SPIKES], "wings": fg[o + Genome.WINGS],
				"fangs": fg[o + Genome.FANGS], "neck": fg[o + Genome.NECK],
				"shell": fg[o + Genome.SHELL], "horns": fg[o + Genome.HORNS],
				"tail": fg[o + Genome.TAIL], "coat": fg[o + Genome.COVERING]}
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	gv["tiers"] = sh.get("tiers", {})
	gv["words"] = sh.get("words", {})
	return gv


## Tier (0..2) of a body feature, from the trait sheet.
static func feat(gv: Dictionary, slot: String) -> int:
	return int(gv.get("tiers", {}).get(slot, 0))


static func _poly(ci: CanvasItem, pts: PackedVector2Array, fill: Color, line: Color) -> void:
	ci.draw_colored_polygon(pts, fill)
	var loop := pts.duplicate()
	loop.append(pts[0])
	ci.draw_polyline(loop, line, 1.2, true)


static func _ellipse(c: Vector2, rx: float, ry: float, ang := 0.0, n := 20) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in n:
		var a := TAU * k / n
		pts.append(c + Vector2(cos(a) * rx, sin(a) * ry).rotated(ang))
	return pts


static func _cell(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		trophic: int, rng: RandomNumberGenerator) -> void:
	var tail_a := rng.randf() * TAU
	if trophic == 2:     # Swimmers: a wavy flagellum
		var pts := PackedVector2Array()
		for k in 7:
			var s := k / 6.0
			var d := Vector2.from_angle(tail_a)
			pts.append(c + d * r * (0.9 + s * 0.9) + d.orthogonal() * sin(s * 9.0) * r * 0.18)
		ci.draw_polyline(pts, dark, 1.2, true)
	_poly(ci, _ellipse(c, r * 0.8, r * 0.7, rng.randf() * PI), base, dark)
	ci.draw_circle(c + Vector2(r * 0.1, 0), r * 0.25, dark)
	ci.draw_circle(c + Vector2(r * 0.05, -r * 0.1), r * 0.1, light)
	if trophic == 1:
		for k in 3:
			ci.draw_circle(c + Vector2.from_angle(rng.randf() * TAU) * r * 0.45, r * 0.1, Color(0.4, 0.8, 0.35, base.a))


static func _blob(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		segments: int, rng: RandomNumberGenerator, gv: Dictionary = {}) -> void:
	var pts := PackedVector2Array()
	r *= 0.7 + 0.3 * clampf(float(gv.get("size", 0.5)), 0.0, 1.0) * 2.0
	var n := 16
	for k in n:
		var a := TAU * k / n
		pts.append(c + Vector2.from_angle(a) * r * (0.55 + rng.randf() * 0.4))
	_poly(ci, pts, base, dark)
	for k in segments * 2 + 1:
		ci.draw_circle(c + Vector2(rng.randf_range(-0.4, 0.4), rng.randf_range(-0.4, 0.4)) * r, r * 0.09, light)
	ci.draw_circle(c, r * 0.12, dark)


static func _radial(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		limbs: int, rng: RandomNumberGenerator) -> void:
	var arms := 5 + (rng.randi() % 3) * (1 if limbs > 0 else 0)
	var pts := PackedVector2Array()
	for k in arms * 2:
		var a := TAU * k / (arms * 2.0) - PI / 2.0
		pts.append(c + Vector2.from_angle(a) * r * (0.95 if k % 2 == 0 else 0.35))
	_poly(ci, pts, base, dark)
	for k in arms:
		var a := TAU * k / arms - PI / 2.0
		ci.draw_line(c + Vector2.from_angle(a) * r * 0.2, c + Vector2.from_angle(a) * r * 0.75, light, 1.2)
	ci.draw_circle(c, r * 0.16, dark)


static func _bilateral(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		segments: int, limbs: int, land: bool, scale_t: int, trophic: int, alpha: float,
		rng: RandomNumberGenerator, gv: Dictionary) -> void:
	# Side view, head to the right. The body lengthens with size and slims with segmentation.
	var len_x := r * (0.55 + 0.45 * clampf(float(gv["size"]), 0.0, 1.0))
	var hgt := r * (0.45 - 0.17 * clampf(float(gv["seg"]), 0.0, 1.0) + rng.randf() * 0.04)
	var limb_k := 0.5 + clampf(float(gv["limb"]), 0.0, 1.0)
	var bone := Color(0.93, 0.9, 0.8, alpha)
	var words: Dictionary = gv.get("words", {})
	# Limbs behind the body: legs on land, fins in water.
	if limbs > 0:
		var n := 1 if limbs == 1 else 2
		for k in n:
			var x := c.x + len_x * (0.25 - 0.55 * k)
			if land:
				var ll := r * 0.4 * limb_k
				ci.draw_line(Vector2(x, c.y + hgt * 0.5), Vector2(x - ll * 0.3, c.y + hgt * 0.5 + ll), dark, 2.0)
				ci.draw_line(Vector2(x + 2, c.y + hgt * 0.5), Vector2(x + 2 + ll * 0.3, c.y + hgt * 0.5 + ll), dark, 2.0)
			else:
				var fl := r * 0.33 * limb_k
				ci.draw_colored_polygon(PackedVector2Array([
						Vector2(x, c.y + hgt * 0.4), Vector2(x - fl * 0.8, c.y + hgt * 0.4 + fl), Vector2(x + fl * 0.3, c.y + hgt * 0.4 + fl * 0.2)]), dark)
	# Tail: stub, or fan / whip / club by its wording.
	var tx := c.x - len_x
	var tail_t := feat(gv, "tail")
	var tail_w := String(words.get("tail", ""))
	if tail_t == 0 or tail_w == "":
		ci.draw_colored_polygon(PackedVector2Array([
				Vector2(tx + 3, c.y), Vector2(tx - r * 0.3, c.y - hgt * 0.8), Vector2(tx - r * 0.2, c.y), Vector2(tx - r * 0.3, c.y + hgt * 0.8)]), dark)
	else:
		var tl := r * (0.3 + 0.7 * clampf(float(gv["tail"]), 0.0, 1.0)) * (1.0 if tail_t == 2 else 0.7)
		if tail_w.contains("fan") or tail_w.contains("fin") or tail_w.contains("paddle"):
			ci.draw_colored_polygon(PackedVector2Array([
					Vector2(tx + 3, c.y), Vector2(tx - tl, c.y - hgt * 1.1), Vector2(tx - tl * 0.8, c.y), Vector2(tx - tl, c.y + hgt * 1.1)]), dark)
		elif tail_w.contains("club"):
			ci.draw_line(Vector2(tx + 3, c.y), Vector2(tx - tl, c.y + hgt * 0.3), dark, 3.0)
			ci.draw_circle(Vector2(tx - tl, c.y + hgt * 0.3), maxf(r * 0.14, 2.0), dark)
		elif tail_w.contains("whip"):
			var pts := PackedVector2Array()
			for k in 9:
				var u := k / 8.0
				pts.append(Vector2(tx + 3 - tl * u, c.y + sin(u * 4.0) * hgt * 0.45))
			ci.draw_polyline(pts, dark, 2.5, true)
		else:
			ci.draw_colored_polygon(PackedVector2Array([
					Vector2(tx + 3, c.y - hgt * 0.5), Vector2(tx - tl, c.y), Vector2(tx + 3, c.y + hgt * 0.5)]), dark)
	# Body, then the neck and head (a long neck lifts the head up and forward).
	_poly(ci, _ellipse(c, len_x, hgt), base, dark)
	var head_c := c + Vector2(len_x * 0.8, -hgt * 0.1)
	if feat(gv, "neck") > 0:
		var nk := r * (0.3 + 0.6 * clampf(float(gv["neck"]), 0.0, 1.0))
		var from := c + Vector2(len_x * 0.6, -hgt * 0.3)
		head_c += Vector2(nk * 0.45, -nk)
		var w := maxf(hgt * 0.75, 3.0)
		ci.draw_line(from, head_c, dark, w + 2.0, true)
		ci.draw_line(from, head_c, base, w, true)
	_poly(ci, _ellipse(head_c, len_x * 0.35, hgt * 0.7), base, dark)
	if segments > 0:
		var cuts := 3 if segments == 1 else 6
		for k in cuts:
			var x := c.x - len_x * 0.7 + len_x * 1.2 * (k + 0.5) / cuts
			var half := hgt * sqrt(maxf(1.0 - pow((x - c.x) / len_x, 2.0), 0.0))
			ci.draw_line(Vector2(x, c.y - half), Vector2(x, c.y + half), dark, 1.0)
	# Coat: scales, feathers or fur.
	var coat := feat(gv, "coat")
	if coat > 0:
		var cw := String(words.get("covering", ""))
		for k in 14:
			var a := PI * 1.05 + PI * 0.9 * (k + 0.5) / 14.0 if coat == 2 else TAU * (k + rng.randf()) / 14.0
			var rr := 0.6 + 0.4 * rng.randf() if coat == 1 else 1.0
			var p := c + Vector2(cos(a) * len_x * rr, sin(a) * hgt * rr)
			if coat == 2:   # Fur: bristles around the outline
				ci.draw_line(p, p + Vector2(cos(a), sin(a)) * r * 0.1, dark, 1.0)
			elif cw.contains("feather"):
				ci.draw_line(p, p + Vector2(-r * 0.12, r * 0.07), light, 1.2)
			else:
				ci.draw_arc(p, r * 0.05, 0.0, PI, 6, light, 1.0)
	# Back stripe.
	ci.draw_line(c + Vector2(-len_x * 0.6, -hgt * 0.45), c + Vector2(len_x * 0.6, -hgt * 0.45), light, 1.5)
	# Shell: a dome over the back with plate lines.
	var shell_t := feat(gv, "shell")
	if shell_t > 0:
		var sk := 0.9 + 0.5 * clampf(float(gv["shell"]), 0.0, 1.0)
		var dome := PackedVector2Array()
		for k in 13:
			var a := PI + PI * k / 12.0
			dome.append(c + Vector2(-len_x * 0.1 + cos(a) * len_x * 0.8, -hgt * 0.1 + sin(a) * hgt * sk))
		_poly(ci, dome, dark.lightened(0.15), OUTLINE)
		for k in (2 if shell_t == 1 else 4):
			var x := c.x - len_x * 0.6 + len_x * 1.1 * (k + 0.5) / (2.0 if shell_t == 1 else 4.0)
			ci.draw_line(Vector2(x, c.y - hgt * 0.1), Vector2(x, c.y - hgt * 0.1 - hgt * sk * 0.9), OUTLINE, 1.0)
	# Spikes along the back.
	var spike_t := feat(gv, "spikes")
	if spike_t > 0:
		var n := 3 if spike_t == 1 else 7
		var sp := r * (0.12 + 0.28 * clampf(float(gv["spikes"]), 0.0, 1.0))
		var sk := 0.9 + 0.5 * clampf(float(gv["shell"]), 0.0, 1.0)
		for k in n:
			var x := c.x - len_x * 0.65 + len_x * 1.2 * (k + 0.5) / n
			var yb := c.y - hgt * sqrt(maxf(1.0 - pow((x - c.x) / len_x, 2.0), 0.0))
			if shell_t > 0:   # Ride on the shell dome where it is higher than the back
				var du := (x - (c.x - len_x * 0.1)) / (len_x * 0.8)
				if absf(du) < 1.0:
					yb = minf(yb, c.y - hgt * 0.1 - hgt * sk * sqrt(1.0 - du * du))
			ci.draw_colored_polygon(PackedVector2Array([
					Vector2(x - sp * 0.3, yb + 1.0), Vector2(x + sp * 0.1, yb - sp), Vector2(x + sp * 0.4, yb + 1.0)]), bone)
	# Wings: flaps or fins (modest) up to full wings (pronounced).
	var wing_t := feat(gv, "wings")
	if wing_t > 0:
		var wl := r * (0.25 + 0.55 * clampf(float(gv["wings"]), 0.0, 1.0)) * (1.0 if wing_t == 2 else 0.6)
		var rt := c + Vector2(len_x * 0.25, -hgt * 0.7)
		var wing := PackedVector2Array([rt, c + Vector2(-len_x * 0.1, -hgt * 0.7 - wl * 1.15)])
		for k in 4:   # Scalloped trailing edge, back to the body
			var u := (k + 1) / 4.0
			wing.append(c + Vector2(-len_x * (0.1 + 0.55 * u), -hgt * 0.7 - wl * (1.0 - 0.8 * u) + (hgt * 0.1 if k % 2 == 0 else 0.0)))
		wing.append(c + Vector2(-len_x * 0.6, -hgt * 0.6))
		var wc := light if land else dark.lightened(0.2)
		_poly(ci, wing, Color(wc.r, wc.g, wc.b, alpha * 0.9), dark)
		if wing_t == 2:
			ci.draw_line(rt, c + Vector2(-len_x * 0.45, -hgt * 0.7 - wl * 0.5), dark, 1.0)
	# Horns on the head, branching when large.
	var horn_t := feat(gv, "horns")
	if horn_t > 0:
		var hl := r * (0.2 + 0.35 * clampf(float(gv["horns"]), 0.0, 1.0))
		var hb := head_c + Vector2(-len_x * 0.05, -hgt * 0.6)
		var curve := PackedVector2Array([hb, hb + Vector2(hl * 0.15, -hl * 0.55), hb + Vector2(hl * 0.55, -hl)])
		ci.draw_polyline(curve, bone, 2.2, true)
		if horn_t == 2:
			ci.draw_line(hb + Vector2(hl * 0.15, -hl * 0.55), hb + Vector2(-hl * 0.3, -hl * 0.85), bone, 1.6, true)
			ci.draw_line(hb + Vector2(hl * 0.3, -hl * 0.8), hb + Vector2(hl * 0.15, -hl * 1.15), bone, 1.6, true)
	# Eye.
	var eye := head_c + Vector2(len_x * 0.15, -hgt * 0.15)
	ci.draw_circle(eye, maxf(r * 0.1, 1.5), Color(1, 1, 1, alpha))
	ci.draw_circle(eye + Vector2(0.5, 0), maxf(r * 0.05, 0.8), OUTLINE)
	# Mouth: fangs, or a toothy line on larger consumers.
	var m := head_c + Vector2(len_x * 0.3, hgt * 0.2)
	var fang_t := feat(gv, "fangs")
	if fang_t > 0:
		var fl := r * (0.1 + 0.25 * clampf(float(gv["fangs"]), 0.0, 1.0))
		for k in (1 if fang_t == 1 else 2):
			var x := head_c.x + len_x * 0.22 - k * r * 0.1
			var y := head_c.y + hgt * 0.5   # Hang from the jaw line
			ci.draw_colored_polygon(PackedVector2Array([
					Vector2(x - r * 0.04, y - fl * 0.3), Vector2(x + r * 0.04, y - fl * 0.3), Vector2(x + 0.5, y + fl)]), Color(1, 1, 1, alpha))
	elif trophic == 2 and scale_t >= 4:
		ci.draw_line(m, m + Vector2(-r * 0.2, r * 0.06), OUTLINE, 1.2)


static func _plant(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		symmetry: int, segments: int, rng: RandomNumberGenerator, gv: Dictionary = {}) -> void:
	var foot := c + Vector2(0, r * 0.9)
	var top := c + Vector2(0, -r * 0.8)
	if symmetry == 1:        # Rosette / flower
		for k in 7:
			var a := TAU * k / 7.0
			_poly(ci, _ellipse(c + Vector2.from_angle(a) * r * 0.5, r * 0.42, r * 0.17, a, 10), base, dark)
		ci.draw_circle(c, r * 0.2, light)
		return
	ci.draw_line(foot, top, dark, 2.5)
	var pairs := 2 + segments * 2 + int(4.0 * clampf(float(gv.get("seg", 0.0)), 0.0, 1.0))
	for k in pairs:
		var y := lerpf(foot.y - r * 0.2, top.y + r * 0.2, (k + 0.5) / pairs)
		var ll := r * (0.55 - 0.3 * float(k) / pairs)
		for side in [-1.0, 1.0]:
			_poly(ci, _ellipse(Vector2(c.x + side * ll * 0.6, y - ll * 0.25), ll * 0.6, ll * 0.2, side * -0.5, 10), base, dark)
	ci.draw_circle(top, r * 0.1, light)
