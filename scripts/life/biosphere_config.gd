extends Resource
## Every tuning parameter of the life simulation, in one place.
##
## The values used at run time come from res://config/biosphere.tres (edit it
## in the Godot inspector or as text). The defaults below are only fallbacks.
## docs/LIFE_TUNING.md explains which knobs control collapse vs. monoculture.

# --- Time and performance ----------------------------------------------------
@export_group("Time")
## Seed for the life RNG. The same planet + config + seed gives the same history.
@export var rng_seed: int = 12345
## Simulated years per evolution tick. Bigger = faster deep time, coarser steps.
@export var years_per_tick: float = 100000.0
## The tick length the rates below were tuned for. Growth, dispersal and die-off
## are "per reference tick" and are converted for other tick lengths, and the
## *_interval_ticks settings count reference ticks, so evolution behaves the same
## whatever step is used.
@export var reference_tick_years: float = 100000.0
## Shorten the step at slow clock speeds so life follows the clock closely
## (ticks of about target_tick_seconds of viewing time, between the two limits).
## Headless runs and tools use the fixed years_per_tick.
@export var adaptive_step: bool = true
@export var min_years_per_tick: float = 1000.0
@export var max_years_per_tick: float = 2000000.0
@export var target_tick_seconds: float = 0.1
## When life is more than this many ticks behind the clock, ticks grow (up to
## catch_up_max_years_per_tick) until they are long enough for this machine to keep up.
## Lower = stays closer to the clock, in coarser steps.
@export var catch_up_ticks: float = 2.0
## Longest tick when life can't keep up with shorter ones. Past max_years_per_tick
## evolution gets coarser, but a slow machine or browser can still follow the clock.
@export var catch_up_max_years_per_tick: float = 20000000.0
## Real milliseconds per frame the evolution may use. When it can't keep up,
## the clock runs on and life catches up when there is time.
@export var frame_budget_ms: float = 16.0
## The same while life is behind the clock: the app raises the budget towards this
## as long as frames stay short (LIFE_SLOW_FRAME_S in main.gd).
@export var catch_up_budget_ms: float = 26.0
## Most ticks run in one frame (also caps catch-up after a hitch).
@export var max_ticks_per_frame: int = 40
## Recompute the tile environment (climate, light, UV) every this many ticks.
@export var environment_interval_ticks: int = 20
## Record a point on the history graphs every this many ticks.
@export var history_interval_ticks: int = 5

# --- Tiles -------------------------------------------------------------------
@export_group("Tiles")
## Population slots per tile: how many species/variants can share a tile.
@export var slots_per_tile: int = 6
## Biomass of a fully productive tile (arbitrary units: 1 = a rich tile).
@export var capacity_scale: float = 1.0
## Below this a population dies out.
@export var extinction_biomass: float = 0.0005

# --- Origin of life ------------------------------------------------------------
@export_group("Origin of life")
## Years after lock-in before life can appear.
@export var origin_delay_years: float = 100.0e6
## Chance per million years (once conditions allow) that life starts.
@export var origin_chance_per_myr: float = 0.05
## Minimum vent energy for a vent tile to count as a cradle of life.
@export var origin_min_vent: float = 0.25
## Minimum tide pool strength (0..1: strong tides, warm shallow shore) for a shore to count as a
## cradle of life.
@export var origin_min_pool: float = 0.05
## How likely life starts in tide pools rather than at vents, per unit of pool strength against
## vent strength over the whole planet. About even on Earth at 6; 0 = vents only.
@export var origin_pool_weight: float = 6.0
## Allow life to start again if everything dies out.
@export var allow_reorigin: bool = true

