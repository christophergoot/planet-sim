extends RefCounted
## Every species that ever lived, as parallel flat arrays indexed by species id.
##
## A species is a label plus a reference genome. The genomes that matter for
## fitness live on the populations (Biosphere.slot_genome); mean_genome is the
## biomass-weighted average of a species' populations, refreshed by the census.

const Genome = preload("res://scripts/life/genome.gd")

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


## Human-readable name: "Species 12".
static func name_of(id: int) -> String:
	return "Species %d" % (id + 1)
