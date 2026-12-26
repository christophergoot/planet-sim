extends RefCounted
## 500 different single-cell pictures, made in code (no image files).
##
## A cell type is a number 0..499 = shape (10) x appendage (5) x interior (10):
##   type = shape * 50 + appendage * 10 + interior
## Every type is drawn as a small pixel-art sprite in the species' own colour, with
## an accent colour (organelles, spots) derived from the type, so no two types
## share a picture. type_for() picks a species' type from its trait sheet and its
## lineage, so daughters look like their mothers until a trait tier changes.

const COUNT := 500
const SHAPES := 10
const APPENDAGES := 5
const INTERIORS := 10

const SHAPE_NAMES := ["round", "oval", "slanted oval", "rod", "bean", "triangle", "rounded square",
		"star", "amoeba", "hexagon"]
const APPENDAGE_NAMES := ["bare", "flagellum", "cilia", "pseudopods", "twin flagella"]
const INTERIOR_NAMES := ["central nucleus", "off-centre nucleus", "free-floating DNA", "two nuclei", "spots",
		"stripes", "big vacuole", "chloroplasts", "granules", "ringed core"]

## Interiors a species may get, by trophic mode (chemosynthetic, photosynthetic, heterotrophic).
const INTERIOR_BY_TROPHIC := [[2, 8, 9, 3], [7, 4, 5, 0], [0, 1, 3, 6]]
## Appendage by medium tier (open water, shallow water, land, highland); chemosynthetic cells get twin flagella.
const APPENDAGE_BY_MEDIUM := [1, 2, 3, 0]

static var _cache := {}


static func type_name(type: int) -> String:
	return "%s %s cell, %s" % [APPENDAGE_NAMES[(type / 10) % APPENDAGES], SHAPE_NAMES[type / 50], INTERIOR_NAMES[type % 10]]


## The cell type (0..499) of a species, from its trophic mode and medium, and its lineage root.
static func type_for(reg, id: int) -> int:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var root := id
	while reg.parent[root] >= 0:
		root = reg.parent[root]
	var h := absi(hash([root, "cell"]))
	if sh.is_empty():
		return h % COUNT
	var t: Dictionary = sh["tiers"]
	var trophic := clampi(int(t["trophic"]), 0, 2)
	var medium := clampi(int(t["medium"]), 0, 3)
	var shape := h % SHAPES
	var interior: int = INTERIOR_BY_TROPHIC[trophic][(h / 10) % 4]
	var app: int = 4 if trophic == 0 else APPENDAGE_BY_MEDIUM[medium]
	return shape * 50 + app * 10 + interior


static func sprite(type: int, r: int, col: Color) -> ImageTexture:
	var key := "%d|%d|%s" % [type, r, col.to_html()]
	if _cache.has(key):
		return _cache[key]
	var tex := ImageTexture.create_from_image(image(type, r, col))
	_cache[key] = tex
	return tex


## The sprite as an Image, (2r+3) pixels square, transparent outside the cell.
## Each pixel averages SS x SS samples, so edges, organelles and the membrane are smooth.
const SS := 4

static func image(type: int, r: int, col: Color) -> Image:
	type = posmod(type, COUNT)
	var shape := type / 50
	var app := (type / 10) % APPENDAGES
	var inner := type % 10
	var d := 2 * r + 3
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var mid := Vector2(d - 1, d - 1) * 0.5
	var k := 1.0 if app == 0 else 0.66          # body radius as a share of r; the rest is for appendages
	var br := maxf(r * k, 1.0)
	var hh := absf(float(hash([type, "t"]))) / 9.2e18
	var ctx := {
		"shape": shape, "app": app, "inner": inner, "type": type, "r": r, "br": br, "col": col,
		"accent": Color.from_hsv(fmod(col.h + 0.18 + 0.55 * hh, 1.0), 0.65, 0.9),
		"spots": _spots(type), "tails": _tails(app, r),
	}
	var n := float(SS * SS)
	for y in d:
		for x in d:
			var sum := Color(0, 0, 0, 0)
			for sy in SS:
				for sx in SS:
					var off := Vector2(x, y) + Vector2((sx + 0.5) / SS, (sy + 0.5) / SS) - Vector2(0.5, 0.5) - mid
					var c := _sample(off, ctx)
					sum += Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a)
			if sum.a > 0.0:
				img.set_pixel(x, y, Color(sum.r / sum.a, sum.g / sum.a, sum.b / sum.a, sum.a / n))
	return img


