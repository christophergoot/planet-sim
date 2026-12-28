extends RefCounted
## The genome: a fixed-size block of floats, every gene in 0..1.
##
## Genomes are never objects. They live in flat PackedFloat32Arrays (one
## block of SIZE floats per population or species), and these static helpers
## take the array plus an offset, so the hot loops stay data-oriented and the
## layout ports directly to a GDExtension / compute version.
##
## Real-world meaning of each gene (see the *_k / *_m helpers):
##   Environment: optimal temperature + tolerance, moisture + tolerance,
##                salinity, habitat (open ocean 0 .. coast 0.5 .. highlands 1)
##                + tolerance, UV tolerance
##   Metabolism:  CHEMO, PHOTO, HETERO are weights (their shares split the
##                energy budget, so they can evolve smoothly), AEROBIC
##   Ecology:     body size, reproduction rate, dispersal, diet (unused yet)
##   Body plan:   symmetry (radial 0 .. bilateral 1), segments, limbs, pigment
##                density (pale 0 .. dark 1). These act on fitness once a body is
##                big enough (see BiosphereConfig "Body plan") and set how the
##                species is described (species_traits.gd).
##   Features:    SPIKES, WINGS, FANGS, NECK, SHELL, HORNS, TAIL, COVERING
##                (scales -> feathers -> fur). Like the body plan genes they
##                only act on fitness for big bodies, each with a benefit and a
##                cost (see BiosphereConfig "Body features"), and set how the
##                species is described and drawn. All start at 0.
##   More features: 30 data-driven genes (claws, tusks, gills, trunk ...), one per
##                row of BodyFeatures.LIST, after COVERING.
##   Cell type:   OXYGENIC (photosynthesis that splits water and releases O2),
##                EUKARYOTE (complex cell: bigger, gets more from oxygen),
##                PLASTID (chloroplast; only gained by endosymbiosis or by a body
##                becoming a plant, never by mutation), VASCULAR (roots and stem; needs a plastid)
##   Body:        STICKY: 1 if daughter cells stay stuck together when a
##                cell divides, 0 if they part. Exactly 0 or 1, gained by stick() and
##                never lost. Without it a lineage stays single-celled (fit_body).
##                ROLE (last real gene): what the lineage lives as (Role / ROLE_MAX). A cell
##                becomes prey or predator when it starts to eat, any other a plant when it
##                forms a body. All its descendants keep the role.

enum {
	TEMP_OPT, TEMP_TOL, MOIST_OPT, MOIST_TOL, SALT_OPT, HABITAT_OPT, HABITAT_TOL, UV_TOL,
	CHEMO, PHOTO, HETERO, AEROBIC,
	BODY_SIZE, REPRO, DISPERSAL, DIET,
	SYMMETRY, SEGMENTS, LIMBS, PIGMENT,
	OXYGENIC, EUKARYOTE, PLASTID, VASCULAR,
	SPIKES, WINGS, FANGS, NECK, SHELL, HORNS, TAIL, COVERING,
}
const BodyFeatures = preload("res://scripts/life/body_features.gd")
## Genes FEATURE_FIRST .. SIZE-1 are the data-driven body features (BodyFeatures.LIST).
const FEATURE_FIRST := 32
## Whether dividing cells stay together. The last real gene, so genomes saved before it existed still load.
const STICKY := FEATURE_FIRST + BodyFeatures.COUNT
## What a lineage lives as. After STICKY, so older genomes still load (as NONE: no fixed role).
const ROLE := STICKY + 1
## PREY and PREDATOR can be single cells, PLANT and LONE_HUNTER always have bodies.
## A LONE_HUNTER is a predator that lives alone: bigger, stronger and fewer.
enum Role { NONE, PLANT, PREY, PREDATOR, LONE_HUNTER }
const ROLE_MAX := 4.0
const LONE_SIZE := 0.05         ## Added to a lone hunter's BODY_SIZE gene: twice the length
const ROLE_FOOD := 0.6          ## Least a plant's PHOTO or an animal's HETERO gene can be
const PREDATOR_DIET := 0.8      ## Least a predator's DIET gene can be (1 = meat only)
## Floats per genome: rounded up to whole Vector4s (unused ones stay 0), so genomes can
## be compared and averaged four genes at a time (see blocks()).
const SIZE := ((ROLE + 4) / 4) * 4
const BLOCKS := SIZE / 4

