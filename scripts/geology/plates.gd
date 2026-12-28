extends RefCounted
## Simple plate tectonics on the terrain's icosphere (10,242 vertices).
##
## The crust is a set of particles, one per vertex to begin with. Each belongs
## to a rigid plate that turns about its own pole (Euler pole) at a few cm per
## year, so particles move exactly. After each step they are binned onto the
## nearest terrain vertex:
##   - particles of different plates on one vertex = convergent boundary:
##       continent vs continent  -> collision, mountains rise
##       ocean vs continent      -> the ocean plate subducts, a volcanic arc rises
##       ocean vs ocean          -> the deeper one subducts, an island arc rises
##   - a vertex with no particle between two plates = divergent boundary:
##       new ocean crust at a mid-ocean ridge, with strong vents
##   - grid rounding inside one plate: two particles on a vertex merge, and a
##     vertex left empty gets a particle at its neighbours' average height
## Ocean crust sinks as it ages and cools, mountains erode, and sea level is
## re-solved each step so the share of ocean stays at the planet's setting.
##
## Vents (hydrothermal / volcanic energy, 0..1) are high on fresh ridges and
## arcs and fade with time; life reads them per tile.

const TileGrid = preload("res://scripts/life/tile_grid.gd")
const Pacer = preload("res://scripts/pacer.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")

var grid: TileGrid                    ## The terrain vertices (subdivision 5)
var elev := PackedFloat32Array()      ## Elevation (km) per terrain vertex
var vent := PackedFloat32Array()      ## Vent energy per terrain vertex
var vertex_plate := PackedInt32Array()
var plate_count := 0
var version := 0                      ## Bumped every step that changes the terrain
var steps := 0
var stepping := false                 ## A step has started and isn't finished (see pacer)
var pacer := Pacer.new()              ## Spreads a step over frames when the owner sets a deadline
var last_collisions := 0              ## Convergent vertices in the last step (debug)
var last_ridges := 0
var convergence := PackedFloat32Array()  ## Closing speed (m/yr) of the plates at each vertex in the last step; 0 elsewhere

var _pole := PackedVector3Array()     ## Euler pole per plate
var _omega := PackedFloat32Array()    ## Rotation rate (rad/yr) per plate
var _p_pos := PackedVector3Array()    ## Particle positions (unit vectors)
var _p_plate := PackedInt32Array()    ## -1 = dead (free slot)
var _p_elev := PackedFloat32Array()
var _p_cont := PackedByteArray()      ## 1 = continental crust
var _p_cell := PackedInt32Array()     ## Vertex it was nearest to last step
var _p_scar := PackedFloat32Array()   ## Impact depression (km) this crust still has to fill with sediment
var _p_next := PackedInt32Array()     ## Next particle on the same vertex
var _head := PackedInt32Array()       ## First particle per vertex
var _free := PackedInt32Array()
var _rng := RandomNumberGenerator.new()

const DROWNED_KM := 0.15   ## Shallowest crust of an ocean planet: below the sea even at an ice age's lowest (Glacial.SEA_LEVEL_DROP_M)
const CONTINENT_BASE_KM := 0.4        ## Erosion stops here: continents float
const IMPACT_INFILL_PER_MYR := 0.03   ## Share of a crater's depth filled in per Myr

var _water := 0.7
var _depth := 11.0                    ## Deepest ocean (km)
var _peak := 9.0                      ## Highest mountain (km)
var bio                               ## BiosphereConfig (plate parameters)
var _radius_m := 6.371e6


