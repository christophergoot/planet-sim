extends SceneTree
## Headless check of the life simulation, without the 3D scene.
##   godot --headless -s tools/life_headless.gd
## Builds an Earth-like planet and prints statistics of the tile environment.

const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Climate = preload("res://scripts/climate.gd")
const TileGrid = preload("res://scripts/life/tile_grid.gd")
const TileEnvironment = preload("res://scripts/life/tile_environment.gd")


func _init() -> void:
	var cfg := PlanetConfig.new()
	var bio = load("res://config/biosphere.tres")
	var built := PlanetGenerator.build_planet(cfg, 6.371, 1000.0)
	var elev: PackedFloat32Array = built["elev"]
	var t0 := Time.get_ticks_msec()
	var grid := TileGrid.new()
	print("grid: %d tiles, %d neighbour links, built in %d ms" % [grid.count, grid.nbr.size(), Time.get_ticks_msec() - t0])
	# Nearest-tile lookup must return each tile for its own direction.
	var bad := 0
	for t in grid.count:
		if grid.nearest(grid.dirs[t]) != t:
			bad += 1
	print("nearest() self-check failures: %d" % bad)

	var env := TileEnvironment.new(grid.count)
	var vents := TileEnvironment.procedural_vents(grid, elev, cfg.terrain_seed)
	t0 = Time.get_ticks_msec()
	env.set_terrain(grid, elev, vents)
	var insol := Climate.insolation_table(cfg)
	var climate := Climate.solve(cfg, insol)
	env.set_climate(grid, cfg, climate, insol, bio)
	print("environment built in %d ms, ocean %.0f%%" % [Time.get_ticks_msec() - t0, env.ocean_fraction * 100.0])
	for name in ["temp_k", "light", "moisture", "nutrients", "uv", "vent", "habitat", "ice"]:
		_stats(name, env.get(name), env.is_ocean)
	quit()


func _stats(name: String, a: PackedFloat32Array, ocean: PackedByteArray) -> void:
	var parts := PackedStringArray()
	for kind in [1, 0]:
		var lo := INF
		var hi := -INF
		var s := 0.0
		var n := 0
		for t in a.size():
			if ocean[t] == kind:
				lo = minf(lo, a[t])
				hi = maxf(hi, a[t])
				s += a[t]
				n += 1
		if n > 0:
			parts.append("%s min %.3f mean %.3f max %.3f" % ["sea" if kind == 1 else "land", lo, s / n, hi])
	print("%-10s %s" % [name, " | ".join(parts)])
