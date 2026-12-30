extends RefCounted
## Species personality: an inherited trait sheet, the planet's state at birth,
## and the text and image fields built from them.
##
## A species' sheet is derived once, when the species is born, from its founder
## genome. It starts as a copy of the parent's sheet: a slot only changes when
## the genes behind it move past a tier boundary by more than MARGIN, and an
## unchanged slot keeps the parent's wording. So a daughter reads like her
## mother with one or two things added or changed (the "innovations").
##
## Nothing here uses the simulation RNG: cosmetic choices are seeded by
## hash([species id, slot]), so history is unchanged by describing it.
##
## Sheet (a Dictionary stored in SpeciesRegistry.traits[id]):
##   tiers    {slot: int}       discrete steps of the genes (see TIERS)
##   words    {slot: String}    chosen wording for composite slots
##   keys     {slot: String}    what the wording was chosen for
##   accent   String            accent colour name (from the display hue)
##   hue      float             hue the accent was named for
##   innovations Array[String]  what is new compared with the parent
##   changed  Array[String]     slots whose tier differs from the parent's

const Genome = preload("res://scripts/life/genome.gd")
const BodyFeatures = preload("res://scripts/life/body_features.gd")
const HistoryGraph = preload("res://scripts/life/history_graph.gd")

## Gene steps further than this past a tier boundary are needed to change tier.
const MARGIN := 0.05

## Layout of SpeciesRegistry.birth_env (a block of BIRTH_SIZE floats per species).
enum {
	B_TEMP_K, B_ICE, B_UV, B_LIGHT, B_MOIST, B_HABITAT, B_DEPTH_KM, B_ELEV_KM, B_VENT,
	B_LAT, B_NUTRIENTS, B_O2, B_T_GLOBAL_K, B_ICE_SHARE, B_LAND_SHARE, B_SPECIES, B_MASS_EXT,
	B_POOL,   # 1: life itself began here, in a tide pool
}
const BIRTH_SIZE := 18

## Tier slots: [genes thresholds]. Tier i is value < THR[i], the last is above all.
const THR := {
	"scale": [0.25, 0.5, 0.65, 0.8, 0.9],
	"symmetry": [0.33, 0.66],
	"segments": [0.33, 0.66],
	"limbs": [0.33, 0.66],
	"pigment": [0.33, 0.66],
	"medium": [0.2, 0.5, 0.8],
	"climate": [0.27, 0.49, 0.66],
	"hardiness": [0.3, 0.6],
	"repro": [0.35, 0.7],
	"dispersal": [0.35, 0.7],
	"uv": [0.33, 0.66],
	"aerobic": [0.5],
	# Body features: 0 none, 1 modest, 2 pronounced (tail and coat: see their wording).
	"spikes": [0.33, 0.66],
	"wings": [0.33, 0.66],
	"fangs": [0.33, 0.66],
	"neck": [0.33, 0.66],
	"shell": [0.33, 0.66],
	"horns": [0.33, 0.66],
	"tail": [0.33, 0.66],
	"coat": [0.33, 0.66],
}
## Scales from which body-plan features (symmetry, segments, limbs) are described.
const MULTICELLULAR := 2

const SCALE_NAMES := ["single-celled", "colonial", "tiny multicellular", "small", "medium-sized", "large"]
const SCALE_SIZES := ["a few micrometres", "up to a millimetre", "a few millimetres", "a few centimetres",
		"10-25 cm", "over 25 cm"]
const TROPHIC_NAMES := ["chemosynthetic", "photosynthetic", "heterotrophic"]
## By Genome.Role; "" = a cell that does not live by eating.
const ROLE_NAMES := ["", "plant", "prey animal", "predator", "lone hunter"]
const CELL_ROLE_NAMES := ["", "plant", "prey cell", "predator cell", "lone hunter"]
const CLIMATE_NAMES := ["cold-water", "temperate", "warm-water", "heat-loving"]
const MEDIUM_NAMES := ["open-water", "shallow-water", "land", "highland"]


# --- Public: derive a sheet -----------------------------------------------------