# --- Growth and competition --------------------------------------------------
@export_group("Growth")
## Growth rate per tick at the fastest reproduction gene (populations relax
## toward carrying capacity; a tick is far longer than a generation).
@export var growth_rate: float = 0.8
## Niche width: how different two populations' resource use (energy-source
## shares, habitat zone) must be to stop competing. Smaller = more
## coexistence on a tile, larger = more competitive exclusion.
@export var niche_width: float = 0.12
## Yield of chemosynthesis from vent energy.
@export var chemo_yield: float = 0.5
## Food for chemosynthesis in tide pools (energy-rich molecules made by sunlight and lightning),
## as vent energy at the best pools. Oxygen destroys it. 0 = none.
@export var pool_food: float = 0.4
## O2 (% of air) that halves the pools' supply of energy-rich molecules.
@export var pool_half_o2: float = 0.5
## Tide (m) at which pools reach half their full strength.
@export var pool_half_tide_m: float = 0.3
## Tide (m) every sea has without moons (a small stand-in for the star's tides).
@export var pool_min_tide_m: float = 0.02
## Yield of photosynthesis from light x nutrients.
@export var photo_yield: float = 1.0
## Photosynthesis only works once the PHOTO gene passes this (a "leap": a
## fitness valley that must be crossed by drift).
@export var photo_threshold: float = 0.1
## PHOTO gene value at which photosynthesis reaches full efficiency.
@export var photo_full: float = 0.5
## Extra energy from aerobic respiration when oxygen is plentiful.
@export var aerobic_bonus: float = 1.0
## O2 (% of air) at which aerobic metabolism gets its full benefit.
@export var aerobic_o2_full: float = 2.0

# --- Eating ---------------------------------------------------------------------
@export_group("Eating")
## Consumers (the HETERO gene) live off the other life on their tile. This is how
## good a plain eater is at it: with skill s it supports s / (1 + s) times its food's
## biomass. Oxygen, size and mobility add to the skill. 0 = eating gives nothing.
@export var hetero_yield: float = 0.8
## Eating only works once the HETERO gene passes this, and works fully at hetero_full.
@export var hetero_threshold: float = 0.0
@export var hetero_full: float = 0.25
## Chance per million years that a complex cell gives up making its own food and
## starts engulfing others (the origin of eaters), the EUKARYOTE gene it must have
## and the biomass of its population.
@export var engulfing_chance_per_myr: float = 1.0
@export var engulfing_host_eukaryote: float = 0.25
@export var engulfing_min_biomass: float = 0.02
## How well meat (other consumers, the DIET gene) feeds compared with grazing.
@export var hunt_yield: float = 1.5
## Share of its capacity that prey loses where eaters weigh as much as their food.
@export var grazing_pressure: float = 0.6
## Share of that loss a full shell or full spikes prevent.
@export var grazing_defence: float = 0.6
## Extra food a big body reaches (at the largest size; needs a complex cell).
@export var hetero_size_bonus: float = 1.0
## Extra food for eaters with a front end and limbs, which can chase and grasp.
## Works from the first many-celled bodies on, before the body-plan gate below.
@export var hetero_mobility_bonus: float = 4.0
## Share of a many-celled eater's mutants that get a new body plan at once: its
## symmetry rises, or its segments or limbs take a random value, and selection decides. 0 = off
## (body plans then change only in small steps, which takes billions of years).
@export var body_plan_jump: float = 0.3
## Eaters are few for the food they live on. When populations are compared by size
## (who is crowded out, who can mutate, who can settle on a full tile) theirs
## counts 1 + this many times.
@export var eater_rarity: float = 4.0

