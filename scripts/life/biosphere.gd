extends RefCounted
## The global life simulation: species populations on every tile, evolving at
## geological timescales. Pure data and logic (no nodes), so it can run
## headless and later move to a GDExtension without changing its layout.
##
## Data layout (all flat; slot i = tile * slots_per_tile + k):
##   slot_species[i]  species id, -1 = empty
##   slot_biomass[i]  biomass (1 = a fully productive tile)
##   slot_genome[i * Genome.SIZE ...]  the population's own genome
## Each population carries its own genome. Migrants blend their genes into
## the population they join (gene flow), so connected populations stay alike
## while isolated ones drift and adapt apart - that is what makes species split.
##
## One tick (years_per_tick years) runs in phases:
##   GROW      per tile: fitness -> carrying capacity, Lotka-Volterra
##             competition (Beverton-Holt step), extinction of tiny
##             populations, mutant variants, emigrants queued
##   MIGRATE   migrants settle; habitat and salinity barriers filter them
##   MEANS     (every speciation_interval_ticks) species mean genomes
##   SPECIATE  (same ticks) far-drifted populations become new species;
##             near-identical variants merge; species cap enforced
##   CENSUS    (every history_interval_ticks and after speciation) species
##             totals, extinctions, history, milestone events
## Every phase walks tiles (or migrants) with a cursor, so a tick can pause
## when the frame budget runs out and resume next frame: frames stay smooth
## and results don't depend on frame timing. GROW only writes its own tile and
## the migrant queue, so it could run tiles in parallel.