## Fills reg.traits[id] for a species that was just added (genome and parent are
## already in the registry). birth_env is already stored.
static func derive(reg, id: int) -> void:
	var o := id * Genome.SIZE
	var g: PackedFloat32Array = reg.founder_genome
	var p: int = reg.parent[id]
	var psheet: Dictionary = reg.traits[p] if p >= 0 and p < reg.traits.size() else {}
	var ptiers: Dictionary = psheet.get("tiers", {})
	var sheet := {"tiers": {}, "words": {}, "keys": {}, "innovations": [], "changed": []}
	var tiers: Dictionary = sheet["tiers"]

	# Tiers, with hysteresis against the parent's.
	var vals := _slot_values(g, o)
	for slot in vals:
		tiers[slot] = _tier(float(vals[slot]), THR.get(slot, BodyFeatures.THR), int(ptiers.get(slot, -1)))
	var sh := Genome.metabolism_shares(g, o)
	var shv := [sh.x, sh.y, sh.z]
	var best := 0
	for k in 3:
		if shv[k] > shv[best]:
			best = k
	var pt := int(ptiers.get("trophic", -1))
	tiers["trophic"] = pt if pt >= 0 and float(shv[pt]) >= float(shv[best]) - 0.08 else best

	tiers["role"] = Genome.role_of(g, o)

	# Accent colour: inherited unless the hue moved far.
	var hue: float = reg.hue[id]
	var phue: float = float(psheet.get("hue", -1.0))
	if psheet.has("accent") and absf(wrapf(hue - phue + 0.5, 0.0, 1.0) - 0.5) < 0.15:
		sheet["hue"] = phue
		sheet["accent"] = psheet["accent"]
	else:
		sheet["hue"] = hue
		sheet["accent"] = _hue_name(hue)

	# Composite wording: keep the parent's when what it describes is unchanged.
	var pw: Dictionary = psheet.get("words", {})
	var pk: Dictionary = psheet.get("keys", {})
	var cosmetic: Array = []
	for slot in COMPOSITE:
		var key := _composite_key(slot, tiers, sheet)
		var opts: Array = _composite_options(slot, key)
		var word := ""
		if pk.get(slot, "") == key and pw.has(slot):
			word = pw[slot]
			# Small cosmetic drift: now and then a daughter's wording differs.
			if slot in DRIFT and opts.size() > 1 and hash([id, "drift", slot]) % 100 < DRIFT_PERCENT:
				var alt: String = opts[absi(hash([id, slot, "alt"])) % opts.size()]
				if alt != word:
					word = alt
					cosmetic.append(slot)
		else:
			word = opts[absi(hash([id, slot, key])) % opts.size()]
		sheet["keys"][slot] = key
		sheet["words"][slot] = word

	# Store the sheet first: the phrases below read this species' own tiers
	# (for example to tell fins from legs) through the registry.
	reg.traits[id] = sheet

	# What changed against the parent.
	if not ptiers.is_empty():
		var changed: Array = []
		for slot in tiers:
			if int(ptiers.get(slot, -1)) != int(tiers[slot]):
				changed.append(slot)
		sheet["changed"] = changed
		var inn := _innovations(reg, id, p, changed, ptiers, tiers)
		for slot in cosmetic:
			if inn.size() >= 2:
				break
			var word: String = sheet["words"][slot]
			match slot:
				"body":
					inn.append("reshapes into %s" % word)
				"covering":
					inn.append("develops %s" % word)
				"pattern":
					if word != "":
						inn.append("is now %s" % word)
		sheet["innovations"] = inn
	reg.traits[id] = sheet


## Gene -> slot value (a single number compared with the slot's thresholds).
static func _slot_values(g: PackedFloat32Array, o: int) -> Dictionary:
	var vals := _core_slot_values(g, o)
	for k in BodyFeatures.COUNT:
		vals[BodyFeatures.slot(k)] = g[o + Genome.FEATURE_FIRST + k]
	return vals


static func _core_slot_values(g: PackedFloat32Array, o: int) -> Dictionary:
	return {
		"scale": Genome.size_gene(g, o),
		"symmetry": g[o + Genome.SYMMETRY],
		"segments": g[o + Genome.SEGMENTS],
		"limbs": g[o + Genome.LIMBS],
		"pigment": g[o + Genome.PIGMENT],
		"medium": g[o + Genome.HABITAT_OPT],
		"climate": g[o + Genome.TEMP_OPT],
		"hardiness": (g[o + Genome.TEMP_TOL] + g[o + Genome.MOIST_TOL] + g[o + Genome.HABITAT_TOL]) / 3.0,
		"repro": g[o + Genome.REPRO],
		"dispersal": g[o + Genome.DISPERSAL],
		"uv": g[o + Genome.UV_TOL],
		"aerobic": g[o + Genome.AEROBIC],
		"spikes": g[o + Genome.SPIKES],
		"wings": g[o + Genome.WINGS],
		"fangs": g[o + Genome.FANGS],
		"neck": g[o + Genome.NECK],
		"shell": g[o + Genome.SHELL],
		"horns": g[o + Genome.HORNS],
		"tail": g[o + Genome.TAIL],
		"coat": g[o + Genome.COVERING],
	}


## Tier of value v against thresholds thr; keeps the parent's tier (when >= 0)
## unless v is more than MARGIN past one of its boundaries.
static func _tier(v: float, thr: Array, parent_tier: int) -> int:
	if parent_tier >= 0 and parent_tier <= thr.size():
		var lo := -INF if parent_tier == 0 else float(thr[parent_tier - 1]) - MARGIN
		var hi := INF if parent_tier == thr.size() else float(thr[parent_tier]) + MARGIN
		if v >= lo and v < hi:
			return parent_tier
	var t := 0
	while t < thr.size() and v >= float(thr[t]):
		t += 1
	return t


static func _hue_name(h: float) -> String:
	var names := ["red", "orange", "amber", "lime", "green", "teal", "blue", "indigo", "violet", "magenta"]
	return names[int(fposmod(h, 1.0) * names.size()) % names.size()]


## An animal with a real body and limbs, as it is drawn (AnimalArt.form_of: a swimmer or
## walker, or a star with arms): not a colony, a tube worm, a jelly or a tiny worm.
static func is_limbed_animal(tiers: Dictionary) -> bool:
	if int(tiers["trophic"]) != 2 or int(tiers["limbs"]) == 0:
		return false
	return int(tiers["scale"]) >= (3 if int(tiers["symmetry"]) == 2 else MULTICELLULAR) and int(tiers["symmetry"]) > 0


# --- Composite slots ---------------------------------------------------------------

const COMPOSITE := ["body", "covering", "pattern", "movement", "feeding", "senses", "tail"]
## Composite slots whose wording may drift cosmetically, and how often (percent).
const DRIFT := ["body", "covering", "pattern", "tail"]
const DRIFT_PERCENT := 25


