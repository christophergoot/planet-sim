extends RefCounted
## Paints life onto the planet: builds an equirectangular texture (longitude x
## latitude, in the planet's frame) from per-tile values. The planet and ocean
## shaders sample it (PlanetGenerator.LIFE_GLSL).
##
## Modes:
##   BIOMASS  - single-hue sequential ramp (orange, light = little, dark = a
##              lot, on a log scale); tiles without life stay transparent
##   DOMINANT - the colour of the species with the most biomass on each tile
##              (related species share similar hues)
##   PLATES   - tectonic plates (categorical colours), active ridges and
##              volcanic arcs in white
##   CLIMATE  - Köppen-style climate zones on land (see climate_zones.gd)

enum Mode { OFF, BIOMASS, DOMINANT, PLATES, CLIMATE }
const MODE_NAMES := ["Off", "Biomass", "Dominant species", "Plates", "Climate zones"]
## Categorical palette (dark-surface steps), in its fixed order.
const PLATE_COLORS := [Color("#338ced"), Color("#e76624"), Color("#00a888"), Color("#d28e05"),
		Color("#e24d8b"), Color("#0aac23"), Color("#9887ef"), Color("#eb6263")]

const ClimateZones = preload("res://scripts/life/climate_zones.gd")

const W := 256
const H := 128
## Sequential orange ramp, light (little biomass) -> dark (a lot).
const RAMP := [Color("#fdd9c4"), Color("#f9a06c"), Color("#f47230"), Color("#cf561b"), Color("#8f3a0f")]
## Biomass mapped to the top of the ramp (log scale from BIOMASS_LOW).
const BIOMASS_LOW := 0.003
const BIOMASS_HIGH := 1.0

var texture: ImageTexture
var _texel_tile := PackedInt32Array()
var _img: Image
var _tile_rgba := PackedByteArray()
var _data := PackedByteArray()


func _init(grid) -> void:
	_texel_tile.resize(W * H)
	for y in H:
		var lat := (0.5 - (float(y) + 0.5) / H) * PI
		for x in W:
			var lon := ((float(x) + 0.5) / W - 0.5) * TAU
			var d := Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
			_texel_tile[y * W + x] = grid.nearest(d)
	_tile_rgba.resize(grid.count * 4)
	_data.resize(W * H * 4)
	_img = Image.create(W, H, false, Image.FORMAT_RGBA8)
	texture = ImageTexture.create_from_image(_img)


## Repaints from the biosphere's current state.
func update(biosphere, mode: int, limbs_only := false) -> void:
	_tile_rgba.fill(0)
	if mode == Mode.BIOMASS:
		var tb: PackedFloat32Array = biosphere.tile_biomass(limbs_only)
		var span := log(BIOMASS_HIGH / BIOMASS_LOW)
		for t in tb.size():
			if tb[t] <= 0.0:
				continue
			var v := clampf(log(maxf(tb[t], BIOMASS_LOW) / BIOMASS_LOW) / span, 0.0, 1.0)
			_put(t, ramp(v), 0.55 + 0.4 * v)
	elif mode == Mode.DOMINANT:
		var dom: PackedInt32Array = biosphere.tile_dominant(limbs_only)
		var tb: PackedFloat32Array = biosphere.tile_biomass(limbs_only)
		for t in dom.size():
			if dom[t] >= 0:
				_put(t, biosphere.reg.color(dom[t]), clampf(0.6 + tb[t], 0.6, 0.95))
	elif mode == Mode.PLATES:
		var pl: PackedInt32Array = biosphere.tile_plates()
		var vents: PackedFloat32Array = biosphere.env.vent
		for t in pl.size():
			if pl[t] < 0:
				continue
			var c: Color = PLATE_COLORS[pl[t] % PLATE_COLORS.size()]
			if pl[t] >= PLATE_COLORS.size():
				c = c.darkened(0.35)  # More plates than palette slots: a darker step
			if vents[t] >= 0.7:
				c = c.lerp(Color.WHITE, 0.7)
			_put(t, c, 0.7)
	elif mode == Mode.CLIMATE:
		var zones := ClimateZones.classify(biosphere.grid, biosphere.env, biosphere.climate)
		for t in zones.size():
			if zones[t] > 0:
				_put(t, ClimateZones.zone_color(zones[t]), 0.75)
	var tr := _tile_rgba
	var data := _data
	var tt := _texel_tile
	for p in tt.size():
		var s := tt[p] * 4
		var d := p * 4
		data[d] = tr[s]
		data[d + 1] = tr[s + 1]
		data[d + 2] = tr[s + 2]
		data[d + 3] = tr[s + 3]
	_img.set_data(W, H, false, Image.FORMAT_RGBA8, data)
	texture.update(_img)


static func ramp(v: float) -> Color:
	var x := clampf(v, 0.0, 1.0) * (RAMP.size() - 1)
	var i := mini(int(x), RAMP.size() - 2)
	return (RAMP[i] as Color).lerp(RAMP[i + 1], x - float(i))


func _put(t: int, c: Color, a: float) -> void:
	var o := t * 4
	_tile_rgba[o] = c.r8
	_tile_rgba[o + 1] = c.g8
	_tile_rgba[o + 2] = c.b8
	_tile_rgba[o + 3] = clampi(int(a * 255.0), 0, 255)