# --- Bodies ------------------------------------------------------------------------
@export_group("Bodies")
## Years after life first appears before dividing cells can stay stuck together.
## Until then all life is single-celled.
@export var sticky_delay_years: float = 1.0e9
## After that, the chance that a new variant of a single-celled population has cells
## that stay together when they divide. All its descendants inherit it, and it is the
## only way to a many-celled body. 0 = life stays single-celled.
@export var sticky_chance: float = 0.01
## The same chance for prey cells. Higher, because eaters are few: at sticky_chance
## hardly any animals form ...
@export_range(0.0, 1.0) var eater_sticky_chance: float = 0.1
## ... and for predator cells, which are fewer still.
@export_range(0.0, 1.0) var predator_sticky_chance: float = 0.5
## When a single cell starts to live by eating it becomes a predator or prey, for good: the
## chance that it is a predator, which hunts other eaters. The rest are prey, which graze on
## mats, plants and other microbes. It is always prey where there are no eaters to hunt, and
## so is the first. Bodies keep the role of their cells; cells that do not eat form plants.
@export_range(0.0, 1.0) var eater_predator_chance: float = 0.1
## How much smarter predators are than prey: they catch this share more than an equally
## built eater would (0.5 = half as much again) ...
@export_range(0.0, 3.0) var predator_cunning: float = 0.5
## ... and this share of the groups that leave home track the prey, heading for the
## neighbouring place with the most of it instead of a random one.
@export_range(0.0, 1.0) var predator_tracking: float = 0.75
## The chance that a predator that forms a body is a lone hunter: a predator that lives alone, twice as
## long as its genes would make another, and that no other animal hunts.
@export_range(0.0, 1.0) var lone_hunter_chance: float = 0.1
## How many times stronger than another predator it is, in hunting and in competing ...
@export_range(1.0, 5.0) var lone_hunter_strength: float = 2.0
## ... and how many times more food it needs, which keeps lone hunters few.
@export_range(1.0, 5.0) var lone_hunter_appetite: float = 2.0

# --- Oxygen, cells and plants ---------------------------------------------------
@export_group("Oxygen and cells")
## Share of the light energy that photosynthesis WITHOUT water-splitting (no
## O2 released) gets, relative to oxygenic photosynthesis (1.0).
@export var anoxygenic_yield: float = 0.4
## Energy lost by non-aerobic life at full O2 toxicity (oxygen poisons
## anaerobes: the Great Oxidation is a crisis for them).
@export var o2_toxicity: float = 0.6
## O2 (% of air) at which the toxicity is at its full effect.
@export var o2_toxic_full: float = 2.0
## Energy cost of the complex eukaryote cell, at the highest EUKARYOTE gene.
@export var eukaryote_cost: float = 0.15
## Extra aerobic bonus for eukaryotes (x aerobic_bonus, at the highest gene).
@export var eukaryote_aerobic_boost: float = 1.5
## Body size an eukaryote can reach beyond the prokaryote limit (gene units).
@export var prokaryote_size_cap: float = 0.4
## Chloroplast (plastid) bearers: energy lost at the highest gene.
@export var plastid_cost: float = 0.05
## Seasonal stress: the yearly swing in temperature (half the range, K) widens
## the temperature a population must tolerate. Width added = swing * this, in
## quadrature with the genome's own tolerance. 0 = seasons do not matter.
@export var season_stress: float = 0.5
## Dry seasons (Mediterranean, savanna, ...): share of a tile's moisture that
## life effectively loses where the rain misses the growing season. 0 = off.
@export var dry_season_stress: float = 0.35
## Vascular plants (needs a chloroplast): moisture tolerance added to the
## width of the moisture niche (gene units), light competition weight added,
## and energy cost.
@export var vascular_moisture: float = 0.5
@export var vascular_height: float = 1.5
@export var vascular_cost: float = 0.15
## Chance per million years that an endosymbiosis happens (a complex aerobic
## cell swallows an oxygenic microbe on a shared tile and becomes an alga).
@export var endosymbiosis_chance_per_myr: float = 0.15
## Biomass of both partners needed on the tile for an endosymbiosis.
@export var endosymbiosis_min_biomass: float = 0.02
## EUKARYOTE / AEROBIC gene a host must have.
@export var endosymbiosis_host_eukaryote: float = 0.4
@export var endosymbiosis_host_aerobic: float = 0.3