static func _is_land(tiers: Dictionary) -> bool:
	return int(tiers["medium"]) >= 2


static func _composite_key(slot: String, t: Dictionary, sheet: Dictionary) -> String:
	var land := 1 if _is_land(t) else 0
	var big := 1 if int(t["scale"]) >= MULTICELLULAR else 0
	match slot:
		"body":
			return "%d|%d|%d|%d" % [t["scale"], t["trophic"], land, t["role"]]
		"covering":
			return "%d|%d|%d|%d" % [big, land, t["climate"], t["coat"]]
		"pattern":
			return "%d|%s" % [big, sheet["accent"]] if big == 1 else "0"
		"movement":
			return "%d|%d|%d|%d|%d" % [t["scale"], t["trophic"], t["limbs"], land, t["symmetry"]]
		"feeding":
			return "%d|%d|%d|%d|%d" % [t["trophic"], t["medium"], t["aerobic"], t["scale"], t["role"]]
		"senses":
			return "%d|%d|%d" % [mini(int(t["scale"]), 4), t["trophic"], t["symmetry"]]
		"tail":
			return "%d|%d|%d" % [t["tail"] if big == 1 else 0, land, t["trophic"]]
	return ""


static func _composite_options(slot: String, key: String) -> Array:
	var p := key.split("|")
	match slot:
		"body":
			var bodies := _body_options(int(p[0]), int(p[1]), p[2] == "1")
			if Genome.is_predator(int(p[3])):
				return bodies.map(func(b: String) -> String: return b.replace("grazer", "hunter").replace("grazing", "hunting"))
			return bodies
		"covering":
			return _covering_options(p[0] == "1", p[1] == "1", int(p[2]), int(p[3]))
		"pattern":
			if p[0] == "0":
				return [""]
			var a: String = p[1]
			return ["banded with %s" % a, "speckled with %s" % a, "streaked with %s" % a,
					"evenly coloured, edged in %s" % a]
		"movement":
			return _movement_options(int(p[0]), int(p[1]), int(p[2]), p[3] == "1", int(p[4]))
		"feeding":
			return _feeding_options(int(p[0]), int(p[1]), p[2] == "1", int(p[3]), int(p[4]))
		"senses":
			return _senses_options(int(p[0]), int(p[1]), int(p[2]))
		"tail":
			return _tail_options(int(p[0]), p[1] == "1", int(p[2]))
	return [""]


## scale 0..5, trophic 0 chemo / 1 photo / 2 hetero.
static func _body_options(scale: int, trophic: int, land: bool) -> Array:
	match scale:
		0:
			return [["a rod-shaped cell", "a round cell", "a spiral cell"],
					["a disc-shaped cell", "a round, bead-like cell", "a cell packed with light-catching membranes"],
					["a shapeless, flowing cell", "a cell fringed with grasping tendrils"]][trophic]
		1:
			return [["a slimy biofilm", "a crust of cells", "a thick, layered microbial mat"],
					["a layered mat of cells", "a domed, stromatolite-like mat", "a floating tangle of filaments"],
					["a creeping colony of cells", "a net of feeding filaments", "a jelly-like colony"]][trophic]
		2:
			if land:
				return [["a tufted, tube-like body hugging damp rock"],
						["a low, moss-like cushion", "a lobed, ground-hugging blade"],
						["a tiny soft-bodied crawler", "a small flat grazer"]][trophic]
			return [["a tufted, tube-like body", "a pale wormlet"],
					["a small branching frond", "a lobed, leaf-like blade"],
					["a flat grazing blob", "a tiny ciliated worm", "a soft translucent sac"]][trophic]
		3:
			if land:
				return [["a tube-dwelling body in warm mud"],
						["a creeping carpet of broad blades", "a low branching shrub-like plant"],
						["a soft-bodied crawler", "a short, segmented grazer"]][trophic]
			return [["a cluster of tubes rooted in vent rock"],
					["a broad, ribbon-like frond", "a branching bush of fronds"],
					["a soft-bodied crawler", "a jelly-bodied drifter", "a worm-like grazer"]][trophic]
		4:
			if land:
				return [["a stout tube-worm-like body"],
						["a tall, branching plant", "a stalked plant with a leafy crown"],
						["a long-bodied grazer", "an armoured crawler"]][trophic]
			return [["a stout tube-worm-like body in dense stands"],
					["a tall, leathery frond", "a kelp-like stalked canopy"],
					["a streamlined swimmer", "an armoured bottom-crawler", "a long-bodied grazer"]][trophic]
		_:
			if land:
				return [["a huge tube-like body"],
						["a towering stalked plant", "a thick-stemmed, canopy-forming plant"],
						["a big, heavy-bodied grazer", "a large, long-limbed forager"]][trophic]
			return [["a huge tube-like body in dense stands"],
					["a towering, kelp-like forest frond"],
					["a big, heavy-bodied swimmer", "a large armoured grazer"]][trophic]


