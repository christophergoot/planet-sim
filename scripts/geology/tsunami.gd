extends RefCounted
## Tsunami propagation: linear shallow-water waves on the terrain vertices.
##
## The sea is the set of vertices below sea level (depth h in metres). Water
## height eta sits on the vertices and the flow u on the edges between
## them (a staggered C-grid on the icosphere):
##   du/dt   = -g (eta_b - eta_a) / d  - gamma u        (slope pushes water)
##   deta/dt = -(1/A) sum( h u L )                      (convergence raises it)
## where d is the distance between the two vertices, L the width of the edge
## between their cells and A the cell's area. Waves therefore travel at
## c = sqrt(g h): ~200 m/s over a 4 km deep ocean, crossing a basin in about a
## day, and slow down and grow taller on shallow shelves (Green's law, ~h^-1/4).
## Land is a wall. Friction in very shallow water takes energy out at the coast.
##
## What it cannot do: waves shorter than a few cells (impact waves are really
## short and disperse; a damping term stands in for that), breaking, or flow
## over land. Run-up on land is estimated from the wave height at the coast
## instead (see flood_depths).
##
## A Tsunami object is built once per planet (the edge tables are the slow
## part) and reused: start() it with the current sea floor, add_source() one
## or more disturbances, then advance() it every frame.

const TileGrid = preload("res://scripts/life/tile_grid.gd")

const CFL := 0.4
const MIN_DEPTH_M := 5.0
const SHALLOW_DAMP := 4.0e-4        ## Extra damping (1/s) in water a few metres deep
const SHALLOW_DEPTH_M := 40.0
const RUNUP_FACTOR := 5.0           ## Run-up on shore vs the wave height at the coast cell
const RUNUP_PER_HOP := 0.35         ## Run-up left one cell further inland (friction)

var grid: TileGrid
var count := 0
var active := false
var elapsed_s := 0.0                ## Wave time since start
var duration_s := 0.0               ## When it stops at the latest
var eta := PackedFloat32Array()     ## Water height (m) per vertex
var eta_max := PackedFloat32Array() ## Highest water seen per vertex
var depth_m := PackedFloat32Array() ## Sea depth per vertex (0 = land)
var dt_s := 60.0                    ## Wave-time step
var peak_m := 0.0                   ## Highest |eta| now (m)
var source_text := ""

var _g := 9.81
var _radius_m := 6.371e6
var _ns := PackedInt32Array()
var _nb := PackedInt32Array()
var _rev := PackedInt32Array()      ## Index of the same edge seen from the other end
var _dist := PackedFloat32Array()   ## Edge length (m), per directed edge
var _width := PackedFloat32Array()  ## Width of the cell boundary (m)
var _area := PackedFloat32Array()   ## Cell area (m2), per vertex
var _u := PackedFloat32Array()      ## Flow (m/s) from the edge's first vertex to its second
var _hl := PackedFloat32Array()     ## depth * width per directed edge (0 = closed)
var _gd := PackedFloat32Array()     ## g / distance per directed edge
var _gam := PackedFloat32Array()    ## Damping per directed edge (1/s)
var _damp_base := 3.0e-6
var _min_dist := 1.0
var _max_depth := 4000.0
var _steps := 0


## grid: the terrain vertices (plates' grid). Builds the edge tables.
func _init(terrain_grid: TileGrid, radius_m: float, gravity: float) -> void:
	grid = terrain_grid
	count = grid.count
	_g = gravity
	_radius_m = radius_m
	_ns = grid.nbr_start
	_nb = grid.nbr
	var m := _nb.size()
	_rev.resize(m)
	_dist.resize(m)
	_width.resize(m)
	_u.resize(m)
	_hl.resize(m)
	_gd.resize(m)
	_gam.resize(m)
	_area.resize(count)
	eta.resize(count)
	eta_max.resize(count)
	depth_m.resize(count)
	_min_dist = INF
	for v in count:
		var area := 0.0
		for k in range(_ns[v], _ns[v + 1]):
			var w := _nb[k]
			var d := acos(clampf(grid.dirs[v].dot(grid.dirs[w]), -1.0, 1.0)) * _radius_m
			_dist[k] = d
			_width[k] = d / sqrt(3.0)
			_min_dist = minf(_min_dist, d)
			area += d * _width[k] * 0.25
			for j in range(_ns[w], _ns[w + 1]):
				if _nb[j] == v:
					_rev[k] = j
					break
			_gd[k] = _g / d
		_area[v] = area