## BODY_SIZE limits either side of the single-celled tier (SpeciesTraits.THR["scale"][0] = 0.25).
const SINGLE_CELL_MAX := 0.24   ## The biggest a lineage whose cells part can get
const BODY_MIN := 0.25          ## The smallest a lineage whose cells stick can get
const FIRST_BODY := 0.32        ## Size of the first clump: past the tier boundary and its margin

const NAMES := [
	"Optimal temperature", "Temperature tolerance", "Moisture preference", "Moisture tolerance",
	"Salinity preference", "Habitat (ocean to land)", "Habitat tolerance", "UV tolerance",
	"Chemosynthesis", "Photosynthesis", "Heterotrophy", "Aerobic",
	"Body size", "Reproduction rate", "Dispersal", "Diet",
	"Symmetry", "Segments", "Limbs", "Pigment density",
	"Oxygenic photosynthesis", "Eukaryote", "Chloroplast", "Vascular",
	"Spikes", "Wings", "Fangs", "Neck length", "Shell", "Horns", "Tail", "Insulation (scales to feathers to fur)",
]

## Display name of gene i (the table-driven features take theirs from BodyFeatures).
static func gene_name(i: int) -> String:
	if i == STICKY:
		return "Cells stay together"
	if i == ROLE:
		return "Role (plant, prey, predator, lone hunter)"
	if i > ROLE:
		return "(unused)"
	return NAMES[i] if i < FEATURE_FIRST else String(BodyFeatures.LIST[i - FEATURE_FIRST][BodyFeatures.NAME])

## Weight of each gene in the genetic distance. Ecological genes count fully;
## body-plan genes count a little less.
const DISTANCE_WEIGHTS := [
	1.0, 0.6, 0.6, 0.4, 0.6, 1.0, 0.4, 0.4,
	1.0, 1.0, 0.6, 0.8,
	0.8, 0.6, 0.4, 0.2,
	0.5, 0.5, 0.5, 0.5,
	0.8, 0.8, 1.0, 0.8,
	0.4, 0.5, 0.4, 0.4, 0.5, 0.4, 0.4, 0.4,
	0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3,
	0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3,
	0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3,
	1.0,   # STICKY: always enough for a new species
	4.0,   # ROLE: so are two different roles
]

## Relative mutation step per gene (x BiosphereConfig.mutation_size).
const MUTATION_SCALE := [
	0.6, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 0.0, 1.0,
	1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
	1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0,
	0.0,   # STICKY: only gained through stick()
	0.0,   # ROLE: only given by set_role()
]

## Share of mutations that hit a body-feature gene (SPIKES .. STICKY-1).
const FEATURE_MUTATION_SHARE := 0.15

const TEMP_MIN_K := 240.0
const TEMP_RANGE_K := 140.0


# --- Gene -> real units --------------------------------------------------------

static func temp_opt_k(g: float) -> float:
	return TEMP_MIN_K + TEMP_RANGE_K * g


static func temp_opt_gene(k: float) -> float:
	return clampf((k - TEMP_MIN_K) / TEMP_RANGE_K, 0.0, 1.0)


## Temperature tolerance (Gaussian sigma, K).
static func temp_tol_k(g: float) -> float:
	return 2.0 + 28.0 * g


static func moist_tol(g: float) -> float:
	return 0.05 + 0.6 * g


static func habitat_tol(g: float) -> float:
	return 0.03 + 0.35 * g


## Body length in metres: 1 µm (gene 0) to 1 m (gene 1), logarithmic.
static func body_size_m(g: float) -> float:
	return pow(10.0, -6.0 + 6.0 * g)


## Shares of the metabolism weights {chemo, photo, hetero}, summing to 1.
static func metabolism_shares(g: PackedFloat32Array, o: int) -> Vector3:
	var c := g[o + CHEMO]
	var p := g[o + PHOTO]
	var h := g[o + HETERO]
	var s := c + p + h
	if s < 1.0e-6:
		return Vector3(1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0)
	return Vector3(c / s, p / s, h / s)


# --- Operations ------------------------------------------------------------------

static func weights() -> PackedFloat32Array:
	var w := PackedFloat32Array(DISTANCE_WEIGHTS)
	w.resize(SIZE)   # Unused genes weigh nothing
	return w


## Genomes as Vector4s (BLOCKS per genome): a copy, four genes to a step, which
## makes long loops over genes several times faster in GDScript.
static func blocks(g: PackedFloat32Array) -> PackedVector4Array:
	if g.is_empty():
		return PackedVector4Array()
	# Godot 4.3 has no float -> Vector4 array cast, but its variant decoder does it natively.
	var raw := PackedByteArray()
	raw.resize(8)
	raw.encode_u32(0, TYPE_PACKED_VECTOR4_ARRAY)
	raw.encode_u32(4, g.size() / 4)
	raw.append_array(g.to_byte_array())
	return bytes_to_var(raw)