## coat 0 bare, 1 scales or feathers, 2 fur (microbes have none of these).
static func _covering_options(big: bool, land: bool, climate: int, coat := 0) -> Array:
	if big and coat == 1:
		return ["a coat of overlapping scales", "a coat of hard, glossy scales"] if not land \
				else ["a coat of fine feathers", "a coat of overlapping scales", "a downy layer of feathers"]
	if big and coat == 2:
		return ["a dense, oily pelt"] if not land else ["a thick coat of fur", "a shaggy, insulating pelt"]
	if not big:
		if land:
			return [["a membrane that stays fluid in the cold"], ["a thin, gel-like coat that resists drying"],
					["a dry-proof gel coat"], ["a heat-stable, dry-proof wall"]][climate]
		return [["a lipid-rich membrane that stays fluid in the cold"], ["a thin slime sheath"],
				["a tough protein wall"], ["a heat-stable, mineral-laced wall"]][climate]
	if land:
		return [["a dense insulating fuzz", "thick, frost-hardy tissue"],
				["a waxy, moisture-sealing cuticle", "a thin, leathery skin"],
				["a thick, drought-proof cuticle", "a pale, heat-reflecting skin"],
				["a heat-reflecting crust", "a thick, baked-hard hide"]][climate]
	return [["a thick, pale insulating layer", "a dense, oily skin"],
			["a slick mucous skin", "a smooth, thin skin"],
			["a thin, smooth skin", "a loose, flexible skin"],
			["a mineral-hardened skin", "a gritty, heat-proof skin"]][climate]


static func _movement_options(scale: int, trophic: int, limbs: int, land: bool, symmetry: int) -> Array:
	if scale == 0:
		return [["swims with a single whip-like flagellum", "twitches along surfaces", "drifts on the currents"]][0] \
				if trophic != 1 else ["drifts on the currents", "floats in the sunlit water"]
	if scale == 1:
		return ["spreads in slow, creeping waves"] if trophic == 2 else ["stays put, growing outward"]
	if trophic != 2 and limbs == 0:
		return ["stays anchored in place and spreads by spores", "stays rooted, swaying in the flow"] \
				if not land else ["stays rooted in place and spreads by spores"]
	match limbs:
		0:
			return ["wriggles and undulates along the bottom", "glides on a muscular film"]
		1:
			return ["pulls itself along on stubby paddles"] if not land \
					else ["hauls itself over the ground on stubby limbs"]
		_:
			return ["swims with paired fins"] if not land else ["walks on paired legs"]


## What a species with these tiers lives as, in words ("" = no role).
static func _role_name(tiers: Dictionary) -> String:
	var names: Array = ROLE_NAMES if int(tiers.get("scale", 0)) > 0 else CELL_ROLE_NAMES
	return names[int(tiers.get("role", 0))]


static func _feeding_options(trophic: int, medium: int, aerobic: bool, scale: int, role: int) -> Array:
	var breath := " It breathes oxygen." if aerobic else ""
	if scale == 0 and role == Genome.Role.PREY:
		return ["grazes on mats of microbes." + breath, "swallows the microbes around it." + breath]
	if scale == 0 and role == Genome.Role.PREDATOR:
		return ["hunts down and swallows other eaters." + breath, "preys on the cells that graze the mats." + breath]
	if role == Genome.Role.PREY:
		return ["grazes on plants and microbes." + breath, "crops plants and mats of microbes." + breath]
	if role == Genome.Role.LONE_HUNTER:
		return ["hunts alone, strong enough to overpower any other animal." + breath,
				"lives alone and brings down other animals by sheer strength." + breath]
	if role == Genome.Role.PREDATOR:
		return ["tracks down and hunts other animals." + breath, "stalks and outwits other animals." + breath]
	match trophic:
		0:
			return ["feeds on sulphur and iron from hot, mineral-rich water." + breath,
					"lives off the chemical energy of seeping fluids." + breath]
		1:
			var where := "bright shallows" if medium <= 1 else "open ground"
			return ["harvests sunlight in the %s." % where + breath,
					"lives on sunlight, spread wide to catch it." + breath]
		_:
			return ["grazes on mats and other living things." + breath,
					"feeds on cells and the remains of other life." + breath] \
					if scale <= 3 else ["hunts and grazes on smaller life." + breath,
					"forages for living and dead food." + breath]


## tail tier 0 none, 1 short, 2 long. The shape (fan, whip, club) is cosmetic.
static func _tail_options(tier: int, land: bool, trophic: int) -> Array:
	if tier == 0:
		return [""]
	if not land:
		return ["a paddle-like fan tail", "a short, tapering tail"] if tier == 1 \
				else ["a long, beating tail fin", "a long, whip-like tail"]
	if tier == 1:
		return ["a short, stumpy tail", "a short, fan-shaped tail"]
	return ["a long, balancing whip tail", "a heavy, bone-tipped club tail", "a long, tapering tail"] if trophic == 2 \
			else ["a long, balancing whip tail", "a heavy club tail"]


static func _senses_options(scale: int, trophic: int, symmetry: int) -> Array:
	if scale <= 1:
		return ["senses chemical gradients"]
	if trophic == 1:
		return ["turns toward the light"]
	if scale == 2:
		return ["feels the water with sensitive hairs"]
	if symmetry == 2:
		return ["has light-sensitive eyespots", "has a pair of simple eyes"] if scale >= 3 \
				else ["feels its way with sensitive hairs"]
	return ["senses touch and light across its whole surface"]


# --- Innovations -----------------------------------------------------------------

