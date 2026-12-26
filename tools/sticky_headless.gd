extends SceneTree
## Checks the rules for bodies (Genome.STICKY) while life evolves:
##   godot --headless -s tools/sticky_headless.gd [-- DELAY_MYR]
## No sticking cells before the delay, single cells stay small, sticking never blends
## away or gets lost down a lineage, and every sticking species is drawn as a body.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const Genome = preload("res://scripts/life/genome.gd")


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var cfg := PlanetConfig.new()
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.years_per_tick = 2.0e6
	bio.hazards_enabled = false
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e6
	bio.frame_budget_ms = 1.0e9
	bio.sticky_delay_years = (float(a[0]) if a.size() > 0 else 80.0) * 1.0e6
	var b := Biosphere.new(cfg, bio, PlanetGenerator.build_planet(cfg, 6.371, 1000.0)["elev"])
	var bad := 0
	var first := -1.0
	while b.year < bio.sticky_delay_years + 100.0e6:
		b.advance(bio.years_per_tick)
		for i in b.slot_species.size():
			if b.slot_species[i] < 0:
				continue
			var s: float = b.slot_genome[i * Genome.SIZE + Genome.STICKY]
			var z: float = b.slot_genome[i * Genome.SIZE + Genome.BODY_SIZE]
			if s == 1.0 and first < 0.0:
				first = b.year
			if (s != 0.0 and s != 1.0) or (s == 0.0 and z > 0.2401) or (s == 1.0 and z < 0.2499):
				bad += 1
	var lost := 0
	var tier_bad := 0
	for id in b.reg.count:
		var s: float = b.reg.founder_genome[id * Genome.SIZE + Genome.STICKY]
		var p: int = b.reg.parent[id]
		if p >= 0 and s < b.reg.founder_genome[p * Genome.SIZE + Genome.STICKY]:
			lost += 1
		if (int(b.reg.traits[id]["tiers"]["scale"]) > 0) != (s > 0.5):
			tier_bad += 1
	var early: bool = first >= 0.0 and first < b.first_life_year + bio.sticky_delay_years
	print("life at %.0f Myr, first sticking cells at %.0f Myr, %d species" % [
			b.first_life_year / 1.0e6, first / 1.0e6, b.reg.count])
	print("impossible genomes %d, lineages that lost it %d, wrong body tier %d, too early %s" % [bad, lost, tier_bad, early])
	print("OK" if bad + lost + tier_bad == 0 and not early and first >= 0.0 else "FAILED")
	quit()