## Reference wave speed in the open ocean (m/s), for pacing the animation.
func ocean_speed() -> float:
	return sqrt(_g * 4000.0)


## Wave seconds to play per real second so a wave crosses half the planet in
## about `crossing_real_s` seconds.
func playback_rate(crossing_real_s: float) -> float:
	return PI * _radius_m / ocean_speed() / maxf(crossing_real_s, 1.0)


## Begins a new tsunami over this sea floor. elev_km: terrain height per
## vertex (below 0 = sea). damping: 1/s, how quickly the wave field loses
## energy (short impact waves lose it fast, long earthquake waves slowly).
func start(elev_km: PackedFloat32Array, damping: float, max_hours: float) -> void:
	_damp_base = damping
	eta.fill(0.0)
	eta_max.fill(0.0)
	_u.fill(0.0)
	set_sea_floor(elev_km)
	elapsed_s = 0.0
	duration_s = max_hours * 3600.0
	_steps = 0
	peak_m = 0.0
	active = true


## The ground has moved under a running wave: carries on over the new sea floor.
## Water left on what is now land is gone, and the highest-water marks start again.
func set_sea_floor(elev_km: PackedFloat32Array) -> void:
	_max_depth = 1.0
	for v in count:
		var d := maxf(-elev_km[v] * 1000.0, 0.0)
		depth_m[v] = d
		_max_depth = maxf(_max_depth, d)
		eta[v] = clampf(eta[v], -0.9 * d, 4.0 * d)
		eta_max[v] = maxf(eta[v], 0.0)
	for v in count:
		for k in range(_ns[v], _ns[v + 1]):
			var w := _nb[k]
			var a := depth_m[v]
			var b := depth_m[w]
			if a <= 0.0 or b <= 0.0:
				_hl[k] = 0.0
				_gam[k] = 0.0
				_u[k] = 0.0
			else:
				var h := maxf(0.5 * (a + b), MIN_DEPTH_M)
				_hl[k] = h * _width[k]
				_gam[k] = _damp_base + SHALLOW_DAMP * exp(-h / SHALLOW_DEPTH_M)
	dt_s = CFL * _min_dist / sqrt(_g * _max_depth)


## Keeps the simulation going for at least max_hours more (a new source joined in).
func extend(max_hours: float) -> void:
	duration_s = maxf(duration_s, elapsed_s + max_hours * 3600.0)


## Adds a disturbance of the water surface.
## dir: unit vector to the centre; amp_m: height at the centre; radius_km: its
## size; kind: "uplift" (a hump, e.g. seafloor thrust) or "crater" (a hollow
## ringed by a rim: an impact cavity, zero net water).
## A source narrower than a cell is widened to one, keeping its volume.
func add_source(dir: Vector3, amp_m: float, radius_km: float, kind: String) -> void:
	var sigma := maxf(radius_km * 1000.0 / 2.0, 1.0)
	var eff := maxf(sigma, 0.6 * _min_dist * 1.3)
	var scale := (sigma * sigma) / (eff * eff) if sigma < eff else 1.0
	var reach := 3.5 * eff / _radius_m
	var cos_reach := cos(minf(reach, PI))
	for v in count:
		if depth_m[v] <= 0.0:
			continue
		var c := grid.dirs[v].dot(dir)
		if c < cos_reach:
			continue
		var r := acos(clampf(c, -1.0, 1.0)) * _radius_m
		var x := (r / eff) * (r / eff)
		var shape := exp(-0.5 * x)
		if kind == "crater":
			shape *= (1.0 - x * 0.5) * -1.0
		var h := amp_m * scale * shape
		h = clampf(h, -0.9 * depth_m[v], 4.0 * depth_m[v])   # A hollow can't be deeper than the water
		eta[v] += h
		eta_max[v] = maxf(eta_max[v], eta[v])