## What is new against the parent: phrases for the changed tiers whose genes moved
## most (at most 2), tied to the birth conditions where that makes sense.
static func _innovations(reg, id: int, parent: int, changed: Array, ptiers: Dictionary,
		tiers: Dictionary) -> Array:
	var g: PackedFloat32Array = reg.founder_genome
	var o := id * Genome.SIZE
	var po := parent * Genome.SIZE
	var cand: Array = []   # [score, phrase]
	var stuck := g[o + Genome.STICKY] > 0.5 and g[po + Genome.STICKY] < 0.5
	if stuck:
		cand.append([INF, "keeps its cells stuck together when they divide, forming a body" \
				+ ("" if int(tiers["role"]) == 0 else ", and lives as a " + _role_name(tiers))])
	for slot in changed:
		if stuck and slot in ["scale", "trophic"]:
			continue   # Said above
		var phrase := _tier_phrase(slot, int(ptiers.get(slot, 0)), int(tiers[slot]), reg, id)
		if phrase == "":
			continue
		cand.append([_slot_shift(slot, g, o, po), phrase])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out: Array = []
	for c in cand.slice(0, 2):
		out.append(c[1])
	if out.is_empty():
		var minor := _minor_change(g, o, po, reg, id)
		if minor != "":
			out.append(minor)
	return out


static func _slot_shift(slot: String, g: PackedFloat32Array, o: int, po: int) -> float:
	var a := _slot_values(g, o)
	var b := _slot_values(g, po)
	if slot in a:
		return absf(float(a[slot]) - float(b[slot]))
	return 0.05   # trophic: no single gene


## The gene (outside the tier slots) that moved most, as a small refinement.
static func _minor_change(g: PackedFloat32Array, o: int, po: int, reg, id: int) -> String:
	var best := -1
	var best_s := 0.0
	# Body-feature genes only count for bodies big enough to carry them.
	var kmax := Genome.STICKY if int(reg.traits[id]["tiers"]["scale"]) >= MULTICELLULAR else Genome.SPIKES
	for k in kmax:
		var d := g[o + k] - g[po + k]
		var s: float = Genome.DISTANCE_WEIGHTS[k] * d * d
		if s > best_s:
			best_s = s
			best = k
	if best < 0:
		return ""
	var up := g[o + best] > g[po + best]
	if best >= Genome.FEATURE_FIRST:
		var nm := BodyFeatures.lower_name(best - Genome.FEATURE_FIRST)
		return "develops its %s further" % nm if up else "reduces its %s" % nm
	var b: PackedFloat32Array = reg.birth_env
	var bo: int = id * BIRTH_SIZE
	match best:
		Genome.TEMP_OPT:
			return "tolerates warmer water" if up else "adapts a little further to the cold"
		Genome.TEMP_TOL:
			return "copes with a wider range of temperatures" if up else "becomes a finer temperature specialist"
		Genome.MOIST_OPT, Genome.MOIST_TOL:
			return "needs less moisture" if (best == Genome.MOIST_OPT) == (not up) else "does better in damp places"
		Genome.SALT_OPT:
			return "tolerates fresher water" if not up else "keeps to salty water"
		Genome.HABITAT_OPT, Genome.HABITAT_TOL:
			return "ranges closer to the shore" if up else "keeps to deeper water"
		Genome.UV_TOL:
			return "builds up UV-screening pigments" if up else "drops its UV protection in a shielded world"
		Genome.CHEMO:
			return "leans more on mineral energy" if up else "leans less on mineral energy"
		Genome.PHOTO:
			return "gets more of its energy from light" if up else "gets less of its energy from light"
		Genome.HETERO:
			return "begins to supplement its diet with other life" if up else "eats less other life"
		Genome.BODY_SIZE:
			return "grows bigger" if up else "stays smaller"
		Genome.REPRO:
			return "breeds faster" if up else "breeds more slowly"
		Genome.DISPERSAL:
			return "spreads further afield" if up else "stays closer to home"
		Genome.PIGMENT:
			return "darkens" if up else "pales"
		Genome.SPIKES:
			return "grows its spines longer" if up else "blunts its spines"
		Genome.WINGS:
			return "stretches its wings wider" if up else "lets its wings shrink"
		Genome.FANGS:
			return "sharpens its teeth" if up else "wears its teeth down"
		Genome.NECK:
			return "lengthens its neck" if up else "shortens its neck"
		Genome.SHELL:
			return "thickens its armour" if up else "thins its armour"
		Genome.HORNS:
			return "grows its horns longer" if up else "trims its horns"
		Genome.TAIL:
			return "lengthens its tail" if up else "shortens its tail"
		Genome.COVERING:
			return "thickens its coat" if up else "thins its coat"
	return ""


