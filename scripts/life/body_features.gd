extends RefCounted
## The data-driven body features: 30 more heritable traits beyond the hand-coded
## eight (spikes, wings, fangs, neck, shell, horns, tail, insulation).
##
## Each feature is one gene (0..1) and one row of LIST. A row says how the trait
## is worded (tier 1 and tier 2 nouns, what "gaining" and "losing" it reads like),
## where and how it is drawn (anchor, shape, colour, size) and what it does for
## fitness (effects: channel -> benefit per unit of gene; negative = cost).
##
## Fitness channels (summed over all features, scaled by the body-size gate and
## BiosphereConfig.trait_strength, see Biosphere._grow_tiles):
##   W      competitive weight                H      energy, scaled by the heterotroph share
##   E      energy (flat; negative = upkeep)  P      energy, scaled by the photosynthesis share
##   LAND   capacity on land and shore        SEAS   share of the seasonal temperature swing absorbed
##   SEA    capacity in open water            COLD   capacity in the cold
##   WARM   capacity in warm places           DRY    capacity where it is dry
##   UV     UV dose blocked                   G      growth rate
##
## Nothing here uses the simulation RNG.

enum { W, E, LAND, SEA, COLD, WARM, DRY, UV, G, H, P, SEAS }
const CHANNELS := 12

## [key, name, tier-1 noun, tier-2 noun, gain-1, gain-2, loss, anchor, shape, colour, size, effects]
## anchors: head_top head_front jaw head_back eye back flank belly front tail_end body
## shapes: spike blob fin whisker dots ring comb zig curl trunk pincer slits none
const LIST := [
	["claws", "Claws", "sharp claws", "long, hooked claws", "grows sharp claws", "grows long, hooked claws", "loses its claws",
			"front", "spike", "bone", 0.6, {W: 0.15, H: 0.12, E: -0.02}],
	["tusks", "Tusks", "short tusks", "long, curving tusks", "grows short tusks", "grows long, curving tusks", "loses its tusks",
			"jaw", "spike", "bone", 1.0, {W: 0.2, E: -0.03}],
	["stinger", "Stinger", "a small stinger", "a long, barbed stinger", "grows a small stinger", "grows a long, barbed stinger", "loses its stinger",
			"tail_end", "spike", "yellow", 1.2, {W: 0.25, H: 0.1, E: -0.04}],
	["venom", "Venom glands", "venom glands", "swollen venom glands", "develops venom glands", "swells its venom glands", "loses its venom",
			"jaw", "blob", "green", 0.8, {W: 0.25, H: 0.15, E: -0.05}],
	["crest", "Crest", "a low crest", "a tall, bright crest", "grows a low crest", "grows a tall, bright crest", "loses its crest",
			"head_top", "fin", "red", 1.0, {W: 0.1, E: -0.02}],
	["sail", "Dorsal sail", "a low back fin", "a great dorsal sail", "grows a low back fin", "raises a great dorsal sail", "loses its back fin",
			"back", "fin", "orange", 1.4, {WARM: 0.2, COLD: -0.1, E: -0.03}],
	["webbed", "Webbed feet", "webbed feet", "broad, webbed feet", "grows webbing between its toes", "grows broad, webbed feet", "loses its webbing",
			"front", "fin", "light", 0.8, {SEA: 0.12, LAND: -0.04}],
	["flippers", "Flippers", "short flippers", "long flippers", "grows short flippers", "grows long flippers", "loses its flippers",
			"flank", "fin", "dark", 1.2, {SEA: 0.25, LAND: -0.2}],
	["gills", "Gills", "feathery gills", "large, frilled gills", "grows feathery gills", "grows large, frilled gills", "loses its gills",
			"head_back", "slits", "red", 1.0, {SEA: 0.2, LAND: -0.25}],
	["lungs", "Lungs", "simple lungs", "deep, efficient lungs", "develops simple lungs", "develops deep, efficient lungs", "loses its lungs",
			"flank", "blob", "pink", 0.9, {LAND: 0.2, SEA: -0.1}],
	["antennae", "Antennae", "short antennae", "long, feathery antennae", "grows short antennae", "grows long, feathery antennae", "loses its antennae",
			"head_top", "whisker", "dark", 1.2, {E: 0.03}],
	["compound_eyes", "Compound eyes", "compound eyes", "large compound eyes", "develops compound eyes", "enlarges its compound eyes", "loses its compound eyes",
			"eye", "blob", "dark", 1.0, {H: 0.1, E: -0.03}],
	["echolocation", "Echolocation", "a faint sonar sense", "sharp echolocation", "learns to sense by sound", "sharpens its sonar into echolocation", "loses its sonar",
			"head_front", "ring", "cyan", 1.0, {SEA: 0.1, H: 0.15, E: -0.04}],
	["electric", "Electric organ", "weak electric organs", "powerful electric organs", "develops weak electric organs", "develops powerful electric organs", "loses its electric organs",
			"flank", "zig", "yellow", 1.0, {W: 0.2, H: 0.15, SEA: 0.08, E: -0.05}],
	["glow", "Bioluminescence", "glowing spots", "a bright, glowing body", "starts to glow", "glows brightly", "stops glowing",
			"body", "dots", "cyan", 1.0, {SEA: 0.1, H: 0.1, E: -0.03}],
	["camouflage", "Camouflage", "a mottled pattern", "near-perfect camouflage", "takes on a mottled pattern", "develops near-perfect camouflage", "loses its camouflage",
			"body", "dots", "dark", 1.0, {W: 0.15, E: -0.03}],
	["blubber", "Blubber", "a layer of fat", "thick blubber", "lays down a layer of fat", "grows thick blubber", "sheds its blubber",
			"belly", "blob", "pink", 1.0, {COLD: 0.3, WARM: -0.15, SEA: 0.05}],
	["digging", "Digging claws", "digging claws", "broad, powerful digging claws", "grows digging claws", "grows broad, powerful digging claws", "loses its digging claws",
			"front", "spike", "dark", 0.9, {DRY: 0.2, LAND: 0.05, E: -0.02}],
	["hibernation", "Hibernation", "a slow winter torpor", "deep hibernation", "slows down through the winter", "learns to hibernate", "stops hibernating",
			"body", "none", "dark", 1.0, {SEAS: 0.3, G: -0.1}],
	["hump", "Water store", "a small fat hump", "a large water-storing hump", "grows a small fat hump", "grows a large water-storing hump", "loses its hump",
			"back", "blob", "light", 1.2, {DRY: 0.3, E: -0.04}],
	["ears", "Big ears", "large ears", "huge, heat-shedding ears", "grows large ears", "grows huge, heat-shedding ears", "loses its large ears",
			"head_top", "blob", "pink", 1.2, {WARM: 0.2, E: -0.02}],
	["hide", "Thick hide", "a tough hide", "a thick, armoured hide", "toughens its hide", "grows a thick, armoured hide", "thins its hide",
			"body", "dots", "dark", 0.8, {W: 0.2, COLD: 0.1, G: -0.1}],
	["filter", "Filter mouth", "a fringed, filtering mouth", "great filtering plates", "grows a fringed mouth for filtering food", "grows great filtering plates", "loses its filter",
			"jaw", "comb", "white", 1.0, {SEA: 0.15, H: 0.05, E: -0.02}],
	["trunk", "Trunk", "a short, grasping snout", "a long, grasping trunk", "grows a short, grasping snout", "grows a long, grasping trunk", "loses its trunk",
			"head_front", "trunk", "dark", 1.2, {LAND: 0.12, E: -0.03}],
	["prehensile", "Prehensile tail", "a gripping tail", "a strong, prehensile tail", "grows a gripping tail", "grows a strong, prehensile tail", "loses its gripping tail",
			"tail_end", "curl", "dark", 1.0, {LAND: 0.1, E: -0.02}],
	["tentacles", "Tentacles", "a few short tentacles", "a crown of long tentacles", "grows a few short tentacles", "grows a crown of long tentacles", "loses its tentacles",
			"jaw", "whisker", "pink", 1.2, {SEA: 0.1, H: 0.12, E: -0.03}],
	["pincers", "Pincers", "small pincers", "large, crushing pincers", "grows small pincers", "grows large, crushing pincers", "loses its pincers",
			"head_front", "pincer", "bone", 1.0, {W: 0.2, H: 0.12, E: -0.03}],
	["barbs", "Barbs", "a few barbs", "a coat of sharp barbs", "grows a few barbs", "grows a coat of sharp barbs", "loses its barbs",
			"back", "spike", "dark", 0.7, {W: 0.2, E: -0.03}],
	["algae", "Symbiotic algae", "green, algae-bearing patches", "a skin full of living algae", "takes in algae that live in its skin", "turns green with symbiotic algae", "loses its algae",
			"body", "dots", "green", 1.0, {P: 0.25, E: -0.03}],
	["sealed", "Sealed skin", "a water-tight skin", "a sealed, waxy skin", "makes its skin water-tight", "seals itself in a waxy skin", "loses its waxy skin",
			"body", "ring", "light", 1.0, {DRY: 0.25, P: -0.05, UV: 0.1}],
]
const COUNT := 30   # keep equal to LIST.size() (checked at start-up by Genome)

