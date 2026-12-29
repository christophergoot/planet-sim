extends SceneTree
## Checks the roles lineages take (Genome.ROLE) while life evolves:
##   godot --headless -s tools/roles_headless.gd [-- MYR [SEED [CUNNING TRACKING [LONE_CHANCE [STICKY_DELAY_MYR [ENGULF_CHANCE ENGULF_EUKARYOTE]]]]]]
## The draws follow the configured chances, every eater and every body has a role, a role's genes
## stay within what it allows, it never changes down a lineage (but a predator that forms a
## body can become a lone hunter), and the first eater and the first animal are prey.
## Also prints who is alive and how predators last (CUNNING 0 and TRACKING 0: no smarter than prey, to compare).

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const Genome = preload("res://scripts/life/genome.gd")
const DRAWS := 100000


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var myr := float(a[0]) if a.size() > 0 else 600.0
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.rng_seed = int(a[1]) if a.size() > 1 else bio.rng_seed
	if a.size() > 3:
		bio.predator_cunning = float(a[2])
		bio.predator_tracking = float(a[3])
	if a.size() > 4:
		bio.lone_hunter_chance = float(a[4])   # Raise it to see enough of them
	if a.size() > 7:
		bio.engulfing_chance_per_myr = float(a[6])   # How often cells start to eat
		bio.engulfing_host_eukaryote = float(a[7])
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var hunters := 0
	var loners := 0
	for _k in DRAWS:
		hunters += int(Genome.pick_eater_role(rng, bio.eater_predator_chance) == Genome.Role.PREDATOR)
		var g := PackedFloat32Array()
		g.resize(Genome.SIZE)
		Genome.set_role(g, 0, Genome.Role.PREDATOR)
		Genome.form_body(g, 0, rng, bio.lone_hunter_chance)
		loners += int(Genome.role_of(g, 0) == Genome.Role.LONE_HUNTER)
	print("draws: %.1f%% of eaters predators; %.1f%% of predator bodies lone hunters" % [100.0 * hunters / DRAWS, 100.0 * loners / DRAWS])
	var odds_ok: bool = absf(float(hunters) / DRAWS - bio.eater_predator_chance) < 0.01 \
			and absf(float(loners) / DRAWS - bio.lone_hunter_chance) < 0.01

	var cfg := PlanetConfig.new()
	bio.years_per_tick = 1.0e6
	bio.hazards_enabled = false
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.sticky_delay_years = (float(a[5]) if a.size() > 5 else 100.0) * 1.0e6
	var b := Biosphere.new(cfg, bio, PlanetGenerator.generate_elevation(cfg))
	var bad := 0
	var next := 100.0e6
	var ticks := 0
	var with_hunters := 0
	var hunter_mass := 0.0
	var prey_mass := 0.0
	while b.year < myr * 1.0e6:
		b.advance(bio.years_per_tick)
		for e in b.take_events():
			if e.contains("first"):
				print("  [%.0f Myr] %s" % [b.year / 1.0e6, e])
		var hunting := 0.0
		for i in b.slot_species.size():
			if b.slot_species[i] >= 0:
				match Genome.role_of(b.slot_genome, i * Genome.SIZE):
					Genome.Role.PREDATOR, Genome.Role.LONE_HUNTER:
						hunting += b.slot_biomass[i]
					Genome.Role.PREY:
						prey_mass += b.slot_biomass[i]
			if b.slot_species[i] >= 0 and not _fits(b.slot_genome, i * Genome.SIZE):
				bad += 1
		if b.year > 150.0e6:
			ticks += 1
			with_hunters += int(hunting > 0.01)
			hunter_mass += hunting
		if b.year >= next:
			next += 100.0e6
			var n := [0, 0, 0, 0, 0]
			var m := [0.0, 0.0, 0.0, 0.0, 0.0]
			var cells := [0, 0, 0, 0, 0]   # Of n: single-celled
			for id in b.reg.living:
				var r := Genome.role_of(b.reg.founder_genome, id * Genome.SIZE)
				n[r] += 1
				cells[r] += int(b.reg.founder_genome[id * Genome.SIZE + Genome.STICKY] < 0.5)
				m[r] += b.reg.biomass[id]
			print("%.0f Myr: cells without a role %d (%.1f), plants %d (%.1f), prey %d (%.1f, %d single-celled), predators %d (%.2f, %d single-celled), lone hunters %d (%.2f); O2 %.1f%%" % [
					b.year / 1.0e6, n[0], m[0], n[1], m[1], n[2], m[2], cells[2], n[3], m[3], cells[3], n[4], m[4], b.o2_percent])
	var switched := 0
	var born := [0, 0, 0, 0, 0]
	var sample := {}
	var bodies := [0, 0, 0, 0, 0]
	var first_eater := 0    # Role of the first eater species (0 = none yet)
	var first_animal := 0   # ... and of the first with a body
	for id in b.reg.count:
		var r := Genome.role_of(b.reg.founder_genome, id * Genome.SIZE)
		var p: int = b.reg.parent[id]
		var pr := Genome.role_of(b.reg.founder_genome, p * Genome.SIZE) if p >= 0 else 0
		var body: bool = b.reg.founder_genome[id * Genome.SIZE + Genome.STICKY] > 0.5
		var was_body: bool = p >= 0 and b.reg.founder_genome[p * Genome.SIZE + Genome.STICKY] > 0.5
		if first_eater == 0 and r > Genome.Role.PLANT:
			first_eater = r
		if first_animal == 0 and body and r > Genome.Role.PLANT:
			first_animal = r
		if body and not was_body:
			bodies[r] += 1
			sample[r] = id
		if pr != 0 and pr != r and not (pr == Genome.Role.PREDATOR and r == Genome.Role.LONE_HUNTER and body and not was_body):
			switched += 1
		if pr == 0 and r != 0:
			born[r] += 1
			sample[r + 10] = id
	print("species that took a role: %d plants, %d prey, %d predators" % [born[1], born[2], born[3]])
	print("species that formed a body: %d plants, %d prey, %d predators, %d lone hunters" % [bodies[1], bodies[2], bodies[3], bodies[4]])
	for r in sample:
		print("  ", SpeciesTraits.summary(b.reg, sample[r]))
		print("  ", SpeciesTraits.innovation_line(b.reg, sample[r]))
	var lived := [0.0, 0.0, 0.0, 0.0, 0.0]
	var count := [0, 0, 0, 0, 0]
	for id in b.reg.count:
		var r := Genome.role_of(b.reg.founder_genome, id * Genome.SIZE)
		count[r] += 1
		lived[r] += (b.year if b.reg.is_alive(id) else b.reg.extinct_year[id]) - b.reg.origin_year[id]
	print("mean species lifetime: prey %.1f Myr, predators %.1f Myr (%d species), lone hunters %.1f Myr (%d species); predators about %.0f%% of the time; biomass predators / prey %.4f" % [
			lived[2] / maxf(count[2], 1.0) / 1.0e6, lived[3] / maxf(count[3], 1.0) / 1.0e6, count[3],
			lived[4] / maxf(count[4], 1.0) / 1.0e6, count[4],
			100.0 * with_hunters / maxf(ticks, 1.0), hunter_mass / maxf(prey_mass, 1.0e-9)])
	print("genomes that break their role %d, lineages that switched %d" % [bad, switched])
	var prey_first := (first_animal == 0 or first_animal == Genome.Role.PREY) and (first_eater == 0 or first_eater == Genome.Role.PREY)
	print("first eater: %s, first animal: %s" % [SpeciesTraits.ROLE_NAMES[first_eater], SpeciesTraits.ROLE_NAMES[first_animal]])
	print("OK" if odds_ok and prey_first and bad + switched == 0 and bodies[1] + bodies[2] > 0 else "FAILED")
	quit()


func _fits(g: PackedFloat32Array, o: int) -> bool:
	var role := Genome.role_of(g, o)
	if absf(g[o + Genome.ROLE] * Genome.ROLE_MAX - role) > 0.001:
		return false
	var sh := Genome.metabolism_shares(g, o)
	var body := g[o + Genome.STICKY] > 0.5
	if role == Genome.Role.NONE:
		return not body and sh.z <= 0.501   # Eaters and bodies always have a role
	if role in [Genome.Role.PLANT, Genome.Role.LONE_HUNTER] and not body:
		return false
	match role:
		Genome.Role.PLANT:
			return sh.y > 0.99 and g[o + Genome.PLASTID] > 0.99
		Genome.Role.PREY:
			return sh.z > 0.99 and g[o + Genome.DIET] < 0.001 and g[o + Genome.PLASTID] < 0.001
		Genome.Role.PREDATOR, Genome.Role.LONE_HUNTER:
			return sh.z > 0.99 and g[o + Genome.DIET] >= Genome.PREDATOR_DIET - 0.001 and g[o + Genome.PLASTID] < 0.001
	return true
