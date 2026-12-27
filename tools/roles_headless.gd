extends SceneTree
## Checks the roles bodies take (Genome.ROLE) while life evolves:
##   godot --headless -s tools/roles_headless.gd [-- MYR [SEED]]
## The draw follows the configured chances, only bodies have a role, a role's genes stay
## within what it allows, and it never changes down a lineage. Also prints who is alive.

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
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var drawn := [0, 0, 0, 0]
	for _k in DRAWS:
		drawn[Genome.pick_role(rng, bio.body_plant_chance, bio.animal_predator_chance)] += 1
	var plants := float(drawn[Genome.Role.PLANT]) / DRAWS
	var hunters: float = float(drawn[Genome.Role.PREDATOR]) / float(DRAWS - drawn[Genome.Role.PLANT])
	print("draws: %.1f%% plants; of the animals %.1f%% predators" % [plants * 100.0, hunters * 100.0])
	var odds_ok: bool = absf(plants - bio.body_plant_chance) < 0.01 and absf(hunters - bio.animal_predator_chance) < 0.01

	var cfg := PlanetConfig.new()
	bio.years_per_tick = 1.0e6
	bio.hazards_enabled = false
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.sticky_delay_years = 100.0e6
	var b := Biosphere.new(cfg, bio, PlanetGenerator.generate_elevation(cfg))
	var bad := 0
	var next := 100.0e6
	while b.year < myr * 1.0e6:
		b.advance(bio.years_per_tick)
		for e in b.take_events():
			if e.contains("first"):
				print("  [%.0f Myr] %s" % [b.year / 1.0e6, e])
		for i in b.slot_species.size():
			if b.slot_species[i] >= 0 and not _fits(b.slot_genome, i * Genome.SIZE):
				bad += 1
		if b.year >= next:
			next += 100.0e6
			var n := [0, 0, 0, 0]
			var m := [0.0, 0.0, 0.0, 0.0]
			for id in b.reg.living:
				var r := Genome.role_of(b.reg.founder_genome, id * Genome.SIZE)
				n[r] += 1
				m[r] += b.reg.biomass[id]
			print("%.0f Myr: single cells %d (%.1f), plants %d (%.1f), prey %d (%.1f), predators %d (%.1f); O2 %.1f%%" % [
					b.year / 1.0e6, n[0], m[0], n[1], m[1], n[2], m[2], n[3], m[3], b.o2_percent])
	var switched := 0
	var born := [0, 0, 0, 0]
	var sample := {}
	for id in b.reg.count:
		var r := Genome.role_of(b.reg.founder_genome, id * Genome.SIZE)
		var p: int = b.reg.parent[id]
		var pr := Genome.role_of(b.reg.founder_genome, p * Genome.SIZE) if p >= 0 else 0
		if pr != 0 and pr != r:
			switched += 1
		if pr == 0 and r != 0:
			born[r] += 1
			sample[r] = id
	print("species that formed a body: %d plants, %d prey, %d predators" % [born[1], born[2], born[3]])
	for r in sample:
		print("  ", SpeciesTraits.summary(b.reg, sample[r]))
		print("  ", SpeciesTraits.innovation_line(b.reg, sample[r]))
	print("genomes that break their role %d, lineages that switched %d" % [bad, switched])
	print("OK" if odds_ok and bad + switched == 0 and born[1] + born[2] + born[3] > 0 else "FAILED")
	quit()


func _fits(g: PackedFloat32Array, o: int) -> bool:
	var role := Genome.role_of(g, o)
	if absf(g[o + Genome.ROLE] * Genome.ROLE_MAX - role) > 0.001 or (role != 0) != (g[o + Genome.STICKY] > 0.5):
		return false
	var sh := Genome.metabolism_shares(g, o)
	match role:
		Genome.Role.PLANT:
			return sh.y > 0.99 and g[o + Genome.PLASTID] > 0.99
		Genome.Role.PREY:
			return sh.z > 0.99 and g[o + Genome.DIET] < 0.001 and g[o + Genome.PLASTID] < 0.001
		Genome.Role.PREDATOR:
			return sh.z > 0.99 and g[o + Genome.DIET] >= Genome.PREDATOR_DIET - 0.001 and g[o + Genome.PLASTID] < 0.001
	return true