# --- The atmosphere ------------------------------------------------------------------
@export_group("Atmosphere")
## Life changes the air: oxygen from oxygenic photosynthesis, CO2 drawn down
## by weathering that life speeds up. Off = the setup values stay fixed.
@export var atmosphere_feedback: bool = true
## O2 (% of the air) released per million years per unit of oxygenic photosynthesis
## (summed biomass x sunlight), after burial of the carbon.
@export var o2_per_flux: float = 0.002
## Fresh land plants bury more carbon: O2 source multiplier at full plant share.
@export var o2_plant_boost: float = 2.0
## O2 (% of the air) that rock and volcanic gases absorb before any
## accumulates (the lag before the Great Oxidation).
@export var o2_sink_reservoir: float = 3.0
## Loss of O2 per million years, as a share of what is there (weathering).
@export var o2_weathering: float = 0.05
## Oxygenic production (flux units) at which "full plant share" is reached.
@export var flux_reference: float = 100.0
## CO2 weathering: how much faster silicate weathering gets with full plant share
## (roots, soils), and with full ocean photosynthesis.
@export var co2_plant_weathering: float = 4.0
@export var co2_photo_drawdown: float = 0.5
## Weathering speeds up this fast with temperature (K per e-fold): the thermostat.
@export var co2_temp_scale: float = 12.0
## CO2 follows its balance with this lag (million years).
@export var co2_relax_myr: float = 8.0
## Lowest CO2 life can draw the air down to (% of the air; 0.01 = 100 ppm).
@export var co2_min_percent: float = 0.01

# --- Chemistry: ocean carbonate system and methane (scripts/chemistry.gd) -----------
@export_group("Chemistry")
## The sea dissolves CO2 (Henry's law, carbonate buffer): it soaks up volcanic
## CO2 pulses, releases CO2 as it warms, and its pH follows the air's CO2.
@export var ocean_chemistry: bool = true
## Carbonate compensation: alkalinity relaxes to the calcite-saturated value this fast (Myr).
@export var carbonate_compensation_myr: float = 0.1
## Sea life suffers below this pH (capacity falls linearly) ...
@export var ph_comfort: float = 7.0
## ... down to this pH, where the loss reaches ph_max_penalty (share of capacity lost).
@export var ph_lethal: float = 5.0
@export var ph_max_penalty: float = 0.9
## Methane: oxidation lifetime without oxygen (years), and the O2 level (% of the
## air) at which it is halved. Earth's air gives about 9 years.
@export var ch4_anoxic_lifetime_years: float = 10000.0
@export var ch4_o2_half: float = 0.02
## Methane sources, in ppm of the air per year: abiotic (vents, volcanoes; the
## planet's starting methane counts as balanced by a source this large), per unit
## of anaerobic biomass (methanogens), and wetlands at full plant share.
@export var ch4_abiotic_ppm_per_yr: float = 0.002
@export var ch4_per_biomass: float = 0.0005
@export var ch4_wetland_ppm_per_yr: float = 0.2
@export var ch4_max_ppm: float = 100000.0

# --- Trait costs ---------------------------------------------------------------
@export_group("Trait costs")
## Peak fitness divided by (1 + cost x tolerance gene) for temperature, moisture
## and habitat tolerances: generalists live everywhere but nowhere at their best.
@export var tolerance_cost: float = 0.8
## Capacity lost at the highest UV tolerance (pigments and repair cost energy).
@export var uv_tolerance_cost: float = 0.3
## Capacity lost at the fastest reproduction.
@export var reproduction_cost: float = 0.45
## Capacity lost at the highest dispersal.
@export var dispersal_cost: float = 0.25
## Body size: competitive weight = 1 + size_advantage x size; growth rate x (1 - size_growth_cost x size).
@export var size_advantage: float = 1.0
@export var size_growth_cost: float = 0.6