## The colour at one point (pixels from the centre); alpha 0 outside the cell and its appendages.
static func _sample(off: Vector2, ctx: Dictionary) -> Color:
	var br: float = ctx["br"]
	var col: Color = ctx["col"]
	var p := off / br
	var f := _field(ctx["shape"], p, ctx["type"])
	if f > 1.0:
		return _outside(ctx["app"], off, p, f, ctx["type"], br, col, ctx["tails"])
	# Cytoplasm: clear and bright in the middle, denser towards the membrane, lit from the top left.
	var c := col.lightened(0.18 * (1.0 - smoothstep(0.0, 0.8, f)))
	c = c.darkened(0.22 * smoothstep(0.45, 1.0, f))
	c = c.lightened(clampf(-(off.x + off.y) / (2.0 * br) * 0.35, -0.12, 0.2))
	c = _organelles(c, p, ctx)
	c = _interior(ctx["inner"], c, p, off, ctx["type"], col, ctx["accent"], ctx["spots"])
	# Membrane: a dark outline, with a bright inner lip on the lit side and a faint bounce light opposite.
	var edge := 1.1 / br
	var lip := 2.3 / br
	if f > 1.0 - edge:
		return col.darkened(0.5)
	if f > 1.0 - lip:
		var side := clampf(-(p.x + p.y) * 0.7, -1.0, 1.0)
		c = c.lightened(0.28 * maxf(side, 0.0)).lerp(col.lightened(0.15), 0.25 * maxf(-side, 0.0))
	# Soft specular highlight.
	var hd := (p - Vector2(-0.38, -0.42) * minf(f + 0.3, 1.0)).length()
	c = c.lerp(Color.WHITE, 0.55 * exp(-hd * hd / 0.018) * (1.0 if ctx["inner"] != 6 else 0.6))
	return c


# --- Shapes ---------------------------------------------------------------------

## 1.0 on the outline of the shape, below 1.0 inside; p is in body radii.
static func _field(shape: int, p: Vector2, type: int) -> float:
	match shape:
		0:
			return p.length()
		1:
			return sqrt(pow(p.x / 1.25, 2) + pow(p.y / 0.8, 2))
		2:
			var q := p.rotated(-0.7)
			return sqrt(pow(q.x / 1.3, 2) + pow(q.y / 0.72, 2))
		3:
			var cx := clampf(p.x, -0.6, 0.6)
			return Vector2(p.x - cx, p.y).length() / 0.52
		4:
			var e := sqrt(pow(p.x / 1.2, 2) + pow(p.y / 0.85, 2))
			var n := maxf((p - Vector2(0.0, -1.0)).length(), 0.01)
			return maxf(e, 0.62 / n)
		5:
			var m := maxf(p.y * -1.0, maxf(p.dot(Vector2(0.866, 0.5)), p.dot(Vector2(-0.866, 0.5))))
			return m / 0.62
		6:
			return pow(pow(absf(p.x), 4) + pow(absf(p.y), 4), 0.25) / 0.9
		7:
			var ang := p.angle()
			return p.length() / (0.62 + 0.38 * cos(5.0 * ang))
		8:
			var a := p.angle()
			var ph := float(type % 7)
			return p.length() / (0.82 + 0.12 * sin(3.0 * a + ph) + 0.1 * sin(5.0 * a + 2.0 * ph))
		_:
			return maxf(absf(p.x) * 0.866 + absf(p.y) * 0.5, absf(p.y)) / 0.92
	return p.length()


# --- Interiors ------------------------------------------------------------------

