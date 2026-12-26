extends RefCounted
## The life to show on each cell, without the simulation's flicker: at high speed small
## populations die and resettle, and rivals trade places, many times a second. New life
## shows at once; a loss or a change of dominant species only once it has lasted.
## Used by the globe's overlay and the 2D views.

const LIFE_HOLD_S := 10.0  ## Life must be gone from a cell this long before it is dropped
const SWAP_S := 2.0        ## ... and a new dominant species in charge this long before it takes over

var dominant := PackedInt32Array()     ## Dominant species shown on each cell (-1: none)
var biomass := PackedFloat32Array()    ## Biomass shown on each cell (eased)
var _changed_at := PackedFloat32Array() ## When each cell's life last began to differ from what is shown (-1: same)


## Takes in the simulation's life per cell at time `clock` (seconds). `snap` shows it
## as it is (a new view, or all life has died out).
func update(new_dominant: PackedInt32Array, new_biomass: PackedFloat32Array, clock: float, snap: bool) -> void:
	if snap or dominant.size() != new_dominant.size():
		dominant = new_dominant
		biomass = new_biomass
		_changed_at.resize(dominant.size())
		_changed_at.fill(-1.0)
		return
	for t in new_dominant.size():
		var now := new_dominant[t]
		if now >= 0:
			biomass[t] = lerpf(biomass[t], new_biomass[t], 0.4)
		if now == dominant[t]:
			_changed_at[t] = -1.0
			continue
		if dominant[t] >= 0:
			if _changed_at[t] < 0.0:
				_changed_at[t] = clock
			if clock - _changed_at[t] < (LIFE_HOLD_S if now < 0 else SWAP_S):
				continue
		dominant[t] = now
		biomass[t] = new_biomass[t]
		_changed_at[t] = -1.0
