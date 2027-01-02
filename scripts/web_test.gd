extends CanvasLayer
## Finds out which part of the 3D view upsets a browser's graphics driver.
##
## Opening the page with ?off=shadows,clouds in its address leaves those parts out from
## the first frame on (a driver that has gone wrong may stay wrong until the page reloads).
## Without ?off= nothing changes. See "Finding a graphics fault" in DEPLOY.md.

const PARTS := ["aa", "scale", "shadows", "clouds", "air", "sea", "land", "sky"]


## The parts the page's address turns off; "all" stands for every one.
static func parts_off() -> PackedStringArray:
	var off := PackedStringArray()
	if not OS.has_feature("web"):
		return off
	var asked := str(JavaScriptBridge.eval(
			"new URLSearchParams(location.search).get('off') || ''", true)).to_lower().split(",", false)
	for part: String in PARTS:
		if part in asked or "all" in asked:
			off.append(part)
	return off


## nodes: part -> Array of the VisualInstance3D that draw it.
func _init(off: PackedStringArray, nodes: Dictionary) -> void:
	name = "WebTest"
	layer = 20
	for part in off:
		for node: VisualInstance3D in nodes.get(part, []):
			node.layers = 0   # Unlike `visible`, nothing else sets this
	var label := Label.new()
	label.text = "Graphics test, off: " + ", ".join(off)
	label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(label)