## planet_cfg: PlanetConfig; bio_cfg: BiosphereConfig; elevation: km per vertex.
func _init(planet_cfg, bio_cfg, elevation: PackedFloat32Array) -> void:
	bio = bio_cfg
	grid = TileGrid.new(PlanetGenerator.PLANET_SUBDIV)
	_rng.seed = hash([bio_cfg.rng_seed, planet_cfg.terrain_seed, "plates"])
	_water = clampf(planet_cfg.water_percent / 100.0, 0.0, 1.0)
	_radius_m = planet_cfg.radius_m()
	_depth = planet_cfg.terrain_height_km * 0.55
	_peak = planet_cfg.terrain_height_km * 0.45
	var n := grid.count
	elev = elevation.duplicate()
	vent.resize(n)
	vertex_plate.resize(n)
	convergence.resize(n)
	_head.resize(n)
	for v in n:
		_head[v] = v   # One particle per vertex to begin with

	# Plates: Voronoi cells around random seeds, with noisy (irregular) edges.
	plate_count = maxi(bio.plate_count, 1)
	var seeds := PackedVector3Array()
	for i in plate_count:
		seeds.append(_random_dir())
		_pole.append(_random_dir())
		var speed_m_yr := _rng.randf_range(bio.plate_speed_min_cm_yr, bio.plate_speed_max_cm_yr) / 100.0
		_omega.append(speed_m_yr / planet_cfg.radius_m() * (1.0 if _rng.randf() < 0.5 else -1.0))
	var noise := FastNoiseLite.new()
	noise.seed = planet_cfg.terrain_seed + 31337
	noise.frequency = 2.0
	for v in n:
		var d := grid.dirs[v]
		var warp := 0.12 * noise.get_noise_3dv(d)
		var best := 0
		var best_s := -INF
		for i in plate_count:
			var s := d.dot(seeds[i]) + warp * float((i % 3) - 1)
			if s > best_s:
				best_s = s
				best = i
		vertex_plate[v] = best

	# One particle per vertex.
	_p_pos = grid.dirs.duplicate()
	_p_plate = vertex_plate.duplicate()
	_p_elev = elev.duplicate()
	_p_cont.resize(n)
	_p_cell.resize(n)
	_p_scar.resize(n)
	_p_next.resize(n)
	for v in n:
		_p_cont[v] = 1 if elev[v] > -_depth * 0.3 else 0
		_p_cell[v] = v

	# Starting vents along the boundaries: ridges where plates separate.
	for v in n:
		var a := vertex_plate[v]
		for k in range(grid.nbr_start[v], grid.nbr_start[v + 1]):
			var w := grid.nbr[k]
			var b := vertex_plate[w]
			if b == a:
				continue
			var gap := grid.dirs[w] - grid.dirs[v]
			var rel := (_velocity(b, grid.dirs[w]) - _velocity(a, grid.dirs[v])).dot(gap)
			vent[v] = maxf(vent[v], 1.0 if rel > 0.0 else 0.5)


## Largest step (years) that keeps every particle within half a vertex spacing.
func max_step_years() -> float:
	var spacing := sqrt(4.0 * PI / grid.count)
	var w := 0.0
	for o in _omega:
		w = maxf(w, absf(o))
	return 0.5 * spacing / maxf(w, 1.0e-20)


