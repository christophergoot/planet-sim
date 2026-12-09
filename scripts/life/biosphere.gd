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

const Genome = preload("res://scripts/life/genome.gd")
const TileGrid = preload("res://scripts/life/tile_grid.gd")
const TileEnvironment = preload("res://scripts/life/tile_environment.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")
const Climate = preload("res://scripts/climate.gd")
const PlanetConfig = preload("res://scripts/planet_config.gd")
const Plates = preload("res://scripts/geology/plates.gd")

const G := Genome.SIZE
const SALT_WIDTH := 0.25
const HISTORY_MAX := 1200
const CHUNK := 32             ## Tiles between budget checks

enum Phase { IDLE, GROW, MIGRATE, MEANS, SPECIATE, CENSUS }

var bio                       ## BiosphereConfig
var grid: TileGrid
var env: TileEnvironment
var reg: SpeciesRegistry
var rng := RandomNumberGenerator.new()

var slots := 8
var slot_species := PackedInt32Array()
var slot_biomass := PackedFloat32Array()
var slot_genome := PackedFloat32Array()

var year := 0.0               ## Years since lock-in, as far as evolution has got
var tick := 0
var total_biomass := 0.0
var origins := 0              ## Times life has started
var plates: Plates            ## Plate tectonics (null when disabled)
var terrain_version := 0      ## Bumped whenever the terrain changes

# History (for graphs), sampled every history_interval_ticks; halved when full.
var hist_year := PackedFloat64Array()
var hist_species := PackedInt32Array()
var hist_biomass := PackedFloat32Array()

var _cfg                      ## Private copy of the PlanetConfig: the climate at evolution time
var _initial_age := 0.0
var _insol: Dictionary
var _prev_t := -1.0
var _pending := 0.0           ## Years received but not yet simulated
var _events := PackedStringArray()
var _milestones := {}
var _phase := Phase.IDLE
var _last_plate_year := 0.0
var _next_plate_year := 0.0
var _cursor := 0

# Per-tile scratch (size = slots).
var _cap := PackedFloat32Array()
var _rate := PackedFloat32Array()
var _weight := PackedFloat32Array()
var _niche := PackedFloat32Array()   ## 4 per slot
var _next := PackedFloat32Array()
# Migration queue.
var _mig_count := 0
var _mig_species := PackedInt32Array()
var _mig_tile := PackedInt32Array()
var _mig_amount := PackedFloat32Array()
var _mig_genome := PackedFloat32Array()
# Speciation pass state.
var _dist_w := Genome.weights()
var _mean_w := PackedFloat32Array()
var _mean_acc := PackedFloat32Array()  ## Mean genomes being accumulated (published when done)
var _new_ids := PackedInt32Array()
var _cap_merge_done := false


## planet_cfg: the locked-in PlanetConfig. bio_cfg: BiosphereConfig.
## terrain_elev: Planet elevation (km) per terrain vertex.
func _init(planet_cfg, bio_cfg, terrain_elev: PackedFloat32Array) -> void:
	bio = bio_cfg
	_cfg = planet_cfg.clone()
	_initial_age = _cfg.star_age_fraction
	rng.seed = hash([bio.rng_seed, planet_cfg.terrain_seed])
	grid = TileGrid.new()
	env = TileEnvironment.new(grid.count)
	reg = SpeciesRegistry.new()
	slots = clampi(bio.slots_per_tile, 1, 30)
	var n := grid.count * slots
	slot_species.resize(n)
	slot_species.fill(-1)
	slot_biomass.resize(n)
	slot_genome.resize(n * G)
	_cap.resize(slots)
	_rate.resize(slots)
	_weight.resize(slots)
	_niche.resize(slots * 4)
	_next.resize(slots)
	_mig_species.resize(n)
	_mig_tile.resize(n)
	_mig_amount.resize(n)
	_mig_genome.resize(n * G)
	if bio.plates_enabled:
		plates = Plates.new(planet_cfg, bio, terrain_elev)
		_next_plate_year = _plate_interval()
	set_terrain(terrain_elev)
	_insol = Climate.insolation_table(_cfg)
	_refresh_environment()
	_record_history()


