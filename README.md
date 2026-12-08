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
**https://planet.christophergoot.com/**. See **[DEPLOY.md](DEPLOY.md)**
for the one-time setup, how the pipeline works, local web testing and
troubleshooting.

The project uses Godot's **Compatibility** renderer, which is required for web
export.

## Controls

The sim has two phases.

### 1. Setup

Each setup starts with a **random planet** that stays familiar: every physical
setting is drawn within ±50% of Earth's value (diameter, day length, water,
terrain height, land grouping), with a new terrain seed and 0–3 moons, each
within ±50% of the Moon's size, distance and tilt. **Randomize** rolls a new
one and **Earth-like** loads Earth. The display exaggerations keep their
defaults.

The left panel edits the planet live, and a preview animates it at 4 h/s.
Terrain rebuilds about 0.2 s after you stop dragging a slider.

| Setting | Range | Notes |
|---|---|---|
| Diameter | 2,000 – 50,000 km | Mass, gravity, orbits and tides all follow from it |
| Rotation | 0.00005 – 0.05 rpm | Earth ≈ 0.0007 rpm (one turn per ~24 h). Day length is shown next to the value |
| Surface water | 0 – 100 % | Sea level is placed so exactly this share of the surface is ocean |
| Terrain height | 1 – 60 km | Deepest trench to highest peak (Earth ≈ 20 km) |
| Land grouping | 0 – 100 | 0 = one supercontinent, 100 = archipelago |
| New world | — | New random terrain seed |
| Moons | 0 – 4 | Each with diameter, orbit distance (in planet radii) and orbit tilt |
| Terrain / tide exaggeration | — | Display-only multipliers (see below) |

**Lock in planet and start time** freezes every setting (display ones too) and
starts the clock at year 0.

### 2. Running

The planet can no longer be edited; it evolves on its own (see *Tidal
evolution*).

- **Timeline:** a clock and speed presets from **1:1 (real time)** through
  1 min/s, 1 h/s, 1 day/s, 1 yr/s and 1 kyr/s up to **1 million years per
  second**, plus a log slider for anything in between, and pause.
  Keyboard: **Space** pauses, **[** / **]** (or **−** / **+**) step to the next
  slower or faster preset.
- **Events** logs what happened and when: moons torn apart, tidal lock.
- **Physics (live)** shows the current day length and moon orbits next to
  their starting values, and how fast they are changing.
- **New planet…** (with a confirmation) discards the running planet and goes
  back to setup with a new random planet.

When the spin or an orbit would turn more than ~2 times per second on screen,
it's drawn slowed down so it doesn't alias into flicker, and a note says so.
The physics always runs at full speed.

### View

The camera **rotates with the planet** (a geosynchronous view), so the surface
stays still while the sun, moons and tidal bulges move across it. Untick
**Rotate with planet** to watch it spin from a fixed point instead.

**Click and drag** rotates the view freely, **mouse wheel** zooms and
**Reset view** puts the poles back at top and bottom.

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

### Tidal evolution

Once time runs, tides slowly trade angular momentum between the planet's spin
and the moon orbits (`scripts/tidal_evolution.gd`). It uses the constant-Q
model:

`da/dt = ±3 (k₂/Q) (m/M) R⁵ √(G(M+m)) a^(−11/2)`

with k₂ = 0.3 and Q = 12 (present-day Earth). Each orbit is advanced exactly
(a^(13/2) changes linearly in time), and the spin follows from conservation of
angular momentum, so huge time steps at 1 Myr/s are still accurate.

- Moons **outside** the synchronous orbit drift outward and the day gets longer.
  Earth's Moon recedes 3.7 cm/yr and the day grows ~2 ms per century, close
  to the measured 3.8 cm/yr and ~2.3 ms.
- Moons **inside** it spiral in, spin the planet up and are **torn apart** at
  the Roche limit.
- When the spin slows to match a moon's orbit, the two become **tidally
  locked** (day = month). Left alone, the Earth–Moon system locks after about
  15 billion years with a 47-day day.

The Sun's tides and moon–moon interactions are not modelled yet.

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
scripts/main.gd             # Scene setup, setup/running phases, timeline, camera, readouts
scripts/planet_config.gd    # Settings + all physics formulas
scripts/planet_generator.gd # Icosphere, noise terrain, flat-shaded low-poly meshes
scripts/ocean.gd            # Tidal ocean shell, re-deformed 30×/s
scripts/moon_body.gd        # Kepler orbit, tidally locked moon
scripts/tidal_evolution.gd  # Long-term spin and orbit evolution, events
scripts/time_format.gd      # Clock, speed and duration formatting
scripts/control_panel.gd    # Setup sliders and running-mode timeline UI
export_presets.cfg          # "Web" export preset used by CI
.github/workflows/deploy-web.yml  # Web export + GitHub Pages deploy
```

## Roadmap ideas

- Sun tides, seasons (axial tilt), day/night temperature
- Climate: latitude and rainfall biomes, ice caps
- Intertidal zones as habitat, which would link tides to the start of life
- Life and evolution simulation (may move hot loops to C# or GDExtension)
