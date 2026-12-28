extends SceneTree
## Draws a sheet of made-up evolved species (random body plans and features) with
## AnimalArt, and a second sheet of cutaways. Also reports how long drawing takes.
##   godot --headless -s tools/animal_sheet.gd -- [out_prefix] [seed]

const AnimalArt = preload("res://scripts/life/animal_art.gd")
const Genome = preload("res://scripts/life/genome.gd")
const SpeciesRegistry = preload("res://scripts/life/species_registry.gd")
const SpeciesTraits = preload("res://scripts/life/species_traits.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "animals"
	var rng := RandomNumberGenerator.new()
	rng.seed = int(args[1]) if args.size() > 1 else 1
	var reg := SpeciesRegistry.new()
	var forms := {}
	var sheet := _sheet(10 * 110, 8 * 100)
	var cut := _sheet(3 * 600, 5 * 300)
	var ms := 0
	var frames := 0
	var ncut := 0
	for k in 80:
		var id := make(reg, rng, 1 + (k / 10) % 5 if k < 50 else 3 + k % 3, 2 if k < 50 or k >= 60 else k % 2)
		var form := AnimalArt.form_of(reg, id)
		var t0 := Time.get_ticks_usec()
		var pic := AnimalArt.render(reg, id, minf(AnimalArt.scene_len(reg, id), 28.0) * 2.0 * 0.75, 0.2)
		ms += Time.get_ticks_usec() - t0
		frames += 1
		_put(sheet, pic["img"], Vector2i((k % 10) * 110 + 55, (k / 10) * 100 + 50))
		if int(forms.get(form, 0)) < 2 or (form == AnimalArt.Form.BEAST and int(forms[form]) < 5):
			if ncut < 15:
				t0 = Time.get_ticks_usec()
				var b := AnimalArt.render_big(reg, id, Vector2(580, 270))
				print("%s cutaway %s, %.0f ms, labels: %s" % [AnimalArt.Form.keys()[form], b["img"].get_size(),
						(Time.get_ticks_usec() - t0) / 1000.0, ", ".join(b["labels"].map(func(e): return e[0]))])
				_put(cut, b["img"], Vector2i((ncut % 3) * 600 + 300, (ncut / 3) * 300 + 150))
				ncut += 1
		forms[form] = int(forms.get(form, 0)) + 1
	sheet.resize(sheet.get_width() * 2, sheet.get_height() * 2, Image.INTERPOLATE_NEAREST)
	sheet.save_png(out + "_sprites.png")
	cut.save_png(out + "_cutaways.png")
	print("%d sprites, %.1f ms each; forms %s" % [frames, ms / 1000.0 / frames, forms])
	quit()


## Adds a made-up species with the given body-scale tier and trophic mode.
## Bodies that eat are prey unless given another Genome.Role.
static func make(reg, rng: RandomNumberGenerator, scale: int, trophic: int, habitat := -1.0,
		role := Genome.Role.PREY) -> int:
	var g := PackedFloat32Array()
	g.resize(Genome.SIZE)
	for i in Genome.SIZE:
		g[i] = rng.randf()
		if i >= Genome.SPIKES and rng.randf() < 0.75:
			g[i] = 0.0
	g[Genome.BODY_SIZE] = [0.1, 0.35, 0.58, 0.72, 0.85, 0.96][scale]
	g[Genome.CHEMO] = 1.0 if trophic == 0 else 0.0
	g[Genome.PHOTO] = 1.0 if trophic == 1 else 0.0
	g[Genome.HETERO] = 1.0 if trophic == 2 else 0.0
	g[Genome.STICKY] = 1.0 if scale > 0 else 0.0
	g[Genome.ROLE] = 0.0
	if scale > 0 and trophic > 0:
		Genome.set_role(g, 0, Genome.Role.PLANT if trophic == 1 else role)
	if habitat >= 0.0:
		g[Genome.HABITAT_OPT] = habitat
	if scale >= 4 and trophic == 2:
		g[Genome.SYMMETRY] = 0.9
	var id: int = reg.add(-1, 0.0, g, 0, rng)
	SpeciesTraits.derive(reg, id)
	return id


func _sheet(w: int, h: int) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1d4f7c"))
	return img


func _put(sheet: Image, img: Image, c: Vector2i) -> void:
	sheet.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), c - img.get_size() / 2)
