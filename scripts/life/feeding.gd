extends RefCounted
## Single cells feeding in the 2D cell scene (drawn by cross_section_view.gd). Prey cells
## crawl over the vent mat and digest what lies under them, leaving bare trails that grow
## back; where there is no mat they swallow loose microbes. Predator cells chase prey
## cells, fold their soft skin round them and digest them. Only a picture: the simulation works out who
## eats how much (biosphere.gd), and nothing here changes it.
##
## All places are in scene pixels. Between meals a cell keeps to the path the scene gives it.

const Genome = preload("res://scripts/life/genome.gd")

enum State { SWIM, TO_MAT, GRAZE, TO_MICROBE, HUNT, SWALLOW, DIGEST, BACK, CAUGHT, GONE }

## The mat's own grid: MAT_W x MAT_H mat cells of MAT_SIZE scene pixels.
const MAT_SIZE := 2.0
const MAT_W := 160
const MAT_H := 90
const MAT_MIN := 60              ## Fewer mat cells than this are not worth grazing
const MAT_PER_GRAZER := 220      ## Mat cells for each grazer allowed on the mat at once ...
const MAX_GRAZERS := 6           ## ... up to this many
## Stages of a mat cell that has been eaten: it pales and shrinks, its remains fade from
## the rock, and after a while bare it grows back.
enum Bite { WHOLE, PALE, SMALL, REMAINS, BARE, SPROUT, YOUNG, GROWN }
const BITE_ENDS := [0.6, 1.2, 3.0]   ## Seconds at which PALE, SMALL and REMAINS end
const BARE_S := 9.0              ## Seconds until it grows back (and up to 8 more)
const REGROW_S := 1.6            ## Seconds of each stage of growing back
const TICK_S := 0.12             ## The mat is brought up to date this often

const MICROBE := -1              ## Kind of food: a loose microbe (others: a mat cell of that colour)
const MICROBES := 18
const SWALLOW_S := 2.6
const DIGEST_S := 7.0
const HUNT_RANGE := 170.0
const HUNT_GIVE_UP_S := 16.0
const CRUMB_S := 0.55            ## A bite's way from the mat into the cell
const GULP_S := 4.0              ## How long food shows inside the cell


class Cell:
	var state := State.SWIM
	var t := 0.0                 ## Seconds in this state
	var wait := 0.0              ## Seconds until it looks for its next meal
	var role := 0
	var body := 4.0              ## Body radius
	var stand := 0.0             ## Height of its centre above the ground it stands on
	var undivided := true
	var home := Vector2.ZERO     ## Where its path between meals has it now
	var home_heading := 0.0
	var home_face := 1.0
	var pos := Vector2.ZERO
	var off := Vector2.ZERO      ## What is left of its way back to its path
	var vel := Vector2.ZERO
	var heading := 0.0
	var face := 1.0
	var scale := 1.0
	var alpha := 1.0
	var lag := 0.0               ## Seconds its division has been held up by meals
	var goal := Vector2.ZERO     ## Where it is going; once caught, which side of its hunter it is on
	var grey := 0.0              ## How far it has been digested (0..1)
	var meal := 0.0              ## Seconds (mat) or microbes left of this meal
	var other := -1              ## The cell it hunts, or that hunts or has caught it
	var microbe := -1
	var crumb_wait := 0.0
	var gulps: Array = []        ## Food inside it: [place in its own frame, age, kind of food]

	func enter(s: State) -> void:
		state = s
		t = 0.0


var cells := {}                  ## Seed of a creature -> its Cell
var crumbs: Array = []           ## Bites on their way in: [from, eater, age, kind of food, size]
var microbes: Array = []         ## [place, drift phase, alpha, seconds until it appears]
var mat := PackedByteArray()     ## Per mat cell: 0 none, else its colour + 1
var mat_count := 0
var bites := {}                  ## Mat cell -> seconds since it was eaten
var changed: Array[int] = []     ## Mat cells to paint again

var _rng := RandomNumberGenerator.new()
var _tick := 0.0
var _ocean := true
var _floor := PackedFloat32Array()
var _left := 0.0
var _top := 0.0


func reset(seed_v: int) -> void:
	_rng.seed = seed_v
	cells.clear()
	crumbs.clear()
	microbes.clear()
	bites.clear()
	changed.clear()
	clear_mat()


