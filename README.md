# Planet Sim

A Godot 4 planet simulator: a configurable rocky, ocean-covered planet with
moons, real-physics orbits and tides, a star, an atmosphere, a climate with
seasons, ice caps and greenhouse warming, drifting tectonic plates, and life
that starts at sea vents or in tide pools and evolves over geological time.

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
setting is drawn within ±50% of Earth's value (diameter, day length, axial
tilt, water, terrain height, land grouping, air pressure and gases), with a new
terrain seed and 0–3 moons, each within ±50% of the Moon's size, distance and
tilt, around a star within ±50% of the Sun's mass, age and orbit eccentricity.
The orbit distance is the exception: it is set to give sunlight within about
±15% of Earth's for that star, because the climate is sensitive (a ±50% range
would mostly give frozen or boiling planets). **Randomize** rolls a new one and
**Earth-like** loads Earth. The display exaggerations keep their defaults.

The left panel edits the planet live, and a preview animates it at 4 h/s.
Terrain rebuilds about 0.2 s after you stop dragging a slider.

| Setting | Range | Notes |
|---|---|---|
| Diameter | 2,000 – 50,000 km | Mass, gravity, orbits and tides all follow from it |
| Rotation | 0.00005 – 0.05 rpm | Earth ≈ 0.0007 rpm (one turn per ~24 h). Day length is shown next to the value |
| Axial tilt | 0 – 90° | Seasons (Earth 23.4°). Above ~54° the poles get more sun over a year than the equator |
| Surface water | 0 – 100 % | Sea level is placed so exactly this share of the surface is ocean |
| Terrain height | 1 – 60 km | Deepest trench to highest peak (Earth ≈ 20 km) |
| Land grouping | 0 – 100 | 0 = one supercontinent, 100 = archipelago |
| New world | — | New random terrain seed |
| Surface pressure | 0.001 – 100 atm | Earth 1, Mars 0.006, Venus 92 |
| CO2 / CH4 | 10 ppm – 100% / 0.1 ppm – 10% | Nitrogen fills the rest; water vapour comes from the oceans. There is no O2 slider: the air starts with 0% oxygen and only life makes it |
| Moons | 0 – 4 | Each with diameter, orbit distance (in planet radii) and orbit tilt |
| Star mass | 0.1 – 3 × Sun | Sets the star's brightness, size, colour and lifespan |
| Star age | 0 – 100 % of its lifespan | Stars brighten with age (the Sun is at 46%) |
| Orbit distance | 0.02 – 20 AU | **Move to Earth-like sunlight** puts the planet where it gets Earth's sunlight |
| Orbit eccentricity | 0 – 0.6 | How oval the orbit is (Earth 0.017) |
| Terrain / tide exaggeration | — | Display-only multipliers (see below) |

**Lock in planet and start time** freezes every setting (display ones too) and
starts the clock at year 0.

### 2. Running

The planet can no longer be edited; it evolves on its own (see *Tidal
evolution*).