# Row indexes.
const KEY := 0
const NAME := 1
const NOUN1 := 2
const NOUN2 := 3
const GAIN1 := 4
const GAIN2 := 5
const LOSS := 6
const ANCHOR := 7
const SHAPE := 8
const COLOUR := 9
const SIZE_K := 10
const EFFECTS := 11

## Gene tier boundaries, the same for every feature.
const THR := [0.33, 0.66]

static var _tables: Dictionary = {}


## Flat effect tables for the hot loop: for feature k, entries
## start[k] .. start[k+1]-1 of ch (channel) and coef (benefit per unit of gene).
static func tables() -> Dictionary:
	if _tables.is_empty():
		var start := PackedInt32Array([0])
		var ch := PackedInt32Array()
		var coef := PackedFloat32Array()
		for row in LIST:
			var fx: Dictionary = row[EFFECTS]
			for c in fx:
				ch.append(int(c))
				coef.append(float(fx[c]))
			start.append(ch.size())
		_tables = {"start": start, "ch": ch, "coef": coef}
	return _tables


static func slot(k: int) -> String:
	return "f_" + String(LIST[k][KEY])


static func lower_name(k: int) -> String:
	return String(LIST[k][NAME]).to_lower()


## Innovation text for feature k moving to tier `to` (0 lost, 1 modest, 2 pronounced).
static func phrase(k: int, to: int) -> String:
	var row: Array = LIST[k]
	return [row[LOSS], row[GAIN1], row[GAIN2]][to]


## Noun phrase for feature k at tier t >= 1.
static func noun(k: int, t: int) -> String:
	var row: Array = LIST[k]
	return row[NOUN1] if t == 1 else row[NOUN2]
