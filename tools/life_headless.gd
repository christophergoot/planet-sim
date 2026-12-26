extends SceneTree
## Headless run of the life simulation, without the 3D scene.
##   godot --headless -s tools/life_headless.gd -- [--ticks N] [--seed S] [--planet S] [--every N]
##       [--set name=value,name=value]   (override BiosphereConfig values)
##       [--clock YEARS_PER_SEC [--frames N] [--warm TICKS] [--budget MS]]   emulate the app's frame loop at that clock speed and
##                                              report how far the clock leads the life (adaptive step)
##       [--lineage ID|top] [--prompt ID|top]   print a species' profile and its ancestors' /
##                                              the AI prompt for it (top = largest living species, deep = longest ancestry)
## Builds an Earth-like planet (or a random one with --planet), starts life
## straight away, runs N ticks and prints a line every --every ticks.
## Prints a checksum at the end: two runs with the same arguments must match.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const Genome = preload("res://scripts/life/genome.gd")
const AnimalArt = preload("res://scripts/life/animal_art.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")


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
	if args.has("set"):
		for pair in String(args["set"]).split(","):
			var kv := pair.split("=")
			bio.set(kv[0], str_to_var(kv[1]))
			print("set %s = %s" % [kv[0], bio.get(kv[0])])
	var built := PlanetGenerator.build_planet(cfg, 6.371, 1000.0)
	var t0 := Time.get_ticks_msec()
	var b := Biosphere.new(cfg, bio, built["elev"])
	print("setup %d ms; planet seed %d, ocean %.0f%%" % [Time.get_ticks_msec() - t0,
			cfg.terrain_seed, b.env.ocean_fraction * 100.0])
	if args.has("clock"):
		for k in int(args.get("warm", "0")):   # --warm N: N fixed ticks first, to test with life spread out
			b.advance(bio.years_per_tick)
		_clock_check(b, bio, float(args["clock"]), int(args.get("frames", "600")),
				float(args.get("budget", "16")))
		quit()
		return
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
	_trait_census(b)
	if args.has("lineage"):
		_lineage(b, _species_arg(b, args["lineage"]))
	if args.has("prompt"):
		print(SpeciesTraits.ai_prompt(b.reg, _species_arg(b, args["prompt"])))
	print("checksum %d" % _checksum(b))
	quit()


## Runs the app's frame loop (60 fps, the configured frame budget) at a clock
## speed and checks that no years get lost: the clock always equals the evolved time
## plus the backlog. Then slows to 1 yr/s until life has caught up with the clock.
func _clock_check(b, bio, years_per_s: float, frames: int, budget_ms: float) -> void:
	bio.frame_budget_ms = budget_ms   # 16 = the app's setting (config/biosphere.tres)
	bio.max_ticks_per_frame = 40
	var start: float = b.year   # nonzero after --warm
	var total: float = start + b.lag_years()
	var ticks0: int = b.tick
	var lost := 0.0
	for k in frames:
		total += years_per_s / 60.0
		b.advance(years_per_s / 60.0, years_per_s)
		lost = maxf(lost, absf(total - _life_year(b) - b.lag_years()))
	print("clock check: %s yr/s requested, %d frames (%.1f s of viewing)" % [str(years_per_s), frames, frames / 60.0])
	print("  clock %.0f yr, evolved %.0f yr, ticks run %d, last tick %.0f yr" % [total, b.year, b.tick - ticks0, b._dt])
	print("  achieved %.0f yr/s (%.0f%% of requested), life is %.1f Myr behind" % [(b.year - start) / (frames / 60.0),
			100.0 * (b.year - start) / (years_per_s * frames / 60.0), b.lag_years() / 1.0e6])
	var caught_up := 0
	while b.is_catching_up(1.0) and caught_up < 6000:
		total += 1.0 / 60.0
		b.advance(1.0 / 60.0, 1.0)
		lost = maxf(lost, absf(total - _life_year(b) - b.lag_years()))
		caught_up += 1
	print("  slowed to 1 yr/s: caught up after %d frames, %.0f yr behind" % [caught_up, b.lag_years()])
	print("  %s" % ("OK" if lost < 1.0 and not b.is_catching_up(1.0) else "CLOCK DRIFT (%.0f yr lost)" % lost))