- **Timeline:** a clock and speed presets from **1:1 (real time)** through
  1 min/s, 1 h/s, 1 day/s, 1 yr/s and 1 kyr/s up to **20 million years per
  second**, plus a log slider for anything in between, and pause.
  **F** (once the planet is running) cycles the globe, a 2D side view (a slice
  through the planet at one latitude, moved with Up/Down, showing
  sea floor, land, sea level and the life on each cell) and a flat 2D world map. In both 2D views the mouse wheel zooms and dragging pans, down to single cells (the map draws every cell as its own polygon, outlined once zoomed in). Double-click a map cell (or press **Enter** over it) to step inside: a side-on pixel-art scene of that cell, with sea floor or land, hydrothermal vents with glowing lava veins and bubbles in the sea, and its creatures moving about (more biomass, more of them). Single-celled species look like real microbes under a microscope: see-through bacteria (round, rod, bent or wavy, with loose DNA), and once complex cells evolve, protists and algae with a nucleus, mitochondria, vacuoles or chloroplasts, that swim nose first and pinch in two to divide. Cells that live by eating are seen feeding: prey cells crawl over the vent mat and digest it, leaving bare trails that grow back (where there is no mat they swallow loose microbes), and predator cells (big, soft blobs) chase prey cells, fold their skin round them and digest them until nothing is left; as lineages evolve bodies they turn into pixel-art colonies, worms, jellies, swimmers, walkers, tube worms and plants, wearing the features they have evolved. **Click a creature** for a big cutaway with its insides labelled (click again or **Esc** to close). Once life exists, active vents grow a **mat** of chemosynthetic microbes (the vent's plants; it spreads over a few thousand years and withers as the vent fades). The scene shows it as a crust of small orange cells on the chimneys' rock, crowded round the top and thinning to bare rock at the foot (it creeps further down as it grows); the map tints mat-covered sea floor orange. Sea cells with tide pools show their shore: a pool in the rock that dries and refills, where loose molecules join into a thread and the thread copies itself (until oxygen puts an end to it). **Esc** steps back out (cell, then map, then globe).
  Keyboard: **Space** pauses, **[** / **]** (or **−** / **+**) step to the next
  slower or faster preset. The living-planet simulation (plate tectonics,
  climate and, once it exists, evolution) sets the top speed: at 20 Myr/s
  evolution takes fewer, longer steps when the machine needs it, so life stays within a second or
  two of the clock; the clock itself is never held back.
- **Skip to creatures with limbs »** (under the speed buttons) runs evolution as fast
  as the machine can until an animal with a body and limbs lives, then pauses and
  opens the 2D scene of the cell it lives in, with it ringed. Such animals are rare and can
  take billions of years, so after 45 seconds evolution gets a **helping hand**: a living
  lineage grows a body and limbs in one leap (the event log says when that happened).
  **Stop skipping**, pausing or picking a speed ends the skip early.
- **« Hide panel** at the top of the left panel tucks it away to give the planet more
  room; the **»** button in the corner brings it back.
- **Events** logs what happened and when: moons torn apart, tidal lock.
- **Physics (live)** shows the current day length, moon orbits, star brightness
  and average temperature next to their starting values, and how fast they are
  changing.
- The **star ages** as time runs: it slowly brightens, so a planet can warm
  from ice caps to a runaway greenhouse over billions of years. Climate changes
  (snowball, ice caps, ice-free, runaway) and the end of the star's main-sequence
  life are logged as events.
- **New planet…** (with a confirmation) discards the running planet and goes
  back to setup with a new random planet.

When the spin or an orbit would turn more than ~2 times per second on screen,
it's drawn slowed down so it doesn't alias into flicker, and a note says so.
The physics always runs at full speed.

### View

The camera **rotates with the planet** (a geosynchronous view), so the surface
stays still while the sun, moons and tidal bulges move across it. Over a year
the star also moves north and south with the seasons, and snow and sea ice
spread and retreat. Untick
**Rotate with planet** to watch it spin from a fixed point instead.

**Click and drag** rotates the view freely, **mouse wheel** zooms and
**Reset view** puts the poles back at top and bottom.

## Life and evolution

Once a planet is locked in, life can begin (`scripts/life/`). Every tuning
parameter is in **`config/biosphere.tres`** (open it in the Godot inspector);
**[docs/LIFE_TUNING.md](docs/LIFE_TUNING.md)** explains which ones to change
and why.

**What happens.** After `origin_delay_years` (100 million years by default),
chemosynthetic microbes appear, either at a hydrothermal vent or in a **tide
pool**. In a pool, molecules crowd together as the water dries up and join into a
thread that copies itself. The planet decides which is likelier: big tides (large or
close moons) and warm, shallow shores favour pools; active ridges favour vents.
Earth is close to even, and a planet without moons almost always starts at a vent.
Pool life feeds on energy-rich molecules in the pools, which run out once the air has
oxygen. It starts on a stretch of coast, which can be lost as the crust moves, so it
dies out early more often than vent life (life can then start again). Microbes then
spread across the sea floor, mutate, adapt to local temperatures and split
into species. Photosynthesis is a "leap": it only pays off once the
photosynthesis gene passes a threshold, so it takes a long time (often a few
hundred million years) to appear, and then life spreads into the sunlit
ocean. The event log notes the milestones: the origin of life, the first new
species, species counts, photosynthesis, aerobic life, life on land and mass
extinctions.

**The Life panel** (right):

- **Map overlay**: *Biomass* (light to dark orange, log scale), *Dominant
  species* (each tile in the colour of its most abundant species; related
  species have similar colours; hover the planet to see the species' name),
  *Plates*, *Climate zones* (Earth-style Köppen map of rainforest, savanna,
  deserts, steppe, Mediterranean, temperate, continental, taiga, tundra and ice
  cap, from each tile's temperature, seasons and rainfall, with a colour key),
  or *Off*. The climate zones are not just a picture: the yearly temperature
  swing behind them (continental interiors, polar winters) widens the range
  of temperatures a population must tolerate, so life does best in mild,
  maritime climates and needs broad tolerance in extreme ones (tuning:
  `season_stress`). Dry-season climates (Mediterranean, savanna, dry-winter)
  also cost life part of its moisture (`dry_season_stress`).
- **Graphs** of living species and total biomass over time (hover for values).
- **Most abundant species**, with a plain description of each genome.
- **Family tree…**: the living species, drawn as a tree: time runs upward, and each
  species branches off its closest living ancestor when it appeared (one whose
  ancestors are all dead stands alone). Bigger clades have thicker limbs, names
  run along the branches. The *Dead creatures* button swaps the tree for a page
  of every species that is gone, latest first; *Back to tree* or Esc returns. Mouse wheel zooms,
  drag pans, hover for a description of the species and what is new compared
  with its parent.
- **Creature index…** (also at the top of the left panel, so it opens during setup
  too): a gallery of every creature you have ever seen, on any planet, newest first.
  A species is added when you meet it inside a map cell, or open its card or 3D
  picture. Click one for its picture and description, or look around it in 3D: its body, with
  every feature it has evolved, standing on a dark plain or sea floor at night. The
  index is saved between games (`user://creature_index.dat`; in the browser, in the
  site's data), so creatures stay in it after their planet is gone.
- **Species personality**: every species has a trait sheet (size, form, body
  covering (scales, feathers or fur), colour, movement, feeding, senses, habitat, and
  38 body features such as spikes, wings, fangs, a long neck, a shell, horns, a tail, claws, gills, a trunk or a water-storing hump) that it inherits from its parent. A
  daughter keeps most of her mother's traits and changes one or two, and the
  change is explained by the planet's state where and when she appeared (ice,
  UV, oxygen, a mass extinction, a vent). The sheet also gives structured
  image fields (`SpeciesTraits.visual_fields`) and a ready-made prompt for
  richer AI-written prose (`SpeciesTraits.ai_prompt`), for later use. All of it
  is procedural and works offline.
- **Species card and naming**: click a species in the tree or in the
  most-abundant list to open its card (appearance, way of life, habitat,
  origin, link to its parent) and rename it. The name is used everywhere: the tree, the list and the
  planet's hover label ("Default name" goes back to "Species N").

**Time.** Evolution runs in ticks (100,000 years when headless; in the app 1,000 years to
2 Myr depending on the clock speed), separate from the frame rate, within `frame_budget_ms` per frame (a tick can
pause mid-way and resume next frame). When it can't keep up with the chosen
speed, ticks get longer (up to 20 Myr) and evolution takes more of each frame (up to
`catch_up_budget_ms`), so life settles a second or two behind the clock and no years are skipped.
Past 2 Myr a tick is coarser: mutations are fewer but bigger, and migrants travel several tiles at
once. A slower speed gives finer evolution. Runs are reproducible: the same
planet, config and `rng_seed` give the same history.

### How it works

- **Tiles**: the 2,562 vertices of a subdivided icosahedron (~200,000 km²
  each on Earth). Each tile reads its temperature (from the climate band,
  minus 6.5 °C/km on land), sunlight, a moisture estimate (coasts and rain
  belts), nutrients (rich shelves, poor open ocean), UV (star temperature,
  ozone from O2), habitat (open ocean → coast → highlands), salinity and vent
  energy (`scripts/life/tile_environment.gd`).
- **Genome** (`scripts/life/genome.gd`): 20 floats in 0..1. Environment:
  optimal temperature and tolerance, moisture and tolerance, salinity,
  habitat and tolerance, UV tolerance. Metabolism: chemosynthesis,
  photosynthesis and heterotrophy weights (their shares split the energy
  budget) and aerobic. Ecology: body size, reproduction rate, dispersal, diet.
  Body plan (stored for later): symmetry, segments, limbs, pigment hue.
- **Populations** live in flat arrays: each tile has 6 slots, each holding a
  species id, a biomass and the population's own genome
  (`scripts/life/biosphere.gd`). Per tick:
  1. **Fitness and capacity**: Gaussian match of temperature, moisture,
     salinity and habitat, a UV penalty, times energy (vent energy for
     chemosynthesis, sunlight × nutrients for photosynthesis, an aerobic
     bonus when there's oxygen), times trait costs.
  2. **Growth and competition**: Lotka–Volterra with niche overlap from
     resource use (energy source and habitat zone), as a stable
     Beverton–Holt step. Bigger bodies compete harder but grow slower.
  3. **Dispersal** to a random neighbour; migrants into unsuitable habitat or
     salinity die (land–sea barriers). Arriving migrants blend their genes
     into the local population of their species (gene flow).
  4. **Mutation**: large populations spin off variants with 1–3 changed genes,
     which compete with the parent (selection). From 1 billion years after the
     first microbe, each new variant of a single-celled population has a 1% chance
     (10% for prey, 50% for predators) that its cells stay stuck together when they divide. Its descendants always
     do, and only they can grow many-celled bodies.
     Cells become **prey** or **predator** before that, when they start to live by eating:
     prey (90%) graze on mats, plants and other microbes, predators (10%) hunt other eaters.
     The first eater and the first animal are always prey. Their descendants keep that role
     for good, also once they form bodies. Cells that do not eat form **plants**.
     Predators are a bit smarter than prey: they catch more, and head for where prey is.
     One predator in ten that forms a body is a **lone hunter**, which lives alone: twice as big, twice as
     strong and hunted by nothing, but it needs twice the food, so there are few of them.
  5. **Speciation**: every 10 ticks, populations that have drifted past
     `speciation_distance` from their species' mean genome become a new
     species. Isolation (plates, barriers, distance, climate) lets that happen.
  6. **Extinction**: populations below `extinction_biomass` die; a species
     with none left is extinct. At `max_species` near-identical species merge.
- **Trade-offs** keep any one species from winning everywhere: wide
  tolerances lower peak fitness, fast reproduction and dispersal cost
  capacity, UV tolerance costs energy, and photosynthesis competes with
  chemosynthesis for the same energy budget.

**Eating.** Species can also live off the other life on their tile (the
heterotrophy gene): grazers off whatever makes its own food, hunters (the diet
gene) off the eaters. An eater can never outweigh its food, it does better with
oxygen, size, a front end and limbs, and what it eats becomes scarcer unless it
has grown a shell or spikes. Eaters with many-celled bodies are the sim's
animals; the event log notes the first ones.

Life changes the air (O2, CO2, CH4: see *Chemistry* below). Not modelled yet
(planned): individual creatures, and biome colours from pigments.

### Plate tectonics

With `plates_enabled` (on by default), the continents drift
(`scripts/geology/plates.gd`). The crust is a set of particles on 8 rigid
plates turning about their own poles at 2–8 cm per year. Where plates
converge, ocean crust subducts under continents (volcanic arcs) and
continents collide (mountain belts); where they separate, new ocean crust
forms at mid-ocean ridges with hydrothermal vents, which is where life finds
chemical energy. Old sea floor sinks, mountains erode, and sea level is kept at
the planet's water share. The terrain mesh is redrawn every couple of
seconds. The climate still only knows latitude bands, so moving continents
change life's habitats but not the temperature.

### Natural disasters

Natural disasters (`scripts/geology/hazards.gd` and `climate_hazards.gd`, on by
default with the plates) happen on the planet clock at Earth's rates, scaled to
the planet's size and to how prone it is to each: how much volcanic and plate
activity it has, and, for the weather ones, the climate (warm seas, dry or wet
land, cold winters, plants to burn) the life simulation has worked out. The **Disasters** section of
the running panel also lets you cause one: pick a size, press the button, then
click the planet. A slider sets how often natural ones happen (off to extreme).
Everything that happens is logged in **Events**, and each kind is drawn on the
globe in its own way (`scripts/hazard_flash.gd`): a lava fountain and ash plume
for a volcano, a flash, shock rings and a dust cloud for an impact, rings of
shaking for a quake, flames under a smoke column for a fire, a spiral hurricane
with an eye that travels along its track, rain and ripples for a flood, cracked
ground and dust for a drought, wind-blown snow for a blizzard, and tumbling
debris for a landslide.

Disasters play out slowly: about 2.5 to 7 minutes each, and a quarter of an hour
or so for a tsunami to cross an ocean (`SLOWDOWN` in `hazard_flash.gd` sets the
pace for all of them). Natural ones take turns: at the default rate at most two
play at once and a new one starts at most once a minute, more often if you move
the slider up. The ones you see, and the ones you cause, are **major disasters**
and do real damage:

- They kill from a third (a blizzard) to nearly all (an eruption, an impact) of
  the life at their centre, and reach at least about 570 km on an Earth-sized
  planet: enough to wipe out species that live nowhere else.
- They reshape the land: volcanoes build a mountain (0.4 to 2.6 km), impacts dig
  a deep crater, landslides bite into slopes and quakes throw up a fault.
- They mark the ground (`scripts/hazard_scars.gd`): soot, ash and glowing lava,
  craters, mud, cracked earth, snow, flattened forest. The mark spreads as the
  disaster plays out and heals over 4 to 23 minutes of viewing.
- The log says how much of all life died and how many species were wiped out.

The life and terrain damage lands when the disaster starts (a tsunami's as it
reaches each coast); the picture then catches up. Every other natural event still
happens in the background with the milder effects below, unseen; only the
greatest (VEI 8 and up, asteroids of 5 km and up) are logged.

- **Volcanoes.** Eruptions of VEI 4 to 8, and rare flood basalts, strike at
  random along ridges and arcs, plus over five fixed mantle hot spots that the
  drifting plates carry across (island chains). An eruption piles up a cone
  (its volume spread over the map cell), kills life under its ash, warms the
  vent, and throws sulphate haze into the sky that cools the climate for a few
  years (a deep sea smothers most of it). Flood basalts also release CO2. An
  eruption in shallow water can start a tsunami.
- **Asteroids.** Sizes follow N(>D) ≈ 2×10⁻⁶ D⁻² per year (D in km): a 1 km
  body about every 500,000 years, 10 km every 50 million. Thick air burns the
  small ones. The crater comes from the Collins et al. (2005) impact scaling
  (energy, speed, angle, gravity, simple vs complex craters). The excavated
  volume is removed from the terrain with an ejecta blanket around it, a
  hydrothermal vent is lit, sediment slowly fills the crater, blast and heat
  kill life nearby (and for the largest impacts on land everywhere), and dust
  dims the sun. Ocean impacts push a cavity of water out and start a tsunami.
- **Tsunamis.** Strain builds where plates close on each other and is
  released as earthquakes with the Gutenberg-Richter size spread; great
  (Mw 7.5 or more) quakes under the sea lift the sea floor. The wave is
  simulated on the terrain grid (`scripts/geology/tsunami.gd`) as shallow-water
  waves, with speed √(g·depth), so they cross an ocean in about a day, slow
  down and grow on shelves, and reflect off coasts. You see it as a pale ring
  of crests and dark troughs on the sea. It plays in its own time (a crossing
  takes about 14 minutes however the clock is set). As it goes, coasts the wave has
  reached are flooded (run-up about five times the wave at the coast), which kills
  life there. Natural tsunamis are only started when the clock is slower than
  10 days per second; at faster speeds you can still cause one by hand.
- **Wildfires.** Wildfires (20,000 km²), megafires (150,000 km²) and rare
  conflagrations (400,000 km²) start on land that has plants to burn (the
  simulated plant biomass), is dry enough but not desert, and has a warm
  season. No plants, no fires; no fires below 13% oxygen, and more of them in
  richer air. They kill life in the burned area, the biggest throw smoke into
  the stratosphere (a short cooling), and a drought in force makes them likelier
  nearby.
- **Hurricanes.** Form over sea that is warm enough in its warm season and far
  enough from the equator for the spin to organise them (slowly turning planets
  get fewer). The storm is followed on a track: the trade winds carry it west,
  then it curves poleward and back east; it weakens over cool water and fast
  over land, and flattens life along the coast it hits, more for a higher
  category. (The climate model starts the tropics cooler than Earth's, so the
  warm-sea threshold is set lower than Earth's 26.5 °C to match; the storm belt
  widens as the planet warms.)
- **Floods.** River floods, great floods and rare megafloods over wet
  lowlands, most often where the rains are seasonal (monsoon regions).
- **Droughts.** Droughts (about 2 years) and megadroughts (decades) over
  semi-arid land: they wither life and, while in force, draw wildfires.
- **Blizzards.** Blizzards, great blizzards and rare polar outbreaks over land
  and sea ice that has a cold winter; the biggest freeze a whole region.
- **Landslides.** Slopes fail where the plates have built relief and shake it:
  from small slides to rock avalanches, volcano flank collapses and submarine
  megaslides like Storegga. Great quakes and big eruptions set them off. The
  rock moves downhill, kills life in its run-out and, if it falls into the sea,
  starts a tsunami.

Limits: map cells are ~220 km across on an Earth-sized planet, so craters
smaller than a cell lower the cell's average height rather than showing as
bowls, waves shorter than a few cells are not resolved (impact waves get extra
damping instead), hurricanes, floods, droughts, blizzards and fires are not
drawn as weather: they show as a flash and a log line, and act on life as a
share killed over their area, and at high clock speeds a step spans thousands of eruptions
and impacts, which are then sampled as weighted groups (terrain and haze
statistics stay right; only the large single events are logged). Haze is
averaged over each evolution tick for life, so a one-year volcanic winter only
shows on the displayed climate at slow clock speeds.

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
angular momentum, so huge time steps at 20 Myr/s are still accurate.

- Moons **outside** the synchronous orbit drift outward and the day gets longer.
  Earth's Moon recedes 3.7 cm/yr and the day grows ~2 ms per century, close
  to the measured 3.8 cm/yr and ~2.3 ms.
- Moons **inside** it spiral in, spin the planet up and are **torn apart** at
  the Roche limit.
- When the spin slows to match a moon's orbit, the two become **tidally
  locked** (day = month). Left alone, the Earth–Moon system locks after about
  15 billion years with a 47-day day.

The Sun's tides and moon–moon interactions are not modelled yet.

### Star

The star is a main-sequence star described by its mass `M` (in Suns), using
standard relations (`scripts/planet_config.gd`):

- **Brightness** `L ∝ M⁴` (`0.23 M^2.3` below 0.43 M☉, `1.4 M^3.5` above 2 M☉),
  then brightened with age as in Gough (1981): `L(t) = L / (1 + 0.4 (1 − t/t☉))`.
  The young Sun gave ~70% of today's light and gives about 1.9× at the end.
- **Size** `R = M^0.8` (`M^0.57` above 1 M☉), and **surface temperature** from
  `L = 4πR²σT⁴`. The temperature sets the **colour** (black-body) and the
  spectral class: red M dwarfs below ~3,700 K, the yellow Sun at 5,772 K,
  blue-white B stars above 10,000 K.
- **Lifespan** `10 Gyr × M / L`: big stars burn out in a few hundred million
  years, red dwarfs outlast the universe. Red giants are not simulated yet.
- **Year** from Kepler's third law around the star, and the **habitable zone**
  from Kopparapu et al. (2013): 0.95–1.68 AU for the Sun.

The sky shows the star's colour and its true angular size ×4.

### Atmosphere and climate

`scripts/climate.gd` is a latitude-band energy-balance model:

- **Sunlight** is computed for 18 latitude bands at 24 points through the year,
  from the axial tilt and the (oval) orbit; Earth is closest to the Sun in
  early January, so southern summers are slightly hotter.
- **No-greenhouse temperature** `T_eq = (S (1 − A) / 4σ)^¼`, where the albedo
  `A` comes from oceans, land, ice, clouds and thick air.
- **Greenhouse**: a grey atmosphere, `T = T_eq (1 + ¾τ)^¼`, where the infrared
  optical depth τ adds up CO2 (broadened by pressure), CH4 (saturating),
  water vapour and pressure-induced absorption of dense N2/O2.
- **Feedbacks**: water vapour rises with temperature and can run away
  (oceans boil); ice brightens the planet and can spread to a snowball;
  methane above ~1,000 ppm forms a haze that reflects light and cools.
  The climate keeps its state while time runs, so a snowball needs a lot more
  sunlight to thaw than it took to freeze.
- **Latitudes and seasons**: each band follows its own sunlight, evened out by
  heat transport (stronger in thick air: Venus is the same temperature
  everywhere) and with seasons damped by oceans and air.

Calibration: Earth comes out at 14 °C (poles −18 °C, equator 26 °C), Venus
~500 °C and Mars ~−90 °C. The faint young Sun freezes Earth unless the air
holds a few percent CO2, as in the real "faint young Sun" problem.

On the planet, snow and sea ice show where it's below freezing at the current
time of year, with air cooling 6.5 °C per km of height (so high mountains get
snow). The atmosphere glows on the day side, tinted by its gases, and
very thick or steamy air hides the surface. Day/night temperature swings,
winds, currents and water loss are not simulated.

With the default Earth-like settings this gives g ≈ 9.8 m/s², a 27.3-day month
and a ±0.36 m lunar tide, matching the real values.

### Weather and climate zones

`scripts/weather.gd` turns the temperatures into rain, and `scripts/cloud_shell.gd`
draws it: a cloud layer that turns with the planet, with storms you can watch.

- **Rain belts.** Rain falls where air rises: a tropical belt that follows the sun
  through the seasons (more tilt, wider swing), dry belts about one cell out (the
  subtropical deserts) and wet mid-latitudes. Fast spin makes narrower cells and
  more belts (a 6 h day gives five per hemisphere); slow spin makes one wide cell.
- **Moisture.** Warm air holds about 6% more water per K, so hot planets are wetter
  and cold ones drier. No liquid water (below 0.006 atm, or boiling) means no rain.
- **Zones.** Each latitude band is named from its yearly temperature and rain: ice
  cap, tundra, cold desert, boreal forest, temperate, steppe, desert, savanna,
  rainforest. The Physics readout lists them from pole to pole.
- **Storms.** Heavy rain over warm bands, and fronts near 50°, make dark storm
  cells with falling rain (snow when below freezing) and lightning in the warm
  ones. Steam worlds are overcast; airless and dry worlds have no clouds.

`godot --headless -s tools/weather_headless.gd` prints the zones for several planets.

### Ice ages

`scripts/glacial.gd` adds slow orbital cycles and the ice sheets they grow (it
runs inside the life simulation, so it starts at lock-in and follows evolution time).

- **Orbital cycles (Milankovitch).** The axial tilt wobbles (41,000-year period,
  ±1.2° with a moon to steady it, ±4° without one), the eccentricity beats with
  95,000-, 124,000- and 400,000-year periods, and the closest point of the orbit
  circles it every 21,000 years (precession). At lock-in the orbit is exactly the
  one the planet was given. The climate's sunlight table is rebuilt as they change.
- **Ice sheets.** Ice volume grows when northern summers at 65° are weak and the
  planet is cool, and melts when they are strong or it is warm. It grows slowly and
  melts fast, giving the sawtooth of real glacial cycles, and ice cools the planet
  by up to ~5 K (albedo), which amplifies the cycles. A warm planet never grows
  ice sheets and a cold one stays glaciated; planets without water have none.
- **Ice age eras** (like the last 2.6 million years on Earth) are when the average
  ice stays high, so glacial periods keep coming back. The log notes when one
  begins and ends. At a slow clock the first few glacial periods are logged one
  by one; after that, and at speed, short summaries are logged instead.
- **Sea level** falls by up to 120 m at a glacial maximum, which moves the coasts
  of the life tiles (shelf seas become land) in 10 m steps.
- **Life** loses up to `glacial_mortality` (15%) of its biomass at the poles each
  time a glacial period begins, fading to nothing by 25° latitude. The cold itself
  already shifts the temperature life feels.
- **Readout.** The Physics readout shows the glacial state, the ice sheets, the sea
  level and the current tilt and eccentricity. Turn the whole thing off with
  `ice_ages_enabled` in `config/biosphere.tres`.

Not modelled: where the land is (ice sheets are assumed to find high-latitude
land), the CO2 that ice ages pump in and out of the sea, and the ocean in the 3D
view dropping with the sea level (only the life tiles' coastlines move).

`godot --headless -s tools/glacial_headless.gd` checks the cycles (periods, ice
range, temperature swing, warm/cold/dry planets, call cost).

### Chemistry

`scripts/chemistry.gd` holds the chemistry; `scripts/life/biosphere.gd` runs it
as time passes. Both the planet's starting air and what life and volcanoes
add go through it.

- **Ocean carbonate system.** CO2 dissolves in the sea by Henry's law
  (colder water holds more), and `CO2 + H2O ⇌ HCO3⁻ ⇌ CO3²⁻` is solved from
  the seawater constants K1 and K2 and the alkalinity to give the **ocean pH**
  and the dissolved carbon. Earth comes out at pH 8.1, with about 40 times
  more carbon in the sea than in the air.
- **The sea buffers the air.** A CO2 pulse (flood basalts) is shared between
  air and sea: only about a quarter stays in the air. A warming sea
  outgasses CO2 (+3 K raises the air's CO2 by ~9%), a feedback on top of the
  weathering thermostat. Alkalinity follows calcite saturation over
  `carbonate_compensation_myr`, so on geological timescales pH falls about 0.5
  per tenfold rise in CO2. A planet's starting alkalinity is set from its
  starting CO2, so every planet starts in balance.
- **Acid seas.** Below pH 7 (`ph_comfort`) marine life loses capacity, up to
  90% at pH 5. The log notes when the sea turns acid and when it recovers.
- **Methane cycle.** Sources: vents and volcanoes (the planet's starting
  methane counts as balanced by a source of that size), methanogens (life
  that neither breathes nor makes oxygen) and, later, land plants'
  wetlands. Sink: oxidation, with a lifetime of 10,000 years without oxygen
  and about 9 years in Earth's air. The amount follows source × lifetime, so
  methane climbs in an anoxic living world (a greenhouse that helps against
  the faint young star) and **collapses when oxygen builds up**, which can
  tip the planet into an ice age. The log notes both.

Not modelled: ocean layers and currents, borate and other buffers, calcium
supply, carbonate burial as a separate carbon sink (the weathering thermostat
stands in for it), clathrates, the O2 and CO2 that methane oxidation uses
and releases, and water loss and hydrogen escape.

`godot --headless -s tools/chemistry_headless.gd` checks the formulas against
known Earth values.

### Display compression

True scale would make everything invisible, so the display bends a few things.
The physics numbers are not affected.

- 1 display unit = 1,000 km; planet and moon **sizes are to scale**.
- **Orbit distances are compressed** (`1 + (d−1)^0.65` radii), so the Moon at
  60 R is drawn at about 15 R.
- **Terrain height** is exaggerated ×8 by default, low enough that the
  planet still looks round; **tides** get an additional ×10,000 so they're visible.

## Project layout

```
project.godot
scenes/main.tscn            # Root node, runs main.gd
scripts/main.gd             # Scene setup, setup/running phases, timeline, camera, readouts
scripts/planet_config.gd    # Settings + all physics formulas (planet, moons, star, air)
scripts/planet_generator.gd # Icosphere, noise terrain, terrain and snow shader, moons
scripts/surface_mesh.gd     # The 327,680 small triangles the planet and sea are drawn with (SPLIT sets how small)
scripts/ocean.gd            # Tidal ocean shell, shaped by its shader, sea ice
scripts/moon_body.gd        # Kepler orbit, tidally locked moon
scripts/sun_body.gd         # Sunlight and the star's disc in the sky
scripts/atmosphere_shell.gd # Atmosphere glow and haze
scripts/climate.gd          # Energy-balance climate: temperature, seasons, ice
scripts/glacial.gd          # Ice ages: orbital cycles, ice sheets, sea level
scripts/weather.gd          # Rain belts, storms and climate zones
scripts/cloud_shell.gd      # Clouds, rain and snow storms drawn over the planet
scripts/chemistry.gd        # Ocean carbonate system (pH, CO2 buffering) and methane lifetime
scripts/tidal_evolution.gd  # Long-term spin and orbit evolution, events
scripts/time_format.gd      # Clock, speed and duration formatting
scripts/control_panel.gd    # Setup sliders and running-mode timeline UI
scripts/geology/plates.gd   # Plate tectonics: drifting crust, ridges, arcs, mountains
scripts/geology/hazards.gd  # Volcanoes, asteroid impacts, earthquakes, landslides (and their haze, craters, life kills)
scripts/geology/climate_hazards.gd # Wildfires, hurricanes, floods, droughts, blizzards (from the climate)
scripts/geology/hazard_util.gd     # Shared event sampling (Poisson counts, weighted picks, swarms)
scripts/geology/tsunami.gd  # Shallow-water tsunami waves on the terrain grid, coastal flooding
scripts/hazard_flash.gd     # What each disaster looks like as it plays out
scripts/hazard_scars.gd     # The marks disasters leave on the ground
scripts/life/               # Life and evolution:
  biosphere_config.gd       #   every tuning parameter (values in config/biosphere.tres)
  genome.gd                 #   20-gene float genome helpers (flat arrays)
  tile_grid.gd              #   2,562-tile icosphere grid, neighbours, nearest lookup
  tile_environment.gd       #   per-tile temperature, light, moisture, nutrients, UV, vents
  species_registry.gd       #   every species ever: parent, origin, extinction, colour, birth conditions
  species_traits.gd         #   inherited trait sheets, descriptions, image fields, AI prompt
  biosphere.gd              #   the simulation: growth, dispersal, mutation, speciation
  biosphere_overlay.gd      #   map overlay texture (biomass, dominant species, plates, climate zones)
  climate_zones.gd          #   Köppen-style climate zones (rainforest, desert, tundra, ...)
  feeding.gd                #   single cells grazing, hunting and digesting in the 2D cell scene
  soft_cell.gd              #   the soft blob look of predator cells, and the shader that folds it
  life_panel.gd             #   right-hand Life panel
  history_graph.gd          #   species / biomass graphs
  family_tree_view.gd       #   family tree of the living species
  extinct_view.gd           #   the page of dead species
  creature_viewer.gd        #   the 3D picture of a species: window and camera
  creature_model.gd         #   its 3D body, from the trait sheet
  habitat_scene.gd          #   the night scene it stands in
  low_poly.gd               #   mesh builder and shaders for both
config/biosphere.tres       # Life and plate tuning parameters
docs/LIFE_TUNING.md         # Tuning guide: collapse vs monoculture
tools/                      # Headless checks (see below)
export_presets.cfg          # "Web" export preset used by CI
.github/workflows/deploy-web.yml  # Web export + GitHub Pages deploy
```

## Headless tools

Run these from the project folder with the Godot binary (`godot` below):

```bash
godot --headless -s tools/life_headless.gd -- --ticks 3000 --every 300
```

runs life on the Earth-like planet without graphics and prints species
counts, diversity, biomass, plates and timing; `--planet N` uses random planet
`N`, `--seed N` a different life seed, `--set name=value,...` overrides config
values. Same arguments give the same checksum.

```bash
godot --headless -s tools/plates_headless.gd
```

prints relief, collisions and ridges every 100 million years.

```bash
godot --headless -s tools/glacial_headless.gd
```

checks the ice-age cycles (add `-- --verbose` to watch the orbit and ice).

```bash
godot --headless -s tools/hazards_headless.gd
```

causes impacts of 100 m to 50 km, every eruption size and a Mw 9 tsunami on an
Earth-like planet and prints craters, energies, wave speeds and timing, then
counts natural events at several tick lengths.

```bash
godot --headless -s tools/weather_hazards_headless.gd -- --ticks 40
```

does the same for the wildfires, hurricanes, floods, droughts, blizzards and
landslides: how much of the planet is prone to each, one manual event of every
kind and size, hurricane track statistics, and natural event counts against
the Earth rates they are built on (use it to recalibrate `EARTH_FRACTIONS` in
`climate_hazards.gd` if the climate model changes).

```bash
xvfb-run godot -s tools/disasters_shot.gd -- --out shot --skip 110 --water 20
```

causes one disaster of every kind in the real scene and saves pictures of the
globe as they play out (needs a display or `xvfb-run`).

```bash
godot --headless -s tools/scene_smoke.gd
```

runs the real scene at top speed with life starting at once.

```bash
godot --headless -s tools/skip_check.gd -- 1 15
```

skips to creatures with limbs on random planet 1 (helping evolution after 15 s) and fails unless
it ends paused on a living one.

```bash
godot --headless -s tools/cell_sheet.gd -- cell_sheet.png 8 2
```

draws all 500 cell types (`scripts/life/cell_types.gd`: 10 shapes x 5 appendages x
10 interiors) into one sheet and fails if two of them look the same. A species'
cell type follows its lineage, cell complexity (simple or with a nucleus), trophic mode and medium, in the 2D cell view and the
family tree.

```bash
xvfb-run godot -s tools/creature3d_shot.gd -- creatures3d.png 1
```

draws the 3D picture of 16 made-up species (every body plan, on land and in the sea)
into one sheet and fails if one is empty.

```bash
xvfb-run godot -s tools/screenshot.gd -- --out shot.png --frames 1500 --mode 2
```

saves a screenshot (needs a display; `--mode` 0 off, 1 biomass, 2 dominant
species, 3 plates; `--tree 1` opens the family tree, `--tree dead` its dead creatures page, `--card 1` the species card, `--earth 1` loads Earth).

```bash
xvfb-run godot --fixed-fps 30 -s tools/feeding_shot.gd -- feeding mat
```

takes pictures of single cells feeding in the 2D cell scene (`mat`: on a vent mat,
`open`: in open water, `land`) and checks that each kind of meal was seen.

```bash
mkdir frames
xvfb-run -s "-screen 0 1920x1080x24" godot --fixed-fps 30 --resolution 1920x1080 --audio-driver Dummy \
    -s tools/make_movie.gd -- --story docs/films/until_the_star_dies.json --out frames
ffmpeg -framerate 30 -i frames/%05d.jpg -pix_fmt yuv420p film.mp4
```

films a random planet's whole history, from its first microbes until its star swells into a red
giant, sheds its outer layers and leaves a white dwarf. The star's death (`tools/star_death.gd`)
is scripted for the film; the simulation itself still stops at the end of the star's hydrogen.
The options are listed at the top of `tools/make_movie.gd`.

## Roadmap ideas

- Sun tides, day/night temperature
- Red giant phase, binary stars
- Climate: rainfall and biomes, CO2 weathering thermostat, oceans boiling away
- Life, next steps: consumers and food webs, atmosphere feedback (Great
  Oxidation, CO2 drawdown), multicellularity and land plants, zoom-in
  creatures, biome colours from pigments
- Move the life hot loops (`biosphere.gd` `_grow`, `_migrate`) to a
  GDExtension; the data is already in flat arrays
- Climate that sees continents (land vs sea per band), rainfall
