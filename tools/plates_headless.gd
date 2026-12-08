extends SceneTree
## Headless check of plate tectonics alone: relief, collisions and ridges
## every 100 million years on the Earth-like planet.
##   godot --headless -s tools/plates_headless.gd
const PlanetConfig = preload("res://scripts/planet_config.gd")
const PlanetGenerator = preload("res://scripts/planet_generator.gd")
const Plates = preload("res://scripts/geology/plates.gd")
func _init() -> void:
	var cfg := PlanetConfig.new()
	var bio = load("res://config/biosphere.tres")
	var p := Plates.new(cfg, bio, PlanetGenerator.generate_elevation(cfg))
	for s in 7:
		var hi := -INF
		var lo := INF
		var land_sum := 0.0
		var nl := 0
		var over2 := 0
		for e in p.elev:
			hi = maxf(hi, e); lo = minf(lo, e)
			if e >= 0.0:
				land_sum += e; nl += 1
				if e > 2.0: over2 += 1
		print("collisions %d ridges %d" % [p.last_collisions, p.last_ridges]) if s > 0 else null
		print("%3d Myr: peak %.1f km, deepest %.1f km, mean land %.2f km, land >2 km: %d vertices" % [s * 100, hi, lo, land_sum / maxi(nl, 1), over2])
		for k in 100:
			p.step(1.0e6)
	quit()
