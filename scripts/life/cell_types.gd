extends RefCounted
## 500 different single-cell pictures, made in code (no image files).
##
## A cell type is a number 0..499 = shape (10) x appendage (5) x interior (10):
##   type = shape * 50 + appendage * 10 + interior
## Every type is drawn as a small pixel-art sprite, modelled on real microbes seen
## through a microscope: a see-through body tinted in the species' own colour, a
## thin membrane, grainy cytoplasm and the organelles that kind of cell has.
## Simple cells (bacteria) have loose DNA and no nucleus; complex ones (protists and
## algae) have a nucleus, mitochondria and vacuoles. type_for() picks a species' type
## from its genome, trait sheet and lineage, so daughters look like their mothers
## until one of those changes.
##
## All cells point right: flagella trail to the left, and cells divide across the x axis.

const Genome = preload("res://scripts/life/genome.gd")

const COUNT := 500
const SHAPES := 10
const APPENDAGES := 5
const INTERIORS := 10

const SHAPE_NAMES := ["round", "oval", "rod", "curved rod", "wavy rod", "egg-shaped", "teardrop",
		"spindle", "slipper", "amoeba"]
const APPENDAGE_NAMES := ["bare", "flagellum", "cilia", "pseudopods", "twin flagella"]
const TWIN_FLAGELLA := 4    ## Index in APPENDAGE_NAMES
const INTERIOR_NAMES := ["central nucleus", "off-centre nucleus", "loose DNA", "large and small nucleus",
		"storage globules", "folded membranes", "contractile vacuole", "chloroplasts", "granules", "food vacuoles"]

## Interiors a species may get, by trophic mode (chemosynthetic, photosynthetic, heterotrophic).
const SIMPLE_INTERIORS := [[2, 4, 8], [5, 5, 5], [2, 8, 4]]
const COMPLEX_INTERIORS := [[0, 1, 3], [7, 7, 7], [6, 9, 3]]
## Shapes with a flagellum or none; cilia and pseudopods have shapes of their own.
const SIMPLE_SHAPES := [2, 0, 3, 1, 4]
const COMPLEX_SHAPES := [5, 7, 6]
const CILIA_SHAPES := [8, 5]
const AMOEBA := 9
## Appendage of complex cells by medium tier (open water, shallow water, land, highland).
const APPENDAGE_BY_MEDIUM := [1, 2, 3, 0]

## Half length and half height of each shape's body, in body radii.
const EXTENT := [Vector2(0.88, 0.88), Vector2(1.15, 0.78), Vector2(1.25, 0.52), Vector2(1.2, 0.5),
		Vector2(1.35, 0.46), Vector2(1.12, 0.84), Vector2(1.2, 0.76), Vector2(1.4, 0.62),
		Vector2(1.35, 0.64), Vector2(0.95, 0.9)]

const LOBE := 0.78          ## Size of each daughter relative to the mother
const DIVIDE_STEPS := 6     ## Pictures of a cell pulling itself in two
const SS := 2               ## Each pixel averages SS x SS samples

static var _cache := {}


static func type_name(type: int) -> String:
	return "%s %s cell, %s" % [APPENDAGE_NAMES[(type / 10) % APPENDAGES], SHAPE_NAMES[type / 50], INTERIOR_NAMES[type % 10]]


## The cell type (0..499) of a species, from its cell complexity, trophic mode and
## medium, and its lineage root.
static func type_for(reg, id: int) -> int:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var root := id
	while reg.parent[root] >= 0:
		root = reg.parent[root]
	var h := absi(hash([root, "cell"]))
	if sh.is_empty():
		return SIMPLE_SHAPES[h % SIMPLE_SHAPES.size()] * 50 + 2
	var t: Dictionary = sh["tiers"]
	var trophic := clampi(int(t["trophic"]), 0, 2)
	var medium := clampi(int(t["medium"]), 0, 3)
	var gi: int = id * Genome.SIZE + Genome.EUKARYOTE
	var is_complex: bool = gi < reg.founder_genome.size() and reg.founder_genome[gi] > 0.5
	var pick := (h / 10) % 3
	var app: int
	var shape: int
	if not is_complex:
		# Bacteria swim with flagella or have none; they never have cilia or pseudopods.
		app = 4 if trophic == 0 else (1 if medium < 2 else 0)
		shape = SIMPLE_SHAPES[(h + trophic * 2 + medium) % SIMPLE_SHAPES.size()]
		return shape * 50 + app * 10 + int(SIMPLE_INTERIORS[trophic][pick])
	app = APPENDAGE_BY_MEDIUM[medium]
	if trophic == 1 and app >= 2:
		app = 4 if medium == 1 else 0       # Algae have a wall: no cilia or pseudopods
	match app:
		2: shape = CILIA_SHAPES[h % CILIA_SHAPES.size()]
		3: shape = AMOEBA
		_: shape = COMPLEX_SHAPES[(h + trophic) % COMPLEX_SHAPES.size()]
	return shape * 50 + app * 10 + int(COMPLEX_INTERIORS[trophic][pick])