# --- Body plan -----------------------------------------------------------------
@export_group("Body plan")
## Symmetry, segments and limbs only matter for bodies big enough to have a
## plan: their effect fades in between these two BODY_SIZE gene values
## (0.4 is about 4 mm, 0.75 about 3 cm). Set every effect below to 0 to switch
## the body plan off.
@export var body_gate_lo: float = 0.4
@export var body_gate_hi: float = 0.75
## Pigment density: UV dose blocked at full density, and the share of light
## lost to photosynthesis at full density (dark under strong UV, pale in dim light).
@export var pigment_uv_shield: float = 0.8
@export var pigment_light_cost: float = 0.25
## Segmented bodies make size cheaper: the growth penalty of size shrinks by this share.
@export var segment_size_relief: float = 0.5
## Bilateral bodies move purposefully: the dispersal cost shrinks by this share.
@export var symmetry_dispersal_relief: float = 0.5
## Limbs: capacity bonus on land and shore, and capacity lost to drag in open water.
@export var limb_land_bonus: float = 0.3
@export var limb_sea_cost: float = 0.3
## Capacity lost at the most elaborate body plan (segments, symmetry and limbs all at 1).
@export var body_upkeep: float = 0.1

# --- Body features -------------------------------------------------------------
@export_group("Body features")
## Spikes, wings, fangs, long necks, shells, horns, tails and insulation. Like the
## body plan they fade in with body size (the same gate). Each has a benefit and a
## cost, so none of them takes over: set an effect to 0 to switch it off.
## Capacity lost at the most heavily equipped body (every feature at 1).
@export var feature_upkeep: float = 0.15
## Competitive weight gained at full spikes, shell and horns (defence and
## fighting), and at full fangs for a body that feeds on other life.
@export var spike_defence: float = 0.4
@export var shell_defence: float = 0.6
@export var horn_defence: float = 0.3
@export var fang_bite: float = 0.5
## Shell: share of growth rate lost to the weight, and UV dose blocked.
@export var shell_growth_cost: float = 0.3
@export var shell_uv_shield: float = 0.5
## Fangs: capacity gained at full fangs, in proportion to the heterotroph share.
@export var fang_energy_bonus: float = 0.4
## Wings: capacity bonus on land and shore, capacity lost to drag in open water,
## and the share of the dispersal cost they remove.
@export var wing_land_bonus: float = 0.25
@export var wing_sea_cost: float = 0.25
@export var wing_dispersal_relief: float = 0.5
## Long neck: capacity bonus on land and shore (reaching food others can't).
@export var neck_reach_bonus: float = 0.3
## Tail: capacity bonus in open water (swimming), and a small cost on land.
@export var tail_sea_bonus: float = 0.25
@export var tail_land_cost: float = 0.05
## Insulation (scales, feathers, fur): share of the seasonal temperature swing
## absorbed at full insulation, and capacity lost to overheating in warm places.
@export var coat_swing_relief: float = 0.6
@export var coat_heat_cost: float = 0.3
## The 30 table-driven features (claws, tusks, gills, trunk, hump ...; see
## BodyFeatures.LIST for what each one does). One strength for all of them:
## 1 = as listed, 0 = they do nothing.
@export var trait_strength: float = 1.0

# --- Dispersal -----------------------------------------------------------------
@export_group("Dispersal")
## Share of a population that moves to a neighbouring tile per tick, at the
## highest dispersal gene.
@export var dispersal_rate: float = 0.12
## Migrants smaller than this multiple of extinction_biomass don't settle.
@export var min_migrant_factor: float = 1.0

# --- Mutation and speciation -------------------------------------------------
@export_group("Evolution")
## Mutation events per population per million years (at medium reproduction).
@export var mutation_rate_per_myr: float = 2.0
## Standard deviation of a gene change per mutation (genes are 0..1).
@export var mutation_size: float = 0.06
## Populations smaller than this can't spin off a variant.
@export var mutation_min_biomass: float = 0.02
## Share of a population that becomes the new variant.
@export var mutation_split: float = 0.15
## Genetic distance from its species' mean at which a population becomes a new species.
@export var speciation_distance: float = 0.22
## Variants of one species on one tile closer than this are merged back.
@export var variant_merge_distance: float = 0.02
## Check for speciation every this many ticks.
@export var speciation_interval_ticks: int = 10
## In ticks over 2 Myr (taken to catch up with the clock), at most this share of the
## living species splits off per million years, so they don't arrive hundreds at once ...
@export var catch_up_split_share_per_myr: float = 0.01
## ... but always up to this many species per million years.
@export var catch_up_split_min_per_myr: float = 0.5
## Hard cap on living species. At the cap, species closer than
## cap_merge_distance are merged; if none are, new species wait.
@export var max_species: int = 2000
@export var cap_merge_distance: float = 0.12