static func _tier_phrase(slot: String, from: int, to: int, reg, id: int) -> String:
	if slot.begins_with("f_"):
		if int(reg.traits[id]["tiers"]["scale"]) < MULTICELLULAR:
			return ""   # Microbes have no such body parts
		for k in BodyFeatures.COUNT:
			if BodyFeatures.slot(k) == slot:
				return BodyFeatures.phrase(k, to)
		return ""
	var b: PackedFloat32Array = reg.birth_env
	var bo: int = id * BIRTH_SIZE
	var up := to > from
	var land := to >= 2 if slot == "medium" else false
	match slot:
		"scale":
			if up:
				return "grows into a %s form (%s)" % [SCALE_NAMES[to], SCALE_SIZES[to]]
			return "shrinks to a %s form (%s)" % [SCALE_NAMES[to], SCALE_SIZES[to]]
		"trophic":
			return ["turns back to mineral energy", "learns to live on sunlight",
					"turns to feeding on other life"][to]
		"symmetry":
			return ["loses its regular symmetry", "takes on a radial, wheel-like body plan",
					"takes on a bilateral, head-and-tail body plan"][to]
		"segments":
			return ["loses its body segments", "grows a few repeating segments",
					"builds its body from many repeating segments"][to]
		"limbs":
			var water := not _tier_is_land(reg, id)
			return ["loses its limbs",
					"grows stubby paddles" if water else "grows stubby limbs for hauling over the ground",
					"grows paired fins" if water else "grows paired legs"][to]
		"pigment":
			if to == 2:
				return "darkens into a deep UV-screening pigment" if b[bo + B_UV] > 0.5 \
						else "darkens into a protective pigment"
			if to == 0:
				return "turns pale to catch scarce light" if b[bo + B_LIGHT] < 0.6 else "loses its pigment"
			return "takes on a light tint"
		"medium":
			return ["moves back to open water", "settles the sunlit shallows",
					"comes ashore onto land", "climbs into the highlands"][to]
		"climate":
			if to == 0 and b[bo + B_ICE] > 0.3:
				return "adapts to the freezing shallows with a pale insulating layer"
			return ["adapts to the cold", "settles into mild temperatures", "tolerates warm water",
					"thrives in near-boiling heat"][to]
		"hardiness":
			return ["becomes a narrow specialist", "becomes more adaptable", "becomes a tough generalist"][to]
		"repro":
			return ["breeds slowly, in small numbers", "breeds at a moderate pace",
					"breeds in vast numbers"][to]
		"dispersal":
			return ["stays close to home", "drifts further afield", "ranges widely"][to]
		"uv":
			return ["gives up its UV defences", "builds moderate UV defences", "hardens itself against UV"][to]
		"aerobic":
			return ["gives up breathing oxygen", "learns to breathe oxygen"][to]
		"spikes", "wings", "fangs", "neck", "shell", "horns", "tail", "coat":
			if int(reg.traits[id]["tiers"]["scale"]) < MULTICELLULAR:
				return ""   # Microbes have no such body parts
			return _feature_phrase(slot, to, _tier_is_land(reg, id))
	return ""


## Innovation text for a body feature that moved to tier `to`.
static func _feature_phrase(slot: String, to: int, land: bool) -> String:
	match slot:
		"spikes":
			return ["loses its spikes", "sprouts a row of sharp spines", "bristles with long, defensive spikes"][to]
		"wings":
			return ["loses its wings",
					"grows gliding flaps" if land else "grows broad, wing-like fins",
					"grows true wings and takes to the air" if land else "grows great wing-like fins that skim the water"][to]
		"fangs":
			return ["loses its fangs", "grows sharp little teeth", "grows long, piercing fangs"][to]
		"neck":
			return ["shortens its neck", "stretches out a longer neck", "grows a very long neck to reach what others can't"][to]
		"shell":
			return ["sheds its shell", "grows protective plates", "encases itself in a heavy shell"][to]
		"horns":
			return ["loses its horns", "grows small horns", "grows large, branching horns"][to]
		"tail":
			return ["loses its tail", "grows a short tail", "grows a long tail"][to]
		"coat":
			return ["goes bare-skinned", "grows a coat of scales or feathers" if land else "grows a coat of scales",
					"grows a thick, insulating coat of fur" if land else "grows a dense, oily pelt"][to]
	return ""


static func _tier_is_land(reg, id: int) -> bool:
	return _is_land(reg.traits[id]["tiers"])


# --- Text ------------------------------------------------------------------------

static func _a(s: String) -> String:
	return s


## Four sections, each a short paragraph: appearance, life, habitat, origin.
static func profile(reg, id: int) -> Dictionary:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	if sh.is_empty():
		return {"appearance": "", "life": "", "habitat": "", "origin": ""}
	var t: Dictionary = sh["tiers"]
	var w: Dictionary = sh["words"]
	var big := int(t["scale"]) >= MULTICELLULAR
	var land := _is_land(t)

	# Appearance
	var fg: PackedFloat32Array = reg.founder_genome
	var app := "%s, about %s %s." % [_cap(w["body"]), Genome._fmt_size(Genome.body_size_m(Genome.size_gene(fg, id * Genome.SIZE))),
			"across" if not big else "long"]
	var detail := PackedStringArray()
	detail.append("covered in %s" % w["covering"])
	detail.append("coloured %s" % _colour(sh, t))
	if w["pattern"] != "":
		detail.append(w["pattern"])
	app += " It is " + _join(detail) + "."
	if big:
		var plan := PackedStringArray()
		plan.append(["an irregular body", "a radially symmetrical body", "a bilaterally symmetrical body"][int(t["symmetry"])])
		if int(t["segments"]) > 0:
			plan.append(["", "a few body segments", "a body of many segments"][int(t["segments"])])
		if int(t["limbs"]) > 0:
			plan.append(["", "stubby limbs" if land else "stubby paddles", "paired legs" if land else "paired fins"][int(t["limbs"])])
		app += " It has " + _join(plan) + "."
		var feats := _features(sh, t, land)
		if not feats.is_empty():
			app += " It also has " + _join(feats) + "."

	# Way of life
	var role: String = _role_name(t)
	var life := "" if role == "" else "It is a %s. " % role
	life += _cap(String(w["feeding"]))
	life += " It " + String(w["movement"]) + ", and " + String(w["senses"]) + "."
	life += " " + _lifestyle(t)

	# Habitat
	var hab := _habitat(sh, id, reg)

	# Origin
	var origin := _origin(reg, id)
	return {"appearance": app, "life": life, "habitat": hab, "origin": origin}