## New terrain (elevation per terrain vertex, km): rebuilds tile habitats.
func set_terrain(terrain_elev: PackedFloat32Array) -> void:
	var elev := terrain_elev.slice(0, grid.count)
	var vents: PackedFloat32Array
	if plates != null:
		vents = plates.tile_vents(grid.count)
	else:
		vents = TileEnvironment.procedural_vents(grid, elev, _cfg.terrain_seed)
	env.set_terrain(grid, elev, vents)
	terrain_version += 1


func _plate_interval() -> float:
	return maxf(minf(bio.plate_step_years, plates.max_step_years()), bio.years_per_tick)


## Feeds `years` of planet time and simulates for up to the frame budget.
## Returns how many years were accepted: when evolution can't keep up, the
## caller should advance the planet clock by this amount only, so the planet
## and its life stay in step.
func advance(years: float) -> float:
	var ypt: float = bio.years_per_tick
	_pending += years
	var deadline := Time.get_ticks_usec() + int(bio.frame_budget_ms * 1000.0)
	var finished := 0
	while true:
		if _phase == Phase.IDLE:
			if _pending < ypt or finished >= bio.max_ticks_per_frame:
				break
			_begin_tick()
		_run_phase(deadline)
		if _phase == Phase.IDLE:
			_pending -= ypt
			finished += 1
		if Time.get_ticks_usec() >= deadline:
			break
	# Keep at most two ticks of backlog (one may be in progress); refuse the rest.
	var refused := maxf(_pending - 2.0 * ypt, 0.0)
	_pending -= refused
	return years - refused


## Events since the last call (plain sentences), oldest first.
func take_events() -> PackedStringArray:
	var e := _events
	_events = PackedStringArray()
	return e


func living_species() -> int:
	return reg.living.size()


func has_life() -> bool:
	return reg.living.size() > 0


# --- Tick ---------------------------------------------------------------------------

func _begin_tick() -> void:
	tick += 1
	year += bio.years_per_tick
	if plates != null and year >= _next_plate_year:
		plates.step(year - _last_plate_year)
		_last_plate_year = year
		_next_plate_year = year + _plate_interval()
		set_terrain(plates.elev)
		_refresh_environment()
	elif tick % maxi(bio.environment_interval_ticks, 1) == 0:
		_refresh_environment()
	if reg.living.is_empty():
		_try_origin()
	if reg.living.is_empty():
		if tick % maxi(bio.history_interval_ticks, 1) == 0:
			_record_history()
		return   # Nothing to simulate: the tick is done.
	_mig_count = 0
	_set_phase(Phase.GROW)


func _set_phase(p: int) -> void:
	_phase = p
	_cursor = 0
	if p == Phase.MEANS:
		_mean_w.resize(reg.count)
		_mean_w.fill(0.0)
		_mean_acc.resize(reg.count * G)
		_mean_acc.fill(0.0)
	elif p == Phase.SPECIATE:
		_new_ids.clear()
		_cap_merge_done = false


## Runs the current phase (and the ones after it) until the tick is done or
## the deadline passes.
func _run_phase(deadline: int) -> void:
	while _phase != Phase.IDLE:
		match _phase:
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
				if tick % maxi(bio.speciation_interval_ticks, 1) == 0:
					_set_phase(Phase.MEANS)
				elif tick % maxi(bio.history_interval_ticks, 1) == 0:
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
				_set_phase(Phase.CENSUS)
			Phase.CENSUS:
				_census()
				_phase = Phase.IDLE


## Climate at the current evolution time (the star brightens with age).
func _refresh_environment() -> void:
	var age: float = _initial_age + year * PlanetConfig.YEAR_S / _cfg.star_lifetime_s()
	_cfg.star_age_fraction = minf(age, 1.0)
	var climate := Climate.solve(_cfg, _insol, _prev_t)
	_prev_t = climate["t_global"]
	env.set_climate(grid, _cfg, climate, _insol, bio)