func clear_mat() -> void:
	mat.resize(MAT_W * MAT_H)
	mat.fill(0)
	mat_count = 0


func set_mat(col: int, row: int, color: int) -> void:
	mat[row * MAT_W + col] = color + 1
	mat_count += 1


## The cell of creature `id`, made on first use.
func cell(id: int) -> Cell:
	if not cells.has(id):
		var c := Cell.new()
		c.wait = _rng.randf_range(0.5, 7.0)
		cells[id] = c
	return cells[id]


## Forgets the cells of creatures that have left the scene.
func keep_only(ids: Dictionary) -> void:
	for id in cells.keys():
		if not ids.has(id):
			cells.erase(id)


## Whether the cell is inside another one, or eaten and not yet replaced.
static func is_hidden(c: Cell) -> bool:
	return c.state == State.CAUGHT or c.state == State.GONE


## Moves everything on by `delta` seconds. `floor_y` is the ground per scene column; the
## open water begins at `left` and `top`.
func step(delta: float, ocean: bool, floor_y: PackedFloat32Array, left: float, top: float) -> void:
	_ocean = ocean
	_floor = floor_y
	_left = left
	_top = top
	var has_prey := false
	for id in cells:
		var c: Cell = cells[id]
		has_prey = has_prey or c.role == Genome.Role.PREY
		_step_cell(id, c, delta)
	_step_microbes(delta, has_prey and mat_count < MAT_MIN)
	for i in range(crumbs.size() - 1, -1, -1):
		var b: Array = crumbs[i]
		b[2] += delta
		if b[2] >= CRUMB_S or not cells.has(b[1]):
			if cells.has(b[1]):
				_gulp(cells[b[1]], b[3])
			crumbs.remove_at(i)
	_tick += delta
	if _tick >= TICK_S:
		_age_bites(_tick)
		_tick = 0.0


# --- Cells ----------------------------------------------------------------------

