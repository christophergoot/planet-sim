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
	var accent := Color.from_hsv(fmod(col.h + 0.18 + 0.55 * hh, 1.0), 0.65, 0.9)
	var dark := col.darkened(0.3)
	var spots := _spots(type)
	var tails := _tails(app, r)
	for y in d:
		for x in d:
			var off := Vector2(x, y) - mid
			var p := off / br
			var f := _field(shape, p, type)
			if f > 1.0:
				var o := _outside(app, off, p, f, type, r, br, col, tails)
				if o.a > 0.0:
					img.set_pixel(x, y, o)
				continue
			var c := col.lightened(clampf(-(off.x + off.y) / (2.0 * br), -0.2, 0.3))
			c = _interior(inner, c, p, off, x, y, type, col, accent, spots)
			if f > 1.0 - 1.1 / br:
				c = dark
			elif p.x < -0.2 and p.y < -0.2 and f < 0.85 and f > 0.5 and inner != 6:
				c = c.lightened(0.4)
			img.set_pixel(x, y, c)
	return img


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


static func _interior(inner: int, c: Color, p: Vector2, off: Vector2, x: int, y: int, type: int,
		col: Color, accent: Color, spots: Array) -> Color:
	var core := col.darkened(0.55).lerp(Color("#5a3a1a"), 0.5)
	match inner:
		0:
			if p.length() < 0.32:
				return core
		1:
			if (p - Vector2(0.25, -0.15)).length() < 0.3:
				return core
		2:
			if absf(p.x) < 0.62 and absf(p.y - 0.22 * sin(p.x * 9.0)) < 0.1:
				return core
		3:
			if (p - Vector2(-0.32, 0.0)).length() < 0.22 or (p - Vector2(0.32, 0.0)).length() < 0.22:
				return core
		4:
			for i in 5:
				if (p - spots[i]).length() < 0.17:
					return accent
		5:
			if int(floor((p.x + p.y) * 3.2)) % 2 == 0:
				return c.lerp(accent, 0.45)
		6:
			var v := (p - Vector2(-0.12, 0.1)).length()
			if v < 0.42:
				return Color(0.85, 0.93, 1.0, 1.0) if v > 0.32 else Color(0.55, 0.72, 0.9, 1.0)
			if (p - Vector2(0.4, -0.35)).length() < 0.16:
				return core
		7:
			var g := Color(0.2, 0.7, 0.25).lerp(accent, 0.25)
			for q in [Vector2(-0.35, -0.3), Vector2(0.35, -0.25), Vector2(-0.25, 0.35), Vector2(0.3, 0.3)]:
				if (p - q).length() < 0.2:
					return g
		8:
			if absi(hash([x, y, type])) % 6 == 0:
				return c.lerp(accent, 0.7)
		_:
			var l := p.length()
			if l < 0.14:
				return core
			if l > 0.46 and l < 0.62:
				return accent
	return c


# --- Appendages -----------------------------------------------------------------

static func _tails(app: int, r: int) -> Array:
	var out := []
	if app != 1 and app != 4:
		return out
	var angles := [PI] if app == 1 else [PI - 0.5, PI + 0.5]
	for a in angles:
		var dir := Vector2.from_angle(a)
		var nrm := dir.orthogonal()
		for i in range(0, 40):
			var t := float(i) / 39.0
			var pos := dir * (0.4 + 0.6 * t) * r + nrm * sin(t * 7.0 + a * 2.0) * 0.14 * r * t
			out.append(Vector2i(roundi(pos.x), roundi(pos.y)))
	return out


## The pixel just outside the body: hairs, spokes or the tail; transparent if none.
static func _outside(app: int, off: Vector2, p: Vector2, f: float, type: int, r: int, br: float,
		col: Color, tails: Array) -> Color:
	var none := Color(0, 0, 0, 0)
	match app:
		1, 4:
			if tails.has(Vector2i(roundi(off.x), roundi(off.y))):
				return col.lightened(0.15)
		2:
			if f < 1.0 + 1.6 / br:
				var n := 14 + type % 5
				var a := (p.angle() + PI) / TAU * n
				if absf(a - roundf(a)) < 0.22:
					return col.lightened(0.3)
		3:
			if f < 1.0 + 3.0 / br:
				var n := 5 + type % 3
				var a := p.angle() + float(type % 5)
				var sp := TAU / n
				var dev := absf(fposmod(a + sp * 0.5, sp) - sp * 0.5) * off.length()
				if dev < 0.7:
					return col.darkened(0.15)
	return none
