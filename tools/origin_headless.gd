extends SceneTree
## Where does life start: tide pools or sea vents? Starts life on several planets, many
## times each, and counts. Then checks that pool-born life survives its first 5 Myr.
##   godot --headless -s tools/origin_headless.gd -- [--moons N] [--tries N] [planet seeds...]
## Planet seed 0 = Earth. --moons sets the number of Earth-like moons on every planet.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Biosphere = preload("res://scripts/life/biosphere.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")


func _init() -> void:
	var moons := -1
	var tries := 200
	var seeds := []
	var a := OS.get_cmdline_user_args()
	var k := 0
	while k < a.size():
		if a[k] == "--moons":
			k += 1
			moons = int(a[k])
		elif a[k] == "--tries":
			k += 1
			tries = int(a[k])
		else:
			seeds.append(int(a[k]))
		k += 1
	if seeds.is_empty():
		seeds = [0, 3, 7]
	for s in seeds:
		_planet(s, moons, tries)
	quit()


func _planet(planet: int, moons: int, tries: int) -> void:
	var cfg := PlanetConfig.new()
	if planet != 0:
		seed(planet)
		cfg.randomize_earthlike()
	if moons >= 0:
		cfg.moons.clear()
		for i in moons:
			cfg.moons.append(PlanetConfig.default_moon(0))
	var bio = load("res://config/biosphere.tres").duplicate()
	bio.origin_delay_years = 0.0
	bio.origin_chance_per_myr = 1.0e9
	bio.frame_budget_ms = 1.0e9
	bio.max_ticks_per_frame = 1 << 30
	var elev: PackedFloat32Array = PlanetGenerator.build_planet(cfg, 6.371, 1000.0)["elev"]
	var b := Biosphere.new(cfg, bio, elev)
	var in_pool := 0
	var started := 0
	for k in tries:
		b._try_origin()
		if b.reg.count == 0:
			continue
		started += 1
		if b.reg.birth_env[(b.reg.count - 1) * SpeciesTraits.BIRTH_SIZE + SpeciesTraits.B_POOL] > 0.5:
			in_pool += 1
	var pools := 0
	for t in b.grid.count:
		if b.env.pool[t] >= bio.origin_min_pool:
			pools += 1
	print("planet %d: %d moons, tide %.2f m, %d pool shores; %d starts, %d%% in tide pools" % [
			planet, cfg.moons.size(), b.env.tide_m, pools, started, roundi(100.0 * in_pool / maxi(started, 1))])
	if in_pool == 0:
		return
	bio.origin_pool_weight = 1.0e9   # Pools only from here
	var alive := 0
	for k in 4:
		bio.rng_seed = 100 + k
		b = Biosphere.new(cfg, bio, elev)
		for i in 50:
			b.advance(bio.years_per_tick)
		alive += int(b.has_life() and b.origins == 1)
		if k == 0:
			for e in b.take_events():
				if "tide pool" in e or e.begins_with("Life"):
					print("  ", e)
			print("  ", SpeciesTraits.profile(b.reg, 0)["origin"])
	print("  pool-born life alive after 5 Myr: %d of 4" % alive)