const Pacer = preload("res://scripts/pacer.gd")
const Genome = preload("res://scripts/life/genome.gd")
const BodyFeatures = preload("res://scripts/life/body_features.gd")
const TileGrid = preload("res://scripts/life/tile_grid.gd")
const TileEnvironment = preload("res://scripts/life/tile_environment.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const Climate = preload("res://scripts/climate.gd")
const PlanetConfig = preload("res://scripts/planet_config.gd")
const Plates = preload("res://scripts/geology/plates.gd")
const Hazards = preload("res://scripts/geology/hazards.gd")
const Chemistry = preload("res://scripts/chemistry.gd")
const Glacial = preload("res://scripts/glacial.gd")
const TidalEvolution = preload("res://scripts/tidal_evolution.gd")

const G := Genome.SIZE
const GB := Genome.BLOCKS       ## Vector4s per genome (see Genome.blocks)
## Limbs gene / body size gene from which a population counts as a limbed creature
## (the "stubby limbs" tier of species_traits.gd, multicellular bodies only).
const LIMB_THRESHOLD := 0.33
const LIMB_MIN_SIZE := 0.5
const SALT_WIDTH := 0.25
const MAX_MUTATIONS_PER_TICK := 4   ## Mutation events one population can have in a tick
## Ticks up to this many reference ticks (2 Myr) simulate every process as it is. Longer
## ones, taken only to catch up with the clock, make up for the steps they skip:
## mutations are bigger, migrants travel further (see _stretch).
const FULL_DETAIL_TICKS := 20.0
## Most a population can grow in a tick, before competition. Fast growers pass it in the
## longest ticks: uncapped they overflow the 32-bit rates, and the resulting NaN populations
## differ from every species, so each would become a new one in every pass.
const MAX_GROWTH := 1.0e30
const HISTORY_MAX := 1200
const LEAP_TILES := 12           ## Tiles a lineage helped to limbs starts on (see leap_to_limbs)
const SEA_LEVEL_STEP_M := 10.0   ## Sea level moves the tiles' coastlines in steps this big
const VENT_MAT_GROW_YEARS := 3000.0
const VENT_MAT_FADE_YEARS := 15000.0
const SHARE_MEMORY := 0.97     ## Per frame: how slowly the measured share of years lived forgets
const HAZARD_BATCH_SPEED := 1.0e5   ## Clock speed (years a second) from which disasters are drawn in batches
const HAZARD_BATCH_S := 0.1         ## of this many real seconds
## Log line for the first species with each role.
const ROLE_EVENTS := {
	Genome.Role.PLANT: "The first plant: the body of %s lives on sunlight, and so will all its descendants.",
	Genome.Role.PREY: "The first eater: the cells of %s swallow mats and other microbes. They are prey, and so will all their descendants be.",
	Genome.Role.PREDATOR: "The first predator: %s hunts other eaters, and so will all its descendants.",
	Genome.Role.LONE_HUNTER: "The first lone hunter: %s is a predator that lives alone, bigger and stronger than the others.",
}
const MIN_SHARE := 3          ## Evolution gets at least 1 / this of its budget, whatever the disasters take
const CHUNK := 32             ## Tiles between budget checks

enum Phase { IDLE, BEGIN, GROW, MIGRATE, MEANS, SPECIATE, CENSUS }

var bio                       ## BiosphereConfig
var grid: TileGrid
var env: TileEnvironment
var reg: SpeciesRegistry
var rng := RandomNumberGenerator.new()
var glacial                   ## Glacial (ice ages), or null when bio.ice_ages_enabled is off

var slots := 8
var slot_species := PackedInt32Array()
var slot_biomass := PackedFloat32Array()
var slot_genome := PackedFloat32Array()

var year := 0.0               ## Years since lock-in, as far as evolution has got
var tick := 0
var _dt := 0.0                ## Years in the tick being simulated (set when it starts)
var _f := 1.0                 ## _dt as a multiple of the reference tick (rates are per reference tick)
var _stretch := 1.0           ## How many full-detail ticks this one stands for (1 = no more than one)
var _scaled := false          ## _f differs from 1: rates need converting
var _min_mig := 0.0           ## Smallest emigrant group worth queueing, for this tick
var _due_env := false         ## Interval flags for this tick (see _boundary)
var _due_spec := false
var _due_hist := false
var _bound_idx := PackedInt64Array([0, 0, 0, 0])
var total_biomass := 0.0
var origins := 0              ## Times life has started
var first_life_year := -1.0   ## Year the first microbe ever appeared (-1 = no life yet)
var o2_percent := 0.0         ## Oxygen in the air (% of the atmosphere), built by life
var co2_percent := 0.0        ## Carbon dioxide in the air (%), drawn down by life
var ch4_ppm := 0.0            ## Methane in the air (ppm): methanogens and vents make it, oxygen destroys it
var ocean_ph := 0.0           ## Surface sea pH from the carbonate system (0 = no liquid ocean)
var pacer := Pacer.new()      ## Spreads the start of a tick (plates, climate) over frames
var plates: Plates            ## Plate tectonics (null when disabled)
var terrain_version := 0      ## Bumped whenever the terrain changes
var hazards: Hazards          ## Volcanoes, impacts, quakes, landslides and weather disasters (null when disabled)

# History (for graphs), sampled every history_interval_ticks; halved when full.
var hist_year := PackedFloat64Array()
var hist_species := PackedInt32Array()
var hist_biomass := PackedFloat32Array()
var hist_o2 := PackedFloat32Array()

var _cfg                      ## Private copy of the PlanetConfig: the climate at evolution time
var _initial_age := 0.0
var _insol: Dictionary
var _prev_t := -1.0
var climate: Dictionary = {}     ## Latest Climate.solve() result (for the climate-zone overlay)
var _pending := 0.0           ## Years received but not yet simulated: how far life is behind the clock
var _hazard_years := 0.0      ## Clock years whose disasters haven't been drawn yet
var _share_clock := 0.0       ## Recent clock years and the years life lived in that time (fading sums, see advance)
var _share_life := 0.0
var _events := PackedStringArray()
var _milestones := {}
var _phase := Phase.IDLE
var _last_plate_year := 0.0
var _next_plate_year := 0.0
var _cursor := 0

# Per-tile scratch (size = slots).
var _cap := PackedFloat32Array()
var _decay := PackedFloat32Array()
var _rate := PackedFloat32Array()
var _weight := PackedFloat32Array()
var _niche := PackedFloat32Array()   ## 4 per slot
var _next := PackedFloat32Array()
# Migration queue.
var _mig_count := 0
var _mig_species := PackedInt32Array()
var _mig_tile := PackedInt32Array()
var _mig_amount := PackedFloat32Array()
var _mig_genome: Array[PackedFloat32Array] = []   ## One genome per migrant
# Speciation pass state.
var _dist_w := Genome.weights()
var _dist_wb := Genome.blocks(_dist_w)
var _mean_w := PackedFloat32Array()
var _mean_acc := PackedVector4Array()  ## Mean genomes (GB blocks per species) being accumulated (published when done)
var _new_ids := PackedInt32Array()
var _new_founders := PackedVector4Array()  ## Their genomes (GB blocks each)
var _cap_merge_done := false
var _spec_from := 0.0         ## Year of the speciation pass before this one: new species date from between the two
var _spec_quota := INF        ## Most species this pass may split off
# Atmosphere: per-slot scratch for photosynthetic flux, flux accumulated since
# the last atmosphere update, and the budget state.
var _oxy := PackedFloat32Array()     ## Oxygen released per unit biomass, per slot
var _prey := PackedFloat32Array()    ## Grazer biomass per tile when it was last grown: what predators track
var _plantness := PackedFloat32Array()  ## 1 for chloroplast bearers on land, per slot
var _flux_oxy := 0.0
var _flux_plant := 0.0
var _flux_w := 0.0            ## Reference ticks of flux accumulated (weights the average)
var _atm_year := 0.0
var _o2_sink := 0.0           ## O2 the rocks can still absorb (% of the air)
var _co2_ref := 0.0
var _t_ref := -1.0
var _land_ref := 0.0
var _next_endo_year := 0.0
var _next_engulf_year := 0.0
## Genes a body-plan jump can reset (see BiosphereConfig.body_plan_jump).
## Symmetry is listed twice: a front end is the commonest jump.
const BODY_PLAN := [Genome.SYMMETRY, Genome.SYMMETRY, Genome.SEGMENTS, Genome.LIMBS]
var _ice_share := -1.0        ## Share of icy tiles, counted when first needed after a climate update (-1 = not yet)
var _tau_applied := 0.0       ## Haze (optical depth) the current climate was solved with
var _hit_mark := PackedInt32Array()   ## Scratch for disturb(): tiles already reached
var _hit_id := 0
var _terrain_stale := false   ## Hazards changed the terrain since the tiles were rebuilt
var _endosymbioses := 0
# Chemistry state.
var _sea_l := 0.0             ## Litres of ocean (water is conserved: sea level follows the water share)
var _air_mol := 0.0           ## Moles of gas in the whole atmosphere
var _alk := 0.0               ## Ocean alkalinity (eq/L)
var _terrain_raw := PackedFloat32Array()   ## Terrain elevation as given (km), before the sea level is applied
var _sea_applied_m := 0.0     ## Sea level (m, <= 0) the tiles' land and sea were built with
var _ocean_k := 288.0         ## Sea temperature the carbon bookkeeping was last at
var _tide_cfg                         ## Planet copy whose spin and moons drift with the tides (see _update_tide)
var _tide_year := 0.0
var vent_mat := PackedFloat32Array()  ## Chemosynthetic mat cover per tile (0..1): grows on sea-floor vents once life exists
var _mat_year := 0.0
var _ch4_src0 := 0.0          ## Background methane source (ppm/yr) that keeps the starting air in balance
var _meth := PackedFloat32Array()    ## 1 for anaerobic, non-oxygenic populations (methanogens), per slot
var _flux_meth := 0.0


## planet_cfg: the locked-in PlanetConfig. bio_cfg: BiosphereConfig.
## terrain_elev: Planet elevation (km) per terrain vertex.
func _init(planet_cfg, bio_cfg, terrain_elev: PackedFloat32Array) -> void:
	bio = bio_cfg
	_dt = bio.years_per_tick
	_cfg = planet_cfg.clone()
	_tide_cfg = planet_cfg.clone()
	_initial_age = _cfg.star_age_fraction
	if bio.ice_ages_enabled:
		glacial = Glacial.new(_cfg)
	rng.seed = hash([bio.rng_seed, planet_cfg.terrain_seed])
	grid = TileGrid.new()
	env = TileEnvironment.new(grid.count)
	env.pacer = pacer
	reg = SpeciesRegistry.new()
	slots = clampi(bio.slots_per_tile, 1, 30)
	var n := grid.count * slots
	slot_species.resize(n)
	slot_species.fill(-1)
	slot_biomass.resize(n)
	_hit_mark.resize(grid.count)
	vent_mat.resize(grid.count)
	_prey.resize(grid.count)
	slot_genome.resize(n * G)
	_cap.resize(slots)
	_decay.resize(slots)
	_rate.resize(slots)
	_weight.resize(slots)
	_niche.resize(slots * 4)
	_next.resize(slots)
	_oxy.resize(slots)
	_meth.resize(slots)
	_plantness.resize(slots)
	_mig_species.resize(n)
	_mig_tile.resize(n)
	_mig_amount.resize(n)
	_mig_genome.resize(n)
	if bio.plates_enabled:
		plates = Plates.new(planet_cfg, bio, terrain_elev)
		plates.pacer = pacer
		_next_plate_year = _plate_interval()
		if bio.hazards_enabled:
			hazards = Hazards.new(_cfg, plates, bio.rng_seed)
			hazards.rate_mult = bio.hazard_rate_scale
			hazards.disturbance = disturb
			hazards.census = census
			hazards.toll_since = toll_since
			hazards.attach_climate(env, grid, tile_plant_biomass)
	set_terrain(terrain_elev)
	_insol = Climate.insolation_table(_cfg)
	if glacial != null:
		glacial.start(float(Climate.solve(_cfg, _insol)["t_global"]), _cfg)
	o2_percent = _cfg.o2_percent
	co2_percent = _cfg.co2_percent
	_co2_ref = maxf(co2_percent, 1.0e-4)
	_o2_sink = bio.o2_sink_reservoir if o2_percent < 0.5 else 0.0
	_refresh_environment()
	_t_ref = _prev_t
	_land_ref = maxf(1.0 - env.ocean_fraction, 0.02)
	_init_chemistry()
	_record_history()


## New terrain (elevation per terrain vertex, km): rebuilds tile habitats.
func set_terrain(terrain_elev: PackedFloat32Array) -> void:
	_terrain_raw = terrain_elev
	await _apply_terrain(true)


## Builds the tiles from the stored terrain, with the sea as low as the ice sheets
## leave it. new_terrain: the land itself changed (not just the sea level).
func _apply_terrain(new_terrain: bool) -> void:
	var elev := _terrain_raw.slice(0, grid.count)
	if _sea_applied_m != 0.0:
		var lift := -_sea_applied_m / 1000.0   # A lower sea leaves the land higher (km)
		for i in elev.size():
			elev[i] += lift
	var vents: PackedFloat32Array
	if plates != null:
		vents = plates.tile_vents(grid.count)
	else:
		vents = TileEnvironment.procedural_vents(grid, elev, _cfg.terrain_seed)
	if pacer.due():
		await pacer.resumed
	await env.set_terrain(grid, elev, vents)
	if new_terrain:
		terrain_version += 1


func _plate_interval() -> float:
	var exact := maxf(minf(bio.plate_step_years, plates.max_step_years()), _dt)
	if _dt > plates.max_step_years():
		return maxf(exact, bio.plate_coarse_years)   # coarse plates at speed
	return exact


## Feeds `years` of planet time and simulates for up to the frame budget.
## The planet clock never waits for evolution: what doesn't fit in the budget is
## kept as a backlog (lag_years()) and simulated as soon as there is time for it,
## in longer ticks the further life is behind (see _tick_years).
## years_per_second: how fast the planet clock is running (years per real
## second). With adaptive_step on, ticks get shorter at slow speeds so
## evolution follows the clock closely, and longer (up to max_years_per_tick)
## at high speeds. Leave it 0 for the fixed years_per_tick (headless runs).
## budget_ms: real time to use, instead of the config's frame_budget_ms.
func advance(years: float, years_per_second: float = 0.0, budget_ms: float = -1.0) -> void:
	var started := Time.get_ticks_usec()
	var near := 2.0 * maxf(_dt, _next_tick_years(years_per_second))
	if hazards != null:
		# Volcanoes, impacts and quakes happen on the planet clock, not on evolution's
		# ticks: drawn first, for the time the ticks below are about to cover.
		# In deep time there are far too many to follow one by one, so they are drawn a few
		# times a second (fewer, heavier samples) instead of every frame, which costs as much each time.
		_hazard_years += years
		# They move the ground, so they wait while a plate step is under way.
		if (plates == null or not plates.stepping) and (years_per_second < HAZARD_BATCH_SPEED \
				or _hazard_years >= years_per_second * HAZARD_BATCH_S):
			hazards.step(_hazard_years, year + minf(_pending, near) + years)
			_hazard_years = 0.0
	var behind_before := maxf(_pending - near, 0.0)
	_pending += years
	var budget_us := int((budget_ms if budget_ms > 0.0 else bio.frame_budget_ms) * 1000.0)
	# The disasters above count, but life always gets some of the frame.
	var deadline := maxi(started + budget_us, Time.get_ticks_usec() + budget_us / MIN_SHARE)
	pacer.deadline = deadline
	var finished := 0
	while true:
		if _phase == Phase.IDLE:
			var dt := _tick_years(years_per_second)
			if _pending < dt or finished >= bio.max_ticks_per_frame:
				break
			_dt = dt
			_begin_tick()
		_run_phase(deadline)
		if _phase == Phase.IDLE:
			_pending -= _dt
			finished += 1
		if Time.get_ticks_usec() >= deadline:
			break
	if hazards != null and years > 0.0:
		# The share of the clock's years life is living through, over the last second or so.
		_share_clock = _share_clock * SHARE_MEMORY + years
		_share_life = _share_life * SHARE_MEMORY + years - (maxf(_pending - near, 0.0) - behind_before)
		var share := clampf(_share_life / _share_clock, 0.0, 1.0)
		hazards.life_share = 1.0 if share > 0.999 else share


## Length (years) of the tick to start now: what suits the clock speed, or longer
## when life is behind. A long tick costs about as much as a short one, so ticks settle
## at the length this machine needs to keep up: the slower it is, or the richer life
## gets, the longer they are, and life stays within a few ticks of the clock.
func _tick_years(years_per_second: float) -> float:
	var dt := _next_tick_years(years_per_second)
	if not bio.adaptive_step or years_per_second <= 0.0:
		return dt
	return clampf(_pending / maxf(bio.catch_up_ticks, 1.0), dt, maxf(bio.catch_up_max_years_per_tick, dt))


## Whether life is far enough behind the clock to be taking longer ticks.
func is_catching_up(years_per_second: float) -> bool:
	return _tick_years(years_per_second) > _next_tick_years(years_per_second) \
			or _pending > bio.catch_up_ticks * bio.catch_up_max_years_per_tick


## Years the next tick should cover at this clock speed.
func _next_tick_years(years_per_second: float) -> float:
	if not bio.adaptive_step or years_per_second <= 0.0:
		return bio.years_per_tick
	var lo: float = bio.min_years_per_tick
	var hi := maxf(bio.max_years_per_tick, lo)
	return clampf(years_per_second * bio.target_tick_seconds, lo, hi)


## How far life is behind the planet clock (years), counting the tick in progress.
func lag_years() -> float:
	return _pending


## Whether no tick is half done (life can be read or changed safely).
func is_idle() -> bool:
	return _phase == Phase.IDLE


## Finishes what a tick has begun with the ground and the climate, so they can be changed or let go.
func settle() -> void:
	while _phase == Phase.BEGIN:
		pacer.go_on(Pacer.NEVER)


## Life owes the clock only the years up to clock_year: drops any further backlog.
func sync_to(clock_year: float) -> void:
	_pending = maxf(clock_year - year, 0.0) + (0.0 if is_idle() else _dt)


## Events since the last call (plain sentences), oldest first.
func take_events() -> PackedStringArray:
	var e := _events
	_events = PackedStringArray()
	if hazards != null:
		e.append_array(hazards.take_events())
	return e


func living_species() -> int:
	return reg.living.size()


func has_life() -> bool:
	return reg.living.size() > 0


# --- Tick ---------------------------------------------------------------------------

## Moves the ground and the climate on to the tick's time. May take several frames (Phase.BEGIN).
func _begin_tick() -> void:
	_phase = Phase.BEGIN
	tick += 1
	year += _dt
	_f = _dt / bio.reference_tick_years
	_scaled = absf(_f - 1.0) > 1.0e-9
	_stretch = maxf(_f / FULL_DETAIL_TICKS, 1.0)
	_min_mig = bio.extinction_biomass * bio.min_migrant_factor * minf(_f, FULL_DETAIL_TICKS)
	var ref: float = bio.reference_tick_years
	var due_env := _boundary(0, bio.environment_interval_ticks * ref)
	_due_spec = _boundary(1, bio.speciation_interval_ticks * ref)
	_due_hist = _boundary(2, bio.history_interval_ticks * ref)
	var refreshed := false
	if glacial != null:
		refreshed = await _step_glacial()
	if plates != null and year >= _next_plate_year:
		# A long tick can span more than the crust may move in one step (half a
		# vertex): take it in equal sub-steps. One step when the span is short enough.
		var span := year - _last_plate_year
		var sub := maxi(ceili(span / plates.max_step_years() - 1.0e-9), 1)
		if bio.plate_max_substeps > 0:
			sub = mini(sub, bio.plate_max_substeps)
		for _k in sub:
			await plates.step(span / sub)
		_last_plate_year = year
		_next_plate_year = year + _plate_interval()
		if hazards != null:
			await hazards.rebuild_weights()
		if pacer.due():
			await pacer.resumed
		await set_terrain(plates.elev)
		if pacer.due():
			await pacer.resumed
		await _refresh_environment()
	elif due_env and not refreshed:
		await _refresh_environment()
	if hazards != null:
		await _run_hazards()
	if reg.living.is_empty():
		_try_origin()
	if reg.living.is_empty():
		if _due_hist:
			_record_history()
		_phase = Phase.IDLE
		return   # Nothing to simulate: the tick is done.
	_mig_count = 0
	_flux_w += _f
	_set_phase(Phase.GROW)


## What the disasters since the last tick did to the air and terrain. (They
## themselves are drawn each frame in advance(), on the planet clock.)
func _run_hazards() -> void:
	_add_co2(hazards.take_co2())
	if hazards.major_change or _terrain_stale:
		hazards.major_change = false
		_terrain_stale = false
		await set_terrain(plates.elev)
		if pacer.due():
			await pacer.resumed
	# A haze that has changed a lot since the climate was last solved needs a new solve.
	var tau := hazards.haze_tau_life(year, _dt)
	if absf(tau - _tau_applied) > maxf(0.03, 0.25 * _tau_applied):
		await _refresh_environment()


## Kills a share of the life around a place: mortality (0..1) at the centre,
## falling off toward radius_km; radius_km <= 0 means everywhere equally.
## land / sea scale the death rate on land and in the sea.
func disturb(dir: Vector3, radius_km: float, mortality: float, land := 1.0, sea := 1.0) -> void:
	var rm: float = _cfg.radius_m()
	var tile_km2 := 4.0 * PI * pow(rm / 1000.0, 2.0) / grid.count
	var global := radius_km <= 0.0
	var reach := maxf(radius_km, 0.6 * sqrt(tile_km2) * 1.07)
	var cos_r := cos(minf(reach * 1000.0 / rm, PI))
	var cover := 1.0 if global else clampf(PI * radius_km * radius_km / tile_km2, 0.0, 1.0)
	var tiles := PackedInt32Array()
	if global:
		tiles.resize(grid.count)
		for t in grid.count:
			tiles[t] = t
	else:
		# Walk outward from the nearest tile, as far as the radius reaches.
		var first := grid.nearest(dir)
		tiles.append(first)
		_hit_mark[first] = _hit_id + 1
		_hit_id += 1
		var head := 0
		while head < tiles.size():
			var u := tiles[head]
			head += 1
			for k in range(grid.nbr_start[u], grid.nbr_start[u + 1]):
				var w := grid.nbr[k]
				if _hit_mark[w] != _hit_id and grid.dirs[w].dot(dir) >= cos_r:
					_hit_mark[w] = _hit_id
					tiles.append(w)
	for t in tiles:
		var f := mortality
		if not global:
			var x := acos(clampf(grid.dirs[t].dot(dir), -1.0, 1.0)) * rm / 1000.0 / reach
			f = mortality * (1.0 - 0.7 * x * x) * cover
		f *= land if env.is_ocean[t] == 0 else sea
		if f <= 0.0:
			continue
		var keep := 1.0 - minf(f, 1.0)
		var base := t * slots
		for k in slots:
			if slot_species[base + k] >= 0:
				slot_biomass[base + k] *= keep


## Haze (optical depth) the climate was last solved with.
func haze_tau() -> float:
	return _tau_applied


## What is alive now, to measure a disaster's toll: {"biomass": total,
## "species": {id: true}}. finish_off: populations too small to survive die now.
func census(finish_off := false) -> Dictionary:
	var total := 0.0
	var species := {}
	var ext: float = bio.extinction_biomass
	for i in slot_species.size():
		if slot_species[i] < 0:
			continue
		if slot_biomass[i] >= ext:
			total += slot_biomass[i]
			species[slot_species[i]] = true
		elif finish_off:
			slot_biomass[i] = 0.0
	return {"biomass": total, "species": species}


## What died since census() returned `before`: {"share": of all life (0..1),
## "species": how many were wiped out, "alive": was there anything to kill}.
func toll_since(before: Dictionary) -> Dictionary:
	var after := census(true)
	var gone := 0
	for id in before["species"]:
		if not after["species"].has(id):
			gone += 1
	var had: float = before["biomass"]
	return {"share": clampf(1.0 - float(after["biomass"]) / had, 0.0, 1.0) if had > 0.0 else 0.0,
			"species": gone, "alive": had > 0.0}


## Share of coastal life that survives flooding `depth` metres deep.
static func _flood_keep(depth: float) -> float:
	return 1.0 if depth <= 0.0 else 1.0 - clampf(0.3 * minf(depth, 1.0) + 0.08 * depth, 0.0, 0.95)


## Life lost to a tsunami's flooding of the coast: flood (m) per terrain vertex.
## done: the flooding already applied, if the wave is still running (only what it
## adds kills). Returns how many places are flooded.
func apply_flood(flood: PackedFloat32Array, done := PackedFloat32Array()) -> int:
	var hit := 0
	var now := {}       # Tile -> deepest flood of its terrain vertices (there are about four per tile)
	var earlier := {}
	for v in flood.size():
		if flood[v] <= 0.0:
			continue
		hit += 1
		var tile := v if v < grid.count else grid.nearest(plates.grid.dirs[v])
		now[tile] = maxf(now.get(tile, 0.0), flood[v])
		if not done.is_empty():
			earlier[tile] = maxf(earlier.get(tile, 0.0), done[v])
	for t: int in now:
		var keep := _flood_keep(now[t]) / _flood_keep(earlier.get(t, 0.0))
		if keep >= 1.0:
			continue
		var base := t * slots
		for k in slots:
			if slot_species[base + k] >= 0:
				slot_biomass[base + k] *= keep
	return hit


## Terrain was changed from outside the tick (a manual disaster): redraw it
## and rebuild the tiles at the next tick.
func terrain_edited() -> void:
	_terrain_stale = true
	terrain_version += 1


## True once each time evolution time crosses a multiple of `interval` years
## (the time-based form of "every N ticks"; slot picks one of the counters).
func _boundary(slot: int, interval: float) -> bool:
	var idx := int(floor(year / maxf(interval, 1.0) + 1.0e-9))
	if idx > _bound_idx[slot]:
		_bound_idx[slot] = idx
		return true
	return false


func _set_phase(p: int) -> void:
	_phase = p
	_cursor = 0
	if p == Phase.MEANS:
		_mean_w.resize(reg.count)
		_mean_w.fill(0.0)
		_mean_acc.resize(reg.count * GB)
		_mean_acc.fill(Vector4.ZERO)
	elif p == Phase.SPECIATE:
		_new_ids.clear()
		_new_founders.clear()
		_cap_merge_done = false
		_spec_quota = INF
		if _stretch > 1.0:
			_spec_quota = maxf(reg.living.size() * bio.catch_up_split_share_per_myr, bio.catch_up_split_min_per_myr) \
					* (year - _spec_from) / 1.0e6


## Runs the current phase (and the ones after it) until the tick is done or
## the deadline passes.
func _run_phase(deadline: int) -> void:
	while _phase != Phase.IDLE:
		match _phase:
			Phase.BEGIN:
				if pacer.due():
					return
				pacer.go_on(deadline)
			Phase.GROW:
				while _cursor < grid.count:
					var end := mini(_cursor + CHUNK, grid.count)
					_grow(_cursor, end)
					_cursor = end
					if Time.get_ticks_usec() >= deadline:
						return
				_set_phase(Phase.MIGRATE)
			Phase.MIGRATE:
				while _cursor < _mig_count:
					var end := mini(_cursor + CHUNK * 8, _mig_count)
					_migrate(_cursor, end)
					_cursor = end
					if Time.get_ticks_usec() >= deadline:
						return
				if _due_spec:
					_set_phase(Phase.MEANS)
				elif _due_hist:
					_set_phase(Phase.CENSUS)
				else:
					_phase = Phase.IDLE
			Phase.MEANS:
				while _cursor < grid.count:
					var end := mini(_cursor + CHUNK * 2, grid.count)
					_accumulate_means(_cursor, end)
					_cursor = end
					if Time.get_ticks_usec() >= deadline:
						return
				_finish_means()
				_set_phase(Phase.SPECIATE)
			Phase.SPECIATE:
				while _cursor < grid.count:
					var end := mini(_cursor + CHUNK, grid.count)
					_speciate(_cursor, end)
					_cursor = end
					if Time.get_ticks_usec() >= deadline:
						return
				_spec_from = year
				_set_phase(Phase.CENSUS)
			Phase.CENSUS:
				_census()
				_phase = Phase.IDLE


## Climate at the current evolution time (the star brightens with age).
func _refresh_environment() -> void:
	_update_atmosphere()
	var age: float = _initial_age + year * PlanetConfig.YEAR_S / _cfg.star_lifetime_s()
	_cfg.star_age_fraction = minf(age, 1.0)
	if hazards != null:
		_tau_applied = hazards.haze_tau_life(year, maxf(_dt, 1.0))
		_cfg.aerosol_tau = _tau_applied
	if glacial != null:
		glacial.apply(_cfg)   # The orbit cycles, so the sunlight table is rebuilt too
		_insol = Climate.insolation_table(_cfg)
		# Sea level follows the ice sheets (in steps, as rebuilding the tiles isn't free).
		if absf(glacial.sea_level_m() - _sea_applied_m) >= SEA_LEVEL_STEP_M:
			_sea_applied_m = glacial.sea_level_m()
			await _apply_terrain(false)
	if pacer.due():
		await pacer.resumed
	climate = Climate.solve(_cfg, _insol, _prev_t)
	_prev_t = climate["t_global"]
	_update_tide()
	if pacer.due():
		await pacer.resumed
	await env.set_climate(grid, _cfg, climate, _insol, bio)
	_ice_share = -1.0
	if pacer.due():
		await pacer.resumed
	_update_vent_mats()


## The moons' tides now. Their orbits drift on this biosphere's own clock, so a run stays
## reproducible at any display speed.
func _update_tide() -> void:
	TidalEvolution.advance(_tide_cfg, (year - _tide_year) * PlanetConfig.YEAR_S)
	_tide_year = year
	env.tide_m = 0.0
	for m in _tide_cfg.moons:
		env.tide_m += _tide_cfg.tide_amplitude_m(float(m["diameter_km"]), float(m["distance_radii"]))


## Mats of chemosynthetic microbes spread over the sea floor around active vents
## once life has started (they are the plants of the vent): they grow towards the
## vent's strength within a few thousand years and wither as the vent fades.
func _update_vent_mats() -> void:
	var dy := maxf(year - _mat_year, 0.0)
	_mat_year = year
	var alive := has_life()
	var grow := 1.0 - exp(-dy / VENT_MAT_GROW_YEARS)
	var fade := 1.0 - exp(-dy / VENT_MAT_FADE_YEARS)
	for t in grid.count:
		var target := 0.0
		if alive and env.is_ocean[t] == 1 and env.temp_k[t] < env.boiling_k:
			target = clampf((env.vent[t] - 0.1) / 0.5, 0.0, 1.0)
		var m := vent_mat[t]
		vent_mat[t] = m + (target - m) * (grow if target > m else fade)


## Moves the ice sheets on to the present (the orbit cycles faster than the
## environment is refreshed). Returns true if it refreshed the environment.
func _step_glacial() -> bool:
	_events.append_array(glacial.advance(year, _prev_t, _cfg))
	if glacial.last_onsets > 0 and bio.glacial_mortality > 0.0:
		_glacial_stress(mini(glacial.last_onsets, 3))
	if absf(glacial.ice - _cfg.glacial_ice) >= 0.03:
		await _refresh_environment()
		return true
	return false


## Life lost when a glacial period begins: the cold and the ice take most at the
## poles and little in the tropics; the sea buffers it.
func _glacial_stress(onsets: int) -> void:
	for t in grid.count:
		var w := clampf((absf(grid.lat_deg[t]) - 25.0) / 55.0, 0.0, 1.0)
		if w <= 0.0:
			continue
		var loss := 1.0 - pow(1.0 - bio.glacial_mortality * w * w, float(onsets))
		if env.is_ocean[t] == 1:
			loss *= 0.4
		var keep := 1.0 - loss
		var base := t * slots
		for k in slots:
			if slot_species[base + k] >= 0:
				slot_biomass[base + k] *= keep


## Life changes the air. O2 comes from oxygenic photosynthesis (land plants
## bury more carbon), but the rocks and volcanic gases soak it up first (a
## finite reservoir, which is why oxygen stays near zero for a long time), and
## weathering takes a share back. CO2 follows the balance between volcanic
## outgassing and silicate weathering, which warm, wet land with plants speeds
## up (the temperature term is the planet's thermostat). The values go back
## into the private PlanetConfig, so the climate, ozone and aerobic metabolism
## all follow.
func _update_atmosphere() -> void:
	if not bio.atmosphere_feedback or _t_ref < 0.0:
		return
	var dt_myr := (year - _atm_year) / 1.0e6
	if dt_myr <= 0.0:
		return
	_atm_year = year
	var ticks := _flux_w if _flux_w > 0.0 else 1.0
	var f_oxy := _flux_oxy / ticks
	var f_plant := _flux_plant / ticks
	var f_meth := _flux_meth / ticks
	_flux_oxy = 0.0
	_flux_plant = 0.0
	_flux_meth = 0.0
	_flux_w = 0.0
	var ref := maxf(bio.flux_reference, 1.0e-6)
	var plant_share := clampf(f_plant / ref, 0.0, 1.0)
	var photo_share := clampf(f_oxy / ref, 0.0, 1.0)
	# --- Oxygen
	var source: float = bio.o2_per_flux * f_oxy * (1.0 + bio.o2_plant_boost * plant_share) * dt_myr
	var absorbed := minf(_o2_sink, source)
	_o2_sink -= absorbed
	source -= absorbed
	o2_percent = (o2_percent + source) / (1.0 + bio.o2_weathering * dt_myr)
	o2_percent = clampf(o2_percent, 0.0, 40.0)
	# --- Carbon dioxide
	var land_f := clampf((1.0 - env.ocean_fraction) / _land_ref, 0.2, 3.0)
	var warm := exp(clampf((_prev_t - _t_ref) / maxf(bio.co2_temp_scale, 0.1), -3.0, 3.0))
	var strength: float = land_f * warm * (1.0 + bio.co2_plant_weathering * plant_share + bio.co2_photo_drawdown * photo_share)
	var target := clampf(_co2_ref / (strength * strength), bio.co2_min_percent, 100.0)
	target = minf(target, maxf(_co2_ref, bio.co2_min_percent)) if strength >= 1.0 else target
	var relax := minf(dt_myr / maxf(bio.co2_relax_myr, 0.1), 1.0)
	if _sea_active():
		# The thermostat moves the carbon of air and sea together; the sea then
		# shares it out again at the current temperature (a warm sea holds less).
		var t_sea := Chemistry.sea_temperature(_prev_t)
		var p: float = _cfg.pressure_atm
		var now := Chemistry.total_carbon(co2_percent / 100.0, p, _alk, _ocean_k, _air_mol, _sea_l)
		var goal := Chemistry.total_carbon(target / 100.0, p, _alk, t_sea, _air_mol, _sea_l)
		_share_carbon(now + (goal - now) * relax, t_sea)
		# Carbonate compensation: the sea's alkalinity follows calcite saturation.
		var sat := Chemistry.alk_saturated(co2_percent / 100.0 * p, t_sea)
		_alk += (sat - _alk) * minf(dt_myr / maxf(bio.carbonate_compensation_myr, 1.0e-3), 1.0)
		ocean_ph = Chemistry.ph(co2_percent / 100.0 * p, _alk, t_sea)
		env.ocean_ph = ocean_ph
	else:
		co2_percent += (target - co2_percent) * relax
		ocean_ph = 0.0
		env.ocean_ph = 0.0
	_update_methane(dt_myr * 1.0e6, f_meth, plant_share)
	_cfg.o2_percent = o2_percent
	_cfg.co2_percent = co2_percent
	_cfg.ch4_ppm = ch4_ppm


## The sea and its carbonate chemistry exist: liquid water at the surface.
func _sea_active() -> bool:
	return bio.ocean_chemistry and _sea_l > 0.0 and _cfg.pressure_atm >= 0.00604 \
			and _prev_t < env.boiling_k


## Starting state of the chemistry: the ocean's volume, the alkalinity that
## balances the starting CO2 (calcite saturation), and the methane source that
## balances the starting methane.
func _init_chemistry() -> void:
	var r: float = _cfg.radius_m()
	var area := 4.0 * PI * r * r
	_air_mol = Chemistry.air_moles(_cfg.pressure_atm, r, _cfg.surface_gravity())
	var sea_tiles := 0
	var depth_sum := 0.0
	for t in grid.count:
		if env.is_ocean[t] == 1:
			sea_tiles += 1
			depth_sum += env.depth_km[t]
	if sea_tiles > 0 and _cfg.water_percent > 0.0:
		var mean_depth_m := depth_sum / sea_tiles * 1000.0
		_sea_l = area * float(sea_tiles) / grid.count * mean_depth_m * 1000.0
	_ocean_k = Chemistry.sea_temperature(_prev_t)
	_alk = Chemistry.alk_saturated(co2_percent / 100.0 * _cfg.pressure_atm, _ocean_k)
	if _sea_active():
		ocean_ph = Chemistry.ph(co2_percent / 100.0 * _cfg.pressure_atm, _alk, _ocean_k)
	env.ocean_ph = ocean_ph
	ch4_ppm = _cfg.ch4_ppm
	var tau0 := Chemistry.ch4_lifetime_years(o2_percent, bio.ch4_anoxic_lifetime_years, bio.ch4_o2_half)
	_ch4_src0 = maxf(bio.ch4_abiotic_ppm_per_yr, ch4_ppm / tau0)


## Puts `percent` of CO2 (of the air) into the air and lets the sea take its share.
func _add_co2(percent: float) -> void:
	if percent == 0.0:
		return
	if not _sea_active():
		co2_percent = clampf(co2_percent + percent, 0.0, 100.0)
		return
	var t_sea := Chemistry.sea_temperature(_prev_t)
	var p: float = _cfg.pressure_atm
	var total := Chemistry.total_carbon(co2_percent / 100.0, p, _alk, _ocean_k, _air_mol, _sea_l) \
			+ percent / 100.0 * _air_mol
	_share_carbon(total, t_sea)
	ocean_ph = Chemistry.ph(co2_percent / 100.0 * p, _alk, t_sea)
	env.ocean_ph = ocean_ph


## Splits `total_mol` of carbon between air and sea at sea temperature t_sea.
func _share_carbon(total_mol: float, t_sea: float) -> void:
	var f := Chemistry.partition(total_mol, _cfg.pressure_atm, _alk, t_sea, _air_mol, _sea_l)
	co2_percent = clampf(f * 100.0, 0.0, 100.0)
	_ocean_k = t_sea


## Methane: sources (vents, methanogens, wetlands) against oxidation, whose
## lifetime shrinks as oxygen builds up. The lifetime is far shorter than a
## tick, so the amount follows its steady state, source x lifetime.
## years: time since the last update; methanogens: anaerobic biomass flux;
## plant_share: 0..1 land plant cover for wetlands.
func _update_methane(years: float, methanogens: float, plant_share: float) -> void:
	var tau := Chemistry.ch4_lifetime_years(o2_percent, bio.ch4_anoxic_lifetime_years, bio.ch4_o2_half)
	var source: float = _ch4_src0 + bio.ch4_per_biomass * methanogens + bio.ch4_wetland_ppm_per_yr * plant_share
	var target: float = minf(source * tau, bio.ch4_max_ppm)
	ch4_ppm += (target - ch4_ppm) * (1.0 - exp(-years / tau))
	ch4_ppm = clampf(ch4_ppm, 0.0, bio.ch4_max_ppm)
	# Milestones in the log.
	var peak := maxf(float(_milestones.get("ch4_peak", 0.0)), ch4_ppm)
	_milestones["ch4_peak"] = peak
	if ch4_ppm > 100.0 and not _milestones.has("ch4_rich"):
		_milestones["ch4_rich"] = true
		_events.append("Methane builds up in the air: %s ppm, made by microbes that live without oxygen." % _ppm_text(ch4_ppm))
	if _milestones.has("ch4_rich") and ch4_ppm < 0.1 * peak and o2_percent > 0.05 and not _milestones.has("ch4_gone"):
		_milestones["ch4_gone"] = true
		_events.append("Oxygen destroys the methane: it falls from %s to %s ppm, and its greenhouse warming goes with it." % [
				_ppm_text(peak), _ppm_text(ch4_ppm)])
	if ocean_ph > 0.0:
		var acid := bool(_milestones.get("acid", false))
		if ocean_ph < 6.5 and not acid:
			_milestones["acid"] = true
			_events.append("The sea turns acid: pH %.1f from dissolved CO2. Sea life is under stress." % ocean_ph)
		elif ocean_ph > 7.0 and acid:
			_milestones["acid"] = false
			_events.append("The sea recovers from acidification: pH back to %.1f." % ocean_ph)


static func _ppm_text(v: float) -> String:
	return "%d" % roundi(v) if v >= 10.0 else "%.2f" % v


## Rare: a complex cell gives up making its own food and lives by engulfing its
## neighbours. From then on it is a predator, if it eats other eaters, or prey, if it eats
## mats and other microbes; animals evolve from both. Small steps cannot get there:
## half an eater does worse than either way of life.
func _try_engulfing() -> void:
	if year < _next_engulf_year:
		return
	# One go per million years; a long tick takes all of its goes at once.
	var goes := _goes_since(_next_engulf_year)
	_next_engulf_year = year + 1.0e6
	if rng.randf() >= _chance(bio.engulfing_chance_per_myr, goes):
		return
	var role := Genome.pick_eater_role(rng, _predator_chance())
	var hosts := PackedInt32Array()
	for i in slot_species.size():
		if slot_species[i] >= 0 and slot_biomass[i] >= bio.engulfing_min_biomass:
			if role == Genome.Role.PREDATOR and _prey[i / slots] <= 0.0:
				continue   # Nothing to hunt here
			var ho := i * G
			if slot_genome[ho + Genome.EUKARYOTE] >= bio.engulfing_host_eukaryote \
					and slot_genome[ho + Genome.PLASTID] <= 0.5 \
					and Genome.metabolism_shares(slot_genome, ho).z < 0.5:
				hosts.append(i)
	if hosts.is_empty():
		return
	var h := hosts[rng.randi() % hosts.size()]
	var target := _slot_for_newcomer(h / slots, h, -1)
	if target < 0:
		return
	var o := target * G
	Genome.copy(slot_genome, h * G, slot_genome, o)
	slot_genome[o + Genome.HETERO] = 0.9
	Genome.set_role(slot_genome, o, role)
	var id := reg.add(slot_species[h], year, slot_genome, o, rng)
	_record_birth(id, h / slots)
	slot_species[target] = id
	slot_biomass[target] = minf(slot_biomass[h] * 0.5, 0.05)
	_count_newcomer(id, slot_biomass[target])


## The chance that a cell that starts to eat becomes a predator. The first eaters are
## always prey: no predators until a prey species has lived.
func _predator_chance() -> float:
	return bio.eater_predator_chance if _milestones.has("role%d" % Genome.Role.PREY) else 0.0


## The most abundant living animal with a body and limbs, or -1.
func limbed_animal() -> int:
	var best := -1
	for id in reg.living:
		if SpeciesTraits.is_limbed_animal(reg.traits[id]["tiers"]) \
				and (best < 0 or reg.biomass[id] > reg.biomass[best]) and slot_species.has(id):
			best = id
	return best


## Not natural evolution: a living lineage grows a many-celled body with limbs in a single
## leap. Only for the player's "skip to creatures with limbs", when evolution takes too long.
## It starts where its parent lives with the most to eat. Returns the new species, or -1
## if there is nothing alive to start from. Call only when is_idle().
func leap_to_limbs() -> int:
	var host := -1
	var host_score := 0.0
	var foods := PackedFloat32Array()   # Per slot: what an eater there would find
	foods.resize(slot_species.size())
	var totals := {}                    # Species -> how well its populations would do
	for t in grid.count:
		var food := 0.0
		for i in range(t * slots, (t + 1) * slots):
			if slot_species[i] >= 0:
				food += slot_biomass[i] * (1.0 - Genome.metabolism_shares(slot_genome, i * G).z)
		for i in range(t * slots, (t + 1) * slots):
			var id := slot_species[i]
			if id < 0 or slot_genome[i * G + Genome.PLASTID] > 0.5 \
					or Genome.is_predator(Genome.role_of(slot_genome, i * G)):
				continue   # Plants stay plants, and predators cannot live on this food
			foods[i] = food
			# Complex cells and those that already live by eating are the closest.
			var near := 0.2 + slot_genome[i * G + Genome.EUKARYOTE] + Genome.metabolism_shares(slot_genome, i * G).z
			totals[id] = float(totals.get(id, 0.0)) + food * near
			if totals[id] > host_score:
				host_score = totals[id]
				host = id
	if host < 0:
		return -1
	var homes: Array = []
	for i in slot_species.size():
		if slot_species[i] == host and foods[i] > 0.0:   # (0 for plants and predators)
			homes.append(i)
	homes.sort_custom(func(a: int, b: int) -> bool: return foods[a] > foods[b])
	var new_id := -1
	var used := {}
	for h: int in homes:
		var t := h / slots
		if used.has(t):
			continue
		var target := _slot_for_newcomer(t, h, -1)
		if target < 0:
			continue
		used[t] = true
		var o := target * G
		Genome.copy(slot_genome, h * G, slot_genome, o)
		Genome.stick(slot_genome, o)
		Genome.set_role(slot_genome, o, Genome.Role.PREY)   # An animal that lives on the food found above
		slot_genome[o + Genome.HETERO] = 0.9
		slot_genome[o + Genome.EUKARYOTE] = maxf(slot_genome[o + Genome.EUKARYOTE], 0.8)
		slot_genome[o + Genome.BODY_SIZE] = 0.72
		slot_genome[o + Genome.SYMMETRY] = 0.9
		slot_genome[o + Genome.LIMBS] = 0.75
		if new_id < 0:
			new_id = reg.add(host, year, slot_genome, o, rng)
			_record_birth(new_id, t)
			_count_newcomer(new_id, 0.0)
			reg.tiles[new_id] = 0
		slot_species[target] = new_id
		slot_biomass[target] = clampf(foods[h] * 0.1, 0.01, 0.05)
		reg.biomass[new_id] += slot_biomass[target]
		reg.tiles[new_id] += 1
		if used.size() >= LEAP_TILES:
			break
	return new_id


## Goes (one per million years) missed since one fell due, at most what this tick covers.
func _goes_since(due: float) -> float:
	return clampf((year - due) / 1.0e6 + 1.0, 1.0, maxf(_dt / 1.0e6, 1.0))


## A one-population species shows its true size until the next census counts it.
func _count_newcomer(id: int, amount: float) -> void:
	reg.biomass[id] = amount
	reg.tiles[id] = 1


## A slot on tile t for a new species: a free one, or the smallest population's
## (never those of a or b). -1 if there is none.
func _slot_for_newcomer(t: int, a: int, b: int) -> int:
	var target := -1
	var smallest := INF
	for u in slots:
		var j := t * slots + u
		if j == a or j == b:
			continue
		if slot_species[j] < 0:
			return j
		if slot_biomass[j] < smallest:
			smallest = slot_biomass[j]
			target = j
	return target


## Rare: a complex aerobic cell swallows an oxygen-producing microbe on a
## shared tile and keeps it as a chloroplast, founding the algae.
func _try_endosymbiosis() -> void:
	if year < _next_endo_year:
		return
	var goes := _goes_since(_next_endo_year)
	_next_endo_year = year + 1.0e6
	if rng.randf() >= _chance(bio.endosymbiosis_chance_per_myr, goes):
		return
	var K := slots
	var gn := slot_genome
	var min_b: float = bio.endosymbiosis_min_biomass
	var cands := PackedInt32Array()   # host slot, symbiont slot, pairs
	for t in grid.count:
		var base := t * K
		for s in K:
			var h := base + s
			if slot_species[h] < 0 or slot_biomass[h] < min_b:
				continue
			var ho := h * G
			if gn[ho + Genome.EUKARYOTE] < bio.endosymbiosis_host_eukaryote \
					or gn[ho + Genome.AEROBIC] < bio.endosymbiosis_host_aerobic \
					or gn[ho + Genome.PLASTID] > 0.5 \
					or Genome.role_of(gn, ho) != Genome.Role.NONE:   # Eaters stay eaters
				continue
			for u in K:
				var m := base + u
				if u == s or slot_species[m] < 0 or slot_biomass[m] < min_b:
					continue
				var mo := m * G
				if gn[mo + Genome.OXYGENIC] > 0.5 and gn[mo + Genome.PHOTO] > bio.photo_threshold \
						and gn[mo + Genome.EUKARYOTE] < 0.5 and gn[mo + Genome.STICKY] < 0.5:
					cands.append(h)
					cands.append(m)
					break
	if cands.is_empty():
		return
	var pick := (rng.randi() % (cands.size() / 2)) * 2
	var h := cands[pick]
	var m := cands[pick + 1]
	var t := h / K
	# A slot for the newcomer: a free one, or displace the smallest that is not the partners.
	var target := _slot_for_newcomer(t, h, m)
	if target < 0:
		return
	var o := target * G
	Genome.copy(gn, h * G, gn, o)
	var mo := m * G
	gn[o + Genome.PHOTO] = maxf(gn[o + Genome.PHOTO], 0.8)
	gn[o + Genome.CHEMO] = gn[o + Genome.CHEMO] * 0.3
	gn[o + Genome.OXYGENIC] = 1.0
	gn[o + Genome.PLASTID] = 1.0
	gn[o + Genome.PIGMENT] = gn[mo + Genome.PIGMENT]
	var host_id := slot_species[h]
	var id := reg.add(host_id, year, gn, o, rng)
	_record_birth(id, t)   # Trait sheet and birth conditions, like every other new species
	slot_species[target] = id
	slot_biomass[target] = minf(slot_biomass[h], 0.05)
	_count_newcomer(id, slot_biomass[target])
	_endosymbioses += 1
	if _endosymbioses == 1:
		_events.append("Endosymbiosis: a complex cell has swallowed an oxygen-producing microbe and kept it as a chloroplast, the first alga (%s)." % reg.name_of(id))


func _try_origin() -> void:
	if year < bio.origin_delay_years or (origins > 0 and not bio.allow_reorigin):
		return
	if rng.randf() >= bio.origin_chance_per_myr * _dt / 1.0e6:
		return
	var hot := PackedInt32Array()
	var shallow := PackedInt32Array()
	var pools := PackedInt32Array()
	var vent_sum := 0.0
	var pool_sum := 0.0
	var boil := minf(env.boiling_k, 380.0)
	for t in grid.count:
		if env.is_ocean[t] == 0 or env.ice[t] >= 1.0:
			continue
		var tk := env.temp_k[t]
		if tk < 273.0 or tk >= boil:
			continue
		if env.pool[t] >= bio.origin_min_pool:
			pools.append(t)
			pool_sum += env.pool[t] * env.pool_soup
		if env.vent[t] >= bio.origin_min_vent:
			hot.append(t)
			vent_sum += env.vent[t]
		elif env.depth_km[t] < 0.5 and env.vent[t] > 0.05:
			shallow.append(t)
	# The planet decides: strong tides on warm shores favour pools, active ridges favour vents.
	pool_sum *= bio.origin_pool_weight
	var in_pool := pool_sum > 0.0 and rng.randf() * (pool_sum + vent_sum) < pool_sum
	var sites := pools if in_pool else (hot if not hot.is_empty() else shallow)
	if sites.is_empty():
		return
	var t := sites[rng.randi() % sites.size()]
	var i := t * slots
	Genome.founder(slot_genome, i * G, rng, env.temp_k[t], env.habitat[t])
	var id := reg.add(-1, year, slot_genome, i * G, rng)
	_record_birth(id, t, in_pool)
	slot_species[i] = id
	slot_biomass[i] = 0.05
	total_biomass = 0.05
	_count_newcomer(id, 0.05)
	if in_pool:
		# The tides wash the first cells along the coast. Shores rise and sink within a few
		# million years, so life in a single pool would seldom last.
		for k in range(grid.nbr_start[t], grid.nbr_start[t + 1]):
			var near := grid.nbr[k]
			if env.is_ocean[near] == 0 or env.ice[near] >= 1.0:
				continue
			var j := near * slots
			for g in G:
				slot_genome[j * G + g] = slot_genome[i * G + g]
			slot_species[j] = id
			slot_biomass[j] = 0.01
			total_biomass += 0.01
			reg.tiles[id] += 1
		reg.biomass[id] = total_biomass
	origins += 1
	if first_life_year < 0.0:
		first_life_year = year
	if in_pool:
		_events.append("In a tide pool, molecules crowded together as the water dried up and joined into a thread that copies itself.")
	var where := "in a tide pool" if in_pool else ("at a hydrothermal vent" if env.vent[t] >= bio.origin_min_vent else "in a shallow sea")
	var lat := grid.lat_deg[t]
	_events.append("Life began%s: the first chemosynthetic microbes appeared %s (%.0f°%s, %.0f °C)." % [
			" again" if origins > 1 else "", where, absf(lat), "N" if lat >= 0.0 else "S",
			env.temp_k[t] - 273.15])


## GROW for tiles t0..t1-1: growth, competition, mutation and emigration.
func _grow(t0: int, t1: int) -> void:
	var K := slots
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	var e_temp := env.temp_k
	var e_moist := env.moisture
	var e_salt := env.salinity
	var e_hab := env.habitat
	var e_vent := env.vent
	var e_pool := env.pool
	var pool_food: float = bio.pool_food * env.pool_soup
	var e_light := env.light
	var e_nut := env.nutrients
	var e_uv := env.uv
	var e_swing := env.swing_k
	var e_dry := env.dry_season
	var d_stress: float = bio.dry_season_stress
	var s_stress: float = bio.season_stress
	var cap := _cap
	var rate := _rate
	var wgt := _weight
	var nic := _niche
	var nxt := _next
	var nb_start := grid.nbr_start
	var nb := grid.nbr
	var mg_sp := _mig_species
	var mg_tile := _mig_tile
	var mg_amt := _mig_amount
	var mg_gn := _mig_genome

	var tol_c: float = bio.tolerance_cost
	var uv_c: float = bio.uv_tolerance_cost
	var rep_c: float = bio.reproduction_cost
	var dis_c: float = bio.dispersal_cost
	var size_adv: float = bio.size_advantage
	var size_gc: float = bio.size_growth_cost
	var gate_lo: float = bio.body_gate_lo
	var gate_hi: float = maxf(bio.body_gate_hi, gate_lo + 1.0e-3)
	var pig_uv: float = bio.pigment_uv_shield
	var pig_lc: float = bio.pigment_light_cost
	var seg_rel: float = bio.segment_size_relief
	var sym_rel: float = bio.symmetry_dispersal_relief
	var limb_land: float = bio.limb_land_bonus
	var limb_sea: float = bio.limb_sea_cost
	var upkeep: float = bio.body_upkeep
	var f_upkeep: float = bio.feature_upkeep
	var f_spike_def: float = bio.spike_defence
	var f_horn_def: float = bio.horn_defence
	var f_fang_bite: float = bio.fang_bite
	var f_shell_def: float = bio.shell_defence
	var f_shell_gc: float = bio.shell_growth_cost
	var f_shell_uv: float = bio.shell_uv_shield
	var f_fang_e: float = bio.fang_energy_bonus
	var f_wing_l: float = bio.wing_land_bonus
	var f_wing_s: float = bio.wing_sea_cost
	var f_wing_d: float = bio.wing_dispersal_relief
	var f_neck: float = bio.neck_reach_bonus
	var f_tail_s: float = bio.tail_sea_bonus
	var f_tail_l: float = bio.tail_land_cost
	var f_coat_sw: float = bio.coat_swing_relief
	var f_coat_h: float = bio.coat_heat_cost
	# Table-driven features: gene k (Genome.FEATURE_FIRST + k) feeds the channels in fx_ch / fx_coef.
	var fx_tab := BodyFeatures.tables()
	var fx_start: PackedInt32Array = fx_tab["start"]
	var fx_ch: PackedInt32Array = fx_tab["ch"]
	var fx_coef: PackedFloat32Array = fx_tab["coef"]
	var fx_strength: float = bio.trait_strength
	var fx := PackedFloat32Array()
	fx.resize(BodyFeatures.CHANNELS)
	var shore_bonus: float = bio.shore_bonus
	var tidal_slack: float = bio.tidal_habitat_slack
	var land_pull: float = bio.land_pioneer_pull
	var land_bias: float = bio.land_mutation_bias
	var gr: float = bio.growth_rate
	var cy: float = bio.chemo_yield
	var py: float = bio.photo_yield
	var p_thr: float = bio.photo_threshold
	var p_span: float = maxf(bio.photo_full - p_thr, 1.0e-3)
	var a_bonus: float = bio.aerobic_bonus
	var h_yield: float = bio.hetero_yield
	var h_thr: float = bio.hetero_threshold
	var h_span: float = maxf(bio.hetero_full - h_thr, 1.0e-3)
	var h_hunt: float = bio.hunt_yield
	var h_press: float = bio.grazing_pressure
	var h_def: float = bio.grazing_defence
	var h_size: float = bio.hetero_size_bonus
	var h_mob: float = bio.hetero_mobility_bonus
	var h_rare: float = bio.eater_rarity
	var cunning: float = 1.0 + bio.predator_cunning
	var tracking: float = bio.predator_tracking
	var lone_power: float = bio.lone_hunter_strength
	var lone_food: float = 1.0 / bio.lone_hunter_appetite
	var prey := _prey
	var plan_jump: float = bio.body_plan_jump
	var plan_size: float = SpeciesTraits.THR["scale"][SpeciesTraits.MULTICELLULAR - 1]
	var plan_sym: float = SpeciesTraits.THR["symmetry"][0]
	var eat_s := PackedFloat32Array()     # Per slot: share of its living it makes by eating,
	var diet_s := PackedFloat32Array()    # and how much of that is meat
	var guard_s := PackedFloat32Array()   # Per slot: protection by shell or spikes
	eat_s.resize(K)
	diet_s.resize(K)
	guard_s.resize(K)
	var o2a := clampf(env.o2_percent / maxf(bio.aerobic_o2_full, 1.0e-6), 0.0, 1.0)
	var o2t: float = clampf(env.o2_percent / maxf(bio.o2_toxic_full, 1.0e-6), 0.0, 1.0) * bio.o2_toxicity
	var anoxy: float = bio.anoxygenic_yield
	var euk_cost: float = bio.eukaryote_cost
	var euk_boost: float = bio.eukaryote_aerobic_boost
	var size_cap0: float = bio.prokaryote_size_cap
	var pl_cost: float = bio.plastid_cost
	var vas_m: float = bio.vascular_moisture
	var vas_h: float = bio.vascular_height
	var vas_c: float = bio.vascular_cost
	var oxy_s := _oxy
	var plant_s := _plantness
	var e_ocean := env.is_ocean
	var flux_oxy := 0.0
	var flux_plant := 0.0
	var flux_meth := 0.0
	var meth_s := _meth
	# Acid seas cost marine life capacity (pH below the comfort level).
	var acid_loss := 0.0
	if env.ocean_ph > 0.0:
		acid_loss = bio.ph_max_penalty * clampf((bio.ph_comfort - env.ocean_ph) \
				/ maxf(bio.ph_comfort - bio.ph_lethal, 0.1), 0.0, 1.0)
	var capscale: float = bio.capacity_scale
	var inv_w2 := 1.0 / maxf(bio.niche_width * bio.niche_width, 1.0e-9)
	var ext: float = bio.extinction_biomass
	var min_mig := _min_mig
	var disp_rate: float = bio.dispersal_rate
	var boil := env.boiling_k
	var mut_p: float = bio.mutation_rate_per_myr * _dt / 1.0e6
	var f := _f
	var scaled := _scaled
	var decay := _decay
	var mut_min: float = bio.mutation_min_biomass
	var mut_split: float = bio.mutation_split
	# Mutations beyond MAX_MUTATIONS_PER_TICK are taken as bigger ones. The power is measured: 0.5
	# (a pure random walk) splits off three times too many species, 0 too few.
	var mut_size: float = bio.mutation_size * pow(_stretch, 0.3)
	var stick_p: float = _chance(bio.sticky_chance, _stretch) if can_stick() else 0.0
	var eater_stick_p: float = _chance(bio.eater_sticky_chance, _stretch) if can_stick() else 0.0
	var predator_stick_p: float = _chance(bio.predator_sticky_chance, _stretch) if can_stick() else 0.0
	var predator_p := _predator_chance()
	# The first animal is always prey: predators stay single cells until one has lived.
	var hunter_bodies: bool = _milestones.has("prey_body")
	var f_out := minf(f, FULL_DETAIL_TICKS)   # Beyond this whole populations would leave home
	var hops := roundi(_stretch)

	for t in range(t0, t1):
		var base := t * K
		var occupied := 0
		for s in K:
			if sp[base + s] >= 0:
				occupied += 1
		if occupied == 0:
			prey[t] = 0.0
			continue
		var T := e_temp[t]
		var M := e_moist[t] * (1.0 - d_stress * e_dry[t])
		var S := e_salt[t]
		var H := e_hab[t]
		var V := (e_vent[t] + e_pool[t] * pool_food) * cy
		var LN := e_light[t] * e_nut[t] * py
		var U := e_uv[t]
		var liquid := T > 250.0 and T < boil
		# Tidal shallows and wet shores: light, nutrients and little competition,
		# the stepping stone between sea and land.
		var shore_zone := exp(-pow((H - 0.5) / 0.2, 2.0))
		var h_slack := tidal_slack * shore_zone   # habitat mismatch forgiven across the shore band
		var ph_k := 1.0 - acid_loss if e_ocean[t] == 1 else 1.0
		# The food here: growers (plants, microbes) and the eaters themselves (meat).
		var growers := 0.0
		var meat := 0.0
		var graze_m := 0.0   # Biomass of eaters, by what they eat
		var hunt_m := 0.0
		for s in K:
			eat_s[s] = 0.0
			if sp[base + s] < 0:
				continue
			var fo := (base + s) * G
			var gh := gn[fo + Genome.HETERO]
			var es := gh / maxf(gn[fo + Genome.CHEMO] + gn[fo + Genome.PHOTO] + gh, 1.0e-6) * clampf((gh - h_thr) / h_span, 0.0, 1.0)
			var fd := gn[fo + Genome.DIET]
			var fb := bm[base + s]
			eat_s[s] = es
			diet_s[s] = fd
			growers += fb * (1.0 - es)
			meat += fb * es
			graze_m += fb * es * (1.0 - fd)
			hunt_m += fb * es * fd
		prey[t] = graze_m
		# Pass A: fitness -> capacity, growth rate, competitive weight, niche position.
		for s in K:
			var i := base + s
			if sp[i] < 0:
				continue
			var o := i * G
			var g_ttol := gn[o + Genome.TEMP_TOL]
			var g_mtol := gn[o + Genome.MOIST_TOL]
			var g_htol := gn[o + Genome.HABITAT_TOL]
			var t_w := 2.0 + 28.0 * g_ttol
			# Body plan and features do nothing for microbes and fade in as bodies get
			# big. Most life is microbes, so all of it is skipped while the gate is shut.
			var g_body := gn[o + Genome.BODY_SIZE]
			var lone := gn[o + Genome.ROLE] > 0.9   # A lone hunter (the highest role)
			if lone:
				g_body = minf(g_body + Genome.LONE_SIZE, 1.0)
			var gate := smoothstep(gate_lo, gate_hi, g_body)
			var body := gate > 0.0
			var f_spk := 0.0
			var f_wng := 0.0
			var f_fng := 0.0
			var f_nck := 0.0
			var f_shl := 0.0
			var f_hrn := 0.0
			var f_tal := 0.0
			var f_coat := 0.0
			var t_sw := s_stress * e_swing[t]
			if body:
				f_spk = gn[o + Genome.SPIKES]
				f_wng = gn[o + Genome.WINGS]
				f_fng = gn[o + Genome.FANGS]
				f_nck = gn[o + Genome.NECK]
				f_shl = gn[o + Genome.SHELL]
				f_hrn = gn[o + Genome.HORNS]
				f_tal = gn[o + Genome.TAIL]
				f_coat = gn[o + Genome.COVERING]
				# Table-driven features: sum their effects per channel (only for real bodies).
				fx.fill(0.0)
				if gate > 0.001 and fx_strength > 0.0:
					var fgs := gate * fx_strength
					for k in BodyFeatures.COUNT:
						var fv := gn[o + Genome.FEATURE_FIRST + k]
						if fv < 0.01:
							continue
						for e in range(fx_start[k], fx_start[k + 1]):
							fx[fx_ch[e]] += fv * fx_coef[e] * fgs
				# Insulation and hibernation soften the seasonal swing that narrows the livable range.
				t_sw = t_sw * (1.0 - f_coat_sw * f_coat * gate) * maxf(1.0 - fx[BodyFeatures.SEAS], 0.2)
			var dT := (T - (Genome.TEMP_MIN_K + Genome.TEMP_RANGE_K * gn[o + Genome.TEMP_OPT])) / sqrt(t_w * t_w + t_sw * t_sw)
			var g_plast := gn[o + Genome.PLASTID]
			var g_vasc := gn[o + Genome.VASCULAR] * g_plast   # Roots and stems need a chloroplast
			var dM := (M - gn[o + Genome.MOIST_OPT]) / (0.05 + 0.6 * g_mtol + vas_m * g_vasc)
			var dS := (S - gn[o + Genome.SALT_OPT]) / SALT_WIDTH
			var dH := maxf(absf(H - gn[o + Genome.HABITAT_OPT]) - h_slack, 0.0) / (0.03 + 0.35 * g_htol)
			var g_uv := gn[o + Genome.UV_TOL]
			var g_pig := gn[o + Genome.PIGMENT]
			var uv_dmg := U - 1.5 * g_uv - pig_uv * g_pig
			if body:
				uv_dmg = uv_dmg - f_shell_uv * f_shl * gate - fx[BodyFeatures.UV]
			uv_dmg = maxf(uv_dmg, 0.0)
			var g_seg := gn[o + Genome.SEGMENTS]
			var g_sym := gn[o + Genome.SYMMETRY]
			var g_limb := gn[o + Genome.LIMBS]
			# Energy: the metabolism shares split the budget.
			var gc := gn[o + Genome.CHEMO]
			var gp := gn[o + Genome.PHOTO]
			var gsum := maxf(gc + gp + gn[o + Genome.HETERO], 1.0e-6)
			var p_eff := clampf((gp - p_thr) / p_span, 0.0, 1.0)
			# Water-splitting photosynthesis gets the full light energy; without
			# it only a fraction. A chloroplast does the same job as OXYGENIC.
			var g_oxy := maxf(gn[o + Genome.OXYGENIC], g_plast)
			var photo_e := gp * LN * p_eff * lerpf(anoxy, 1.0, g_oxy) * (1.0 - pig_lc * g_pig)
			var energy := (gc * V + photo_e) / gsum
			var hetero_share := gn[o + Genome.HETERO] / gsum
			var warm := 0.0
			if body:
				warm = clampf((T - 295.0) / 25.0, 0.0, 1.0)
				energy *= maxf(1.0 + fx[BodyFeatures.E] + fx[BodyFeatures.H] * hetero_share + fx[BodyFeatures.P] * gp / gsum, 0.05)
			var ga := gn[o + Genome.AEROBIC]
			var g_euk := gn[o + Genome.EUKARYOTE]
			var g_rep := gn[o + Genome.REPRO]
			var g_size := minf(g_body, size_cap0 + (1.0 - size_cap0) * g_euk)
			guard_s[s] = h_def * gate * maxf(f_shl, f_spk) if body else 0.0
			var worth := (1.0 + a_bonus * (1.0 + euk_boost * g_euk) * ga * o2a) * (1.0 - ga * (1.0 - o2a)) \
					* (1.0 - o2t * (1.0 - ga)) \
					* (1.0 - euk_cost * g_euk) * (1.0 - pl_cost * g_plast) * (1.0 - vas_c * g_vasc) \
					* (1.0 - uv_c * g_uv) * (1.0 - rep_c * g_rep)
			if body:
				worth = worth * (1.0 - dis_c * gn[o + Genome.DISPERSAL] * maxf(1.0 - sym_rel * g_sym * gate - f_wing_d * f_wng * gate, 0.0)) \
						* (1.0 - upkeep * gate * (g_seg + g_sym + g_limb) / 3.0) \
						* (1.0 - f_upkeep * gate * (f_spk + f_wng + f_fng + f_nck + f_shl + f_hrn + f_tal + f_coat) / 8.0) \
						* (1.0 + f_fang_e * f_fng * gate * hetero_share) \
						* (1.0 - f_coat_h * f_coat * gate * warm)
			else:
				worth *= 1.0 - dis_c * gn[o + Genome.DISPERSAL]
			energy *= worth
			if eat_s[s] > 0.0:
				# Eating: grazers live off the growers, hunters off the other eaters (not their own
				# kind). Better eaters catch more, with diminishing returns: never more than the food.
				var es := eat_s[s]
				var own := bm[i]
				var fd := diet_s[s]
				var food := (1.0 - fd) * maxf(growers - own * (1.0 - es), 0.0) + fd * h_hunt * maxf(meat - own * es, 0.0)
				# A front end helps catch food from the first many-celled bodies on, well
				# before the rest of the body plan matters.
				var chase := smoothstep(gate_lo, plan_size + 0.05, g_size)
				var skill := h_yield * worth * (1.0 + h_size * g_size) * (1.0 + h_mob * chase * (0.6 * g_sym + 0.4 * g_limb)) \
						* (maxf(1.0 + fx[BodyFeatures.E] + fx[BodyFeatures.H] * hetero_share, 0.05) if body else 1.0)
				if Genome.is_predator(Genome.role_of(gn, o)):
					skill *= cunning * (lone_power if lone else 1.0)
				energy += es * food * skill / (1.0 + skill) * (lone_food if lone else 1.0)
			# Oxygen released per unit biomass: the oxygenic share of the light energy used.
			oxy_s[s] = (gp * LN * p_eff * g_oxy / gsum) if g_oxy > 0.5 else 0.0
			plant_s[s] = 1.0 if (g_plast > 0.5 and e_ocean[t] == 0) else 0.0
			meth_s[s] = 1.0 if (ga < 0.5 and g_oxy < 0.5) else 0.0
			if liquid and energy > 0.0:
				var limbs := 1.0
				if body:
					var shore := clampf((H - 0.42) / 0.16, 0.0, 1.0)   # 0 in the sea, 1 on land
					limbs = 1.0 + g_limb * gate * (limb_land * shore - limb_sea * (1.0 - shore))
					# Wings and a long neck pay on land, wings drag in the sea; a tail drives a swimmer.
					limbs *= 1.0 + f_wng * gate * (f_wing_l * shore - f_wing_s * (1.0 - shore))
					limbs *= 1.0 + f_nck * gate * f_neck * shore
					limbs *= 1.0 + f_tal * gate * (f_tail_s * (1.0 - shore) - f_tail_l * shore)
					limbs *= maxf(1.0 + fx[BodyFeatures.LAND] * shore + fx[BodyFeatures.SEA] * (1.0 - shore) \
							+ fx[BodyFeatures.COLD] * clampf((285.0 - T) / 25.0, 0.0, 1.0) + fx[BodyFeatures.WARM] * warm \
							+ fx[BodyFeatures.DRY] * clampf(1.0 - M, 0.0, 1.0), 0.05)
				cap[s] = ph_k * limbs * (1.0 + shore_bonus * shore_zone) * capscale * energy * exp(-0.5 * (dT * dT + dM * dM + dS * dS + dH * dH) - 3.0 * uv_dmg) \
						/ ((1.0 + tol_c * g_ttol) * (1.0 + tol_c * g_mtol) * (1.0 + tol_c * g_htol))
				# Being eaten: worse the more eaters there are for the food.
				if graze_m + hunt_m > 0.0:
					var es := eat_s[s]
					var lost := (1.0 - es) * graze_m / (graze_m + growers + 1.0e-6)
					var hunters := maxf(hunt_m - bm[i] * es * diet_s[s], 0.0)
					if not lone:   # Nothing dares to hunt a lone hunter
						lost += es * hunters / (hunters + meat + 1.0e-6)
					cap[s] *= 1.0 - clampf(2.0 * h_press * lost * (1.0 - guard_s[s]), 0.0, 0.95)
			else:
				cap[s] = 0.0
			var r0 := gr * (0.25 + 0.75 * g_rep)
			var weight := 1.0 + size_adv * g_size + vas_h * g_vasc
			if body:
				r0 = r0 * (1.0 - size_gc * g_size * (1.0 - seg_rel * g_seg * gate)) * (1.0 - f_shell_gc * f_shl * gate) * maxf(1.0 + fx[BodyFeatures.G], 0.1)
				weight = weight + gate * (f_spike_def * f_spk + f_shell_def * f_shl + f_horn_def * f_hrn + f_fang_bite * f_fng * hetero_share) \
						+ fx[BodyFeatures.W]
			else:
				r0 *= 1.0 - size_gc * g_size
			if lone:
				weight *= lone_power
			if scaled:
				# Rates are per reference tick: convert to this tick's length.
				if cap[s] <= 1.0e-6:
					decay[s] = pow(0.5 * (1.0 - r0), f)   # Only the dying need it (pass B)
				r0 = minf(pow(1.0 + r0, f) - 1.0, MAX_GROWTH)
			rate[s] = r0
			wgt[s] = weight
			# Niche = what it consumes and where in the tile it lives: the energy
			# source shares and the habitat zone. Populations that eat the same
			# thing compete fully, whatever their temperature preferences.
			var q := s * 4
			nic[q] = gc / gsum - eat_s[s] * diet_s[s]   # Grazers and hunters do not compete
			nic[q + 1] = gp / gsum
			nic[q + 2] = gn[o + Genome.HABITAT_OPT]
			nic[q + 3] = gn[o + Genome.HETERO] / gsum
		# Pass B: Lotka-Volterra competition with niche overlap, as a stable
		# Beverton-Holt step: B' = B (1 + r) / (1 + r * sum_j a_ij B_j / K_i).
		for s in K:
			var i := base + s
			if sp[i] < 0:
				continue
			var B := bm[i]
			var r := rate[s]
			var kc := cap[s]
			if kc <= 1.0e-6:
				nxt[s] = B * (decay[s] if scaled else 0.5 * (1.0 - r))
				continue
			var load := B
			if occupied > 1:
				var q := s * 4
				var ws := wgt[s]
				for u in K:
					var j := base + u
					if u == s or sp[j] < 0:
						continue
					var w := u * 4
					var d0 := nic[q] - nic[w]
					var d1 := nic[q + 1] - nic[w + 1]
					var d2 := nic[q + 2] - nic[w + 2]
					var d3 := nic[q + 3] - nic[w + 3]
					load += wgt[u] / ws * bm[j] / (1.0 + (d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3) * inv_w2)
			nxt[s] = B * (1.0 + r) / (1.0 + r * load / kc)
		# Write back, remove the dying, let large populations spin off mutant
		# variants, and queue emigrants to one random neighbour.
		var deg := nb_start[t + 1] - nb_start[t]
		var born := 0   # Bit mask of slots filled by a new variant this tick
		for s in K:
			var i := base + s
			if sp[i] < 0 or (born >> s) & 1:
				continue
			var B := nxt[s]
			if B < ext:
				sp[i] = -1
				bm[i] = 0.0
				continue
			var o := i * G
			var made: float = B * oxy_s[s]
			flux_oxy += made
			flux_plant += made * plant_s[s]
			flux_meth += B * meth_s[s]
			# Mutation events this tick: a share of the rate may exceed one per tick at
			# long steps (rate * years / 1e6 > 1), so allow several (same single draw
			# as before while it stays under one, so the reference step is unchanged).
			var events := 0
			if B * (1.0 + h_rare * eat_s[s]) > mut_min:
				var mp := mut_p * (0.5 + gn[o + Genome.REPRO])
				events = int(mp)
				if rng.randf() < mp - events:
					events += 1
				events = mini(events, MAX_MUTATIONS_PER_TICK)
			for _ev in events:
				var split := B * mut_split
				var target := -1
				var wmin := split
				for u in K:
					if u == s:
						continue
					var j := base + u
					if sp[j] < 0:
						target = j
						break
					var bj: float = bm[j] if u < s or (born >> u) & 1 else nxt[u]
					bj *= 1.0 + h_rare * eat_s[u]   # Few, but at home: eaters are not crowded out for being few
					if bj < wmin:
						wmin = bj
						target = j
				if target >= 0:
					Genome.copy(gn, o, gn, target * G)
					Genome.mutate(gn, target * G, rng, mut_size)
					if Genome.starts_eating(gn, target * G):
						Genome.set_role(gn, target * G, Genome.pick_eater_role(rng, predator_p if graze_m > 0.0 else 0.0))
					var cell_role := Genome.role_of(gn, target * G)
					var body_p := stick_p
					if cell_role != Genome.Role.NONE:
						body_p = predator_stick_p if Genome.is_predator(cell_role) else eater_stick_p
					if body_p > 0.0 and gn[o + Genome.STICKY] < 0.5 and rng.randf() < body_p \
							and (hunter_bodies or not Genome.is_predator(cell_role)):
						# Its cells no longer part: the start of a body
						Genome.form_body(gn, target * G, rng, bio.lone_hunter_chance)
					if eat_s[s] > 0.5 and gn[target * G + Genome.BODY_SIZE] > plan_size and rng.randf() < plan_jump:
						# A new body plan in one step (a front end, segments or limbs); selection decides.
						var part: int = BODY_PLAN[rng.randi() % BODY_PLAN.size()]
						# Symmetry only ever gains: to radial or two-sided, evenly.
						gn[target * G + part] = maxf(rng.randf_range(plan_sym, 1.0), gn[target * G + part]) if part == Genome.SYMMETRY else rng.randf()
					if land_bias > 0.0 and H > 0.25:
						# Aim at the most landward neighbour (or this tile if it is the shore's top).
						var lt := t
						for k in range(nb_start[t], nb_start[t + 1]):
							if e_hab[nb[k]] > e_hab[lt]:
								lt = nb[k]
						_land_nudge(gn, target * G, land_bias * clampf(B / maxf(cap[s], 1.0e-6), 0.0, 1.0),
								e_hab[lt], e_moist[lt], e_uv[lt])
					sp[target] = sp[i]
					bm[target] = split
					born |= 1 << (target - base)
					B -= split
				else:
					# No room: the mutation spreads through the whole population (drift).
					Genome.mutate(gn, o, rng, mut_size * 0.3)
					if Genome.starts_eating(gn, o):
						Genome.set_role(gn, o, Genome.pick_eater_role(rng, predator_p if graze_m > 0.0 else 0.0))
			var out_p := disp_rate * (0.1 + 0.9 * gn[o + Genome.DISPERSAL])
			if scaled:
				out_p = 1.0 - pow(1.0 - out_p, f_out)
			var out := B * out_p
			if out * (1.0 + h_rare * eat_s[s]) >= min_mig:
				var m := _mig_count
				_mig_count += 1
				mg_sp[m] = sp[i]
				var pick := nb_start[t] + rng.randi() % deg
				if land_pull > 0.0 and rng.randf() < land_pull * clampf(B / maxf(cap[s], 1.0e-6), 0.0, 1.0):
					# Crowded populations send pioneers up the beach: the most landward neighbour.
					var best := e_hab[nb[pick]]
					for k in range(nb_start[t], nb_start[t + 1]):
						if e_hab[nb[k]] > best:
							best = e_hab[nb[k]]
							pick = k
				var hunts: bool = Genome.is_predator(Genome.role_of(gn, o)) and rng.randf() < tracking
				var dest := _toward_prey(t, nb[pick]) if hunts else nb[pick]
				# In a long tick migrants move on, as far as the coast lets them.
				for _h in range(1, hops):
					if hunts:
						dest = _toward_prey(dest, dest)
						continue
					var on := nb[nb_start[dest] + rng.randi() % (nb_start[dest + 1] - nb_start[dest])]
					if e_ocean[on] == e_ocean[dest]:
						dest = on
				mg_tile[m] = dest
				mg_amt[m] = out
				mg_gn[m] = gn.slice(o, o + G)   # Native copy: far faster than a loop
				B -= out
			bm[i] = B
	_flux_oxy += flux_oxy * f
	_flux_plant += flux_plant * f
	_flux_meth += flux_meth * f


## The neighbour of tile t with the most prey, or `otherwise` if none has more than that.
func _toward_prey(t: int, otherwise: int) -> int:
	var best := otherwise
	for k in range(grid.nbr_start[t], grid.nbr_start[t + 1]):
		if _prey[grid.nbr[k]] > _prey[best]:
			best = grid.nbr[k]
	return best


## Chance that something with chance p per go happens at least once in n goes.
static func _chance(p: float, n: float) -> float:
	return p if n <= 1.0 else 1.0 - pow(1.0 - p, n)


## Pioneers on a crowded shore: a mutant leans toward the land it borders. Its habitat
## preference creeps landward, its moisture preference toward the local dryness and its
## UV defence up to the local dose. Selection still decides whether the lean pays off.
static func _land_nudge(gn: PackedFloat32Array, o: int, k: float, h: float, m: float, u: float) -> void:
	var hab := o + Genome.HABITAT_OPT
	gn[hab] = clampf(gn[hab] + (h - gn[hab]) * minf(k * 3.0, 1.0), 0.0, 1.0)
	var mo := o + Genome.MOIST_OPT
	gn[mo] += (m - gn[mo]) * minf(k * 3.0, 1.0)
	var uv := o + Genome.UV_TOL
	gn[uv] = clampf(gn[uv] + k * u * 3.0, 0.0, 1.0)


## MIGRATE for migrants m0..m1-1. Unsuitable habitat or salinity at the
## destination kills most of them (barriers); the rest join their species'
## population there (blending genes), take a free slot, or displace a weaker one.
func _migrate(m0: int, m1: int) -> void:
	var K := slots
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	var e_hab := env.habitat
	var e_salt := env.salinity
	var min_mig := _min_mig
	var slack: float = bio.tidal_habitat_slack
	var rare: float = bio.eater_rarity if bio.hetero_yield > 0.0 else 0.0
	for m in range(m0, m1):
		var dest := _mig_tile[m]
		var mg := _mig_genome[m]
		var hd: float = e_hab[dest]
		var dH := maxf(absf(hd - mg[Genome.HABITAT_OPT]) - slack * exp(-pow((hd - 0.5) / 0.2, 2.0)), 0.0) \
				/ (0.03 + 0.35 * mg[Genome.HABITAT_TOL])
		var dS := (e_salt[dest] - mg[Genome.SALT_OPT]) / SALT_WIDTH
		var amt := _mig_amount[m] * exp(-0.5 * (dH * dH + dS * dS))
		var clout := 1.0 + rare * Genome.metabolism_shares(mg, 0).z   # Eaters are few; size them by their food
		if amt * clout < min_mig:
			continue
		var id := _mig_species[m]
		var sticky := mg[Genome.STICKY] > 0.5
		var role := Genome.role_of(mg, 0)
		var base := dest * K
		var found := -1
		var free := -1
		for s in K:
			var j := base + s
			var sj := sp[j]
			# Lineages whose cells stick never blend with ones whose cells part, nor plants,
			# prey and predators with each other.
			if sj == id and (gn[j * G + Genome.STICKY] > 0.5) == sticky and Genome.role_of(gn, j * G) == role:
				found = j
				break
			if sj < 0 and free < 0:
				free = j
		if found >= 0:
			# Gene flow: blend the migrants into the resident population.
			var go := found * G
			var f := amt / (bm[found] + amt)
			for k in G:
				gn[go + k] += (mg[k] - gn[go + k]) * f
			bm[found] += amt
			continue
		var target := free
		if target < 0:
			# Full: the weakest population makes way, if the migrants outweigh it.
			var wmin := amt * clout
			for j in range(base, base + K):
				var bj := bm[j]
				if bj >= wmin:
					continue   # Its food share only adds weight
				bj *= 1.0 + rare * Genome.metabolism_shares(gn, j * G).z
				if bj < wmin:
					wmin = bj
					target = j
		if target < 0:
			continue
		Genome.copy(mg, 0, gn, target * G)
		sp[target] = id
		bm[target] = amt


## MEANS: biomass-weighted mean genome of every living species (accumulate).
func _accumulate_means(t0: int, t1: int) -> void:
	var acc := _mean_acc
	var wsum := _mean_w
	var sp := slot_species
	var bm := slot_biomass
	var first := t0 * slots
	var gn := Genome.blocks(slot_genome.slice(first * G, t1 * slots * G))
	for i in range(first, t1 * slots):
		var id := sp[i]
		if id < 0:
			continue
		var w := bm[i]
		wsum[id] += w
		var o := id * GB
		var go := (i - first) * GB
		for k in GB:
			acc[o + k] += gn[go + k] * w


func _finish_means() -> void:
	var mg := reg.mean_genome
	var acc := _mean_acc
	for id in reg.living:
		var w := _mean_w[id]
		if w > 0.0:
			var o := id * G
			var ao := id * GB
			for k in GB:
				var m := acc[ao + k] / w
				acc[ao + k] = m
				mg[o] = m.x
				mg[o + 1] = m.y
				mg[o + 2] = m.z
				mg[o + 3] = m.w
				o += 4


## SPECIATE for tiles t0..t1-1: populations that drifted far from their
## species' mean become new species (geographic or ecological separation
## makes this happen); near-identical variants of a species on a tile merge.
## The pass stands for all the years since the last one, so the new species are
## dated evenly over them as the tiles go by, not all to the same instant. In long
## catch-up ticks their number is limited too, handed out as evenly over the planet;
## populations past the limit stay in their species and can split in a later pass.
func _speciate(t0: int, t1: int) -> void:
	var K := slots
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	var w := _dist_wb
	var mg := _mean_acc      # Species means, as blocks
	var first := t0 * K
	var gb := Genome.blocks(gn.slice(first * G, t1 * K * G))   # These tiles' genomes, as blocks
	var limit2: float = bio.speciation_distance * bio.speciation_distance
	var merge2: float = bio.variant_merge_distance * bio.variant_merge_distance
	var join2 := limit2 * 0.25
	# The loops below stop as soon as a distance is past the limit it is compared with.
	for t in range(t0, t1):
		var base := t * K
		for s in K:
			var i := base + s
			var id := sp[i]
			if id < 0 or (id + 1) * GB > mg.size():
				continue   # Empty, or a species born in this very pass
			var o := i * G
			var bo := (i - first) * GB
			# Merge near-identical variants of the same species.
			for u in range(s + 1, K):
				var j := base + u
				if sp[j] != id:
					continue
				var jb := (j - first) * GB
				var dd := 0.0
				for k in GB:
					var d := gb[bo + k] - gb[jb + k]
					dd += w[k].dot(d * d)
					if dd >= merge2:
						break
				if dd < merge2:
					Genome.blend(gn, o, bm[i], gn, j * G, bm[j])
					var share := bm[j] / maxf(bm[i] + bm[j], 1.0e-12)
					for k in GB:
						gb[bo + k] += (gb[jb + k] - gb[bo + k]) * share
					bm[i] += bm[j]
					sp[j] = -1
					bm[j] = 0.0
			# Distance from the species' mean.
			var mo := id * GB
			var dm := 0.0
			for k in GB:
				var d := gb[bo + k] - mg[mo + k]
				dm += w[k].dot(d * d)
				if dm >= limit2:
					break
			if dm < limit2:
				continue
			# A sister population that split the same way this pass? Join it.
			var join := -1
			for n in _new_ids.size():
				var nid := _new_ids[n]
				if reg.parent[nid] != id:
					continue
				var fo := n * GB
				var df := 0.0
				for k in GB:
					var d := gb[bo + k] - _new_founders[fo + k]
					df += w[k].dot(d * d)
					if df >= join2:
						break
				if df < join2:
					join = nid
					break
			if join < 0:
				var done := float(i + 1) / float(grid.count * K)   # Share of the pass behind us
				if _new_ids.size() >= _spec_quota * done:
					continue
				if reg.living.size() >= bio.max_species and not _cap_merge_done:
					_cap_merge_done = true
					_merge_similar_species()
					id = sp[i]
				if reg.living.size() >= bio.max_species:
					continue
				var born := maxf(lerpf(_spec_from, year, done), reg.origin_year[id])
				join = reg.add(id, born, gn, o, rng)
				_record_birth(join, t)
				_new_ids.append(join)
				_new_founders.append_array(gb.slice(bo, bo + GB))
				if not _milestones.has("speciation"):
					_milestones["speciation"] = true
					_events.append("The first new species split off: life is diversifying.")
			sp[i] = join


## Stores the state of the planet where and when species id appeared, then
## derives its trait sheet from its genome and its parent's sheet. Uses no
## randomness, so describing life never changes how it evolves.
func _record_birth(id: int, t: int, in_pool := false) -> void:
	var b := reg.birth_env
	var bo := id * SpeciesTraits.BIRTH_SIZE
	reg.birth_tile[id] = t
	b[bo + SpeciesTraits.B_TEMP_K] = env.temp_k[t]
	b[bo + SpeciesTraits.B_ICE] = env.ice[t]
	b[bo + SpeciesTraits.B_UV] = env.uv[t]
	b[bo + SpeciesTraits.B_LIGHT] = env.light[t]
	b[bo + SpeciesTraits.B_MOIST] = env.moisture[t]
	b[bo + SpeciesTraits.B_HABITAT] = env.habitat[t]
	b[bo + SpeciesTraits.B_DEPTH_KM] = env.depth_km[t]
	b[bo + SpeciesTraits.B_ELEV_KM] = env.elev_km[t]
	b[bo + SpeciesTraits.B_VENT] = env.vent[t]
	b[bo + SpeciesTraits.B_POOL] = 1.0 if in_pool else 0.0
	b[bo + SpeciesTraits.B_LAT] = grid.lat_deg[t]
	b[bo + SpeciesTraits.B_NUTRIENTS] = env.nutrients[t]
	b[bo + SpeciesTraits.B_O2] = env.o2_percent
	b[bo + SpeciesTraits.B_T_GLOBAL_K] = maxf(_prev_t, 0.0)
	if _ice_share < 0.0:
		var icy := 0
		for k in grid.count:
			if env.ice[k] > 0.5:
				icy += 1
		_ice_share = float(icy) / float(grid.count)
	b[bo + SpeciesTraits.B_ICE_SHARE] = _ice_share
	b[bo + SpeciesTraits.B_LAND_SHARE] = 1.0 - env.ocean_fraction
	b[bo + SpeciesTraits.B_SPECIES] = reg.living.size()
	b[bo + SpeciesTraits.B_MASS_EXT] = 1.0 if year < float(_milestones.get("mass_until", -1.0)) else 0.0
	SpeciesTraits.derive(reg, id)


## At the species cap: merges every pair of living species whose mean genomes
## are closer than cap_merge_distance (the smaller joins the larger).
func _merge_similar_species() -> void:
	var w := _dist_w
	var mg := reg.mean_genome
	var limit: float = bio.cap_merge_distance
	var remap := PackedInt32Array()
	remap.resize(reg.count)
	for id in reg.count:
		remap[id] = id
	var living := reg.living.duplicate()
	var merged := 0
	for a in living.size():
		var ia := living[a]
		if remap[ia] != ia:
			continue
		for b in range(a + 1, living.size()):
			var ib := living[b]
			if remap[ib] != ib:
				continue
			if Genome.role_of(reg.founder_genome, ia * G) != Genome.role_of(reg.founder_genome, ib * G):
				continue   # Plants, prey and predators never become one species
			if Genome.distance(mg, ia * G, mg, ib * G, w) < limit:
				var keep := ia if reg.biomass[ia] >= reg.biomass[ib] else ib
				var lose := ib if keep == ia else ia
				remap[lose] = keep
				merged += 1
				if lose == ia:
					break
	if merged == 0:
		return
	# A species that took others in may itself have merged later: follow the chain to
	# the one that is left, or populations would belong to a dead species.
	for id in living:
		var last := remap[id]
		while remap[last] != last:
			last = remap[last]
		remap[id] = last
	var sp := slot_species
	for i in sp.size():
		if sp[i] >= 0:
			sp[i] = remap[sp[i]]
	for k in range(_new_ids.size() - 1, -1, -1):
		if remap[_new_ids[k]] != _new_ids[k]:
			_new_ids.remove_at(k)
			_new_founders = _new_founders.slice(0, k * GB) + _new_founders.slice((k + 1) * GB)
	for id in living:
		if remap[id] != id:
			reg.mark_extinct(id, year, remap[id])


## Whether life is old enough for dividing cells to stay together.
func can_stick() -> bool:
	return first_life_year >= 0.0 and year - first_life_year >= bio.sticky_delay_years


## CENSUS: species totals, extinctions, history and milestones.
func _census() -> void:
	var living := reg.living
	for id in living:
		reg.biomass[id] = 0.0
		reg.tiles[id] = 0
	var total := 0.0
	var land := 0.0
	var sp := slot_species
	var bm := slot_biomass
	var K := slots
	for i in sp.size():
		var id := sp[i]
		if id < 0:
			continue
		reg.biomass[id] += bm[i]
		reg.tiles[id] += 1
		total += bm[i]
		if env.is_ocean[i / K] == 0:
			land += bm[i]
	total_biomass = total
	for k in range(living.size() - 1, -1, -1):
		var id := living[k]
		if reg.tiles[id] == 0:
			reg.mark_extinct(id, year)
		elif reg.biomass[id] > reg.peak_biomass[id]:
			reg.peak_biomass[id] = reg.biomass[id]
	if reg.living.is_empty():
		_events.append("Life died out: every species is extinct.")
	if bio.atmosphere_feedback:
		_try_endosymbiosis()
	if bio.hetero_yield > 0.0:
		_try_engulfing()
	_record_history()
	_check_milestones(land)


func _check_milestones(land_biomass: float) -> void:
	var n := reg.living.size()
	for goal in [10, 50, 100, 200, 500]:
		if n >= goal and not _milestones.has(goal):
			_milestones[goal] = true
			_events.append("%d species are alive at once." % goal)
	var photo_bm := 0.0
	var aerobic_bm := 0.0
	var land_species_bm := 0.0
	var animal := -1
	var sticky := -1
	var first_role := {}   # Role -> a living species with it
	for id in reg.living:
		var o := id * G
		var sh := Genome.metabolism_shares(reg.mean_genome, o)
		if sticky < 0 and reg.founder_genome[o + Genome.STICKY] > 0.5:
			sticky = id
		var role := Genome.role_of(reg.founder_genome, o)
		if role == Genome.Role.PREY and reg.founder_genome[o + Genome.STICKY] > 0.5:
			_milestones["prey_body"] = true
		if not first_role.has(role):
			first_role[role] = id
		if sh.y > 0.5:
			photo_bm += reg.biomass[id]
		elif sh.z > 0.5:
			if animal < 0 and int(reg.traits[id]["tiers"]["scale"]) >= SpeciesTraits.MULTICELLULAR \
					and int(reg.traits[id]["tiers"]["trophic"]) == 2:
				animal = id
		if reg.mean_genome[o + Genome.AEROBIC] > 0.5:
			aerobic_bm += reg.biomass[id]
		if reg.mean_genome[o + Genome.HABITAT_OPT] > 0.55:
			land_species_bm += reg.biomass[id]
	if photo_bm > 0.05 * total_biomass and not _milestones.has("photo"):
		_milestones["photo"] = true
		_events.append("Photosynthesis: microbes have learned to live on sunlight.")
	if aerobic_bm > 0.05 * total_biomass and not _milestones.has("aerobic"):
		_milestones["aerobic"] = true
		_events.append("Aerobic life: microbes now burn oxygen for energy.")
	if sticky >= 0 and not _milestones.has("sticky"):
		_milestones["sticky"] = true
		_events.append("The first body: when the cells of %s divide, they stay stuck together." % reg.name_of(sticky))
	for role: int in ROLE_EVENTS:
		if first_role.has(role) and not _milestones.has("role%d" % role):
			_milestones["role%d" % role] = true
			_events.append(ROLE_EVENTS[role] % reg.name_of(first_role[role]))
	if animal >= 0 and not _milestones.has("animals"):
		_milestones["animals"] = true
		_events.append("The first animals: %s has a many-celled body and lives by eating other life." % reg.name_of(animal))
	# Land: species adapted to land (not sea life stranded on new coast).
	if land_biomass > 1.0 and land_species_bm > 1.0 and not _milestones.has("land"):
		_milestones["land"] = true
		_events.append("Life has colonised the land.")
	# Mass extinction: a large share of species lost within ~5 million years.
	# (By date, not by number of points: long ticks record fewer of them.)
	var k := hist_species.size() - 2
	while k > 0 and hist_year[k - 1] >= year - 5.0e6:
		k -= 1
	if k >= 0 and year > float(_milestones.get("mass_until", -1.0)):
		var before := 0
		for j in range(k, hist_species.size()):
			before = maxi(before, hist_species[j])
		if before >= 20 and n < before * 0.6:
			_milestones["mass_until"] = year + 10.0e6
			_events.append("Mass extinction: %d%% of species were lost in a few million years." % roundi(100.0 * (1.0 - float(n) / before)))


func _record_history() -> void:
	hist_year.append(year)
	hist_species.append(reg.living.size())
	hist_biomass.append(total_biomass)
	hist_o2.append(o2_percent)
	if hist_year.size() >= HISTORY_MAX:
		# Keep every other point: the graphs cover all of time at half the detail.
		var y := PackedFloat64Array()
		var s := PackedInt32Array()
		var b := PackedFloat32Array()
		var ox := PackedFloat32Array()
		for i in range(0, hist_year.size(), 2):
			y.append(hist_year[i])
			s.append(hist_species[i])
			b.append(hist_biomass[i])
			ox.append(hist_o2[i])
		hist_year = y
		hist_species = s
		hist_biomass = b
		hist_o2 = ox


# --- Queries for the overlay and UI ---------------------------------------------

## Whether the population in slot i is a plant (chloroplast bearer) or a
## multicellular body with limbs: what the "limbs and plants" map filter keeps.
func slot_is_limbed_or_plant(i: int) -> bool:
	var o := i * G
	if slot_genome[o + Genome.PLASTID] > 0.5:
		return true
	return slot_genome[o + Genome.LIMBS] >= LIMB_THRESHOLD and slot_genome[o + Genome.BODY_SIZE] >= LIMB_MIN_SIZE


## Whether any living population has limbs (the map filter appears once one does).
func has_limbed_life() -> bool:
	for i in slot_species.size():
		if slot_species[i] >= 0 and slot_genome[i * G + Genome.PLASTID] <= 0.5 and slot_is_limbed_or_plant(i):
			return true
	return false


## Total biomass on each tile (only plants and limbed creatures with limbs_only).
func tile_biomass(limbs_only := false) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(grid.count)
	for t in grid.count:
		var s := 0.0
		for k in slots:
			var i := t * slots + k
			if slot_species[i] >= 0 and (not limbs_only or slot_is_limbed_or_plant(i)):
				s += slot_biomass[i]
		out[t] = s
	return out


## Biomass of chloroplast bearers (algae and plants) on each tile.
func tile_plant_biomass() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(grid.count)
	for t in grid.count:
		var sum := 0.0
		for k in slots:
			var i := t * slots + k
			if slot_species[i] >= 0 and slot_genome[i * G + Genome.PLASTID] > 0.5:
				sum += slot_biomass[i]
		out[t] = sum
	return out


## Plate id per tile (-1 without plates).
func tile_plates() -> PackedInt32Array:
	if plates == null:
		var none := PackedInt32Array()
		none.resize(grid.count)
		none.fill(-1)
		return none
	return plates.tile_plates(grid.count)


## Species with the most biomass on each tile (-1 if none).
func tile_dominant(limbs_only := false) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(grid.count)
	for t in grid.count:
		var best := -1
		var bmax := 0.0
		for k in slots:
			var i := t * slots + k
			if slot_species[i] >= 0 and slot_biomass[i] > bmax and (not limbs_only or slot_is_limbed_or_plant(i)):
				bmax = slot_biomass[i]
				best = slot_species[i]
		out[t] = best
	return out


## The species with the most biomass on tile t, and its share of the tile's
## biomass: Vector2(id, share), id = -1 if the tile is lifeless.
func tile_top(t: int, limbs_only := false) -> Vector2:
	var best := -1
	var bmax := 0.0
	var total := 0.0
	for k in slots:
		var i := t * slots + k
		if slot_species[i] >= 0 and (not limbs_only or slot_is_limbed_or_plant(i)):
			total += slot_biomass[i]
			if slot_biomass[i] > bmax:
				bmax = slot_biomass[i]
				best = slot_species[i]
	return Vector2(best, bmax / total if total > 0.0 else 0.0)
