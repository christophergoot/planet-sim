extends SceneTree
## Headless run of the life simulation, without the 3D scene.
##   godot --headless -s tools/life_headless.gd -- [--ticks N] [--seed S] [--planet S] [--every N]
## Builds an Earth-like planet (or a random one with --planet), starts life
## straight away, runs N ticks and prints a line every --every ticks.
## Prints a checksum at the end: two runs with the same arguments must match.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const Genome = preload("res://scripts/life/genome.gd")


func _init() -> void:
	var args := _args()
	var ticks := int(args.get("ticks", "400"))
	var every := int(args.get("every", "50"))
	var cfg := PlanetConfig.new()
	if args.has("planet"):
		seed(int(args["planet"]))
		cfg.randomize_earthlike()
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.max_ticks_per_frame = 1 << 30
	if args.has("seed"):
		bio.rng_seed = int(args["seed"])
	var built := PlanetGenerator.build_planet(cfg, 6.371, 1000.0)
	var t0 := Time.get_ticks_msec()
	var b := Biosphere.new(cfg, bio, built["elev"])
	print("setup %d ms; planet seed %d, ocean %.0f%%" % [Time.get_ticks_msec() - t0,
			cfg.terrain_seed, b.env.ocean_fraction * 100.0])
	t0 = Time.get_ticks_msec()
	var last := t0
	for k in ticks:
		b.advance(bio.years_per_tick)
		for e in b.take_events():
			print("  [%.0f Myr] %s" % [b.year / 1.0e6, e])
		if (k + 1) % every == 0:
			var now := Time.get_ticks_msec()
			print(_line(b) + "  (%.1f ms/tick)" % (float(now - last) / every))
			last = now
	print("total %.2f s for %d ticks" % [(Time.get_ticks_msec() - t0) / 1000.0, ticks])
	_genes(b)
	print("checksum %d" % _checksum(b))
	quit()


func _line(b) -> String:
	var land := 0.0
	var sea := 0.0
	var occupied := 0
	var tb: PackedFloat32Array = b.tile_biomass()
	for t in tb.size():
		if tb[t] > 0.0:
			occupied += 1
		if b.env.is_ocean[t] == 1:
			sea += tb[t]
		else:
			land += tb[t]
	var photo := 0
	for id in b.reg.living:
		if Genome.metabolism_shares(b.reg.mean_genome, id * Genome.SIZE).y > 0.5:
			photo += 1
	var geo := ""
	if b.plates != null:
		var hi := -INF
		var landv := 0
		for e in b.plates.elev:
			hi = maxf(hi, e)
			if e >= 0.0:
				landv += 1
		geo = "  [land %.0f%%, peak %.1f km, plate steps %d]" % [100.0 * landv / b.plates.elev.size(), hi, b.plates.steps]
	return "%7.1f Myr  species %3d (ever %4d, photo %3d)  biomass %8.2f (land %7.2f)  tiles %4d%s" % [
			b.year / 1.0e6, b.living_species(), b.reg.count, photo, b.total_biomass, land, occupied, geo]


## Biomass-weighted average of each gene over all populations, and tile stats.
func _genes(b) -> void:
	var sum := PackedFloat64Array()
	sum.resize(Genome.SIZE)
	var w := 0.0
	for i in b.slot_species.size():
		if b.slot_species[i] < 0:
			continue
		var m: float = b.slot_biomass[i]
		w += m
		for k in Genome.SIZE:
			sum[k] += b.slot_genome[i * Genome.SIZE + k] * m
	var parts := PackedStringArray()
	for k in Genome.SIZE:
		parts.append("%s %.2f" % [Genome.NAMES[k], sum[k] / maxf(w, 1e-9)])
	print("genes: " + ", ".join(parts))
	var tb: PackedFloat32Array = b.tile_biomass()
	var mx := 0.0
	var slots_used := 0
	for t in tb.size():
		mx = maxf(mx, tb[t])
	for i in b.slot_species.size():
		if b.slot_species[i] >= 0:
			slots_used += 1
	print("max tile biomass %.3f, slots used %d" % [mx, slots_used])


func _checksum(b) -> int:
	var h := 0
	for i in b.slot_species.size():
		h = (h * 31 + b.slot_species[i] + int(b.slot_biomass[i] * 1.0e6)) % 2147483647
	return h


func _args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			out[a[i].substr(2)] = a[i + 1]
			i += 2
		else:
			i += 1
	return out