## Body radius in pixels of a sprite of radius r; the rest is room for appendages.
static func body_radius(type: int, r: float) -> float:
	return maxf(r * (0.76 if (type / 10) % APPENDAGES == 0 else 0.66), 1.0)


## How far each daughter's centre is from the middle at a step of the division.
static func lobe_offset(type: int, r: float, step: int) -> float:
	var t := smoothstep(0.0, 1.0, float(step) / DIVIDE_STEPS)
	return t * LOBE * EXTENT[type / 50].x * body_radius(type, r)


static func is_cached(type: int, r: int, col: Color, step := 0) -> bool:
	return _cache.has("%d|%d|%s|%d" % [type, r, col.to_html(), step])


## The sprite as a texture. Step 0 is a whole cell, DIVIDE_STEPS two touching daughters.
static func sprite(type: int, r: int, col: Color, step := 0) -> ImageTexture:
	var key := "%d|%d|%s|%d" % [type, r, col.to_html(), step]
	if _cache.has(key):
		return _cache[key]
	if _cache.size() > 1500:
		_cache.clear()
	var tex := ImageTexture.create_from_image(image(type, r, col, step))
	_cache[key] = tex
	return tex


## The sprite as an Image, (2r+3) pixels high and as wide (wider while dividing),
## transparent outside the cell.
static func image(type: int, r: int, col: Color, step := 0) -> Image:
	type = posmod(type, COUNT)
	var shape := type / 50
	var app := (type / 10) % APPENDAGES
	var br := body_radius(type, r)
	var a := lobe_offset(type, r, step)
	var grow := lerpf(1.0, LOBE, smoothstep(0.0, 1.0, float(step) / DIVIDE_STEPS))
	var d := 2 * r + 3
	var w := d + 2 * int(ceilf(a))
	var img := Image.create(w, d, false, Image.FORMAT_RGBA8)
	var mid := Vector2(w, d) * 0.5
	var ctx := {
		"shape": shape, "app": app, "inner": type % 10, "type": type, "r": float(r), "br": br,
		"ext": EXTENT[shape], "spots": _spots(type), "col": col,
		# Living cells are pale: the species' colour, washed out.
		"body": Color.from_hsv(col.h, col.s * 0.78, minf(col.v * 1.04, 1.0)),
		"dark": Color.from_hsv(col.h, minf(col.s * 1.05, 1.0), col.v * 0.5),
		"complex": type % 10 in [0, 1, 3, 6, 7, 9],
	}
	var n := float(SS * SS)
	for y in d:
		for x in w:
			var sum := Color(0, 0, 0, 0)
			for sy in SS:
				for sx in SS:
					var off := Vector2(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS) - mid
					var c := _sample(off, a, grow, ctx)
					sum += Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a)
			if sum.a > 0.0:
				img.set_pixel(x, y, Color(sum.r / sum.a, sum.g / sum.a, sum.b / sum.a, sum.a / n))
	return img