## Noun phrases for the body features this species has (none for microbes).
static func _features(sh: Dictionary, t: Dictionary, land: bool) -> PackedStringArray:
	var out := PackedStringArray()
	if int(t["scale"]) < MULTICELLULAR:
		return out
	var tier_words := {
		"neck": ["", "a long neck", "a very long neck"],
		"shell": ["", "protective plates", "a heavy shell"],
		"spikes": ["", "a row of spines", "long defensive spikes"],
		"horns": ["", "small horns", "large, branching horns"],
		"fangs": ["", "sharp little teeth", "long piercing fangs"],
		"wings": ["", "gliding flaps" if land else "broad wing-like fins", "true wings" if land else "great wing-like fins"],
	}
	for slot in ["neck", "shell", "spikes", "horns", "fangs", "wings"]:
		var w: String = tier_words[slot][int(t[slot])]
		if w != "":
			out.append(w)
	var tail: String = sh.get("words", {}).get("tail", "")
	if tail != "":
		out.append(tail)
	for k in BodyFeatures.COUNT:
		var tt := int(t.get(BodyFeatures.slot(k), 0))
		if tt > 0:
			out.append(BodyFeatures.noun(k, tt))
	return out


## One or two lines for tooltips.
static func summary(reg, id: int) -> String:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	if sh.is_empty():
		return ""
	var t: Dictionary = sh["tiers"]
	var w: Dictionary = sh["words"]
	var role: String = _role_name(t)
	return "%s%s %s: %s, %s. %s" % [
			"" if role == "" else "[%s] " % _cap(role), _cap(CLIMATE_NAMES[int(t["climate"])]), MEDIUM_NAMES[int(t["medium"])],
			w["body"], _colour(sh, t), _cap(String(w["feeding"]).split(".")[0]) + "."]


## "New: ..." line for tooltips, empty for an origin of life.
static func innovation_line(reg, id: int) -> String:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	var inn: Array = sh.get("innovations", [])
	if inn.is_empty():
		return ""
	return "New: " + " and ".join(PackedStringArray(inn))


static func _colour(sh: Dictionary, t: Dictionary) -> String:
	var base: String = [["rust-red", "oxide-orange", "sulphur-yellow"], ["green", "olive-green", "gold-green"],
			["cream", "pinkish-grey", "pearly"]][int(t["trophic"])][hash([sh["accent"], t["trophic"]]) % 3]
	var c: String = ["pale " + base, base, "deep " + base][int(t["pigment"])]
	if int(t["scale"]) < MULTICELLULAR and not (int(t["trophic"]) == 1 and sh["accent"] == "green"):
		c += " with a faint %s tint" % sh["accent"]
	return c


static func _lifestyle(t: Dictionary) -> String:
	var r: String = ["It breeds slowly, in small numbers",
			"It breeds at a steady pace",
			"It breeds fast and in vast numbers"][int(t["repro"])]
	var d: String = ["staying close to home", "drifting further afield", "ranging widely"][int(t["dispersal"])]
	var h: String = ["a narrow specialist", "reasonably adaptable", "a tough generalist"][int(t["hardiness"])]
	return "%s, %s; it is %s." % [r, d, h]


static func _habitat(sh: Dictionary, id: int, reg) -> String:
	var t: Dictionary = sh["tiers"]
	var g: PackedFloat32Array = reg.founder_genome
	var o := id * Genome.SIZE
	var temp_c := Genome.temp_opt_k(g[o + Genome.TEMP_OPT]) - 273.15
	var tol := Genome.temp_tol_k(g[o + Genome.TEMP_TOL])
	var hab := g[o + Genome.HABITAT_OPT]
	var zone := "far from any shore"
	for z in [[0.1, "far from any shore"], [0.25, "in the open sea"], [0.42, "over the continental shelf"],
			[0.55, "along the shoreline"], [0.7, "on the lowlands"], [2.0, "in the uplands"]]:
		if hab < float(z[0]):
			zone = z[1]
			break
	var s := "A %s species of %s, happiest at about %.0f °C (it copes with roughly ±%.0f)." % [
			CLIMATE_NAMES[int(t["climate"])], MEDIUM_NAMES[int(t["medium"])], temp_c, tol]
	s += " It lives %s" % zone
	var salt := g[o + Genome.SALT_OPT]
	if int(t["medium"]) <= 1:
		s += ", in %s water" % ("salt" if salt > 0.7 else ("brackish" if salt > 0.3 else "fresh"))
	else:
		s += ", on %s ground" % ("damp" if g[o + Genome.MOIST_OPT] > 0.6 else "dry")
	s += "."
	if int(t["uv"]) == 2:
		s += " It is well defended against ultraviolet light."
	return s


static func _origin(reg, id: int) -> String:
	var sh: Dictionary = reg.traits[id]
	var p: int = reg.parent[id]
	var b: PackedFloat32Array = reg.birth_env
	var bo := id * BIRTH_SIZE
	if b.size() < bo + BIRTH_SIZE:
		return ""
	var when: String = HistoryGraph.fmt_years(reg.origin_year[id])
	var lat := b[bo + B_LAT]
	var where := _place(b, bo)
	var world := _world(b, bo)
	var s := ""
	if p < 0:
		s = "Life began at %s %s, %.0f°%s%s." % [when, where, absf(lat), "N" if lat >= 0.0 else "S", world]
		if b[bo + B_POOL] > 0.5:
			s += " Molecules crowded together as the pool dried and joined into a thread that could copy itself."
		return s
	s = "Split from %s at %s %s, %.0f°%s%s." % [reg.name_of(p), when, where, absf(lat), "N" if lat >= 0.0 else "S", world]
	var inn: Array = sh.get("innovations", [])
	if inn.is_empty():
		s += " It is much like its ancestor."
	else:
		s += " It keeps its ancestor's overall form but " + " and ".join(PackedStringArray(inn)) + "."
	return s