## Weighted Euclidean distance between genome a[ao..] and b[bo..].
static func distance(a: PackedFloat32Array, ao: int, b: PackedFloat32Array, bo: int,
		w: PackedFloat32Array) -> float:
	var s := 0.0
	for i in SIZE:
		var d := a[ao + i] - b[bo + i]
		s += w[i] * d * d
	return sqrt(s)


## Copies one genome block.
static func copy(src: PackedFloat32Array, so: int, dst: PackedFloat32Array, do: int) -> void:
	for i in SIZE:
		dst[do + i] = src[so + i]


## dst = (dst * wd + src * ws) / (wd + ws): gene flow when populations mix.
static func blend(dst: PackedFloat32Array, do: int, wd: float,
		src: PackedFloat32Array, so: int, ws: float) -> void:
	var t := ws / maxf(wd + ws, 1.0e-12)
	for i in SIZE:
		dst[do + i] += (src[so + i] - dst[do + i]) * t


## Changes 1-3 random genes by a Gaussian step, reflected into 0..1.
static func mutate(g: PackedFloat32Array, o: int, rng: RandomNumberGenerator, size: float) -> void:
	var n := 1 + rng.randi() % 3
	for _k in n:
		# The 38 body-feature genes together take a fixed share of mutations, so
		# adding more of them doesn't dilute evolution of the ecological genes.
		var i := rng.randi() % SPIKES
		if rng.randf() < FEATURE_MUTATION_SHARE:
			i = SPIKES + rng.randi() % (STICKY - SPIKES)
		var v: float = g[o + i] + rng.randfn(0.0, size * float(MUTATION_SCALE[i]))
		if v < 0.0:
			v = -v
		if v > 1.0:
			v = 2.0 - v
		g[o + i] = clampf(v, 0.0, 1.0)
	fit_body(g, o)


## Keeps the body possible: one cell unless the cells stick together, never back
## to one cell once they do, and always living the way its role says.
static func fit_body(g: PackedFloat32Array, o: int) -> void:
	if g[o + STICKY] > 0.5:
		g[o + BODY_SIZE] = maxf(g[o + BODY_SIZE], BODY_MIN)
	else:
		g[o + BODY_SIZE] = minf(g[o + BODY_SIZE], SINGLE_CELL_MAX)
	fit_role(g, o)


## From now on this lineage's cells stay stuck together when they divide.
static func stick(g: PackedFloat32Array, o: int) -> void:
	g[o + STICKY] = 1.0
	g[o + BODY_SIZE] = maxf(g[o + BODY_SIZE], FIRST_BODY)


static func role_of(g: PackedFloat32Array, o: int) -> Role:
	return roundi(g[o + ROLE] * ROLE_MAX) as Role


## Whether a cell without a role has come to live mostly by eating, and so must take one.
static func starts_eating(g: PackedFloat32Array, o: int) -> bool:
	return g[o + HETERO] > g[o + CHEMO] + g[o + PHOTO] and role_of(g, o) == Role.NONE


## What a cell that starts to eat lives on from then on: other eaters (a predator) with
## chance predator_chance, mats and other microbes (prey) if not.
static func pick_eater_role(rng: RandomNumberGenerator, predator_chance: float) -> Role:
	return Role.PREDATOR if rng.randf() < predator_chance else Role.PREY


## A single-celled lineage forms a body. Eaters stay what they are, except that a predator
## becomes a lone hunter with chance lone_chance; cells that do not live by eating become plants.
static func form_body(g: PackedFloat32Array, o: int, rng: RandomNumberGenerator, lone_chance: float) -> void:
	stick(g, o)
	match role_of(g, o):
		Role.NONE:
			set_role(g, o, Role.PLANT)
		Role.PREDATOR:
			if rng.randf() < lone_chance:
				set_role(g, o, Role.LONE_HUNTER)


## Whether a role lives by hunting (lone hunters are predators too).
static func is_predator(role: int) -> bool:
	return role == Role.PREDATOR or role == Role.LONE_HUNTER