## The colour at one point (pixels from the centre); alpha 0 outside the cell and its
## appendages. While dividing, the two daughters sit `a` pixels either side.
static func _sample(off: Vector2, a: float, grow: float, ctx: Dictionary) -> Color:
	var br: float = ctx["br"]
	var shape: int = ctx["shape"]
	var side := -1.0 if off.x < 0.0 else 1.0
	var near := (off - Vector2(side * a, 0.0)) / grow     # In the nearer daughter's own frame
	var p := near / br
	var f := field(shape, p, ctx["type"])
	if a > 0.0:
		f = minf(f, field(shape, (off + Vector2(side * a, 0.0)) / grow / br, ctx["type"]))
	if f > 1.0:
		return _outside(near, p, f, ctx)
	var ext: Vector2 = ctx["ext"]
	var body: Color = ctx["body"]
	var dark: Color = ctx["dark"]
	# Pixels to the membrane: f grows fastest across the thin side of the body.
	var depth := (1.0 - f) * br * ext.y * grow
	# Cytoplasm: thin and see-through, denser towards the edge, with a fine grain.
	var c := body.lightened(0.16).lerp(body, smoothstep(0.0, 0.9, f))
	c.a = lerpf(0.66, 0.86, smoothstep(0.2, 1.0, f))
	var g := absi(hash(Vector2i(floori(near.x), floori(near.y)) + Vector2i(ctx["type"], 0))) % 16
	if g < 3:
		c = _over(c, dark, 0.22)
	elif g > 13:
		c = _over(c, Color.WHITE, 0.16)
	# Organelles sit along the body's spine, so they follow bent shapes.
	if depth > 1.4:
		c = _interior(c, _straight(shape, p), f, ctx)
	# Membrane: a thin darker line, with the faint bright ring microscopes show inside it.
	if depth < 1.0:
		var m := body.lerp(dark, 0.72)
		m.a = 0.95
		return m
	if depth < 2.0:
		c = _over(c, body.lightened(0.5), 0.38)
	return c


## Colour `top` laid over `c` with the given strength.
static func _over(c: Color, top: Color, k: float) -> Color:
	var out := c.lerp(top, k)
	out.a = c.a + (1.0 - c.a) * k
	return out


# --- Shapes ---------------------------------------------------------------------

## A point in a bent body's own straightened frame: x along its spine, y across it.
static func _straight(shape: int, p: Vector2) -> Vector2:
	match shape:
		3:                             # Bent round a circle below it
			var bend := 1.25
			var v := Vector2(p.x, bend - 0.14 - p.y)
			return Vector2(atan2(v.x, v.y) * bend, bend - v.length())
		4:
			var slope := 0.62 * cos(p.x * 4.1)
			return Vector2(p.x, (p.y - 0.15 * sin(p.x * 4.1)) / sqrt(1.0 + slope * slope))
	return p


## How much further out the outline reaches at an angle, for a cell crawling on
## pseudopods: a few blunt, uneven arms.
static func _arms(type: int, a: float) -> float:
	var n := 4 + type % 3
	var u := a * n / TAU + (type % 5) * 0.2
	var k := roundi(u)
	var h := absi(hash(Vector2i(posmod(k, n), type)))
	var lean := (float(h % 7) / 6.0 - 0.5) * 0.3
	var tall := 0.10 + 0.13 * float((h / 7) % 4)
	return 0.9 + tall * smoothstep(0.42, 0.08, absf(u - k - lean * (0.5 - absf(u - k)) * 2.0))


## 1.0 on the outline of the shape, below 1.0 inside; p is in body radii.
static func field(shape: int, p: Vector2, type: int) -> float:
	if (type / 10) % APPENDAGES == 3:
		p /= _arms(type, p.angle())
	var q := _straight(shape, p)
	var ext: Vector2 = EXTENT[shape]
	var x := q.x / ext.x
	match shape:
		0:
			return q.length() / (ext.x * (1.0 + 0.025 * sin(3.0 * p.angle() + float(type % 7))))
		2, 3, 4:                       # A capsule along the spine
			var straight := ext.x - ext.y
			return Vector2(q.x - clampf(q.x, -straight, straight), q.y).length() / ext.y
		5:                             # Blunter at the front
			return Vector2(x, q.y / (ext.y * (1.0 + 0.2 * clampf(x, -1.0, 1.0)))).length()
		6:                             # Drawn out to a point at the back
			return Vector2(x, q.y / (ext.y * (0.72 + 0.42 * clampf(x, -1.0, 1.0)))).length()
		7:                             # Tapered at both ends
			return Vector2(x, q.y / (ext.y * (1.0 - 0.42 * minf(x * x, 1.0)))).length()
		8:                             # Paramecium: long, with a shallow mouth groove
			var groove := 0.16 * exp(-pow((x - 0.15) / 0.28, 2.0)) if q.y < 0.0 else 0.0
			return pow(pow(absf(x), 2.4) + pow(absf(q.y) / (ext.y * (1.0 - groove + 0.08 * x)), 2.4), 1.0 / 2.4)
		9:
			var a := p.angle()
			var ph := float(type % 7)
			return p.length() / (0.82 + 0.13 * sin(2.0 * a + ph) + 0.09 * sin(3.0 * a + 2.0 * ph) + 0.05 * sin(5.0 * a + ph))
	return Vector2(x, q.y / ext.y).length()