func _step_cell(id: int, c: Cell, delta: float) -> void:
	c.t += delta
	for i in range(c.gulps.size() - 1, -1, -1):
		c.gulps[i][1] += delta
		if c.gulps[i][1] >= GULP_S:
			c.gulps.remove_at(i)
	if c.state != State.SWIM or c.other >= 0:
		c.lag += delta
	var hunter: bool = c.role == Genome.Role.PREDATOR
	var size := 1.0
	match c.state:
		State.SWIM:
			c.off *= exp(-2.0 * delta)
			var to := c.home + c.off
			if delta > 0.0:
				c.vel = ((to - c.pos) / delta).limit_length(20.0)
			c.pos = to
			c.alpha = move_toward(c.alpha, 1.0, delta / 1.5)
			c.wait -= delta
			if c.other >= 0 and not _hunted(id, c):
				c.other = -1
			if c.wait <= 0.0 and c.undivided and c.other < 0 and c.alpha >= 1.0:
				c.wait = _rng.randf_range(1.0, 3.0)   # Until it looks again, if there is nothing
				if hunter:
					_start_hunt(id, c)
				elif c.role == Genome.Role.PREY:
					_start_grazing(c)
		State.TO_MAT:
			_swim(c, c.goal, 17.0, delta)
			if c.role != Genome.Role.PREY or c.t > 20.0 or not _is_food(c.goal):
				_go_back(c)
			elif c.pos.distance_to(c.goal) < 2.5:
				c.meal = _rng.randf_range(14.0, 24.0)
				c.enter(State.GRAZE)
		State.GRAZE:
			size = 1.06 + 0.05 * sin(c.t * 5.0)   # Kneading what is under it
			_graze(id, c, delta)
		State.TO_MICROBE:
			_chase_microbe(id, c, delta)
		State.HUNT:
			var p: Cell = cells.get(c.other)
			if p == null or not hunter or is_hidden(p) or p.other != id or c.t > HUNT_GIVE_UP_S:
				_go_back(c)
			else:
				# It closes in faster and faster, so the chase ends.
				_swim(c, p.pos, 15.0 + 2.0 * c.t, delta, false)
				if c.pos.distance_to(p.pos) < c.body + p.body * 0.9:
					p.microbe = -1
					p.goal = (p.pos - c.pos).normalized() if p.pos != c.pos else Vector2.RIGHT
					p.enter(State.CAUGHT)
					c.enter(State.SWALLOW)
		State.SWALLOW:
			size = 1.0 + 0.08 * smoothstep(0.5, 1.0, c.t / SWALLOW_S)
			c.vel *= exp(-4.0 * delta)
			_place(c, c.pos + c.vel * delta)
			var p: Cell = cells.get(c.other)
			if p == null:
				_go_back(c)
			else:
				# Its skin dents in where the prey is, which sinks deeper until the skin has closed.
				var k := smoothstep(0.0, 0.8, c.t / SWALLOW_S)
				p.pos = c.pos + p.goal * lerpf(c.body + p.body * 0.9, c.body * 0.5, k)
				if c.t >= SWALLOW_S:
					c.enter(State.DIGEST)
		State.DIGEST:
			var k := clampf(c.t / DIGEST_S, 0.0, 1.0)
			size = lerpf(1.08, 1.0, k)
			_swim(c, c.home, 9.0, delta)
			var p: Cell = cells.get(c.other)
			if p != null:
				# It sinks towards the nucleus, shrinks and turns grey.
				p.pos = c.pos + p.goal * c.body * lerpf(0.5, 0.2, smoothstep(0.0, 0.4, k))
				p.scale = lerpf(1.0, 0.25, smoothstep(0.1, 1.0, k))
				p.grey = smoothstep(0.1, 0.7, k)
				p.alpha = 1.0 - smoothstep(0.9, 1.0, k)
			if p == null or k >= 1.0:
				if p != null:
					_vanish(p)
				_go_back(c)
				c.wait = _rng.randf_range(10.0, 20.0)
		State.BACK:
			_swim(c, c.home, 18.0 + c.t, delta)
			if c.pos.distance_to(c.home) < 4.0:
				c.off = c.pos - c.home
				c.enter(State.SWIM)
		State.CAUGHT:
			var h: Cell = cells.get(c.other)
			if h == null or not h.state in [State.SWALLOW, State.DIGEST]:
				_vanish(c)
			return   # Its hunter moves it
		State.GONE:
			if c.t >= c.wait:   # Another takes its place
				c.pos = c.home
				c.off = Vector2.ZERO
				c.vel = Vector2.ZERO
				c.heading = c.home_heading
				c.scale = 1.0
				c.grey = 0.0
				c.alpha = 0.0
				c.wait = _rng.randf_range(6.0, 14.0)
				c.enter(State.SWIM)
			return
	c.scale = lerpf(c.scale, size, 1.0 - exp(-7.0 * delta))
	if c.state == State.SWIM:
		c.heading = rotate_toward(c.heading, c.home_heading, 4.0 * delta)
		c.face = c.home_face


## Whether the cell that hunts `c` still does.
func _hunted(id: int, c: Cell) -> bool:
	var h: Cell = cells.get(c.other)
	return h != null and h.other == id and h.state == State.HUNT


func _swim(c: Cell, goal: Vector2, speed: float, delta: float, ease_in := true) -> void:
	var way := goal - c.pos
	if not _ocean:
		way.y = 0.0
	var pace := speed * (clampf(way.length() / 8.0, 0.2, 1.0) if ease_in else 1.0)
	c.vel = c.vel.lerp(way.normalized() * pace, 1.0 - exp(-3.5 * delta))
	_place(c, c.pos + c.vel * delta)
	if c.vel.length() > 0.5:
		if _ocean:
			c.heading = rotate_toward(c.heading, c.vel.angle(), 4.0 * delta)
		elif absf(c.vel.x) > 1.0:
			c.face = signf(c.vel.x)


func _place(c: Cell, p: Vector2) -> void:
	var edge := c.body + 2.0
	c.pos.x = clampf(p.x, _left + edge, _floor.size() - 1.0 - edge)
	c.pos.y = maxf(p.y, _top + edge) if _ocean else _ground(c.pos.x) - c.stand


func _ground(x: float) -> float:
	return _floor[clampi(int(x), 0, _floor.size() - 1)]


func _go_back(c: Cell) -> void:
	c.microbe = -1
	c.other = -1
	c.wait = _rng.randf_range(5.0, 12.0)
	c.enter(State.BACK)