## Advances the plates by dt years. With a pacer that has a deadline it may take several
## frames (`stepping` until done); the terrain in `elev` changes only at the end.
func step(dt: float) -> void:
	stepping = true
	var n := grid.count
	var elev := self.elev.duplicate()
	var ns := grid.nbr_start
	var nb := grid.nbr
	var dirs := grid.dirs
	var myr := dt / 1.0e6
	var rots: Array[Basis] = []
	for i in plate_count:
		rots.append(Basis(_pole[i], _omega[i] * dt))
	# Old vents fade (before this step's ridges and arcs light up).
	var fade := exp(-bio.vent_decay_per_myr * myr)
	for v in n:
		vent[v] *= fade

	# Move every particle and bin it onto its nearest vertex.
	_head.fill(-1)
	var pos := _p_pos
	var plate := _p_plate
	var cell := _p_cell
	var nxt := _p_next
	var head := _head
	for k in pos.size():
		if k & 511 == 511 and pacer.due():
			await pacer.resumed
		var p := plate[k]
		if p < 0:
			continue
		var d := (rots[p] * pos[k]).normalized()
		pos[k] = d
		# Greedy walk to the nearest vertex (TileGrid.nearest, inlined: it is the hot loop).
		var c := cell[k]
		var best := dirs[c].dot(d)
		while true:
			var better := -1
			for q in range(ns[c], ns[c + 1]):
				var w := nb[q]
				var dd := dirs[w].dot(d)
				if dd > best:
					best = dd
					better = w
			if better < 0:
				break
			c = better
		cell[k] = c
		nxt[k] = head[c]
		head[c] = k

	# Resolve each vertex.
	# In a very long step plates overlap by several vertices at once, and each of them would
	# rise for the whole step: count no more than a coarse step's worth.
	var up_myr := minf(myr, bio.plate_coarse_years / 1.0e6) if bio.plate_coarse_years > 0.0 else myr
	var coll_up: float = bio.collision_uplift_km_per_myr * up_myr
	var arc_up: float = bio.arc_uplift_km_per_myr * up_myr
	var gaps := PackedInt32Array()
	var uplift := PackedFloat32Array()   # Uplift per vertex this step (spread to neighbours below)
	uplift.resize(n)
	last_collisions = 0
	last_ridges = 0
	convergence.fill(0.0)
	var pe := _p_elev
	var pc := _p_cont
	for v in n:
		if v & 511 == 511 and pacer.due():
			await pacer.resumed
		var k := head[v]
		if k < 0:
			gaps.append(v)
			continue
		# Which plate wins here: continental crust beats oceanic, then higher.
		var win := k
		var mixed := false
		var any_cont := false
		var j := k
		while j >= 0:
			if plate[j] != plate[k]:
				mixed = true
			if pc[j] == 1:
				any_cont = true
			if pc[j] > pc[win] or (pc[j] == pc[win] and pe[j] > pe[win]):
				win = j
			j = nxt[j]
		var wp := plate[win]
		if mixed:
			last_collisions += 1
			# Convergent boundary: the losing plate's crust here is consumed.
			var both_cont := false
			j = k
			while j >= 0:
				var jn := nxt[j]
				if plate[j] != wp:
					if pc[j] == 1 and pc[win] == 1:
						both_cont = true
					var closing := (_velocity(wp, dirs[v]) - _velocity(plate[j], dirs[v])).length() * _radius_m
					convergence[v] = maxf(convergence[v], closing)
					_kill(j)
				j = jn
			uplift[v] = coll_up if both_cont else arc_up * (1.0 if any_cont else 0.5)
			vent[v] = maxf(vent[v], 0.3 if both_cont else 0.6)
		# Same-plate duplicates (grid rounding): keep only the winner.
		j = k
		while j >= 0:
			var jn := nxt[j]
			if j != win and plate[j] >= 0:
				_kill(j)
			j = jn
		nxt[win] = -1
		head[v] = win
		elev[v] = pe[win]
		vertex_plate[v] = wp

	if pacer.due():
		await pacer.resumed
	# Gaps: new ridge crust between plates, or a filled hole inside one.
	var ridge_e: float = -_depth * bio.ridge_depth_fraction
	for v in gaps:
		var sum := 0.0
		var cnt := 0
		var first_plate := -1
		var two := false
		for q in range(ns[v], ns[v + 1]):
			var w := nb[q]
			if head[w] < 0:
				continue
			var wp := vertex_plate[w]
			if first_plate < 0:
				first_plate = wp
			elif wp != first_plate:
				two = true
			sum += elev[w]
			cnt += 1
		var np := first_plate if first_plate >= 0 else vertex_plate[v]
		if cnt > 0 and not two:
			# A hole inside one plate (grid rounding): fill it with crust like its neighbours'.
			var fill := sum / cnt
			var k := _spawn(dirs[v], np, fill, v)
			_p_cont[k] = 1 if fill > -_depth * 0.3 else 0
			head[v] = k
			elev[v] = fill
			vertex_plate[v] = np
			continue
		last_ridges += 1
		head[v] = _spawn(dirs[v], np, ridge_e, v)
		elev[v] = ridge_e
		vertex_plate[v] = np
		vent[v] = 1.0

	# Mountain building: each convergent vertex rises, and its neighbours by
	# half as much, so collisions raise belts rather than single peaks.
	for v in n:
		if v & 511 == 511 and pacer.due():
			await pacer.resumed
		var up := uplift[v]
		if up <= 0.0:
			continue
		_raise(head[v], up)
		for q in range(ns[v], ns[v + 1]):
			_raise(head[nb[q]], up * 0.5)

	# Ageing: ocean floor sinks toward the abyss, land erodes down to the
	# continental base level (buoyant crust stays above the sea).
	var abyss := -_depth * 0.75
	var base := CONTINENT_BASE_KM
	var sink := 1.0 - exp(-bio.subsidence_per_myr * myr)
	var erode := 1.0 - exp(-bio.erosion_per_myr * myr)
	var infill := 1.0 - exp(-IMPACT_INFILL_PER_MYR * myr)
	for k in pe.size():
		if k & 511 == 511 and pacer.due():
			await pacer.resumed
		if plate[k] < 0:
			continue
		if pc[k] == 0:
			pe[k] += (abyss - pe[k]) * sink
		elif pe[k] > base:
			pe[k] -= (pe[k] - base) * erode
		if _p_scar[k] > 0.0:
			# Impact craters fill with sediment and collapse debris.
			var fill := _p_scar[k] * infill
			pe[k] += fill
			_p_scar[k] -= fill
	# Slopes: land standing above its neighbours slumps toward their average,
	# which spreads collision uplift into mountain ranges instead of spikes.
	var slump := 1.0 - exp(-bio.slope_smoothing_per_myr * myr)
	var smoothed := elev.duplicate()
	for v in n:
		if v & 511 == 511 and pacer.due():
			await pacer.resumed
		var e := elev[v]
		if e <= 0.0:
			continue
		var sum := 0.0
		var cnt := 0
		for q in range(ns[v], ns[v + 1]):
			sum += elev[nb[q]]
			cnt += 1
		var mean := sum / cnt
		if e > mean:
			smoothed[v] = e + (mean - e) * slump
	if pacer.due():
		await pacer.resumed
	for v in n:
		var d := smoothed[v] - elev[v]
		if d != 0.0:
			elev[v] = smoothed[v]
			pe[head[v]] += d

	if pacer.due():
		await pacer.resumed
	_solve_sea_level(elev)
	self.elev = elev
	steps += 1
	version += 1
	stepping = false


