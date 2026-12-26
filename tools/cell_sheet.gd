extends SceneTree
## Draws all 500 cell types into one PNG sheet (50 columns x 10 rows) and checks
## that every type is a different picture.
##   godot --headless -s tools/cell_sheet.gd -- [out.png] [radius] [zoom] [divide step]

const CellTypes = preload("res://scripts/life/cell_types.gd")

var _images := []
var _r := 8
var _step := 0


func _draw_one(t: int) -> void:
	_images[t] = CellTypes.image(t, _r, Color("#4aa86a"), _step)


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "cell_sheet.png"
	_r = int(args[1]) if args.size() > 1 else 8
	var zoom: int = int(args[2]) if args.size() > 2 else 2
	_step = int(args[3]) if args.size() > 3 else 0
	_images.resize(CellTypes.COUNT)
	var t0 := Time.get_ticks_msec()
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(_draw_one, CellTypes.COUNT))
	print("Drawn in %d ms" % (Time.get_ticks_msec() - t0))
	var d := 2 * _r + 3
	var w := d
	for img: Image in _images:
		w = maxi(w, img.get_width())
	var cols := 50
	var rows := CellTypes.COUNT / cols
	var sheet := Image.create(cols * w, rows * d, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.07, 0.09, 0.14))
	var seen := {}
	var dupes := 0
	for t in CellTypes.COUNT:
		var img: Image = _images[t]
		var key := img.get_data().hex_encode()
		if seen.has(key):
			dupes += 1
			print("type %d looks the same as type %d" % [t, seen[key]])
		seen[key] = t
		sheet.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i((t % cols) * w, (t / cols) * d))
	if zoom > 1:
		sheet.resize(sheet.get_width() * zoom, sheet.get_height() * zoom, Image.INTERPOLATE_NEAREST)
	sheet.save_png(out)
	print("%d types, %d identical pictures, sheet saved to %s" % [CellTypes.COUNT, dupes, out])
	quit(1 if dupes > 0 else 0)
