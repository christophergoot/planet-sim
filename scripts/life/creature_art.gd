extends RefCounted
## Procedural 2D pictures of species, drawn from their trait sheet (body scale,
## symmetry, segments, limbs, medium, trophic mode) in the species' tree colour.
## Cosmetic details are seeded by hash([id]) so a species always looks the same.
##
## Usage (inside a CanvasItem's _draw): CreatureArt.draw(self, reg, id, centre, radius, alpha)

const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")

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
	rng.seed = hash([id, "art"])
	var scale_t := int(t["scale"])
	var trophic := int(t["trophic"])
	var land := int(t["medium"]) >= 2
	if scale_t == 0:
		_cell(ci, c, r, base, dark, light, trophic, rng)
	elif scale_t == 1:
		for k in 5:
			var a := TAU * k / 5.0 + rng.randf() * 0.5
			_cell(ci, c + Vector2.from_angle(a) * r * 0.42, r * 0.36, base, dark, light, trophic, rng)
		_cell(ci, c, r * 0.4, base, dark, light, trophic, rng)
	elif trophic == 1:
		_plant(ci, c, r, base, dark, light, int(t["symmetry"]), int(t["segments"]), rng)
	elif int(t["symmetry"]) == 1:
		_radial(ci, c, r, base, dark, light, int(t["limbs"]), rng)
	elif int(t["symmetry"]) == 2:
		_bilateral(ci, c, r, base, dark, light, int(t["segments"]), int(t["limbs"]), land,
				scale_t, trophic, alpha, rng)
	else:
		_blob(ci, c, r, base, dark, light, int(t["segments"]), rng)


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
		segments: int, rng: RandomNumberGenerator) -> void:
	var pts := PackedVector2Array()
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
		rng: RandomNumberGenerator) -> void:
	# Side view, head to the right. Bigger tiers get a longer body.
	var len_x := r * (0.7 + 0.06 * scale_t)
	var hgt := r * (0.3 if segments == 2 else 0.4 + rng.randf() * 0.1)
	# Limbs behind the body: legs on land, fins in water.
	if limbs > 0:
		var n := 1 if limbs == 1 else 2
		for k in n:
			var x := c.x + len_x * (0.25 - 0.55 * k)
			if land:
				var ll := r * (0.35 if limbs == 1 else 0.6)
				ci.draw_line(Vector2(x, c.y + hgt * 0.5), Vector2(x - ll * 0.3, c.y + hgt * 0.5 + ll), dark, 2.0)
				ci.draw_line(Vector2(x + 2, c.y + hgt * 0.5), Vector2(x + 2 + ll * 0.3, c.y + hgt * 0.5 + ll), dark, 2.0)
			else:
				var fl := r * (0.3 if limbs == 1 else 0.5)
				ci.draw_colored_polygon(PackedVector2Array([
						Vector2(x, c.y + hgt * 0.4), Vector2(x - fl * 0.8, c.y + hgt * 0.4 + fl), Vector2(x + fl * 0.3, c.y + hgt * 0.4 + fl * 0.2)]), dark)
	# Tail.
	var tx := c.x - len_x
	ci.draw_colored_polygon(PackedVector2Array([
			Vector2(tx + 3, c.y), Vector2(tx - r * 0.3, c.y - hgt * 0.8), Vector2(tx - r * 0.2, c.y), Vector2(tx - r * 0.3, c.y + hgt * 0.8)]), dark)
	# Body, head bump.
	_poly(ci, _ellipse(c, len_x, hgt), base, dark)
	_poly(ci, _ellipse(c + Vector2(len_x * 0.8, -hgt * 0.1), len_x * 0.35, hgt * 0.7), base, dark)
	if segments > 0:
		var cuts := 3 if segments == 1 else 6
		for k in cuts:
			var x := c.x - len_x * 0.7 + len_x * 1.2 * (k + 0.5) / cuts
			var half := hgt * sqrt(maxf(1.0 - pow((x - c.x) / len_x, 2.0), 0.0))
			ci.draw_line(Vector2(x, c.y - half), Vector2(x, c.y + half), dark, 1.0)
	# Back stripe and eye.
	ci.draw_line(c + Vector2(-len_x * 0.6, -hgt * 0.45), c + Vector2(len_x * 0.6, -hgt * 0.45), light, 1.5)
	var eye := c + Vector2(len_x * 0.95, -hgt * 0.25)
	ci.draw_circle(eye, maxf(r * 0.1, 1.5), Color(1, 1, 1, alpha))
	ci.draw_circle(eye + Vector2(0.5, 0), maxf(r * 0.05, 0.8), OUTLINE)
	if trophic == 2 and scale_t >= 4:   # Larger consumers: a toothy mouth
		var m := c + Vector2(len_x * 1.15, hgt * 0.1)
		ci.draw_line(m, m + Vector2(-r * 0.2, r * 0.06), OUTLINE, 1.2)


static func _plant(ci: CanvasItem, c: Vector2, r: float, base: Color, dark: Color, light: Color,
		symmetry: int, segments: int, rng: RandomNumberGenerator) -> void:
	var foot := c + Vector2(0, r * 0.9)
	var top := c + Vector2(0, -r * 0.8)
	if symmetry == 1:        # Rosette / flower
		for k in 7:
			var a := TAU * k / 7.0
			_poly(ci, _ellipse(c + Vector2.from_angle(a) * r * 0.5, r * 0.42, r * 0.17, a, 10), base, dark)
		ci.draw_circle(c, r * 0.2, light)
		return
	ci.draw_line(foot, top, dark, 2.5)
	var pairs := 2 + segments * 2
	for k in pairs:
		var y := lerpf(foot.y - r * 0.2, top.y + r * 0.2, (k + 0.5) / pairs)
		var ll := r * (0.55 - 0.3 * float(k) / pairs)
		for side in [-1.0, 1.0]:
			_poly(ci, _ellipse(Vector2(c.x + side * ll * 0.6, y - ll * 0.25), ll * 0.6, ll * 0.2, side * -0.5, 10), base, dark)
	ci.draw_circle(top, r * 0.1, light)