func _vanish(c: Cell) -> void:
	c.alpha = 0.0
	c.other = -1
	c.gulps.clear()
	c.wait = _rng.randf_range(2.0, 6.0)
	c.enter(State.GONE)


func _gulp(c: Cell, food: int) -> void:
	if c.gulps.size() >= 6:
		c.gulps.remove_at(0)
	c.gulps.append([Vector2.from_angle(_rng.randf() * TAU) * c.body * Vector2(0.55, 0.3) * sqrt(_rng.randf()), 0.0, food])


# --- Hunting --------------------------------------------------------------------

func _start_hunt(id: int, c: Cell) -> void:
	var best := -1
	var best_d := HUNT_RANGE
	for other in cells:
		var p: Cell = cells[other]
		if p.role != Genome.Role.PREY or is_hidden(p) or p.other >= 0 or not p.undivided or p.alpha < 1.0:
			continue
		var d := c.pos.distance_to(p.pos)
		if d < best_d:
			best = other
			best_d = d
	if best >= 0:
		c.other = best
		(cells[best] as Cell).other = id
		c.enter(State.HUNT)


# --- Grazing --------------------------------------------------------------------

func _start_grazing(c: Cell) -> void:
	if mat_count < MAT_MIN:
		c.meal = _rng.randi_range(3, 5)
		_next_microbe(c)
		return
	var grazers := 0
	for id in cells:
		if (cells[id] as Cell).state in [State.TO_MAT, State.GRAZE]:
			grazers += 1
	if grazers < clampi(mat_count / MAT_PER_GRAZER, 1, MAX_GRAZERS) and _find_patch(c, INF):
		c.enter(State.TO_MAT)


## Sets off for a patch of whole mat within `reach`: the nearest of some picked at random.
func _find_patch(c: Cell, reach: float) -> bool:
	var best := reach
	for i in 400:
		var k := _rng.randi() % mat.size()
		if mat[k] == 0 or bites.has(k):
			continue
		var p := _mat_place(k)
		var d := p.distance_to(c.pos) + 40.0 * _rng.randf()
		if d < best and _food_near(p, 3.0) >= 4 and not _crowded(c, p):
			best = d
			c.goal = p
	return best < reach


static func _mat_place(k: int) -> Vector2:
	return Vector2(k % MAT_W + 0.5, k / MAT_W + 0.5) * MAT_SIZE


func _is_food(p: Vector2) -> bool:
	return _food_near(p, 3.0) > 0


## Mat cells within `rad` of a place that are there and whole.
func _food_near(p: Vector2, rad: float) -> int:
	return _mat_under(p, rad).size()


