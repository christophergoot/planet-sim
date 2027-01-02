extends RefCounted
## Pixel-art pictures of evolved (many-celled) species for the 2D cell view, made in
## code from the species' trait sheet: dark outlines, light from above, dithered
## shading. Colonies, worms, jellies, swimmers, walkers, tube worms and plants; the
## body features a lineage has gained (spikes, fins, horns, tails ...) are drawn on.
##
## render() makes one frame of a wriggling, swimming or walking animation as an
## Image. With big = true it draws a cutaway instead, with the insides (muscles,
## gut, nerves ...) and a list of labels saying where each part is.
##
## Animals face right. All lengths are pixels of the image; `len` is half the
## body's length (half the height for plants and other upright bodies).

const Genome = preload("res://scripts/life/genome.gd")
const BodyFeatures = preload("res://scripts/life/body_features.gd")
const CellTypes = preload("res://scripts/life/cell_types.gd")
const SoftCell = preload("res://scripts/life/soft_cell.gd")

enum Form { CELL, COLONY, BLOB, WORM, JELLY, STAR, BEAST, PLANT, TUBES }

## Half length in cell-scene pixels for each body-scale tier (single cell ... large).
## A big step up at the first real body, so it stands out among the cells.
const SCENE_LEN := [8.0, 14.0, 28.0, 34.0, 42.0, 52.0]
const LONE_MAX_LEN := 66.0   ## Longest a lone hunter is drawn, to fit the scene
const BONE := Color("#f3ead0")
const FLESH := Color("#e0604c")
const GUT := Color("#c98a5a")
const NERVE := Color("#7fa8f0")
const LEAF := Color("#3fae4e")


static func tiers(reg, id: int) -> Dictionary:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	return sh.get("tiers", {})


## Which kind of body the species has, from its trait sheet.
static func form_of(reg, id: int) -> Form:
	var t := tiers(reg, id)
	var scale := int(t.get("scale", 0))
	if scale == 0:
		return Form.CELL
	if scale == 1:
		return Form.COLONY
	match int(t["trophic"]):
		0:
			return Form.TUBES
		1:
			return Form.PLANT
	match int(t["symmetry"]):
		0:
			return Form.BLOB
		1:
			return Form.STAR if int(t["limbs"]) > 0 or int(t["medium"]) >= 2 else Form.JELLY
	# Two-sided: worms while tiny, or limbless and either small or segmented.
	return Form.WORM if scale == 2 or (int(t["limbs"]) == 0 and (scale == 3 or int(t["segments"]) > 0)) else Form.BEAST


## Rooted to the ground: its picture's origin is its foot.
static func is_rooted(form: Form) -> bool:
	return form == Form.PLANT or form == Form.TUBES


## Half length in cell-scene pixels: by tier, a little longer as the size gene grows.
static func scene_len(reg, id: int) -> float:
	var i := id * Genome.SIZE + Genome.BODY_SIZE
	var g := clampf(reg.founder_genome[i], 0.0, 1.0) if i < reg.founder_genome.size() else 0.0
	var ln: float = SCENE_LEN[clampi(int(tiers(reg, id).get("scale", 0)), 0, 5)] * (0.9 + 0.2 * g)
	return minf(ln * 2.0, LONE_MAX_LEN) if is_lone(reg, id) else ln


## A lone hunter: drawn twice as long, and only ever one to a scene.
static func is_lone(reg, id: int) -> bool:
	return int(tiers(reg, id).get("role", 0)) == Genome.Role.LONE_HUNTER


## One picture: {"img": Image, "origin": Vector2 (the body's centre, or its foot if
## rooted, in image pixels), "labels": [[text, Vector2, Color], ...]}.
static func render(reg, id: int, len: float, phase := 0.0, big := false) -> Dictionary:
	var p := Painter.new(reg, id, len, phase, big)
	match form_of(reg, id):
		Form.CELL: p.cell(CellTypes.type_for(reg, id))
		Form.COLONY: p.colony()
		Form.BLOB: p.blob()
		Form.WORM: p.worm()
		Form.JELLY: p.jelly()
		Form.STAR: p.star()
		Form.BEAST: p.beast()
		Form.PLANT: p.plant()
		Form.TUBES: p.tubes()
	return p.finish()


## The cutaway, made as large as fits in `room` (image pixels).
static func render_big(reg, id: int, room: Vector2) -> Dictionary:
	var trial := render(reg, id, 40.0, 0.0, true)
	var sz: Vector2i = trial["img"].get_size()
	return render(reg, id, 40.0 * minf(room.x / sz.x, room.y / sz.y) * 0.98, 0.0, true)


