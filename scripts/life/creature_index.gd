extends RefCounted
## Every creature the player has ever seen, on any planet, kept in a file between games.
##
## Each entry holds what is needed to draw and describe the species once its planet is
## gone: its genome, hue and trait sheet, plus the id of its lineage's root (which seeds
## the cosmetic details). registry_for() turns an entry back into something the art code
## can read, so an old creature looks exactly as it did when it was met.
##
## The file only ever grows: one length-prefixed record per sighting or renaming. A
## record cut short by a crash is dropped on loading.

signal changed

const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const DEFAULT_PATH := "user://creature_index.dat"
const MAGIC := 0x31584943        ## "CIX1"

## Oldest first: {planet, id, root, name ("" = default), year, genome, hue, traits, origin, news}
var entries: Array[Dictionary] = []
var planet := 0                  ## Number of the planet being played (0: nothing seen on it yet)

var _path := ""                  ## "" = not saved
var _index_of := {}              ## Vector2i(planet, id) -> position in entries
var _last_planet := 0
var _pending := PackedByteArray()  ## Records not yet written


func load_from(path: String) -> void:
	_path = path
	entries.clear()
	_index_of.clear()
	_pending.clear()
	_last_planet = 0
	planet = 0
	if path == "" or not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_give_up("could not be read")
		return
	var total := f.get_length()
	if total == 0:
		return
	if total < 4 or f.get_32() != MAGIC:
		_give_up("is not in a format this version knows")   # Leave the file alone
		return
	var good := f.get_position()
	while total - f.get_position() >= 4:
		var size := f.get_32()
		if size > total - f.get_position():
			break
		var rec: Variant = bytes_to_var(f.get_buffer(size))
		if not rec is Dictionary:
			break
		_apply(rec)
		good = f.get_position()
	f.close()
	if good < total:
		_drop_tail(good)
	changed.emit()


## A new planet: its species ids start again from 0.
func begin_planet() -> void:
	planet = 0


func has(planet_no: int, id: int) -> bool:
	return _index_of.has(Vector2i(planet_no, id))


## How many species of the planet being played have been seen.
func seen_here() -> int:
	var n := 0
	for e in entries:
		if planet > 0 and e["planet"] == planet:
			n += 1
	return n


## Notes that species `id` of registry `reg` was seen in `year`. Does nothing if it is known.
func record(reg, id: int, year: float) -> void:
	if id < 0 or id >= reg.count or (planet > 0 and has(planet, id)):
		return
	if planet == 0:
		planet = _last_planet + 1
	var root := id
	while reg.parent[root] >= 0:
		root = reg.parent[root]
	var sheet: Dictionary = reg.traits[id]
	var kept := {}
	for k in ["tiers", "words", "hue", "accent"]:
		if sheet.has(k):
			kept[k] = sheet[k]
	_add({"planet": planet, "id": id, "root": root, "name": reg.custom_name[id], "year": year,
			"genome": reg.founder_genome.slice(id * Genome.SIZE, (id + 1) * Genome.SIZE),
			"hue": reg.hue[id], "traits": kept,
			"origin": SpeciesTraits.profile(reg, id)["origin"],
			"news": SpeciesTraits.innovation_line(reg, id)})


## The player renamed a species of the planet being played.
func rename(id: int, new_name: String) -> void:
	if planet > 0 and has(planet, id):
		_add({"rename": new_name, "planet": planet, "id": id})


static func name_of(e: Dictionary) -> String:
	return e["name"] if e["name"] != "" else SpeciesRegistry.default_name(e["id"])


## A registry in which species e["id"] is this creature, for the art and trait code.
static func registry_for(e: Dictionary) -> SpeciesRegistry:
	var id: int = e["id"]
	var root: int = e["root"]
	var n := maxi(id, root) + 1
	var reg := SpeciesRegistry.new()
	reg.count = n
	reg.parent.resize(n)
	reg.parent.fill(-1)
	if root != id:
		reg.parent[id] = root
	reg.hue.resize(n)
	reg.hue[id] = e["hue"]
	reg.custom_name.resize(n)
	reg.custom_name[id] = e["name"]
	reg.traits.resize(n)
	reg.traits[id] = e["traits"]
	var genes: PackedFloat32Array = e["genome"]
	reg.founder_genome.resize(n * Genome.SIZE)
	for i in mini(genes.size(), Genome.SIZE):
		reg.founder_genome[id * Genome.SIZE + i] = genes[i]
	return reg


## Writes what has been seen since the last time.
func flush() -> void:
	if _pending.is_empty():
		return
	if _path == "":
		_pending.clear()
		return
	var f: FileAccess
	if FileAccess.file_exists(_path):
		f = FileAccess.open(_path, FileAccess.READ_WRITE)
	else:
		f = FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		_give_up("could not be written")
		return
	f.seek_end()
	if f.get_position() == 0:
		f.store_32(MAGIC)
	f.store_buffer(_pending)
	f.close()
	_pending.clear()


func _add(rec: Dictionary) -> void:
	_apply(rec)
	if _path != "":
		var bytes := var_to_bytes(rec)
		var size := PackedByteArray()
		size.resize(4)
		size.encode_u32(0, bytes.size())
		_pending.append_array(size)
		_pending.append_array(bytes)
	changed.emit()


func _apply(rec: Dictionary) -> void:
	var key := Vector2i(rec["planet"], rec["id"])
	if rec.has("rename"):
		if _index_of.has(key):
			entries[_index_of[key]]["name"] = rec["rename"]
		return
	if _index_of.has(key):
		return
	_index_of[key] = entries.size()
	entries.append(rec)
	_last_planet = maxi(_last_planet, key.x)


## Cuts a broken last record off the file, so new ones can follow the good ones.
func _drop_tail(good: int) -> void:
	var bytes := FileAccess.get_file_as_bytes(_path).slice(0, good)
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		_give_up("could not be repaired")
		return
	f.store_buffer(bytes)
	f.close()


func _give_up(why: String) -> void:
	push_warning("The creature index %s %s; new sightings will not be saved." % [_path, why])
	_path = ""
	_pending.clear()
