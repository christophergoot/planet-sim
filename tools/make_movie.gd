extends SceneTree
## Films the planet's whole history as a documentary: globe, world map, creatures and
## family tree, with captions. Saves film frames [from, to) as 00000.jpg and so on:
##   xvfb-run -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1920x1080 --audio-driver Dummy \
##       -s tools/make_movie.gd -- --story story.json --from 0 --to 900 --out frames
##   ffmpeg -framerate 30 -i frames/%05d.jpg -pix_fmt yuv420p film.mp4
## Frames before --from are simulated without drawing, so parts can be rendered side by side:
## the planet's history depends only on the number of simulated frames, never on the machine.
## Options: --shots 10,500,900 --out dir   saves single frames as PNGs instead
##          --scout 1 --headless          simulates only, and prints the history and candidates to film
##
## story.json: {"planet": {setting: value}, "seed": N, "years_per_frame": 1e6, "end": 6e9,
##   "views":    [{"at": Myr, "view": "globe"|"map", "overlay": 0-4, "mix": 0-1, "zoom": x}],
##   "holds":    [{"at": Myr, "s": seconds, "type": "title"|"creature"|"cell"|"tree"|"end", ...}],
##   "captions": [{"at": Myr, "s": seconds, "title": "", "text": ""}]}
## Time stands still for the planet during a hold.
## Optional: "paces": [{"at": Myr, "years_per_frame": x}] changes the speed from there on;
##   "dry": {"at": Myr, "over": Myr} drains the sea and clears the steam, in the picture only;
##   "axis_end": years, where the timeline ends if that is later than "end".
## A last hold of type "finale" (118 s, with its own "captions" in seconds) plays the star's death
## from star_death.gd. It follows a script: the simulation stops when the star's hydrogen runs out.
## docs/films/ holds the story of a finished film.

var _director


func _init() -> void:
	var args := {}
	var a := OS.get_cmdline_user_args()
	for i in range(0, a.size() - 1):
		if a[i].begins_with("--"):
			args[a[i].substr(2)] = a[i + 1]
	seed(1)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	_director = load("res://tools/movie_director.gd").new()
	_director.main = main
	_director.args = args
	root.add_child(_director)