static func _place(b: PackedFloat32Array, bo: int) -> String:
	var elev := b[bo + B_ELEV_KM]
	if b[bo + B_POOL] > 0.5:
		return "in a tide pool"
	if b[bo + B_VENT] >= 0.25 and elev < 0.0:
		return "near a hydrothermal vent"
	if elev >= 0.0:
		if elev > 2.0:
			return "high in the mountains"
		if b[bo + B_ICE] > 0.5:
			return "on an ice-bound coast"
		return "on %s land" % ("damp" if b[bo + B_MOIST] > 0.5 else "dry")
	if b[bo + B_DEPTH_KM] < 0.15:
		return "in sunlit shallows"
	if b[bo + B_DEPTH_KM] < 1.0:
		return "on the continental shelf"
	return "in the deep sea"


static func _world(b: PackedFloat32Array, bo: int) -> String:
	var parts := PackedStringArray()
	if b[bo + B_MASS_EXT] > 0.5:
		parts.append("in the aftermath of a mass extinction")
	var o2 := b[bo + B_O2]
	if o2 < 0.3:
		parts.append("in air with almost no free oxygen")
	elif o2 < 5.0:
		parts.append("in air with little oxygen (%.1f%%)" % o2)
	else:
		parts.append("in air with %.0f%% oxygen" % o2)
	if b[bo + B_ICE_SHARE] > 0.35:
		parts.append("while ice sheets spread across the world")
	elif b[bo + B_T_GLOBAL_K] > 303.0:
		parts.append("in a hot greenhouse world")
	if b[bo + B_UV] > 1.0 and b[bo + B_ELEV_KM] >= 0.0:
		parts.append("under harsh ultraviolet light")
	if parts.is_empty():
		return ""
	return ", " + ", ".join(parts)


static func _cap(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else s


static func _join(items: PackedStringArray) -> String:
	var a: Array = []
	for i in items:
		if i != "":
			a.append(i)
	if a.size() <= 1:
		return "".join(PackedStringArray(a))
	return ", ".join(PackedStringArray(a.slice(0, a.size() - 1))) + " and " + a[a.size() - 1]


# --- Image fields and AI prompt ------------------------------------------------------------

## Structured fields for an image or 3D model generator.
static func visual_fields(reg, id: int) -> Dictionary:
	var sh: Dictionary = reg.traits[id] if id < reg.traits.size() else {}
	if sh.is_empty():
		return {}
	var t: Dictionary = sh["tiers"]
	var w: Dictionary = sh["words"]
	var land := _is_land(t)
	var b: PackedFloat32Array = reg.birth_env
	var bo := id * BIRTH_SIZE
	var setting := _place(b, bo)
	var light := "dim, blue-green underwater light"
	if land:
		light = "harsh, bright sunlight" if b[bo + B_UV] > 1.0 else "soft daylight"
	elif t["medium"] == 1 or b[bo + B_POOL] > 0.5:
		light = "bright, rippling shallow-water light"
	elif t["medium"] == 0 and b[bo + B_VENT] >= 0.25:
		light = "darkness lit only by the glow of hot vent fluid"
	return {
		"subject": String(w["body"]),
		"scale": "%s (%s)" % [SCALE_NAMES[int(t["scale"])], SCALE_SIZES[int(t["scale"])]],
		"form": {"symmetry": ["irregular", "radial", "bilateral"][int(t["symmetry"])],
				"segments": ["none", "few", "many"][int(t["segments"])],
				"limbs": ["none", "stubby paddles" if not land else "stubby limbs", "paired fins" if not land else "paired legs"][int(t["limbs"])]},
		"covering": String(w["covering"]),
		"colours": _colour(sh, t),
		"accent": String(sh["accent"]),
		"pattern": String(w["pattern"]),
		"features": Array(_features(sh, t, land)),
		"movement": String(w["movement"]),
		"setting": setting,
		"lighting": light,
		"habitat": "%s %s" % [CLIMATE_NAMES[int(t["climate"])], MEDIUM_NAMES[int(t["medium"])]],
		"lineage_new": sh.get("innovations", []),
	}


## A self-contained prompt that asks a language model for richer prose from the
## sheet. The result can be stored in reg.ai_prose[id].
static func ai_prompt(reg, id: int) -> String:
	var lines := PackedStringArray()
	lines.append("You describe a fictional species from an evolution simulator. Keep the description grounded in the facts below.")
	var p: int = reg.parent[id]
	if p >= 0 and p < reg.traits.size():
		var pp := profile(reg, p)
		lines.append("")
		lines.append("ANCESTOR (%s):" % reg.name_of(p))
		lines.append(pp["appearance"] + " " + pp["life"])
		if reg.ai_prose.size() > p and reg.ai_prose[p] != "":
			lines.append("Existing prose for the ancestor: " + reg.ai_prose[p])
	var pr := profile(reg, id)
	lines.append("")
	lines.append("THE SPECIES (%s):" % reg.name_of(id))
	for k in ["appearance", "life", "habitat", "origin"]:
		lines.append("%s: %s" % [_cap(k), pr[k]])
	lines.append("")
	lines.append("Write 3-4 sentences. Keep the ancestor's overall look and show clearly what is new. Stay visual: shape, colour, texture, size and setting. Do not invent traits that contradict the facts.")
	return "\n".join(lines)