# --- Environment ---------------------------------------------------------------
@export_group("Environment")
## Hops (tiles) over which coastal moisture fades inland.
@export var coast_moisture_hops: float = 2.5
## UV that reaches the surface with no ozone shield (relative to a Sun-like star).
@export var uv_base: float = 1.0
## O2 (% of air) that gives half the full ozone shield.
@export var ozone_half_o2: float = 0.5
## Share of surface UV that reaches life in the sea.
@export var uv_ocean_factor: float = 0.15

@export_group("Land colonisation")
## Capacity bonus in the tidal shallows and wet shores (habitat ~0.42): the stepping stone to land.
@export var shore_bonus: float = 0.5
## Chance (x crowding) that a migrant from a crowded population heads for its most landward neighbour.
@export var land_pioneer_pull: float = 0.5
## Habitat mismatch forgiven in the shore band (habitat 0.3-0.7), in gene units: sea and land
## genomes both do well on a beach.
@export var tidal_habitat_slack: float = 0.2
## Share of land UV that reaches tidal flats (exposed at low tide). Rewards UV defence in the shallows.
@export var tidal_uv_exposure: float = 0.6
## Per-mutation nudge toward land (habitat, moisture and UV genes) for mutants born crowded on a shore. 0 = off.
@export var land_mutation_bias: float = 0.04

# --- Plate tectonics -------------------------------------------------------------
@export_group("Hazards")
## Volcanoes, asteroid impacts and earthquakes at natural rates (scripts/geology/hazards.gd).
## Needs plates_enabled. hazard_rate_scale multiplies every rate (0 = none).
@export var hazards_enabled: bool = true
@export var hazard_rate_scale: float = 1.0

@export_group("Ice ages")
## Orbital cycles grow and melt ice sheets (scripts/glacial.gd): the climate follows,
## and the sea falls by up to 120 m at a glacial maximum.
@export var ice_ages_enabled: bool = true
## Share of the life at the poles lost each time a glacial period begins (it fades
## to nothing by 25° latitude; the sea loses 40% of this).
@export var glacial_mortality: float = 0.15

@export_group("Plates")
## Drift the continents (scripts/geology/plates.gd). Off = static terrain.
@export var plates_enabled: bool = true
@export var plate_count: int = 8
@export var plate_speed_min_cm_yr: float = 2.0
@export var plate_speed_max_cm_yr: float = 8.0
## Years between plate steps (shortened automatically so crust never jumps
## more than half a terrain vertex per step).
@export var plate_step_years: float = 1.0e6
## Coarse plates at speed. When a tick is longer than the crust may move in one
## step (about 1.45 Myr), the plates are stepped at most this many sub-steps
## per plate step (0 = as many as the exact limit needs)...
@export var plate_max_substeps: int = 1
## ...and no more often than this many years apart (0 = every tick). Long
## ticks only happen at high clock speeds; the continents then drift in bigger,
## rougher jumps so evolution can keep up with the clock.
@export var plate_coarse_years: float = 4.0e6
## Uplift where continents collide / at volcanic arcs (km per million years).
@export var collision_uplift_km_per_myr: float = 1.5
@export var arc_uplift_km_per_myr: float = 0.5
## Depth of new crust at mid-ocean ridges, as a share of the deepest ocean.
@export var ridge_depth_fraction: float = 0.45
## Share of the remaining depth/height lost per million years: ocean floor
## sinking as it cools, mountains eroding.
@export var subsidence_per_myr: float = 0.01
@export var erosion_per_myr: float = 0.01
## How fast peaks slump toward their neighbours' height (per million years):
## spreads collision uplift into ranges instead of single spikes.
@export var slope_smoothing_per_myr: float = 0.1
## Vents fade by this share per million years once the crust moves on.
@export var vent_decay_per_myr: float = 0.7
