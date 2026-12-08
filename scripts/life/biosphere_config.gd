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
@export var years_per_tick: float = 50000.0
## Real milliseconds per frame the evolution may use. When it can't keep up,
## the clock is held back so planet time and evolution time stay in step.
@export var frame_budget_ms: float = 10.0
## Most ticks run in one frame (also caps catch-up after a hitch).
@export var max_ticks_per_frame: int = 40
## Recompute the tile environment (climate, light, UV) every this many ticks.
@export var environment_interval_ticks: int = 20
## Record a point on the history graphs every this many ticks.
@export var history_interval_ticks: int = 5

# --- Tiles -------------------------------------------------------------------
@export_group("Tiles")
## Population slots per tile: how many species/variants can share a tile.
@export var slots_per_tile: int = 8
## Biomass of a fully productive tile (arbitrary units: 1 = a rich tile).
@export var capacity_scale: float = 1.0
## Below this a population dies out.
@export var extinction_biomass: float = 0.002

# --- Origin of life ------------------------------------------------------------
@export_group("Origin of life")
## Years after lock-in before life can appear.
@export var origin_delay_years: float = 100.0e6
## Chance per million years (once conditions allow) that life starts.
@export var origin_chance_per_myr: float = 0.05
## Minimum vent energy for a vent tile to count as a cradle of life.
@export var origin_min_vent: float = 0.25
## Allow life to start again if everything dies out.
@export var allow_reorigin: bool = true

# --- Growth and competition --------------------------------------------------
@export_group("Growth")
## Growth rate per tick at the fastest reproduction gene (populations relax
## toward carrying capacity; a tick is far longer than a generation).
@export var growth_rate: float = 0.8
## Niche width: how different two populations must be (niche genes) to stop
## competing. Smaller = more coexistence, larger = more competitive exclusion.
@export var niche_width: float = 0.12
## Yield of chemosynthesis from vent energy.
@export var chemo_yield: float = 1.0
## Yield of photosynthesis from light x nutrients.
@export var photo_yield: float = 1.0
## Photosynthesis only works once the PHOTO gene passes this (a "leap": a
## fitness valley that must be crossed by drift).
@export var photo_threshold: float = 0.15
## PHOTO gene value at which photosynthesis reaches full efficiency.
@export var photo_full: float = 0.5
## Extra energy from aerobic respiration when oxygen is plentiful.
@export var aerobic_bonus: float = 1.0
## O2 (% of air) at which aerobic metabolism gets its full benefit.
@export var aerobic_o2_full: float = 2.0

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
## Capacity multiplier for each unit of the unused HETERO gene (no prey yet).
@export var hetero_cost: float = 0.5

# --- Dispersal -----------------------------------------------------------------
@export_group("Dispersal")
## Share of a population that moves to a neighbouring tile per tick, at the
## highest dispersal gene.
@export var dispersal_rate: float = 0.12
## Migrants smaller than this multiple of extinction_biomass don't settle.
@export var min_migrant_factor: float = 1.5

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
@export var speciation_interval_ticks: int = 4
## Hard cap on living species. At the cap, species closer than
## cap_merge_distance are merged; if none are, new species wait.
@export var max_species: int = 200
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