static func _spots(type: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([type, "spots"])
	var out := []
	for i in 6:
		out.append(Vector2(rng.randf_range(-0.55, 0.55), rng.randf_range(-0.55, 0.55)))
	return out


## Small bean-shaped mitochondria with a crista line, in every cell, placed by the type.
static func _organelles(c: Color, p: Vector2, ctx: Dictionary) -> Color:
	var spots: Array = ctx["spots"]
	var mito := Color(0.95, 0.62, 0.35).lerp(ctx["col"], 0.25)
	for i in 3:
		var at: Vector2 = spots[3 + i] * 0.95
		var ang: float = spots[i].x * 4.0
		var q := (p - at).rotated(-ang)
		var e := q.x * q.x / 0.0324 + q.y * q.y / 0.0064
		if e < 1.0:
			return mito.darkened(0.25) if (e > 0.62 or absf(q.y) < 0.018) else mito
	return c


static func _nucleus(c: Color, q: Vector2, rad: float, core: Color, col: Color) -> Color:
	var l := q.length() / rad
	if l > 1.0:
		return c
	if l > 0.82:
		return col.lightened(0.45)                       # nuclear envelope
	if (q - Vector2(0.2, -0.15) * rad).length() < 0.22 * rad:
		return core.darkened(0.45)                       # nucleolus
	return core


static func _interior(inner: int, c: Color, p: Vector2, off: Vector2, type: int,
		col: Color, accent: Color, spots: Array) -> Color:
	var core := col.darkened(0.5).lerp(Color("#6a4a7a"), 0.35)
	match inner:
		0:
			return _nucleus(c, p, 0.34, core, col)
		1:
			return _nucleus(c, p - Vector2(0.25, -0.15), 0.3, core, col)
		2:
			var w := absf(p.y - 0.22 * sin(p.x * 9.0))
			if absf(p.x) < 0.62 and w < 0.11:
				return core if w < 0.07 else core.lightened(0.2)
		3:
			var a := _nucleus(c, p - Vector2(-0.32, 0.0), 0.24, core, col)
			return _nucleus(a, p - Vector2(0.32, 0.0), 0.24, core, col)
		4:
			for i in 5:
				var v: float = (p - spots[i]).length()
				if v < 0.18:
					return accent.lightened(0.3) if v < 0.07 else accent.darkened(0.15 * v / 0.18)
		5:
			var b := fposmod((p.x + p.y) * 3.2, 2.0)
			if b < 1.0:
				return c.lerp(accent, 0.5 * sin(b * PI))
		6:
			var v := (p - Vector2(-0.12, 0.1)).length()
			if v < 0.44:
				var t := v / 0.44
				var pale := Color(0.55, 0.72, 0.9).lerp(Color(0.88, 0.95, 1.0), t * t)
				return pale.darkened(0.25) if t > 0.9 else pale
			if (p - Vector2(0.4, -0.35)).length() < 0.16:
				return _nucleus(c, p - Vector2(0.4, -0.35), 0.16, core, col)
		7:
			var g := Color(0.16, 0.62, 0.22).lerp(accent, 0.2)
			for q in [Vector2(-0.35, -0.3), Vector2(0.35, -0.25), Vector2(-0.25, 0.35), Vector2(0.3, 0.3)]:
				var v: float = (p - q).length()
				if v < 0.21:
					if absf(p.y - q.y) < 0.03:
						return g.lightened(0.35)          # thylakoid line
					return g.darkened(0.3) if v > 0.17 else g
		8:
			var cell := Vector2i(floori(off.x * 1.6), floori(off.y * 1.6))
			if absi(hash([cell.x, cell.y, type])) % 5 == 0:
				return c.lerp(accent, 0.75)
		_:
			var l := p.length()
			if l < 0.14:
				return core
			if l > 0.44 and l < 0.62:
				return accent.darkened(0.2) if (l < 0.48 or l > 0.58) else accent
	return c


# --- Appendages -----------------------------------------------------------------

## Points along each flagellum, in pixels from the cell centre.
static func _tails(app: int, r: int) -> Array:
	var out := []
	if app != 1 and app != 4:
		return out
	var angles := [PI] if app == 1 else [PI - 0.5, PI + 0.5]
	for a in angles:
		var dir := Vector2.from_angle(a)
		var nrm := dir.orthogonal()
		for i in 48:
			var t := float(i) / 47.0
			out.append(dir * (0.3 + 0.7 * t) * r + nrm * sin(t * 7.0 + a * 2.0) * 0.16 * r * t)
	return out


## What is just outside the body: hairs, spokes or a tail; transparent if none.
static func _outside(app: int, off: Vector2, p: Vector2, f: float, type: int, br: float,
		col: Color, tails: Array) -> Color:
	match app:
		1, 4:
			var best := 9.0
			for q in tails:
				best = minf(best, off.distance_to(q))
			if best < 0.5:
				return col.lightened(0.2)
		2:
			if f < 1.0 + 1.9 / br:
				var n := 14 + type % 5
				var a := (p.angle() + PI) / TAU * n
				if absf(a - roundf(a)) * TAU / n * off.length() < 0.42:
					return col.lightened(0.3)
		3:
			if f < 1.0 + 3.2 / br:
				var n := 5 + type % 3
				var a := p.angle() + float(type % 5)
				var sp := TAU / n
				var dev := absf(fposmod(a + sp * 0.5, sp) - sp * 0.5) * off.length()
				var taper := 0.75 * (1.0 - (f - 1.0) * br / 3.4)
				if dev < taper:
					return col.darkened(0.12)
	return Color(0, 0, 0, 0)