## The BODY_SIZE gene as it shows in the body: lone hunters are bigger than their genes say.
static func size_gene(g: PackedFloat32Array, o: int) -> float:
	return minf(g[o + BODY_SIZE] + LONE_SIZE, 1.0) if role_of(g, o) == Role.LONE_HUNTER else g[o + BODY_SIZE]


## From now on this lineage lives as `role`.
static func set_role(g: PackedFloat32Array, o: int, role: Role) -> void:
	g[o + ROLE] = role / ROLE_MAX
	fit_role(g, o)


## Keeps the way of life genes within what the role allows: plants live on sunlight
## with a chloroplast, prey graze on plants and microbes, predators hunt other eaters.
static func fit_role(g: PackedFloat32Array, o: int) -> void:
	var role := role_of(g, o)
	if role == Role.NONE:
		return
	g[o + CHEMO] = 0.0
	if role == Role.PLANT:
		g[o + PHOTO] = maxf(g[o + PHOTO], ROLE_FOOD)
		g[o + HETERO] = 0.0
		g[o + OXYGENIC] = 1.0
		g[o + PLASTID] = 1.0
		return
	g[o + HETERO] = maxf(g[o + HETERO], ROLE_FOOD)
	g[o + PHOTO] = 0.0
	g[o + OXYGENIC] = 0.0
	g[o + PLASTID] = 0.0
	g[o + VASCULAR] = 0.0
	g[o + DIET] = maxf(g[o + DIET], PREDATOR_DIET) if is_predator(role) else 0.0


## The first microbe: a chemosynthetic vent dweller adapted to its birthplace.
static func founder(g: PackedFloat32Array, o: int, rng: RandomNumberGenerator,
		temp_k: float, habitat: float) -> void:
	g[o + TEMP_OPT] = temp_opt_gene(temp_k)
	g[o + TEMP_TOL] = 0.3
	g[o + MOIST_OPT] = 1.0
	g[o + MOIST_TOL] = 0.3
	g[o + SALT_OPT] = 1.0
	g[o + HABITAT_OPT] = habitat
	g[o + HABITAT_TOL] = 0.3
	g[o + UV_TOL] = 0.2
	g[o + CHEMO] = 1.0
	g[o + PHOTO] = 0.0
	g[o + HETERO] = 0.0
	g[o + AEROBIC] = 0.0
	g[o + BODY_SIZE] = 0.02
	g[o + REPRO] = 0.6
	g[o + DISPERSAL] = 0.5
	g[o + DIET] = 0.0
	g[o + SYMMETRY] = rng.randf() * 0.2
	g[o + SEGMENTS] = rng.randf() * 0.1
	g[o + LIMBS] = 0.0
	g[o + PIGMENT] = 0.05 + 0.15 * rng.randf()
	g[o + OXYGENIC] = 0.0
	g[o + EUKARYOTE] = 0.0
	g[o + PLASTID] = 0.0
	g[o + VASCULAR] = 0.0
	for k in range(SPIKES, SIZE):
		g[o + k] = 0.0


## One-line plain description of a genome, for tooltips and the tree.
static func describe(g: PackedFloat32Array, o: int) -> String:
	var sh := metabolism_shares(g, o)
	var euk: bool = g[o + EUKARYOTE] > 0.5
	var food := "chemosynthetic"
	if sh.y >= sh.x and sh.y >= sh.z:
		if g[o + PLASTID] > 0.5:
			food = "land plant" if g[o + VASCULAR] > 0.5 and g[o + HABITAT_OPT] > 0.55 else "alga"
		elif g[o + OXYGENIC] > 0.5:
			food = "oxygen-producing (cyanobacteria-like)"
		else:
			food = "photosynthetic (no oxygen)"
	elif sh.z > sh.x:
		food = "heterotroph"
	var hab := g[o + HABITAT_OPT]
	var where := "open ocean"
	if hab > 0.55:
		where = "land"
	elif hab > 0.25:
		where = "coastal seas"
	return "%s%s%s, %s, %.0f °C ±%.0f, %s" % [
		"aerobic " if g[o + AEROBIC] > 0.5 else "", "complex-cell " if euk and g[o + PLASTID] <= 0.5 else "",
		food, where, temp_opt_k(g[o + TEMP_OPT]) - 273.15, temp_tol_k(g[o + TEMP_TOL]),
		_fmt_size(body_size_m(size_gene(g, o)))]


static func _fmt_size(m: float) -> String:
	if m < 1.0e-3:
		return "%.0f µm" % (m * 1.0e6)
	if m < 1.0:
		return "%.0f mm" % (m * 1.0e3)
	return "%.1f m" % m
