extends Node
## Keeps the 3D view affordable in the browser. Panels and text always keep the full resolution.
##
## High-density screens have several times more pixels than a laptop's graphics can fill with
## clouds and shadows, so the 3D view is drawn with at most MAX_3D_PIXELS and scaled up. If
## frames still take too long, and not because of the scripts, the quality steps down.

const MAX_3D_PIXELS := 1.6e6
const LEVELS := [1.0, 0.75, 0.55]   ## 3D resolution per quality level; the last has no shadows
const SLOW_FRAME_S := 0.036         ## Step down below about 28 frames a second
const CHECK_S := 3.0
const MIN_FRAMES := 10              ## ... and don't judge by fewer frames than this

var _sunlight: DirectionalLight3D
var _off: PackedStringArray
var _level := 0
var _time := 0.0
var _script_time := 0.0
var _frames := -30                  ## Skip the first frames, which are slow because shaders are being compiled


## off: parts left out for a graphics test (web_test.gd).
func _init(sunlight: DirectionalLight3D, off := PackedStringArray()) -> void:
	name = "WebQuality"
	_sunlight = sunlight
	_off = off


func _ready() -> void:
	get_window().size_changed.connect(_apply)
	if "aa" in _off:
		get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	_apply()


func _process(delta: float) -> void:
	if _level >= LEVELS.size() - 1:
		set_process(false)
		return
	if get_viewport().disable_3d:   # A 2D view is open: says nothing about the globe
		_restart()
		return
	_frames += 1
	if _frames <= 0:
		return
	_time += delta
	_script_time += Performance.get_monitor(Performance.TIME_PROCESS)
	if _time < CHECK_S or _frames < MIN_FRAMES:
		return
	if _time / _frames > SLOW_FRAME_S and _script_time < 0.5 * _time:
		_level += 1
		_apply()
	_restart()


func _restart() -> void:
	_frames = 0
	_time = 0.0
	_script_time = 0.0


func _apply() -> void:
	var size := Vector2(get_window().size)
	var fit := minf(sqrt(MAX_3D_PIXELS / maxf(size.x * size.y, 1.0)), 1.0)
	get_viewport().scaling_3d_scale = 1.0 if "scale" in _off else maxf(fit * LEVELS[_level], 0.25)
	_sunlight.shadow_enabled = _level < LEVELS.size() - 1 and not "shadows" in _off