## Plays dt_wave seconds of wave time (several steps), at most max_steps.
## Returns the wave time actually played.
func advance(dt_wave: float, max_steps: int) -> float:
	if not active:
		return 0.0
	var steps := mini(maxi(int(dt_wave / dt_s), 1), max_steps)
	for _i in steps:
		_step()
	elapsed_s += steps * dt_s
	if _steps % 16 == 0:
		_check_finished()
	return steps * dt_s


func _step() -> void:
	var ns := _ns
	var nb := _nb
	var rev := _rev
	var u := _u
	var gd := _gd
	var gam := _gam
	var hl := _hl
	var e := eta
	var emax := eta_max
	var dt := dt_s
	# Flow follows the slope of the water surface (each edge once, from its lower-numbered end).
	for v in count:
		var ev := e[v]
		for k in range(ns[v], ns[v + 1]):
			var w := nb[k]
			if w < v or hl[k] <= 0.0:
				continue
			var nu := (u[k] - gd[k] * (e[w] - ev) * dt) / (1.0 + gam[k] * dt)
			u[k] = nu
			u[rev[k]] = -nu
	# Water gathers where the flow converges.
	for v in count:
		var out := 0.0
		for k in range(ns[v], ns[v + 1]):
			out += hl[k] * u[k]
		if out != 0.0:
			var ne := e[v] - out * dt / _area[v]
			e[v] = ne
			if ne > emax[v]:
				emax[v] = ne
	_steps += 1


func _check_finished() -> void:
	var peak := 0.0
	for v in count:
		peak = maxf(peak, absf(eta[v]))
	peak_m = peak
	if elapsed_s >= duration_s or (elapsed_s > 3600.0 and peak < 0.03) or is_nan(peak):
		active = false


## Flooding on land from the highest water seen at the coast, in metres per
## vertex (0 = dry). A land cell next to the sea is flooded if the run-up
## (RUNUP_FACTOR times the wave at the coast, as bays and slopes pile it up) tops the ground there; the ground a
## coastal plain stands on is lower than its cell's average height, so only a
## tenth of the average counts. Two cells further inland get a shrinking share.
func flood_depths(elev_km: PackedFloat32Array) -> PackedFloat32Array:
	var flood := PackedFloat32Array()
	flood.resize(count)
	var frontier := PackedFloat32Array()    # Run-up reaching each land cell
	frontier.resize(count)
	for v in count:
		if depth_m[v] > 0.0:
			continue
		for k in range(_ns[v], _ns[v + 1]):
			var w := _nb[k]
			if depth_m[w] > 0.0:
				frontier[v] = maxf(frontier[v], RUNUP_FACTOR * eta_max[w])
	for _hop in 2:
		var nxt := frontier.duplicate()
		for v in count:
			if depth_m[v] > 0.0 or frontier[v] <= 0.0:
				continue
			var ground := maxf(elev_km[v], 0.0) * 100.0
			if frontier[v] <= ground:
				continue
			for k in range(_ns[v], _ns[v + 1]):
				var w := _nb[k]
				if depth_m[w] <= 0.0:
					nxt[w] = maxf(nxt[w], frontier[v] * RUNUP_PER_HOP)
		frontier = nxt
	for v in count:
		if depth_m[v] > 0.0:
			continue
		var f := frontier[v] - maxf(elev_km[v], 0.0) * 100.0
		if f > 0.0:
			flood[v] = f
	return flood