## Years of life fully simulated (b.year already includes the tick in progress).
func _life_year(b) -> float:
	return b.year - (b._dt if b._phase != Biosphere.Phase.IDLE else 0.0)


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
	var eaters := 0
	var animals := 0
	var worms := 0
	var eater_bm := 0.0
	for id in b.reg.living:
		if Genome.metabolism_shares(b.reg.mean_genome, id * Genome.SIZE).z > 0.5:
			eaters += 1
			eater_bm += b.reg.biomass[id]
			if int(b.reg.traits[id]["tiers"]["scale"]) >= 2:
				animals += 1
				if AnimalArt.form_of(b.reg, id) == AnimalArt.Form.WORM:
					worms += 1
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
	# Monoculture check: the largest species' share of biomass, and the
	# effective number of species (inverse Simpson index).
	var top := 0.0
	var simpson := 0.0
	for id in b.reg.living:
		var share: float = b.reg.biomass[id] / maxf(b.total_biomass, 1.0e-9)
		top = maxf(top, share)
		simpson += share * share
	geo += "  [CO2 %.3f%%, O2 %.2f%%, CH4 %.1f ppm, sea pH %.2f]" % [b.co2_percent, b.o2_percent, b.ch4_ppm, b.ocean_ph]
	return "%7.1f Myr  species %3d (ever %4d, eff %5.1f, top %3d%%, photo %3d, eaters %3d, animals %3d, worms %3d, eater mass %4.1f%%)  biomass %7.1f (land %5.1f)  tiles %4d%s" % [
			b.year / 1.0e6, b.living_species(), b.reg.count, 1.0 / maxf(simpson, 1.0e-9), roundi(top * 100.0),
			photo, eaters, animals, worms, 100.0 * eater_bm / maxf(b.total_biomass, 1.0e-9), b.total_biomass, land, occupied, geo]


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
		parts.append("%s %.2f" % [Genome.gene_name(k), sum[k] / maxf(w, 1e-9)])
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


func _species_arg(b, arg: String) -> int:
	if arg == "deep":
		var best := -1
		var best_d := -1
		for id in b.reg.living:
			var d := 0
			var c: int = b.reg.parent[id]
			while c >= 0:
				d += 1
				c = b.reg.parent[c]
			if d > best_d:
				best_d = d
				best = id
		return best
	if arg == "top":
		var best := -1
		for id in b.reg.living:
			if best < 0 or b.reg.biomass[id] > b.reg.biomass[best]:
				best = id
		return best
	return int(arg)


## How many living species sit in each tier of the body-plan slots.
func _trait_census(b) -> void:
	var counts := {}
	for id in b.reg.living:
		var t: Dictionary = b.reg.traits[id]["tiers"]
		for slot in ["scale", "trophic", "symmetry", "segments", "limbs", "pigment", "medium", "climate"]:
			var key := "%s=%d" % [slot, t[slot]]
			counts[key] = int(counts.get(key, 0)) + 1
	var keys := counts.keys()
	keys.sort()
	var parts := PackedStringArray()
	for k in keys:
		parts.append("%s:%d" % [k, counts[k]])
	var forms := {}
	for id in b.reg.living:
		var f: String = AnimalArt.Form.keys()[AnimalArt.form_of(b.reg, id)]
		forms[f] = int(forms.get(f, 0)) + 1
	print("drawn as: %s" % forms)
	print("traits of living species: " + " ".join(parts))
	var mx_size := 0.0
	var mx_hab := 0.0
	for id in b.reg.living:
		mx_size = maxf(mx_size, b.reg.founder_genome[id * Genome.SIZE + Genome.BODY_SIZE])
		mx_hab = maxf(mx_hab, b.reg.founder_genome[id * Genome.SIZE + Genome.HABITAT_OPT])
	print("largest body-size gene %.2f, most landward habitat gene %.2f" % [mx_size, mx_hab])


## Profile of a species and of each ancestor back to the origin of life.
func _lineage(b, id: int) -> void:
	var chain: Array = []
	var cur := id
	while cur >= 0:
		chain.push_front(cur)
		cur = b.reg.parent[cur]
	print("--- lineage of %s (%d generations) ---" % [b.reg.name_of(id), chain.size()])
	for c in chain:
		var p: Dictionary = SpeciesTraits.profile(b.reg, c)
		print("%s  [%s]" % [b.reg.name_of(c), "alive" if b.reg.is_alive(c) else "extinct"])
		for k in ["appearance", "life", "habitat", "origin"]:
			print("  %s: %s" % [k, p[k]])
		print("  changed: %s" % ", ".join(PackedStringArray(b.reg.traits[c]["changed"])))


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