# --- Interiors ------------------------------------------------------------------

## Scattered places inside the body, as shares of its half length and height,
## kept apart from each other.
static func _spots(type: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([type, "spots"])
	var out := []
	for i in 7:
		var best := Vector2.ZERO
		var best_gap := -1.0
		for tries in 8:
			var s := Vector2.from_angle(rng.randf() * TAU) * sqrt(rng.randf()) * 0.68
			var gap := 9.0
			for o in out:
				gap = minf(gap, s.distance_to(o))
			if gap > best_gap:
				best = s
				best_gap = gap
		out.append(best)
	return out


static func _nucleus(c: Color, q: Vector2, rad: float, ctx: Dictionary) -> Color:
	var l := q.length() / rad
	if l > 1.0:
		return c
	var core: Color = (ctx["dark"] as Color).lerp(Color("#5b4374"), 0.45)
	if (q - Vector2(0.22, -0.12) * rad).length() < 0.34 * rad:
		return _over(c, core.darkened(0.35), 0.92)                 # Nucleolus
	return _over(c, core.lightened(0.28) if l > 0.78 else core, 0.8)


## A see-through bubble with a thin rim.
static func _vacuole(c: Color, q: Vector2, rad: float, fill: Color, k: float) -> Color:
	var l := q.length() / rad
	if l > 1.0:
		return c
	return _over(c, fill.lightened(0.35), minf(k + 0.2, 1.0)) if l > 0.72 else _over(c, fill, k)


## The loose, tangled DNA of a simple cell: a pale irregular patch with threads.
static func _nucleoid(c: Color, q: Vector2, ext: Vector2, ctx: Dictionary) -> Color:
	var a := q.angle()
	var l := Vector2(q.x / (ext.x * 0.56), q.y / (ext.y * 0.52)).length() / (1.0 + 0.16 * sin(3.0 * a + ctx["type"]))
	if l > 1.0:
		return c
	var thread := absf(sin(q.x * 6.0 + 2.6 * sin(q.y * 7.0 + ctx["type"])))
	return _over(c, (ctx["body"] as Color).lightened(0.55), 0.42) if thread > 0.42 else _over(c, ctx["dark"], 0.45)


static func _interior(c: Color, q: Vector2, f: float, ctx: Dictionary) -> Color:
	var ext: Vector2 = ctx["ext"]
	var spots: Array = ctx["spots"]
	var dark: Color = ctx["dark"]
	var fit := minf(ext.y / 0.8, 1.0)       # Organelles shrink to fit thin bodies
	if ctx["complex"]:
		# Mitochondria: small tan beans.
		for i in 3:
			var m := (q - (spots[i] as Vector2) * ext).rotated(spots[i].x * 5.0)
			if Vector2(m.x / 0.15, m.y / 0.08).length() < 1.0:
				c = _over(c, Color(0.80, 0.52, 0.34), 0.62)
	match ctx["inner"]:
		0:
			c = _nucleus(c, q, 0.33 * fit, ctx)
		1:
			c = _nucleus(c, q - Vector2(0.32, -0.08) * ext, 0.31 * fit, ctx)
		2:
			c = _nucleoid(c, q, ext, ctx)
		3:
			c = _nucleus(c, q - Vector2(-0.12, 0.05) * ext, 0.34 * fit, ctx)
			c = _nucleus(c, q - Vector2(0.36, -0.2) * ext, 0.14 * fit, ctx)
		4:                                  # Sulphur or fat: small, glassy beads
			c = _nucleoid(c, q, ext * 0.8, ctx)
			for i in 6:
				var v := q - (spots[i] as Vector2) * ext * 1.05
				if v.length() < 0.13:
					c = _over(c, Color(0.98, 0.95, 0.76), 0.9) if v.length() < 0.08 else _over(c, dark, 0.4)
		5:                                  # Light-catching membranes in rings under the outline
			if f > 0.42 and fposmod((1.0 - f) * 5.2, 1.0) < 0.5:
				c = _over(c, Color(0.10, 0.42, 0.30), 0.5)
			elif f < 0.36:
				c = _over(c, (ctx["body"] as Color).lightened(0.5), 0.35)
		6:
			c = _nucleus(c, q - Vector2(0.28, 0.12) * ext, 0.28 * fit, ctx)
			var v := q - Vector2(-0.42, -0.12) * ext
			c = _vacuole(c, v, 0.27 * fit, Color(0.80, 0.90, 0.96), 0.6)
			var va := absf(fposmod(v.angle() * 6.0 / TAU, 1.0) - 0.5)     # Its feeder canals
			if v.length() > 0.3 * fit and v.length() < 0.42 * fit and va < 0.12:
				c = _over(c, Color(0.80, 0.90, 0.96), 0.5)
		7:
			for i in range(0, 7):
				var v := (q - (spots[i] as Vector2) * ext * 1.08).rotated(-spots[i].y * 3.0)
				var l := Vector2(v.x / 0.25, v.y / 0.16).length() / fit
				if l < 1.0:
					c = _over(c, Color(0.16, 0.44, 0.13) if l > 0.7 else Color(0.32, 0.62, 0.20), 0.85)
			c = _nucleus(c, q - Vector2(0.08, 0.0), 0.23 * fit, ctx)
		8:
			c = _nucleoid(c, q, ext * 0.75, ctx)
			var gp := Vector2i(floori(q.x * 9.0), floori(q.y * 9.0))
			if absi(hash(gp + Vector2i(ctx["type"], 7))) % 5 == 0:
				c = _over(c, dark, 0.6)
		9:                                  # Swallowed food in various stages of digestion
			for i in range(3, 7):
				var v := q - (spots[i] as Vector2) * ext
				c = _vacuole(c, v, (0.13 + 0.025 * (i - 3)) * fit,
						Color(0.62, 0.42, 0.22).lerp(Color(0.52, 0.60, 0.28), (i - 3) / 3.0), 0.68)
			c = _nucleus(c, q - Vector2(0.22, -0.05) * ext, 0.27 * fit, ctx)
	return c


# --- Appendages -----------------------------------------------------------------

## What is just outside the body: a tail or a fringe of hairs;
## transparent if none (pseudopods are part of the body's outline).
static func _outside(off: Vector2, p: Vector2, f: float, ctx: Dictionary) -> Color:
	var br: float = ctx["br"]
	var body: Color = ctx["body"]
	var none := Color(body.r, body.g, body.b, 0.0)
	var ext: Vector2 = ctx["ext"]
	var gap := (f - 1.0) * br * ext.y       # Roughly pixels from the membrane
	match ctx["app"]:
		1, 4:
			# Whips trailing from the back, waving more towards the tip.
			var start := ext.x * br * 0.8
			var length: float = ctx["r"] * 1.02 - start
			var u := (-off.x - start) / length
			if u < 0.0 or u > 1.0:
				return none
			var twins: bool = ctx["app"] == 4
			var base := br * (0.3 if ctx["shape"] == 3 else 0.0)
			for s: float in ([-1.0, 1.0] if twins else [0.0]):
				var amp := br * (0.12 + 0.12 * u)
				var at := base + s * br * (0.14 + 0.34 * u) + amp * sin(u * 7.0 + s * 0.8)
				var slope := amp * 7.0 / length * cos(u * 7.0 + s * 0.8) + s * br * 0.34 / length
				if absf(off.y - at) / sqrt(1.0 + slope * slope) < 0.62 - 0.2 * u:
					return Color(body.lightened(0.3), 0.9 - 0.45 * u)
		2:
			# A dense fringe of short hairs, all swept backwards.
			var reach := maxf(br * 0.2, 1.4)
			if gap < reach:
				var n := 22 + int(ctx["type"]) % 5
				var a := Vector2(p.x / ext.x, p.y / ext.y).angle() / TAU * n
				a += 0.5 * gap / reach * (1.0 if p.y < 0.0 else -1.0)
				if absf(a - roundf(a)) < 0.24:
					return Color(body.lightened(0.35), 0.75 - 0.3 * gap / reach)
	return none
