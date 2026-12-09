extends RefCounted
## Every species that ever lived, as parallel flat arrays indexed by species id.
##
## A species is a label plus a reference genome. The genomes that matter for
## fitness live on the populations (Biosphere.slot_genome); mean_genome is the
## biomass-weighted average of a species' populations, refreshed by the census.
##
## Names: every species is "Species N" until the player renames it. The name
## lives here only, so the tree, the side panel and the planet all read it
## through name_of() and a rename shows up everywhere at once.

signal renamed(id: int)

const Genome = preload("res://scripts/life/genome.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const MAX_NAME := 32

var count := 0                                ## Species ever recorded
var parent := PackedInt32Array()              ## -1 for an origin of life
var origin_year := PackedFloat64Array()
var extinct_year := PackedFloat64Array()      ## -1 while alive
var merged_into := PackedInt32Array()         ## >= 0 if it ended by merging (species cap)
var peak_biomass := PackedFloat32Array()
var biomass := PackedFloat32Array()           ## Current total
var tiles := PackedInt32Array()               ## Current number of populations
var hue := PackedFloat32Array()               ## Display colour; daughters inherit a nudged hue
var founder_genome := PackedFloat32Array()    ## count * Genome.SIZE
var mean_genome := PackedFloat32Array()       ## count * Genome.SIZE
var living := PackedInt32Array()              ## Ids of living species
var custom_name := PackedStringArray()        ## Player-given name, "" = default
var birth_tile := PackedInt32Array()          ## Tile where the species first appeared
var birth_env := PackedFloat32Array()         ## count * SpeciesTraits.BIRTH_SIZE: the planet at birth
var traits: Array = []                        ## One trait sheet (Dictionary) per species, see SpeciesTraits
var ai_prose := PackedStringArray()           ## Optional written profile ("" = use the procedural one)


## Records a new species whose genome is g[o..]. Returns its id.
func add(parent_id: int, year: float, g: PackedFloat32Array, o: int, rng: RandomNumberGenerator) -> int:
	var id := count
	count += 1
	parent.append(parent_id)
	origin_year.append(year)
	extinct_year.append(-1.0)
	merged_into.append(-1)
	peak_biomass.append(0.0)
	biomass.append(0.0)
	tiles.append(0)
	custom_name.append("")
	birth_tile.append(-1)
	birth_env.resize(birth_env.size() + SpeciesTraits.BIRTH_SIZE)
	traits.append({})
	ai_prose.append("")
	if parent_id < 0:
		hue.append(rng.randf())
	else:
		hue.append(fposmod(hue[parent_id] + rng.randfn(0.0, 0.12), 1.0))
	var base := founder_genome.size()
	founder_genome.resize(base + Genome.SIZE)
	mean_genome.resize(base + Genome.SIZE)
	for i in Genome.SIZE:
		founder_genome[base + i] = g[o + i]
		mean_genome[base + i] = g[o + i]
	living.append(id)
	return id


func is_alive(id: int) -> bool:
	return extinct_year[id] < 0.0


func mark_extinct(id: int, year: float, into := -1) -> void:
	if extinct_year[id] >= 0.0:
		return
	extinct_year[id] = year
	merged_into[id] = into
	biomass[id] = 0.0
	tiles[id] = 0
	var i := living.find(id)
	if i >= 0:
		living.remove_at(i)


## Display colour. Hues skip the cyan-blue band (0.47-0.72) so species stand
## out on the ocean; value varies a little by id so siblings differ.
func color(id: int, alpha := 1.0) -> Color:
	var h := fposmod(0.72 + hue[id] * 0.75, 1.0)
	var v := 0.78 + 0.2 * fposmod(float(id) * 0.618034, 1.0)
	return Color.from_hsv(h, 0.7, v, alpha)


## Display name: the player's name for it, or "Species 12".
func name_of(id: int) -> String:
	if id >= 0 and id < custom_name.size() and custom_name[id] != "":
		return custom_name[id]
	return default_name(id)


static func default_name(id: int) -> String:
	return "Species %d" % (id + 1)


func has_custom_name(id: int) -> bool:
	return custom_name[id] != ""


## Renames a species; an empty name restores the default.
func rename(id: int, new_name: String) -> void:
	if id < 0 or id >= count:
		return
	var n := new_name.strip_edges().left(MAX_NAME)
	if n == default_name(id):
		n = ""
	if n == custom_name[id]:
		return
	custom_name[id] = n
	renamed.emit(id)
