extends RefCounted
## The life grid: the vertices of a subdivision-4 icosphere (2,562 tiles, each
## ~200,000 km² on an Earth-sized planet), with 5 or 6 neighbours each.
## Plate tectonics uses the same class at subdivision 5 (the terrain vertices).
##
## The simulated terrain is a subdivision-5 icosphere built by the same code, whose
## first 2,562 vertices are exactly these tiles, so tile i reads the terrain
## elevation of vertex i. Neighbours are stored in CSR form (nbr_start/nbr)
## for flat, cache-friendly loops.

const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const SUBDIV := 4
const HINT_LAT := 18
const HINT_LON := 36

var count := 0
var dirs := PackedVector3Array()      ## Unit vector of each tile
var lat_deg := PackedFloat32Array()   ## Latitude of each tile
var nbr_start := PackedInt32Array()   ## Neighbours of t: nbr[nbr_start[t] .. nbr_start[t+1]-1]
var nbr := PackedInt32Array()
var _hint := PackedInt32Array()       ## Lat/lon cell -> a tile near it


func _init(subdiv := SUBDIV) -> void:
	var ico := PlanetGenerator.icosphere(subdiv)
	dirs = ico["verts"]
	var tris: PackedInt32Array = ico["tris"]
	count = dirs.size()
	lat_deg.resize(count)
	for i in count:
		lat_deg[i] = rad_to_deg(asin(clampf(dirs[i].y, -1.0, 1.0)))

	var lists: Array[PackedInt32Array] = []
	lists.resize(count)
	for i in count:
		lists[i] = PackedInt32Array()
	for i in range(0, tris.size(), 3):
		for e in 3:
			var a := tris[i + e]
			var b := tris[i + (e + 1) % 3]
			if not lists[a].has(b):
				lists[a].append(b)
			if not lists[b].has(a):
				lists[b].append(a)
	nbr_start.resize(count + 1)
	var n := 0
	for i in count:
		nbr_start[i] = n
		n += lists[i].size()
	nbr_start[count] = n
	nbr.resize(n)
	for i in count:
		var s := nbr_start[i]
		for k in lists[i].size():
			nbr[s + k] = lists[i][k]

	_hint.resize(HINT_LAT * HINT_LON)
	_hint.fill(-1)
	for i in count:
		_hint[_cell(dirs[i])] = i
	var last := 0
	for c in _hint.size():
		if _hint[c] < 0:
			_hint[c] = last
		else:
			last = _hint[c]


## Index of the tile nearest to unit vector d: a greedy walk from `start`
## (a tile known to be close), or from a lat/lon hint.
func nearest(d: Vector3, start := -1) -> int:
	var cur := start if start >= 0 else _hint[_cell(d)]
	var best := dirs[cur].dot(d)
	while true:
		var nxt := -1
		for k in range(nbr_start[cur], nbr_start[cur + 1]):
			var j := nbr[k]
			var dd := dirs[j].dot(d)
			if dd > best:
				best = dd
				nxt = j
		if nxt < 0:
			return cur
		cur = nxt
	return cur


func _cell(d: Vector3) -> int:
	var lat := asin(clampf(d.y, -1.0, 1.0))
	var lon := atan2(d.z, d.x)
	var r := clampi(int((lat / PI + 0.5) * HINT_LAT), 0, HINT_LAT - 1)
	var c := clampi(int((lon / TAU + 0.5) * HINT_LON), 0, HINT_LON - 1)
	return r * HINT_LON + c


## Breadth-first hop count from every tile to the nearest tile where
## is_source[t] != 0. Unreachable tiles get a large number.
func hops_from(is_source: PackedByteArray) -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(count)
	dist.fill(1 << 20)
	var queue := PackedInt32Array()
	queue.resize(count)
	var head := 0
	var tail := 0
	for t in count:
		if is_source[t] != 0:
			dist[t] = 0
			queue[tail] = t
			tail += 1
	while head < tail:
		var t := queue[head]
		head += 1
		for k in range(nbr_start[t], nbr_start[t + 1]):
			var j := nbr[k]
			if dist[j] > dist[t] + 1:
				dist[j] = dist[t] + 1
				queue[tail] = j
				tail += 1
	return dist