func _mat_under(p: Vector2, rad: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for row in range(maxi(int((p.y - rad) / MAT_SIZE), 0), mini(int((p.y + rad) / MAT_SIZE) + 1, MAT_H)):
		for col in range(maxi(int((p.x - rad) / MAT_SIZE), 0), mini(int((p.x + rad) / MAT_SIZE) + 1, MAT_W)):
			var k := row * MAT_W + col
			if mat[k] > 0 and not bites.has(k) and _mat_place(k).distance_to(p) <= rad:
				out.append(k)
	return out


## Whether another grazer is at, or on its way to, this place.
func _crowded(c: Cell, p: Vector2) -> bool:
	for id in cells:
		var o: Cell = cells[id]
		if o != c and o.state in [State.TO_MAT, State.GRAZE] and minf(o.pos.distance_to(p), o.goal.distance_to(p)) < o.body + c.body:
			return true
	return false


func _graze(id: int, c: Cell, delta: float) -> void:
	c.meal -= delta
	if c.meal <= 0.0 or c.role != Genome.Role.PREY or mat_count < MAT_MIN:
		_go_back(c)
		return
	c.crumb_wait -= delta
	for k in _mat_under(c.pos, c.body * 0.95):
		bites[k] = 0.0
		changed.append(k)
		if c.crumb_wait <= 0.0:
			c.crumb_wait = 0.18
			crumbs.append([_mat_place(k), id, 0.0, mat[k] - 1, 1.5])
	if c.pos.distance_to(c.goal) < 1.5 and not _crawl_on(c):
		if not _find_patch(c, 90.0):
			_go_back(c)
			return
	# It crawls while it feeds, and hurries over bare rock.
	var bare := _food_near(c.pos + (c.goal - c.pos).limit_length(c.body + 2.0), 3.0) == 0
	_swim(c, c.goal, 11.0 if bare else 5.5, delta, false)


## Picks the next stretch of mat to crawl over, rather ahead than back. False: none close by.
func _crawl_on(c: Cell) -> bool:
	var best := 0.0
	var from := c.pos
	for i in 12:
		var dir := Vector2.from_angle(c.heading + i * TAU / 12.0)
		var p := from + dir * (c.body + 3.0)
		var food := _food_near(p, 3.5)
		if food < 2 or _crowded(c, p):
			continue
		var score := food + 2.5 * cos(i * TAU / 12.0) + 2.0 * _rng.randf() + 3.0
		if score > best:
			best = score
			c.goal = p
	return best > 0.0


func _age_bites(by: float) -> void:
	for k in bites.keys():
		var was := bite_stage(k)
		bites[k] += by
		var now := bite_stage(k)
		if now != was:
			changed.append(k)
			if now == Bite.WHOLE:
				bites.erase(k)


## How a mat cell looks now (see Bite).
func bite_stage(k: int) -> Bite:
	if not bites.has(k):
		return Bite.WHOLE
	var age: float = bites[k]
	for i in BITE_ENDS.size():
		if age < BITE_ENDS[i]:
			return (Bite.PALE + i) as Bite
	var grown := age - BARE_S - float(k * 7919 % 80) / 10.0
	if grown < 0.0:
		return Bite.BARE
	return (Bite.SPROUT + int(grown / REGROW_S)) as Bite if grown < REGROW_S * 3.0 else Bite.WHOLE


# --- Loose microbes ---------------------------------------------------------------

func _step_microbes(delta: float, wanted: bool) -> void:
	if wanted and microbes.is_empty():
		for i in MICROBES:
			microbes.append([_microbe_place(), _rng.randf() * TAU, 0.0, _rng.randf() * 2.0])
	var any := false
	for m in microbes:
		m[1] += delta
		if m[3] > 0.0:
			m[3] -= delta
			continue
		m[2] = move_toward(m[2], 1.0 if wanted else 0.0, delta / 1.5)
		any = any or m[2] > 0.0
		if _ocean:
			m[0] += Vector2(sin(m[1] * 0.5), cos(m[1] * 0.7)) * 1.5 * delta
	if not wanted and not any:
		microbes.clear()


func _microbe_place() -> Vector2:
	var x := _rng.randf_range(_left + 14.0, _floor.size() - 15.0)
	if not _ocean:
		return Vector2(x, _ground(x) - 1.0)
	return Vector2(x, _rng.randf_range(_top + 16.0, _ground(x) - 12.0))


func _next_microbe(c: Cell) -> void:
	var taken := {}
	for id in cells:
		taken[(cells[id] as Cell).microbe] = true
	c.microbe = -1
	var best := 110.0
	for i in microbes.size():
		if taken.has(i) or microbes[i][2] < 0.9:
			continue
		var d: float = c.pos.distance_to(microbes[i][0])
		if d < best:
			best = d
			c.microbe = i
	if c.microbe >= 0:
		c.enter(State.TO_MICROBE)
	elif c.state != State.SWIM:
		_go_back(c)


func _chase_microbe(id: int, c: Cell, delta: float) -> void:
	if c.microbe < 0 or c.microbe >= microbes.size() or c.role != Genome.Role.PREY or c.t > 15.0:
		_go_back(c)
		return
	var m: Array = microbes[c.microbe]
	_swim(c, m[0], 15.0, delta, false)
	var gap := (m[0] - c.pos) as Vector2
	if not _ocean:
		gap.y = 0.0
	if gap.length() < c.body * 0.9:
		crumbs.append([m[0], id, 0.0, MICROBE, 2.5])
		c.scale = 1.22   # It bulges round the mouthful
		m[0] = _microbe_place()
		m[2] = 0.0
		m[3] = _rng.randf_range(3.0, 9.0)
		c.meal -= 1.0
		if c.meal <= 0.0:
			_go_back(c)
		else:
			_next_microbe(c)
