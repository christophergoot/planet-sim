extends RefCounted
## Sampling helpers shared by the natural-disaster classes (hazards.gd and
## climate_hazards.gd): Poisson counts, weighted picks and the "swarm" rule for
## ticks that span many events.


## Poisson-distributed count with mean lam (normal approximation for large lam).
static func poisson(rng: RandomNumberGenerator, lam: float) -> int:
	if lam > 30.0:
		return maxi(roundi(lam + sqrt(lam) * rng.randfn()), 0)
	var l := exp(-lam)
	var k := 0
	var p := 1.0
	while true:
		p *= rng.randf()
		if p <= l:
			return k
		k += 1
	return k


## An index drawn in proportion to the weights behind a cumulative array, or -1
## if they add up to nothing.
static func pick(rng: RandomNumberGenerator, cum: PackedFloat32Array) -> int:
	if cum.is_empty():
		return -1
	var total := cum[cum.size() - 1]
	if total <= 0.0:
		return -1
	var x := rng.randf() * total
	var lo := 0
	var hi := cum.size() - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if cum[mid] < x:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Calls `call(weight, single)` for the events of a class that has lam expected
## events in this tick: one call per event when there are few (weight 1,
## single true), otherwise max_samples calls that each stand for lam /
## max_samples events (single false), so statistics stay right at high clock
## speeds without simulating every event.
static func sample_class(rng: RandomNumberGenerator, lam: float, max_samples: int, call: Callable) -> void:
	if lam <= 0.0:
		return
	if lam <= float(max_samples):
		var n := poisson(rng, lam)
		for _i in n:
			call.call(1.0, true)
	else:
		for _i in max_samples:
			call.call(lam / float(max_samples), false)


## Running sum of weights (for pick).
static func cumulative(weights: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(weights.size())
	var s := 0.0
	for i in weights.size():
		s += weights[i]
		out[i] = s
	return out