class Painter:
	var t: Dictionary
	var words: Dictionary
	var reg
	var id: int
	var l: float               ## Half length
	var ph: float              ## Animation phase, 0..TAU
	var big: bool
	var col: Color
	var line: Color
	var rng := RandomNumberGenerator.new()
	var img: Image
	var o: Vector2             ## Body origin in the image
	var labels: Array = []
	var stroke := 1            ## Outline width

	func _init(registry, species: int, len: float, phase: float, cutaway: bool) -> void:
		reg = registry
		id = species
		l = len
		ph = phase * TAU
		big = cutaway
		var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
		t = sh.get("tiers", {})
		words = sh.get("words", {})
		col = reg.color(id)
		# Pigment deepens or pales the body.
		col = col.lightened(0.15 - 0.3 * gene(Genome.PIGMENT))
		line = col.darkened(0.72).lerp(Color("#1a1024"), 0.3)
		# Cosmetic details follow the lineage's root, so daughters look like their mothers.
		var root := id
		while reg.parent[root] >= 0:
			root = reg.parent[root]
		rng.seed = hash([root, "animal"])
		stroke = 2 if big else 1
		var half := int(ceilf(l * 2.4)) + 6
		img = Image.create(half * 2, half * 2, false, Image.FORMAT_RGBA8)
		o = Vector2(half, half)

	func gene(k: int) -> float:
		var i := id * Genome.SIZE + k
		return clampf(reg.founder_genome[i], 0.0, 1.0) if i < reg.founder_genome.size() else 0.0

	func tier(slot: String) -> int:
		return int(t.get(slot, 0))

	func label(text: String, at: Vector2, c: Color) -> void:
		if not big:
			return
		for e in labels:
			if e[0] == text:
				return
		labels.append([text, at, c])

	func finish() -> Dictionary:
		var used := img.get_used_rect()
		if used.size.x < 1 or used.size.y < 1:
			used = Rect2i(0, 0, 1, 1)
		var shift := Vector2(used.position)
		for e in labels:
			e[1] = e[1] + o - shift
		return {"img": img.get_region(used), "origin": o - shift, "labels": labels}


	# --- Drawing (points are relative to the body's origin) -------------------

	## Fills the union of some polygons: lit from above, dithered between four
	## tones, with a dark outline around the whole.
	func shape(polys: Array, c: Color, outline := true, flat := false) -> void:
		var lo := Vector2(INF, INF)
		var hi := -lo
		for poly: PackedVector2Array in polys:
			for v in poly:
				lo = lo.min(v)
				hi = hi.max(v)
		var x0 := maxi(int(floorf(lo.x + o.x)), 0)
		var y0 := maxi(int(floorf(lo.y + o.y)), 0)
		var x1 := mini(int(ceilf(hi.x + o.x)), img.get_width() - 1)
		var y1 := mini(int(ceilf(hi.y + o.y)), img.get_height() - 1)
		var w := x1 - x0 + 1
		var h := y1 - y0 + 1
		if w <= 0 or h <= 0:
			return
		var mask := PackedByteArray()
		mask.resize(w * h)
		for poly: PackedVector2Array in polys:
			var n := poly.size()
			for y in h:
				var sy := float(y0 + y) + 0.5 - o.y
				var cross: Array[Vector2] = []    # x of each edge crossed, and its direction
				for i in n:
					var a := poly[i]
					var b := poly[(i + 1) % n]
					if (a.y <= sy) != (b.y <= sy):
						cross.append(Vector2(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x), 1.0 if b.y > a.y else -1.0))
				cross.sort()
				var wind := 0.0
				for i in cross.size() - 1:
					wind += cross[i].y
					if wind != 0.0:
						var from := maxi(int(ceilf(cross[i].x + o.x - 0.5)) - x0, 0)
						var to := mini(int(floorf(cross[i + 1].x + o.x - 0.5)) - x0, w - 1)
						for x in range(from, to + 1):
							mask[y * w + x] = 1
		var tones := [c.lightened(0.5), c.lightened(0.2), c, c.darkened(0.3)]
		var edge := c.darkened(0.72).lerp(Color("#1a1024"), 0.3)
		var s := stroke
		for x in w:
			var top := -1
			var bot := -1
			for y in h:
				if mask[y * w + x] == 1:
					if top < 0:
						top = y
					bot = y
			if top < 0:
				continue
			var span := maxf(bot - top, 1.0)
			for y in range(top, bot + 1):
				if mask[y * w + x] == 0:
					continue
				var px := c
				if outline and (x < s or x >= w - s or y < s or y >= h - s or mask[y * w + x - s] == 0 \
						or mask[y * w + x + s] == 0 or mask[(y - s) * w + x] == 0 or mask[(y + s) * w + x] == 0):
					px = edge
				elif not flat:
					var hh := (x * 73856093) ^ (y * 19349663)
					hh = ((hh ^ (hh >> 13)) * 1274126177) & 0x7fffffff
					var v := (y - top) / span + (float((hh >> 8) % 256) / 256.0 - 0.5) * 0.3
					px = tones[0] if v < 0.1 else (tones[1] if v < 0.36 else (tones[2] if v < 0.7 else tones[3]))
				img.set_pixel(x0 + x, y0 + y, px)

	func oval(c: Vector2, rx: float, ry: float, ang := 0.0) -> PackedVector2Array:
		var pts := PackedVector2Array()
		for k in 24:
			var a := TAU * k / 24.0
			pts.append(c + Vector2(cos(a) * rx, sin(a) * ry).rotated(ang))
		return pts

	func ball(c: Vector2, rx: float, ry: float, tint: Color, ang := 0.0) -> void:
		shape([oval(c, maxf(rx, 1.0), maxf(ry, 1.0), ang)], tint)

	func dot(c: Vector2, r: float, tint: Color) -> void:
		if r < 0.9:
			pixel(c, tint)
		else:
			shape([oval(c, r, r)], tint, false, true)

	func pixel(p: Vector2, tint: Color) -> void:
		var q := Vector2i((p + o).floor())
		if q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height():
			img.set_pixelv(q, tint)

	## A band along a line of points, with a half width at each point.
	func band(pts: PackedVector2Array, half: PackedFloat32Array) -> PackedVector2Array:
		var up := PackedVector2Array()
		var down := PackedVector2Array()
		var n := pts.size()
		for i in n:
			var nrm := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized().orthogonal()
			up.append(pts[i] + nrm * half[i])
			down.append(pts[i] - nrm * half[i])
		down.reverse()
		up.append_array(down)
		return up

	## A limb, tentacle or tail: a band that tapers from w0 to w1 (half widths).
	func limb(pts: PackedVector2Array, w0: float, w1: float, tint: Color) -> void:
		var half := PackedFloat32Array()
		for i in pts.size():
			half.append(maxf(lerpf(w0, w1, float(i) / (pts.size() - 1)), 1.1))
		shape([band(pts, half)], tint)

	## A thin line without an outline.
	func thread(pts: PackedVector2Array, tint: Color, w := 0.0) -> void:
		if w <= 0.0:
			w = float(stroke)
		for i in pts.size() - 1:
			var n := int(ceilf(pts[i].distance_to(pts[i + 1]))) + 1
			for k in n + 1:
				var p := pts[i].lerp(pts[i + 1], float(k) / n)
				for a in int(w):
					for b in int(w):
						pixel(p + Vector2(a, b), tint)

	func eye(p: Vector2, r: float) -> void:
		if r < 1.6:
			dot(p, 1.3, Color.WHITE)
			pixel(p, Color("#120c18"))
			return
		ball(p, r, r, Color("#f4f6fa"))
		dot(p + Vector2(r * 0.25, 0), r * 0.5, Color("#120c18"))
		pixel(p + Vector2(0, -r * 0.3), Color.WHITE)


	# --- Insides, for the cutaway ---------------------------------------------

	## A blue nucleus with a dark core.
	func nucleus(p: Vector2, r: float) -> void:
		ball(p, r * 1.15, r, NERVE)
		ball(p + Vector2(-r * 0.15, -r * 0.1), r * 0.32, r * 0.32, Color("#4a4478"))

	func muscle(p: Vector2, rx: float, ry: float) -> void:
		ball(p, rx, ry, FLESH)
		for k in [-0.5, -0.17, 0.17, 0.5]:
			var y: float = ry * sqrt(1.0 - k * k) * 0.75
			thread(PackedVector2Array([p + Vector2(k * rx, -y), p + Vector2(k * rx, y)]), FLESH.darkened(0.4))


	# --- Bodies ---------------------------------------------------------------

	func cell(type: int) -> void:
		var pts := PackedVector2Array()
		var kind := type / 50
		var soft := SoftCell.is_soft(reg, id)
		if soft:
			kind = 0                # Round
		for k in 72:                # Same outline as the species' cell sprite
			var d := Vector2.from_angle(TAU * k / 72.0)
			var r := 0.1
			if soft:
				r = SoftCell.outline(TAU * k / 72.0)
			while not soft and r < 1.7 and CellTypes.field(kind, d * r, type) < 1.0:
				r += 0.02
			pts.append(d * r * l)
		if not soft and (tier("trophic") == 0 or tier("medium") == 0):
			var tail := PackedVector2Array()
			for k in 25:
				var u := k / 24.0
				tail.append(Vector2(-l * (0.7 + 1.1 * u), sin(u * 9.0 + ph) * l * 0.16 * u))
			limb(tail, l * 0.05, l * 0.02, col.lightened(0.2))
			label("TAIL (FLAGELLUM)", tail[16], BONE)
		shape([pts], col)
		label("SOFT SKIN" if soft else "MEMBRANE", Vector2(0, pts[54].y), col.lightened(0.4))
		var flat: float = minf(CellTypes.EXTENT[kind].y / 0.8, 1.0)   # Thin bodies: insides kept nearer the middle
		var spots := [Vector2(-0.38, -0.22 * flat), Vector2(0.1, 0.34 * flat), Vector2(-0.3, 0.26 * flat), Vector2(0.36, 0.2 * flat)]
		if tier("trophic") == 1:
			for s in spots:
				ball(s * l, l * 0.15, l * 0.1, LEAF)
				thread(PackedVector2Array([(s + Vector2(-0.09, 0)) * l, (s + Vector2(0.09, 0)) * l]), LEAF.lightened(0.4))
			label("LIGHT CATCHERS", spots[1] * l, LEAF.lightened(0.3))
		elif gene(Genome.EUKARYOTE) > 0.5:
			for s in spots:
				ball(s * l, l * 0.15, l * 0.08, Color("#f0a058"), s.x * 2.0)
			label("MITOCHONDRIA", spots[1] * l, Color("#f0a058"))
		else:
			for k in 26:
				dot(Vector2.from_angle(k * 2.4) * Vector2(1.0, flat) * l * 0.5 * sqrt(k / 26.0), l * 0.025, col.darkened(0.45))
			label("RIBOSOMES", spots[1] * l, col.lightened(0.4))
		if gene(Genome.EUKARYOTE) > 0.5:
			nucleus(Vector2(l * 0.12, -l * 0.1), l * 0.24)
			label("NUCLEUS", Vector2(l * 0.12, -l * 0.1), NERVE)
		else:
			var dna := PackedVector2Array()
			for k in 40:
				var a := TAU * k / 39.0
				dna.append(Vector2(cos(a) * l * 0.26, (sin(a) * 0.14 + sin(a * 5.0) * 0.06 - 0.08) * l))
			thread(dna, NERVE, stroke + 1.0)
			label("LOOSE DNA", Vector2(l * 0.2, -l * 0.1), NERVE)

	## A bunch of cells stuck together, like a berry.
	func colony() -> void:
		var spots: Array[Vector2] = []
		var n := 13
		for k in n:
			var a := k * 2.39996 + rng.randf() * 0.35
			spots.append(Vector2.from_angle(a) * l * 0.74 * sqrt((k + 0.3) / n))
		spots.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y < b.y)
		for k in n:
			var p := spots[k] * (1.0 + 0.05 * sin(ph + k))
			ball(p, l * 0.29, l * 0.29, col)
			if big:
				nucleus(p, l * 0.1)
			else:
				dot(p + Vector2(0.5, 0.5), l * 0.09, line)
		label("NUCLEUS", spots[n - 2], NERVE)
		label("ONE CELL", spots[1] + Vector2(l * 0.18, 0), col.lightened(0.4))
		label("GLUED TOGETHER", spots[n / 2] + Vector2(l * 0.26, 0), BONE)

	## A soft body without a front or back, creeping on hair-like cilia.
	func blob() -> void:
		var pts := PackedVector2Array()
		var a1 := rng.randf() * TAU
		var a2 := rng.randf() * TAU
		for k in 40:
			var a := TAU * k / 40.0
			var r := 0.8 + 0.13 * sin(3.0 * a + a1 + sin(ph) * 0.5) + 0.07 * sin(5.0 * a + a2 - ph)
			pts.append(Vector2(cos(a) * l, sin(a) * l * 0.62) * r)
		for k in range(0, 40, 2):
			var d := (pts[k] / l).normalized()
			thread(PackedVector2Array([pts[k], pts[k] + d.rotated(0.35 * sin(ph + k)) * l * 0.16]), col.lightened(0.45))
		label("CILIA", pts[34] * 1.1, BONE)
		shape([pts], col)
		for k in 7:
			var q := Vector2.from_angle(k * 2.4 + a1) * sqrt((k + 0.5) / 7.0) * l * 0.58
			q.y *= 0.6
			if big:
				nucleus(q, l * 0.07)
				label("BODY CELLS", q, NERVE)
			else:
				dot(q, l * 0.07, line if k % 2 == 0 else col.lightened(0.5))
		if big:
			ball(Vector2(0, l * 0.1), l * 0.26, l * 0.13, GUT)
			label("FEEDING POCKET", Vector2(0, l * 0.1), GUT.lightened(0.3))
		_skin_dots(l * 0.6, l * 0.35)

	func worm() -> void:
		var n := 33
		var pts := PackedVector2Array()
		var half := PackedFloat32Array()
		var thick := l * (0.34 if big else 0.15)
		var swing := 0.0 if big else l * 0.2
		for i in n:
			var u := float(i) / (n - 1)        # 0 tail, 1 head
			pts.append(Vector2(lerpf(-l, l, u), sin(u * TAU * 1.6 + ph) * swing))
			half.append(maxf(thick * pow(1.0 - pow(absf(2.0 * u - 1.0), 5.0), 0.5) * (0.85 + 0.25 * u), 0.8))
		var top := func(u: float) -> Vector2:
			var i := clampi(int(u * (n - 1)), 1, n - 2)
			return pts[i] + (pts[i + 1] - pts[i - 1]).normalized().orthogonal() * half[i]
		var head := pts[n - 1]
		var hairs := 9 if big else 3
		for k in hairs:                        # Feeling hairs at the front
			var a := lerpf(-1.2, 1.2, float(k) / (hairs - 1))
			var root := head + Vector2((cos(a) - 1.0) * thick, sin(a) * thick) * 0.9
			thread(PackedVector2Array([root, root + Vector2.from_angle(a) * l * (0.2 if big else 0.16)]), BONE)
		shape([band(pts, half)], col)
		var rings := [0, 6, 12][tier("segments")] as int
		for k in rings:
			var i := clampi(int(float(k + 1) / (rings + 1) * (n - 1)), 1, n - 2)
			var nrm := (pts[i + 1] - pts[i - 1]).normalized().orthogonal() * half[i] * 0.85
			thread(PackedVector2Array([pts[i] + nrm, pts[i] - nrm]), col.darkened(0.4), 1.0)
		if rings > 0:
			label("SEGMENTS", top.call(0.72), col.lightened(0.4))
		if big:
			var gut := PackedVector2Array()
			for k in 30:
				gut.append(Vector2(lerpf(-l * 0.8, l * 0.86, k / 29.0), sin(k * 0.9) * thick * 0.08))
			limb(gut, thick * 0.12, thick * 0.17, GUT)
			label("GUT", gut[17], GUT.lightened(0.3))
			for k in 6:
				for side: float in [-1.0, 1.0]:
					muscle(Vector2(l * (-0.72 + 0.17 * k), side * thick * 0.52), l * 0.078, thick * 0.19)
			label("MUSCLES", Vector2(-l * 0.38, -thick * 0.52), FLESH.lightened(0.25))
			nucleus(Vector2(l * 0.62, -thick * 0.42), thick * 0.22)
			label("NERVE KNOT", Vector2(l * 0.62, -thick * 0.42), NERVE)
			for k in 7:                        # Sense cells around the front end
				var a := lerpf(-1.25, 1.25, k / 6.0)
				var q := Vector2(l * 0.86 + cos(a) * l * 0.09, sin(a) * thick * 0.72)
				ball(q, thick * 0.15, thick * 0.15, Color("#f2b03c"))
				dot(q, thick * 0.05, Color("#5a3a1a"))
			label("SENSE CELLS", Vector2(l * 0.9, thick * 0.6), Color("#f2b03c"))
		else:
			eye(pts[n - 3] + Vector2(0, -thick * 0.35), l * 0.05)
		if tier("spikes") > 0:
			for k in 5:
				var q: Vector2 = top.call(0.2 + 0.13 * k)
				_spike(q, Vector2(-0.2, -1), l * 0.14, BONE)
			label("SPIKES", top.call(0.33) + Vector2(0, -l * 0.08), BONE)
		_table(func(anchor: String, k: int, cnt: int) -> Array:
				match anchor:
					"head_top", "head_back": return [top.call(0.9), Vector2(0.3, -1)]
					"head_front", "jaw", "front": return [head + Vector2(0, thick * 0.3 * (k - (cnt - 1) * 0.5)), Vector2(1, 0.15)]
					"eye": return [pts[n - 3], Vector2(1, 0)]
					"tail_end": return [pts[0], Vector2(-1, 0)]
					"back": return [top.call(lerpf(0.25, 0.75, (k + 0.5) / cnt)), Vector2(0, -1)]
				var i := clampi(int((k + 0.5) / cnt * n), 1, n - 2)
				return [pts[i] + Vector2(0, half[i] * (0.0 if not big else (0.8 if k % 2 == 0 else -0.8))), Vector2(0, 1)], l * 0.7)

	func jelly() -> void:
		var squeeze := 0.0 if big else 0.13 * sin(ph)
		var rx := l * (0.8 - squeeze)
		var ry := l * (0.75 + squeeze)
		var arms := 7
		for k in arms:                         # Trailing tentacles
			var u := (k + 0.5) / arms * 2.0 - 1.0
			var pts := PackedVector2Array()
			var ln := l * (1.0 + 0.25 * sin(k * 2.3))
			for i in 11:
				var v := i / 10.0
				pts.append(Vector2(u * rx * 0.8 + sin(v * 5.0 + ph + k) * l * 0.1 * v, v * ln))
			limb(pts, l * 0.045, l * 0.02, col.lightened(0.25))
		label("STINGING TENTACLES", Vector2(rx * 0.55, l * 0.6), col.lightened(0.4))
		var bell := PackedVector2Array()
		for k in 25:
			var a := PI + PI * k / 24.0
			bell.append(Vector2(cos(a) * rx, sin(a) * ry))
		for k in 13:                           # Scalloped rim
			var u := 1.0 - k / 6.0
			bell.append(Vector2(u * rx * 0.95, l * (0.1 + 0.05 * (k % 2))))
		shape([bell], col)
		for k in 4:
			var u := (k - 1.5) * 0.42
			ball(Vector2(u * rx, -ry * 0.42), l * 0.11, l * 0.09, col.lightened(0.45))
		if big:
			ball(Vector2(0, -l * 0.08), l * 0.17, l * 0.14, GUT)
			label("STOMACH", Vector2(0, -l * 0.08), GUT.lightened(0.3))
			label("EGG POUCHES", Vector2(-0.63 * rx, -ry * 0.42), col.lightened(0.5))
			for k in 6:
				var u := (k - 2.5) * 0.3
				muscle(Vector2(u * rx, l * 0.03), l * 0.1, l * 0.05)
			label("BELL MUSCLES", Vector2(-rx * 0.45, l * 0.03), FLESH.lightened(0.25))
			thread(PackedVector2Array([Vector2(-rx * 0.85, -l * 0.07), Vector2(rx * 0.85, -l * 0.07)]), NERVE)
			label("NERVE RING", Vector2(rx * 0.7, -l * 0.07), NERVE)

	## A star-shaped crawler.
	func star() -> void:
		var arms := 5 + rng.randi() % 3
		var pts := PackedVector2Array()
		var squash := 1.0 if big else 0.72
		var tip := func(k: int, r: float) -> Vector2:
			var a := TAU * k / arms - PI * 0.5 + 0.09 * sin(ph + k * 2.0)
			return Vector2(cos(a), sin(a) * squash) * r * l
		for k in arms * 8:
			var a := TAU * k / (arms * 8.0) - PI * 0.5
			var u := float(k % 8) / 8.0
			var arm_a := TAU * roundf(k / 8.0) / arms
			var bend := 0.09 * sin(ph + roundf(k / 8.0) * 2.0)
			var r := 0.36 + 0.6 * pow(absf(2.0 * u - 1.0), 2.2)
			var aa := lerpf(a, arm_a - PI * 0.5, 0.45) + bend
			pts.append(Vector2(cos(aa), sin(aa) * squash) * r * l)
		shape([pts], col)
		for k in arms:
			for i in 3:
				var q: Vector2 = tip.call(k, 0.36 + 0.17 * i)
				if big:
					muscle(q, l * 0.055, l * 0.045)
				else:
					dot(q, l * 0.04, col.lightened(0.5))
		ball(Vector2.ZERO, l * 0.17, l * 0.17 * squash, col.darkened(0.25))
		if big:
			thread(oval(Vector2.ZERO, l * 0.25, l * 0.25), NERVE)
			ball(Vector2.ZERO, l * 0.12, l * 0.12, GUT)
			label("MUSCLES", tip.call(1, 0.53), FLESH.lightened(0.25))
			label("NERVE RING", Vector2(l * 0.25, 0), NERVE)
			label("STOMACH", Vector2(-l * 0.04, l * 0.02), GUT.lightened(0.3))
			label("ARM", tip.call(arms - 1, 0.85), col.lightened(0.4))
		_skin_dots(l * 0.35, l * 0.3)

	## Swimmers and walkers: two-sided bodies with a head, limbs and features.
	func beast() -> void:
		var land := tier("medium") >= 2
		var seg := gene(Genome.SEGMENTS)
		var h := l * (0.42 - 0.14 * seg) * (1.15 if big else 1.0)
		var n := 25
		var pts := PackedVector2Array()
		var half := PackedFloat32Array()
		var sway := 0.0 if big or land else l * 0.09
		var bob := absf(sin(ph)) * l * 0.03 if land and not big else 0.0
		for i in n:
			var u := float(i) / (n - 1)
			pts.append(Vector2(lerpf(-l * 0.85, l * 0.6, u), sin(u * 4.0 + ph) * sway * (1.0 - u * 0.7) - bob))
			half.append(maxf(h * pow(sin(PI * clampf(0.02 + 0.89 * pow(u, 0.8), 0.0, 1.0)), 0.75), 1.0))
		var at := func(u: float, side: float) -> Vector2:     # Point on the back (-1) or belly (1)
			var f := clampf(u, 0.0, 1.0) * (n - 1)
			var i := mini(int(f), n - 2)
			return pts[i].lerp(pts[i + 1], f - i) + Vector2(0, side * lerpf(half[i], half[i + 1], f - i))
		var legs: int = [0, 2, 2][tier("limbs")]
		if tier("segments") == 2 and tier("limbs") > 0:
			legs = 5
		var leg_len := l * (0.35 + 0.35 * gene(Genome.LIMBS))
		var far := col.darkened(0.35)
		if land:
			_legs(at, legs, leg_len, h, far, PI)
		elif legs > 0:
			_fins(at, legs, leg_len, far, 0.6)
		var tail_tip := _tail(pts[0], h, land)
		# Head: on a neck if the lineage has grown one.
		var head := pts[n - 1] + Vector2(l * 0.1, -h * 0.12)
		var polys: Array = [band(pts, half)]
		if tier("neck") > 0:
			var nk := l * (0.35 + 0.5 * gene(Genome.NECK))
			head += Vector2(nk * 0.45, -nk)
			var from: Vector2 = pts[n - 5]
			polys.append(band(PackedVector2Array([from, from.lerp(head, 0.55) + Vector2(l * 0.05, 0), head]),
					PackedFloat32Array([h * 0.6, h * 0.38, h * 0.33])))
			label("LONG NECK", from.lerp(head, 0.6), col.lightened(0.4))
		var hr := h * 0.66
		polys.append(oval(head, hr * 1.25, hr))
		if tier("wings") > 0:
			_wing(at.call(0.62, -0.6), h, land, far, 0.75)
		shape(polys, col)
		_coat(at, h)
		var plates: int = [0, 4, 8][tier("segments")]
		for k in plates:
			var u := lerpf(0.1, 0.82, (k + 0.5) / plates)
			thread(PackedVector2Array([at.call(u, -0.88), at.call(u, 0.88)]), col.darkened(0.4), 1.0)
		if big:
			_beast_insides(at, head, h, hr)
		if tier("shell") > 0:
			var dome := PackedVector2Array()
			var sk := 0.55 + 0.6 * gene(Genome.SHELL)
			for k in 17:
				var a := PI + PI * k / 16.0
				dome.append(Vector2(-l * 0.14 + cos(a) * l * 0.56, -h * 0.25 + sin(a) * h * (0.7 + sk)))
			shape([dome], col.darkened(0.3).lerp(Color("#8a6a48"), 0.4))
			for k in 3:
				var x := -l * 0.14 + (k - 1) * l * 0.28
				thread(PackedVector2Array([Vector2(x, -h * 0.3), Vector2(x * 0.9, -h * (0.8 + sk * 0.6))]), line)
			label("SHELL", Vector2(-l * 0.3, -h * (0.6 + sk * 0.5)), Color("#c9a070"))
		if tier("spikes") > 0:
			var cnt := 4 if tier("spikes") == 1 else 7
			for k in cnt:
				var u := lerpf(0.12, 0.85, (k + 0.5) / cnt)
				var q: Vector2 = at.call(u, -0.95)
				if tier("shell") > 0:
					var du := (q.x + l * 0.14) / (l * 0.56)
					if absf(du) < 1.0:
						q.y = minf(q.y, -h * 0.25 - h * (1.25 + 0.6 * gene(Genome.SHELL)) * sqrt(1.0 - du * du) + 1.0)
				_spike(q, Vector2(-0.25, -1), l * (0.14 + 0.22 * gene(Genome.SPIKES)), BONE)
				if k == 1:
					label("SPIKES", q + Vector2(0, -l * 0.1), BONE)
		if land:
			_legs(at, legs, leg_len, h, col, 0.0)
		elif legs > 0:
			_fins(at, legs, leg_len, col.lightened(0.12), 0.0)
		if tier("wings") > 0:
			_wing(at.call(0.55, -0.6), h, land, col.lightened(0.25), 1.0)
		if tier("horns") > 0:
			var hl := l * (0.2 + 0.3 * gene(Genome.HORNS))
			var b := head + Vector2(-hr * 0.1, -hr * 0.8)
			limb(PackedVector2Array([b, b + Vector2(hl * 0.1, -hl * 0.6), b + Vector2(hl * 0.6, -hl)]), l * 0.05, 0.8, BONE)
			if tier("horns") == 2:
				limb(PackedVector2Array([b + Vector2(hl * 0.08, -hl * 0.5), b + Vector2(-hl * 0.35, -hl * 0.9)]), l * 0.035, 0.8, BONE)
			label("HORNS", b + Vector2(hl * 0.1, -hl * 0.6), BONE)
		# Mouth and fangs
		var jaw := head + Vector2(hr * 0.55, hr * 0.4)
		thread(PackedVector2Array([jaw + Vector2(hr * 0.5, -hr * 0.12), jaw + Vector2(-hr * 0.2, 0)]), line)
		if tier("fangs") > 0:
			for k in tier("fangs"):
				_spike(jaw + Vector2(hr * (0.25 - 0.4 * k), 0), Vector2(0.05, 1), l * (0.08 + 0.14 * gene(Genome.FANGS)), Color.WHITE)
			label("FANGS", jaw + Vector2(hr * 0.2, l * 0.05), Color.WHITE)
		_table(func(anchor: String, k: int, cnt: int) -> Array:
				var spread := float(k) - (cnt - 1) * 0.5
				match anchor:
					"head_top": return [head + Vector2(-hr * 0.15 + spread * hr * 0.4, -hr * 0.85), Vector2(0.25 + spread * 0.3, -1)]
					"head_front": return [head + Vector2(hr * 1.1, hr * 0.05), Vector2(1, 0.1)]
					"jaw": return [jaw + Vector2(spread * hr * 0.35, hr * 0.15), Vector2(0.3, 1)]
					"head_back": return [head + Vector2(-hr * 1.05, hr * 0.1), Vector2(-1, 0)]
					"eye": return [head + Vector2(hr * 0.35, -hr * 0.2), Vector2(1, 0)]
					"front": return [at.call(0.72, 0.9) + Vector2(spread * l * 0.08, leg_len * 0.75 if land and legs > 0 else 0.0), Vector2(0.4, 1)]
					"tail_end": return [tail_tip, Vector2(-1, 0)]
					"back": return [at.call(lerpf(0.2, 0.8, (k + 0.5) / cnt), -0.95), Vector2(-0.1, -1)]
					"belly": return [at.call(lerpf(0.2, 0.8, (k + 0.5) / cnt), 0.7), Vector2(0, 1)]
					"flank": return [at.call(lerpf(0.3, 0.65, (k + 0.5) / cnt), 0.25), Vector2(-0.3, 1)]
				var a := k * 2.4
				return [at.call(0.5 + 0.38 * sqrt((k + 0.5) / cnt) * cos(a), 0.75 * sin(a)), Vector2(0, -1)], l * 0.8)
		if tier("compound_eyes") == 0:
			eye(head + Vector2(hr * 0.35, -hr * 0.22), maxf(hr * 0.24, 1.3))
			label("EYE", head + Vector2(hr * 0.35, -hr * 0.22), Color.WHITE)

	func _beast_insides(at: Callable, head: Vector2, h: float, hr: float) -> void:
		var cord := PackedVector2Array()
		for k in 12:
			cord.append(at.call(k / 11.0 * 0.95, -0.72))
		cord.append(head)
		thread(cord, NERVE, stroke + 1.0)
		var gut := PackedVector2Array()
		for k in 36:
			var u := k / 35.0
			gut.append(at.call(lerpf(0.12, 0.9, u), 0.0) + Vector2(0, sin(u * 26.0) * h * 0.17 * (1.0 - u) + h * 0.08))
		limb(gut, h * 0.07, h * 0.11, GUT)
		label("GUT", gut[12], GUT.lightened(0.3))
		for k in 5:
			var u := 0.2 + 0.105 * k
			muscle(at.call(u, -0.5), l * 0.07, h * 0.13)
			muscle(at.call(u, 0.68), l * 0.07, h * 0.12)
		label("MUSCLES", at.call(0.305, -0.5), FLESH.lightened(0.25))
		var hp: Vector2 = at.call(0.78, 0.45)
		ball(hp, h * 0.17, h * 0.2, Color("#c8324a"), 0.4)
		label("HEART", hp, Color("#ff6a80"))
		ball(head + Vector2(-hr * 0.35, -hr * 0.3), hr * 0.42, hr * 0.32, NERVE)
		label("BRAIN", head + Vector2(-hr * 0.35, -hr * 0.3), NERVE)

	func _legs(at: Callable, n: int, ln: float, h: float, tint: Color, shift: float) -> void:
		for k in n:
			var u := lerpf(0.24, 0.76, float(k) / maxi(n - 1, 1))
			var hip: Vector2 = at.call(u, 0.45)
			var step := 0.0 if big else sin(ph + shift + k * PI * 0.9)
			var lift := 0.0 if big else maxf(cos(ph + shift + k * PI * 0.9), 0.0) * ln * 0.18
			var foot := Vector2(hip.x + (step * 0.32 + (0.12 if shift > 0.0 else -0.05)) * ln, h * 0.75 + ln * 0.75 - lift)
			var knee := hip.lerp(foot, 0.5) + Vector2(ln * 0.13, 0)
			limb(PackedVector2Array([hip, knee, foot, foot + Vector2(l * 0.07, 0)]), l * (0.09 if n < 4 else 0.05), l * 0.04, tint)
			if k == 0 and shift == 0.0:
				label("LEGS", knee, col.lightened(0.4))

	func _fins(at: Callable, n: int, ln: float, tint: Color, shift: float) -> void:
		for k in n:
			var u := lerpf(0.3, 0.72, float(k) / maxi(n - 1, 1))
			var a: Vector2 = at.call(u + 0.06, 0.45)
			var b: Vector2 = at.call(u - 0.07, 0.45)
			var flap := 0.3 * sin(ph + shift + k)
			shape([PackedVector2Array([a, b, b + Vector2(-0.75, 0.9 + flap) * ln * 0.75, a + Vector2(-0.25, 1.0 + flap) * ln * 0.5])], tint)
			if k == n - 1 and shift == 0.0:
				label("FINS", b.lerp(a, 0.5) + Vector2(-0.3, 0.5) * ln * 0.6, col.lightened(0.4))

	func _tail(root: Vector2, h: float, land: bool) -> Vector2:
		var tt := tier("tail")
		var word := String(words.get("tail", ""))
		var wag := 0.0 if big else sin(ph + 0.6) * (0.12 if land else 0.3)
		var ln := l * (0.35 if tt == 0 else 0.35 + 0.55 * gene(Genome.TAIL))
		if land and tt == 0:
			return root + Vector2(l * 0.04, 0)
		var tip := root + Vector2(-ln, wag * ln)
		var tint := col.darkened(0.12)
		if tt == 0 or word.contains("fan") or word.contains("fin") or word.contains("paddle"):
			shape([PackedVector2Array([root + Vector2(l * 0.08, -h * 0.15), tip + Vector2(0, -h * 0.85), tip + Vector2(ln * 0.3, 0),
					tip + Vector2(0, h * 0.85), root + Vector2(l * 0.08, h * 0.15)])], tint)
		else:
			var pts := PackedVector2Array()
			var whip := word.contains("whip")
			for k in 13:
				var u := k / 12.0
				pts.append(root + Vector2(l * 0.12 - (ln + l * 0.12) * u, wag * ln * u + (sin(u * 5.0 + ph) * h * 0.25 * u if whip else (h * 0.35 * u if land else 0.0))))
			limb(pts, h * 0.25, 0.8 if not word.contains("club") else h * 0.12, tint)
			if word.contains("club"):
				ball(pts[12], h * 0.3, h * 0.26, BONE)
		if tt > 0:
			label("TAIL", root.lerp(tip, 0.6), col.lightened(0.4))
		return tip

	func _wing(root: Vector2, h: float, land: bool, tint: Color, k: float) -> void:
		var ln := l * (0.35 + 0.65 * gene(Genome.WINGS)) * k * (1.0 if tier("wings") == 2 else 0.65)
		var beat := 0.0 if big else sin(ph) * 0.35
		var tip := root + Vector2(-0.45, -1.0 + beat).normalized() * ln
		var pts := PackedVector2Array([root + Vector2(l * 0.1, 0), tip])
		for i in 3:
			var u := (i + 1) / 3.0
			pts.append(tip.lerp(root + Vector2(-l * 0.4, h * 0.1), u - 0.17) + Vector2(l * 0.06, 0))
			pts.append(tip.lerp(root + Vector2(-l * 0.4, h * 0.1), u))
		shape([pts], tint)
		for i in 2:
			thread(PackedVector2Array([root, tip.lerp(root + Vector2(-l * 0.4, 0), 0.33 * (i + 1))]), tint.darkened(0.4), 1.0)
		label("WINGS" if land else "WING FINS", root.lerp(tip, 0.6), tint.lightened(0.3))

	func _coat(at: Callable, h: float) -> void:
		var coat := tier("coat")
		if coat == 0:
			return
		var word := String(words.get("covering", ""))
		var fur := coat == 2
		var n := 22 if big else 12
		if fur:
			for k in n:
				var u := lerpf(0.06, 0.9, (k + 0.5) / n)
				var q: Vector2 = at.call(u, -0.92)
				thread(PackedVector2Array([q, q + Vector2(-l * 0.05, -l * 0.07)]), col.darkened(0.25 if k % 2 == 0 else 0.0))
		for k in n * 2:
			var u := lerpf(0.1, 0.86, float(k % n) / n)
			var q: Vector2 = at.call(u, -0.62 if k < n else -0.3)
			var tint := col.lightened(0.35) if k % 2 == 0 else col.darkened(0.25)
			thread(PackedVector2Array([q, q + (Vector2(-0.05, 0.03) if fur or word.contains("feather") else Vector2(0.0, 0.035)) * l]), tint, 1.0)
		label("FUR" if fur else ("FEATHERS" if word.contains("feather") or word.contains("downy") else "SCALES"),
				at.call(0.45, -0.9), col.lightened(0.45))

	func _spike(p: Vector2, d: Vector2, ln: float, tint: Color) -> void:
		d = d.normalized()
		var w := maxf(ln * 0.28, 1.2)
		shape([PackedVector2Array([p - d.orthogonal() * w - d, p + d * maxf(ln, 3.0), p + d.orthogonal() * w - d])], tint, ln > 5.0)

	## Dotted skins (camouflage, glow, algae, thick hide) for bodies without surface anchors.
	func _skin_dots(rx: float, ry: float) -> void:
		_table(func(_anchor: String, k: int, cnt: int) -> Array:
				var r := sqrt((k + 0.5) / cnt)
				return [Vector2(cos(k * 2.4) * rx, sin(k * 2.4) * ry) * r, Vector2(0, -1)], l * 0.6, true)

	## The table-driven features (BodyFeatures.LIST). place(anchor, k, n) gives
	## [position, outward direction] of copy k of n.
	func _table(place: Callable, size: float, dots_only := false) -> void:
		for f in BodyFeatures.COUNT:
			var tt := tier(BodyFeatures.slot(f))
			if tt == 0:
				continue
			var row: Array = BodyFeatures.LIST[f]
			var form := String(row[BodyFeatures.SHAPE])
			var anchor := String(row[BodyFeatures.ANCHOR])
			if form == "none" or (form == "ring" and anchor == "body") or (dots_only and form != "dots"):
				continue
			var sz := size * (0.12 + 0.2 * gene(Genome.FEATURE_FIRST + f)) * float(row[BodyFeatures.SIZE_K])
			var tint := _tint(String(row[BodyFeatures.COLOUR]))
			var n := 1
			match form:
				"spike": n = (5 if anchor == "back" else 2) if tt == 1 else (8 if anchor == "back" else 3)
				"dots": n = 7 if tt == 1 else 14
				"whisker": n = 2 if tt == 1 else 4
				"blob": n = 2 if anchor == "head_top" or anchor == "belly" else 1
			for k in n:
				var spot: Array = place.call(anchor, k, n)
				_feature(form, anchor, spot[0], (spot[1] as Vector2).normalized(), sz, tint, k, tt)
				if k == n / 2:
					label(String(row[BodyFeatures.NAME]).to_upper(), spot[0] + (spot[1] as Vector2).normalized() * sz * 0.4,
							tint if tint.get_luminance() > 0.35 else tint.lightened(0.5))

	func _tint(colour: String) -> Color:
		match colour:
			"bone": return BONE
			"dark": return col.darkened(0.4)
			"light": return col.lightened(0.35)
			"red": return Color("#d94636")
			"orange": return Color("#f08c30")
			"green": return Color("#6fd050")
			"cyan": return Color("#6ae6f2")
			"yellow": return Color("#f2d840")
			"pink": return Color("#f0a0b0")
		return Color.WHITE

	func _feature(form: String, anchor: String, p: Vector2, d: Vector2, sz: float, tint: Color, k: int, tt: int) -> void:
		var side := d.orthogonal()
		match form:
			"spike":
				_spike(p, d, sz * 1.1, tint)
			"blob":
				if anchor == "back":
					ball(p + d * sz * 0.2, sz * 1.1, sz * 0.8, tint)
				else:
					ball(p + d * sz * 0.3, sz * 0.6, sz * (0.9 if anchor == "head_top" else 0.55), tint)
			"fin":
				var w := l * 0.42 if anchor == "back" else sz * 0.6
				shape([PackedVector2Array([p + Vector2(w, sz * 0.3), p + Vector2(w * 0.3, 0) + d * sz * 1.5,
						p + Vector2(-w * 0.5, 0) + d * sz * 1.2, p + Vector2(-w, sz * 0.3)])], tint)
			"whisker":
				var pts := PackedVector2Array()
				for i in 9:
					var u := i / 8.0
					pts.append(p + d.rotated((k - 1.5) * 0.25) * sz * 2.0 * u + side * sin(u * 4.0 + ph + k) * sz * 0.25 * u)
				if big or anchor == "jaw":
					limb(pts, sz * 0.14, 0.8, tint.lightened(0.15))
				else:
					thread(pts, tint)
			"dots":
				dot(p, maxf(sz * (0.15 if big else 0.32), 1.0), tint)
			"ring":
				for i in tt + 1:
					var arc := PackedVector2Array()
					for a in 7:
						arc.append(p + Vector2.from_angle(-0.7 + a * 0.233) * sz * (0.6 + 0.5 * i + 0.15 * sin(ph)))
					thread(arc, tint, 1.0)
			"comb":
				for i in 6:
					var q := p + Vector2(-sz * 0.22 * i, -sz * 0.05 * i)
					thread(PackedVector2Array([q, q + Vector2(0, sz * 0.7)]), tint)
			"zig":
				var pts := PackedVector2Array()
				for i in 6:
					pts.append(p + Vector2((i - 2.5) * sz * 0.4, sz * (0.25 if i % 2 == 0 else -0.25)))
				thread(pts, tint)
			"curl":
				var pts := PackedVector2Array()
				for i in 14:
					var u := i / 13.0
					pts.append(p + Vector2(-sz * 0.6, 0) + Vector2.from_angle(u * 5.0) * sz * (0.8 - 0.55 * u))
				limb(pts, sz * 0.2, sz * 0.12, tint)
			"trunk":
				var pts := PackedVector2Array()
				for i in 9:
					var u := i / 8.0
					pts.append(p + Vector2(sz * 0.8 * u + sin(ph) * sz * 0.15 * u, sz * 1.9 * u * u))
				limb(pts, sz * 0.32, sz * 0.16, tint.lightened(0.2))
			"pincer":
				var grip := 0.2 if big else 0.2 + 0.15 * sin(ph)
				for s: float in [-1.0, 1.0]:
					limb(PackedVector2Array([p, p + Vector2(sz * 0.6, s * sz * (0.3 + grip)), p + Vector2(sz * 1.3, s * sz * grip * 0.5)]),
							sz * 0.2, sz * 0.08, tint)
			"slits":
				for i in 3:
					var q := p + Vector2(-sz * 0.3 * i, 0)
					thread(PackedVector2Array([q + Vector2(0, -sz * 0.6), q + Vector2(-sz * 0.2, sz * 0.6)]), tint)

	## Fronds in the sea, leafy plants on land. The origin is the foot.
	func plant() -> void:
		var land := tier("medium") >= 2
		var stems := 1 if big else (2 + rng.randi() % 2)
		var green := col.lerp(LEAF, 0.35)
		for s in stems:
			var x := (s - (stems - 1) * 0.5) * l * 0.42
			var tall := l * (1.9 - 0.45 * (s % 2))
			var pts := PackedVector2Array()
			for i in 13:
				var u := i / 12.0
				var sway := (0.05 if land else 0.13) * l * sin(ph + u * 2.5 + s) * u
				pts.append(Vector2(x + sway + sin(u * 3.0 + s) * l * 0.06, -tall * u))
			if land or big:
				for k in 3:
					thread(PackedVector2Array([Vector2(x, 0), Vector2(x + (k - 1) * l * 0.2, l * 0.18)]), green.darkened(0.45))
			var pairs := 3 + 2 * tier("segments")
			for k in pairs:
				var u := lerpf(0.22, 0.88, (k + 0.5) / pairs)
				var root := pts[int(u * 12.0)]
				var ln := l * (0.62 - 0.38 * u) * (1.2 if big else 1.0)
				for side: float in [-1.0, 1.0]:
					var a := side * (0.95 + 0.12 * sin(ph + k)) - PI * 0.5
					var c := root + Vector2.from_angle(a) * ln * 0.55
					ball(c, ln * 0.58, ln * (0.2 if land else 0.15), green, a)
					if big:
						thread(PackedVector2Array([root, root + Vector2.from_angle(a) * ln]), green.lightened(0.5))
						for i in 3:
							ball(c + Vector2.from_angle(a) * ln * 0.24 * (i - 1) + Vector2(0, ln * 0.05), ln * 0.05, ln * 0.04, LEAF.darkened(0.2))
				if big and k == pairs / 2:
					label("LEAVES" if land else "FRONDS", root + Vector2(-ln * 0.8, -ln * 0.4), green.lightened(0.3))
					label("CHLOROPLASTS", root + Vector2(ln * 0.45, -ln * 0.28), LEAF.lightened(0.3))
			limb(pts, l * 0.07, l * 0.03, green.darkened(0.2))
			label("STEM", pts[2], green.lightened(0.2))
			label("ROOTS" if land else "HOLDFAST", Vector2(l * 0.1, l * 0.09), BONE)
			if tier("symmetry") == 1:            # A flower-like rosette on top
				for k in 6:
					ball(pts[12] + Vector2.from_angle(k * TAU / 6.0) * l * 0.16, l * 0.13, l * 0.1, col.lightened(0.3))
				ball(pts[12], l * 0.1, l * 0.1, Color("#f2d840"))
				label("ROSETTE", pts[12], Color("#f2d840"))

	## Vent tube worms: a stand of tubes with feathery red plumes. The origin is the foot.
	func tubes() -> void:
		var n := 3 if big else 4
		for k in n:
			var x := (k - (n - 1) * 0.5) * l * (0.62 if big else 0.42)
			var tall := l * (1.05 + 0.45 * absf(sin(k * 1.9 + 0.8)))
			var lean := x * 0.25
			var top := Vector2(x + lean, -tall)
			var out := 1.0 if big else 0.85 + 0.15 * sin(ph + k * 1.7)
			for i in 7:
				var a := -PI * 0.5 + (i - 3) * 0.3 + 0.06 * sin(ph + i)
				limb(PackedVector2Array([top, top + Vector2.from_angle(a) * l * 0.42 * out]), l * 0.05, l * 0.03, Color("#d8402e"))
			label("PLUME (GILLS)", top + Vector2(0, -l * 0.25), Color("#ff7a66"))
			var pts := PackedVector2Array([Vector2(x, 0), Vector2(x + lean * 0.4, -tall * 0.5), top])
			limb(pts, l * (0.17 if big else 0.11), l * (0.15 if big else 0.1), col.lightened(0.3))
			for i in 4:
				var q := Vector2(x, 0).lerp(top, 0.15 + 0.2 * i)
				thread(PackedVector2Array([q + Vector2(-l * 0.08, 0), q + Vector2(l * 0.08, 0)]), col.darkened(0.2), 1.0)
			if big:
				for i in 7:
					var q := Vector2(x, 0).lerp(top, 0.12 + 0.12 * i) + Vector2(l * 0.05 * (1 if i % 2 == 0 else -1), 0)
					ball(q, l * 0.035, l * 0.035, Color("#f2d840"))
					if i == 2:
						label("CHEMICAL-EATING MICROBES", q, Color("#f2d840"))
				label("TUBE", Vector2(x, 0).lerp(top, 0.8), col.lightened(0.45))