func _try_origin() -> void:
	if year < bio.origin_delay_years or (origins > 0 and not bio.allow_reorigin):
		return
	if rng.randf() >= bio.origin_chance_per_myr * bio.years_per_tick / 1.0e6:
		return
	var hot := PackedInt32Array()
	var shallow := PackedInt32Array()
	var boil := minf(env.boiling_k, 380.0)
	for t in grid.count:
		if env.is_ocean[t] == 0 or env.ice[t] >= 1.0:
			continue
		var tk := env.temp_k[t]
		if tk < 273.0 or tk >= boil:
			continue
		if env.vent[t] >= bio.origin_min_vent:
			hot.append(t)
		elif env.depth_km[t] < 0.5 and env.vent[t] > 0.05:
			shallow.append(t)
	var pool := hot if not hot.is_empty() else shallow
	if pool.is_empty():
		return
	var t := pool[rng.randi() % pool.size()]
	var i := t * slots
	Genome.founder(slot_genome, i * G, rng, env.temp_k[t], env.habitat[t])
	var id := reg.add(-1, year, slot_genome, i * G, rng)
	_record_birth(id, t)
	slot_species[i] = id
	slot_biomass[i] = 0.05
	origins += 1
	var where := "a hydrothermal vent" if env.vent[t] >= bio.origin_min_vent else "a shallow sea"
	var lat := grid.lat_deg[t]
	_events.append("Life began%s: the first chemosynthetic microbes appeared at %s (%.0f°%s, %.0f °C)." % [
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
	var e_light := env.light
	var e_nut := env.nutrients
	var e_uv := env.uv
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
	var gr: float = bio.growth_rate
	var cy: float = bio.chemo_yield
	var py: float = bio.photo_yield
	var p_thr: float = bio.photo_threshold
	var p_span: float = maxf(bio.photo_full - p_thr, 1.0e-3)
	var a_bonus: float = bio.aerobic_bonus
	var o2a := clampf(env.o2_percent / maxf(bio.aerobic_o2_full, 1.0e-6), 0.0, 1.0)
	var capscale: float = bio.capacity_scale
	var inv_w2 := 1.0 / maxf(bio.niche_width * bio.niche_width, 1.0e-9)
	var ext: float = bio.extinction_biomass
	var min_mig: float = ext * bio.min_migrant_factor
	var disp_rate: float = bio.dispersal_rate
	var boil := env.boiling_k
	var mut_p: float = bio.mutation_rate_per_myr * bio.years_per_tick / 1.0e6
	var mut_min: float = bio.mutation_min_biomass
	var mut_split: float = bio.mutation_split
	var mut_size: float = bio.mutation_size

	for t in range(t0, t1):
		var base := t * K
		var occupied := 0
		for s in K:
			if sp[base + s] >= 0:
				occupied += 1
		if occupied == 0:
			continue
		var T := e_temp[t]
		var M := e_moist[t]
		var S := e_salt[t]
		var H := e_hab[t]
		var V := e_vent[t] * cy
		var LN := e_light[t] * e_nut[t] * py
		var U := e_uv[t]
		var liquid := T > 250.0 and T < boil
		# Pass A: fitness -> capacity, growth rate, competitive weight, niche position.
		for s in K:
			var i := base + s
			if sp[i] < 0:
				continue
			var o := i * G
			var g_ttol := gn[o + Genome.TEMP_TOL]
			var g_mtol := gn[o + Genome.MOIST_TOL]
			var g_htol := gn[o + Genome.HABITAT_TOL]
			var dT := (T - (Genome.TEMP_MIN_K + Genome.TEMP_RANGE_K * gn[o + Genome.TEMP_OPT])) / (2.0 + 28.0 * g_ttol)
			var dM := (M - gn[o + Genome.MOIST_OPT]) / (0.05 + 0.6 * g_mtol)
			var dS := (S - gn[o + Genome.SALT_OPT]) / SALT_WIDTH
			var dH := (H - gn[o + Genome.HABITAT_OPT]) / (0.03 + 0.35 * g_htol)
			var g_uv := gn[o + Genome.UV_TOL]
			var g_pig := gn[o + Genome.PIGMENT]
			var uv_dmg := maxf(U - 1.5 * g_uv - pig_uv * g_pig, 0.0)
			# Body plan: nothing for microbes, fading in as bodies get big.
			var gate := smoothstep(gate_lo, gate_hi, gn[o + Genome.BODY_SIZE])
			var g_seg := gn[o + Genome.SEGMENTS]
			var g_sym := gn[o + Genome.SYMMETRY]
			var g_limb := gn[o + Genome.LIMBS]
			# Energy: the metabolism shares split the budget.
			var gc := gn[o + Genome.CHEMO]
			var gp := gn[o + Genome.PHOTO]
			var gsum := maxf(gc + gp + gn[o + Genome.HETERO], 1.0e-6)
			var p_eff := clampf((gp - p_thr) / p_span, 0.0, 1.0)
			var energy := (gc * V + gp * LN * p_eff * (1.0 - pig_lc * g_pig)) / gsum
			var ga := gn[o + Genome.AEROBIC]
			var g_rep := gn[o + Genome.REPRO]
			var g_size := gn[o + Genome.BODY_SIZE]
			energy *= (1.0 + a_bonus * ga * o2a) * (1.0 - ga * (1.0 - o2a)) \
					* (1.0 - uv_c * g_uv) * (1.0 - rep_c * g_rep) \
					* (1.0 - dis_c * gn[o + Genome.DISPERSAL] * (1.0 - sym_rel * g_sym * gate)) \
					* (1.0 - upkeep * gate * (g_seg + g_sym + g_limb) / 3.0)
			if liquid and energy > 0.0:
				var shore := clampf((H - 0.42) / 0.16, 0.0, 1.0)   # 0 in the sea, 1 on land
				var limbs := 1.0 + g_limb * gate * (limb_land * shore - limb_sea * (1.0 - shore))
				cap[s] = limbs * capscale * energy * exp(-0.5 * (dT * dT + dM * dM + dS * dS + dH * dH) - 3.0 * uv_dmg) \
						/ ((1.0 + tol_c * g_ttol) * (1.0 + tol_c * g_mtol) * (1.0 + tol_c * g_htol))
			else:
				cap[s] = 0.0
			rate[s] = gr * (0.25 + 0.75 * g_rep) * (1.0 - size_gc * g_size * (1.0 - seg_rel * g_seg * gate))
			wgt[s] = 1.0 + size_adv * g_size
			# Niche = what it consumes and where in the tile it lives: the energy
			# source shares and the habitat zone. Populations that eat the same
			# thing compete fully, whatever their temperature preferences.
			var q := s * 4
			nic[q] = gc / gsum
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
				nxt[s] = B * 0.5 * (1.0 - r)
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
			if B > mut_min and rng.randf() < mut_p * (0.5 + gn[o + Genome.REPRO]):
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
					if bj < wmin:
						wmin = bj
						target = j
				if target >= 0:
					Genome.copy(gn, o, gn, target * G)
					Genome.mutate(gn, target * G, rng, mut_size)
					sp[target] = sp[i]
					bm[target] = split
					born |= 1 << (target - base)
					B -= split
				else:
					# No room: the mutation spreads through the whole population (drift).
					Genome.mutate(gn, o, rng, mut_size * 0.3)
			var out := B * disp_rate * (0.1 + 0.9 * gn[o + Genome.DISPERSAL])
			if out >= min_mig:
				var m := _mig_count
				_mig_count += 1
				mg_sp[m] = sp[i]
				mg_tile[m] = nb[nb_start[t] + rng.randi() % deg]
				mg_amt[m] = out
				var mo := m * G
				for k in G:
					mg_gn[mo + k] = gn[o + k]
				B -= out
			bm[i] = B


## MIGRATE for migrants m0..m1-1. Unsuitable habitat or salinity at the
## destination kills most of them (barriers); the rest join their species'
## population there (blending genes), take a free slot, or displace a weaker one.
func _migrate(m0: int, m1: int) -> void:
	var K := slots
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	var mg := _mig_genome
	var e_hab := env.habitat
	var e_salt := env.salinity
	var min_mig: float = bio.extinction_biomass * bio.min_migrant_factor
	for m in range(m0, m1):
		var dest := _mig_tile[m]
		var mo := m * G
		var dH := (e_hab[dest] - mg[mo + Genome.HABITAT_OPT]) / (0.03 + 0.35 * mg[mo + Genome.HABITAT_TOL])
		var dS := (e_salt[dest] - mg[mo + Genome.SALT_OPT]) / SALT_WIDTH
		var amt := _mig_amount[m] * exp(-0.5 * (dH * dH + dS * dS))
		if amt < min_mig:
			continue
		var id := _mig_species[m]
		var base := dest * K
		var found := -1
		var free := -1
		var weakest := -1
		var wmin := INF
		for s in K:
			var j := base + s
			var sj := sp[j]
			if sj == id:
				found = j
				break
			if sj < 0:
				if free < 0:
					free = j
			elif bm[j] < wmin:
				wmin = bm[j]
				weakest = j
		if found >= 0:
			# Gene flow: blend the migrants into the resident population.
			var go := found * G
			var f := amt / (bm[found] + amt)
			for k in G:
				gn[go + k] += (mg[mo + k] - gn[go + k]) * f
			bm[found] += amt
			continue
		var target := free
		if target < 0 and wmin < amt:
			target = weakest
		if target < 0:
			continue
		Genome.copy(mg, mo, gn, target * G)
		sp[target] = id
		bm[target] = amt


## MEANS: biomass-weighted mean genome of every living species (accumulate).
func _accumulate_means(t0: int, t1: int) -> void:
	var mg := _mean_acc
	var wsum := _mean_w
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	for i in range(t0 * slots, t1 * slots):
		var id := sp[i]
		if id < 0:
			continue
		var w := bm[i]
		wsum[id] += w
		var o := id * G
		var go := i * G
		for k in G:
			mg[o + k] += gn[go + k] * w


func _finish_means() -> void:
	var mg := reg.mean_genome
	var acc := _mean_acc
	for id in reg.living:
		var w := _mean_w[id]
		var o := id * G
		if w > 0.0:
			for k in G:
				mg[o + k] = acc[o + k] / w


## SPECIATE for tiles t0..t1-1: populations that drifted far from their
## species' mean become new species (geographic or ecological separation
## makes this happen); near-identical variants of a species on a tile merge.
func _speciate(t0: int, t1: int) -> void:
	var K := slots
	var sp := slot_species
	var bm := slot_biomass
	var gn := slot_genome
	var w := _dist_w
	var mg := reg.mean_genome
	var limit2: float = bio.speciation_distance * bio.speciation_distance
	var merge2: float = bio.variant_merge_distance * bio.variant_merge_distance
	for t in range(t0, t1):
		var base := t * K
		for s in K:
			var i := base + s
			var id := sp[i]
			if id < 0:
				continue
			var o := i * G
			# Merge near-identical variants of the same species.
			for u in range(s + 1, K):
				var j := base + u
				if sp[j] != id:
					continue
				var jo := j * G
				var dd := 0.0
				for k in G:
					var d := gn[o + k] - gn[jo + k]
					dd += w[k] * d * d
				if dd < merge2:
					Genome.blend(gn, o, bm[i], gn, jo, bm[j])
					bm[i] += bm[j]
					sp[j] = -1
					bm[j] = 0.0
			# Distance from the species' mean.
			var mo := id * G
			var dm := 0.0
			for k in G:
				var d := gn[o + k] - mg[mo + k]
				dm += w[k] * d * d
			if dm < limit2:
				continue
			# A sister population that split the same way this pass? Join it.
			var join := -1
			for nid in _new_ids:
				if reg.parent[nid] != id:
					continue
				var fo := nid * G
				var df := 0.0
				for k in G:
					var d := gn[o + k] - reg.founder_genome[fo + k]
					df += w[k] * d * d
				if df < limit2 * 0.25:
					join = nid
					break
			if join < 0:
				if reg.living.size() >= bio.max_species and not _cap_merge_done:
					_cap_merge_done = true
					_merge_similar_species()
					id = sp[i]
				if reg.living.size() >= bio.max_species:
					continue
				join = reg.add(id, year, gn, o, rng)
				_record_birth(join, t)
				_new_ids.append(join)
				if not _milestones.has("speciation"):
					_milestones["speciation"] = true
					_events.append("The first new species split off: life is diversifying.")
			sp[i] = join


## Stores the state of the planet where and when species id appeared, then
## derives its trait sheet from its genome and its parent's sheet. Uses no
## randomness, so describing life never changes how it evolves.
func _record_birth(id: int, t: int) -> void:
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
	b[bo + SpeciesTraits.B_LAT] = grid.lat_deg[t]
	b[bo + SpeciesTraits.B_NUTRIENTS] = env.nutrients[t]
	b[bo + SpeciesTraits.B_O2] = env.o2_percent
	b[bo + SpeciesTraits.B_T_GLOBAL_K] = maxf(_prev_t, 0.0)
	var icy := 0
	for k in grid.count:
		if env.ice[k] > 0.5:
			icy += 1
	b[bo + SpeciesTraits.B_ICE_SHARE] = float(icy) / float(grid.count)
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
			if Genome.distance(mg, ia * G, mg, ib * G, w) < limit:
				var keep := ia if reg.biomass[ia] >= reg.biomass[ib] else ib
				var lose := ib if keep == ia else ia
				remap[lose] = keep
				merged += 1
				if lose == ia:
					break
	if merged == 0:
		return
	var sp := slot_species
	for i in sp.size():
		if sp[i] >= 0:
			sp[i] = remap[sp[i]]
	for k in range(_new_ids.size() - 1, -1, -1):
		if remap[_new_ids[k]] != _new_ids[k]:
			_new_ids.remove_at(k)
	for id in living:
		if remap[id] != id:
			reg.mark_extinct(id, year, remap[id])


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
	for id in reg.living:
		var o := id * G
		var sh := Genome.metabolism_shares(reg.mean_genome, o)
		if sh.y > 0.5:
			photo_bm += reg.biomass[id]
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
	# Land: species adapted to land (not sea life stranded on new coast).
	if land_biomass > 1.0 and land_species_bm > 1.0 and not _milestones.has("land"):
		_milestones["land"] = true
		_events.append("Life has colonised the land.")
	# Mass extinction: a large share of species lost within ~5 million years.
	var back := int(5.0e6 / (bio.years_per_tick * maxi(bio.history_interval_ticks, 1)))
	var k := hist_species.size() - 1 - back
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
	if hist_year.size() >= HISTORY_MAX:
		# Keep every other point: the graphs cover all of time at half the detail.
		var y := PackedFloat64Array()
		var s := PackedInt32Array()
		var b := PackedFloat32Array()
		for i in range(0, hist_year.size(), 2):
			y.append(hist_year[i])
			s.append(hist_species[i])
			b.append(hist_biomass[i])
		hist_year = y
		hist_species = s
		hist_biomass = b


# --- Queries for the overlay and UI ---------------------------------------------

## Total biomass on each tile.
func tile_biomass() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(grid.count)
	for t in grid.count:
		var s := 0.0
		for k in slots:
			var i := t * slots + k
			if slot_species[i] >= 0:
				s += slot_biomass[i]
		out[t] = s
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
func tile_dominant() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(grid.count)
	for t in grid.count:
		var best := -1
		var bmax := 0.0
		for k in slots:
			var i := t * slots + k
			if slot_species[i] >= 0 and slot_biomass[i] > bmax:
				bmax = slot_biomass[i]
				best = slot_species[i]
		out[t] = best
	return out


## The species with the most biomass on tile t, and its share of the tile's
## biomass: Vector2(id, share), id = -1 if the tile is lifeless.
func tile_top(t: int) -> Vector2:
	var best := -1
	var bmax := 0.0
	var total := 0.0
	for k in slots:
		var i := t * slots + k
		if slot_species[i] >= 0:
			total += slot_biomass[i]
			if slot_biomass[i] > bmax:
				bmax = slot_biomass[i]
				best = slot_species[i]
	return Vector2(best, bmax / total if total > 0.0 else 0.0)
