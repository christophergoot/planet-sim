# Planet Sim

A Godot 4 planet simulator. The long-term goal is life and evolution; this MVP
covers the physical world: a configurable rocky, ocean-covered planet with
moons, real-physics orbits and tides.

![icon](icon.svg)

## Running

1. Install **Godot 4.3+** (standard build; no .NET needed).
2. Open Godot → **Import** → choose this folder's `project.godot`.
3. Press **F5** (Run Project).

Everything is built in code from `scenes/main.tscn` → `scripts/main.gd`.

### In the browser

Every push to `main` is exported to WebAssembly and published to GitHub Pages at
`https://<your-github-username>.github.io/planet-sim/`. See **[DEPLOY.md](DEPLOY.md)**
for the one-time setup, how the pipeline works, local web testing and
troubleshooting.

The project uses Godot's **Compatibility** renderer, which is required for web
export.

## Controls

The left panel edits the planet live. Terrain rebuilds about 0.2 s after you
stop dragging a slider.

| Setting | Range | Notes |
|---|---|---|
| Diameter | 2,000 – 50,000 km | Mass, gravity, orbits and tides all follow from it |
| Rotation | 0.00005 – 0.05 rpm | Earth ≈ 0.0007 rpm (one turn per ~24 h). Day length is shown next to the value |
| Surface water | 0 – 100 % | Sea level is placed so exactly this share of the surface is ocean |
| Terrain height | 1 – 60 km | Deepest trench to highest peak (Earth ≈ 20 km) |
| Land grouping | 0 – 100 | 0 = one supercontinent, 100 = archipelago |
| New world | — | New random terrain seed |
| Moons | 0 – 4 | Each with diameter, orbit distance (in planet radii) and orbit tilt |
| Time speed | 3 min – 10 days per second | Simulated time per real second |
| Terrain / tide exaggeration | — | Display-only multipliers (see below) |

**Mouse wheel** zooms. The camera stays just above the equator while the
planet turns beneath it.

## Physics

Physics uses real SI units (`scripts/planet_config.gd`):

- **Mass** from a rocky density of 5,514 kg/m³ (Earth's); moons use 3,344 kg/m³.
- **Surface gravity** `g = GM/R²`, **escape velocity** `√(2GM/R)`.
- **Moon orbits** follow Kepler's third law: `T = 2π √(a³ / G(M+m))`.
- **Tides** use the equilibrium tide of each moon:
  `h(θ) = (m/M)·(R⁴/d³)·(3cos²θ − 1)/2`, which gives high water under the moon
  and on the far side. The ocean shell does not rotate, so continents pass
  through the bulges and coastlines flood and drain.
- **Readouts** include the shortest possible day before the planet flies apart,
  the synchronous-orbit radius (moons inside it spiral in, outside drift out)
  and the Roche limit.

With the default Earth-like settings this gives g ≈ 9.8 m/s², a 27.3-day month
and a ±0.36 m lunar tide, matching the real values.

### Display compression

True scale would make everything invisible, so the display bends a few things.
The physics numbers are not affected.

- 1 display unit = 1,000 km; planet and moon **sizes are to scale**.
- **Orbit distances are compressed** (`1 + (d−1)^0.65` radii), so the Moon at
  60 R is drawn at about 15 R.
- **Terrain height** is exaggerated ×25 by default; **tides** get an additional
  ×10,000 so they're visible.

## Project layout

```
project.godot
scenes/main.tscn            # Root node, runs main.gd
scripts/main.gd             # Scene setup, simulation loop, camera, readouts
scripts/planet_config.gd    # Settings + all physics formulas
scripts/planet_generator.gd # Icosphere, noise terrain, flat-shaded low-poly meshes
scripts/ocean.gd            # Tidal ocean shell, re-deformed 30×/s
scripts/moon_body.gd        # Kepler orbit, tidally locked moon
scripts/control_panel.gd    # Slider UI
export_presets.cfg          # "Web" export preset used by CI
.github/workflows/deploy-web.yml  # Web export + GitHub Pages deploy
```

## Roadmap ideas

- Sun tides, seasons (axial tilt), day/night temperature
- Climate: latitude and rainfall biomes, ice caps
- Intertidal zones as habitat, which would link tides to the start of life
- Life and evolution simulation (may move hot loops to C# or GDExtension)