## Shifts all crust so exactly the planet's share of vertices is below sea level.
## A planet with no water keeps all its ground above it, an ocean planet all below.
func _solve_sea_level(elev: PackedFloat32Array) -> void:
	var n := grid.count
	if _water <= 0.0 or _water >= 1.0:
		for v in n:
			elev[v] = _wet_or_dry(elev[v])
		for k in _p_elev.size():
			_p_elev[k] = _wet_or_dry(_p_elev[k])
		return
	var sorted := elev.duplicate()
	sorted.sort()
	var sea := sorted[int(_water * (n - 1))]
	if absf(sea) < 1.0e-4:
		return
	# The sea floor has a limit (as in add_relief): without it, crust that never rises
	# back sinks a little further with every shift.
	var deepest := -_depth * 1.1
	for v in n:
		elev[v] = maxf(elev[v] - sea, deepest)
	for k in _p_elev.size():
		if _p_plate[k] >= 0:
			_p_elev[k] = maxf(_p_elev[k] - sea, deepest)


## Keeps an elevation on the only side of sea level a waterless (or landless) planet has.
func _wet_or_dry(e: float) -> float:
	if _water <= 0.0:
		return maxf(e, 0.0)
	return minf(e, -DROWNED_KM) if _water >= 1.0 else e


## Vent energy per life tile (the first 2,562 terrain vertices): the strongest
## vent within one terrain vertex of the tile.
func tile_vents(tile_count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(tile_count)
	for t in tile_count:
		var m := vent[t]
		for q in range(grid.nbr_start[t], grid.nbr_start[t + 1]):
			m = maxf(m, vent[grid.nbr[q]])
		out[t] = m
	return out


## Plate id per life tile.
func tile_plates(tile_count: int) -> PackedInt32Array:
	return vertex_plate.slice(0, tile_count)


## Raises (or, if negative, lowers) the crust at vertex v by dkm kilometres:
## a volcano's cone, an impact crater, an ejecta blanket. Edits the particle
## too, so the change is carried along with the plate. Sea level is not
## re-solved here (the next step does it). scar: the part of a lowering that
## sediment fills in again over time (craters).
func add_relief(v: int, dkm: float, scar := 0.0) -> void:
	var k := _head[v]
	if k < 0 or _p_plate[k] < 0 or dkm == 0.0:
		return
	var e := _wet_or_dry(clampf(_p_elev[k] + dkm, -_depth * 1.1, _peak * 1.3))
	var applied := e - _p_elev[k]
	_p_elev[k] = e
	elev[v] = _wet_or_dry(elev[v] + applied)
	if _p_elev[k] > 0.0:
		_p_cont[k] = 1
	if scar > 0.0 and applied < 0.0:
		_p_scar[k] += minf(scar, -applied)
	version += 1


## Lights up the vent energy at vertex v (impact melt, a new volcano).
func heat(v: int, energy: float) -> void:
	vent[v] = maxf(vent[v], clampf(energy, 0.0, 1.0))
	version += 1


func _raise(k: int, up: float) -> void:
	if k < 0 or _p_plate[k] < 0:
		return
	_p_elev[k] = minf(_p_elev[k] + up, _peak * 1.3)
	if _p_elev[k] > 0.0:
		_p_cont[k] = 1


func _velocity(plate: int, d: Vector3) -> Vector3:
	return _pole[plate].cross(d) * _omega[plate]


func _random_dir() -> Vector3:
	return Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()


func _kill(k: int) -> void:
	_p_plate[k] = -1
	_free.append(k)


func _spawn(d: Vector3, plate: int, e: float, v: int) -> int:
	var k: int
	if _free.is_empty():
		k = _p_pos.size()
		_p_pos.append(d)
		_p_plate.append(plate)
		_p_elev.append(e)
		_p_cont.append(0)
		_p_cell.append(v)
		_p_scar.append(0.0)
		_p_next.append(-1)
	else:
		k = _free[_free.size() - 1]
		_free.remove_at(_free.size() - 1)
		_p_pos[k] = d
		_p_plate[k] = plate
		_p_elev[k] = e
		_p_cont[k] = 0
		_p_cell[k] = v
		_p_scar[k] = 0.0
		_p_next[k] = -1
	return k
