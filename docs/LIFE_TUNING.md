# Tuning life and evolution

Every parameter lives in `config/biosphere.tres` (open it in the Godot
inspector; each field has a tooltip). The script defaults in
`scripts/life/biosphere_config.gd` match that file.

A healthy biosphere sits between two failure modes:

- **Collapse**: biomass or species count falls to almost nothing and stays there.
- **Monoculture**: one species takes most of the planet and new species can't
  hold on.

## Measure first

Tune with the headless runner rather than by watching the window. It is
deterministic, so the same settings always give the same result.

```bash
godot --headless -s tools/life_headless.gd -- --ticks 3000 --every 250
```

Try a change without editing the config:

```bash
godot --headless -s tools/life_headless.gd -- --ticks 3000 --every 250 --set niche_width=0.15,mutation_rate_per_myr=3
```

Other options: `--planet N` (terrain seed), `--seed N` (life RNG seed).

How to read a line:

| Column | Meaning | Healthy (Earth defaults, 300–550 Myr) |
|---|---|---|
| `species` | living species (capped at `max_species`) | climbs toward the cap |
| `ever` | species that ever existed | keeps rising: turnover is happening |
| `eff` | effective number of species (inverse Simpson on biomass) | 15–35; below ~5 means monoculture |
| `top` | biomass share of the largest species | under ~25% |
| `photo` | species that mainly photosynthesise | appears after a few hundred Myr |
| `biomass` | total biomass (1.0 = one tile at full capacity) | grows, then levels off |
| `ms/tick` | cost of a tick | 30–55 ms on a desktop |

Reference results with the defaults (one tick = 100,000 years):

| Run | 550 Myr species | eff | top |
|---|---|---|---|
| Earth defaults | 198 | 32.6 | 10% |
| `speciation_distance=0.3` | 59 | 8.9 | 24% |
| planet 7 (17% land), 450 Myr | 189 | 21.3 | 15% |

## Knobs to try first

1. **`origin_delay_years`** (1e8). Set it to `1e7` to see life almost
   immediately. Raise `origin_chance_per_myr` if the first cell is slow to arrive.
2. **`years_per_tick`** (100,000) and **`frame_budget_ms`** (16). These set
   speed against smoothness. A bigger tick makes evolution faster per frame
   but coarser. The planet clock never waits for evolution: at high speeds ticks
   get as long as the machine needs to keep up (see *Catching up*).
3. **`niche_width`** (0.12). This is the main lever on diversity. Narrower
   niches mean species compete less, so more of them coexist. Wider niches
   push toward monoculture.
4. **`speciation_distance`** (0.22). This is the genetic distance at which a
   population becomes a new species. Raise it for fewer, broader species;
   lower it for a bushier tree, which reaches the cap sooner.
5. **`mutation_rate_per_myr`** and **`mutation_size`** (2, 0.06). Together
   they set the pace of change. Too low and nothing speciates; too high and
   species lose their adaptations.

## Where life starts

Life starts at a vent or in a tide pool (group **Origin of life**, plus the pool settings
next to `chemo_yield`):

- **`origin_pool_weight`** (6): how much pools count against vents. 0 = vents only, a very
  large value = pools whenever there are any. The chance is
  *weight x pools / (weight x pools + vents)*, summed over the planet.
- **`origin_min_pool`** (0.05): how strong a shore's pools must be to start life.
- **`pool_half_tide_m`** (0.3) and **`pool_min_tide_m`** (0.02): the tide that gives pools
  half their strength, and the tide a planet has without moons.
- **`pool_food`** (0.4): chemical food in the pools, on the same scale as vent energy.
  **`pool_half_o2`** (0.5): the oxygen level that halves it.

Check the odds and whether pool-born life survives with:

```bash
godot --headless -s tools/origin_headless.gd -- --moons 1 0 3 7
```

With one Moon: Earth about 40% in pools, planet 3 about 40%, planet 7 (little land) about
15%. With no moons: about 1%. With pools only, 13-14 of 16 Earth runs still had their first
life after 20 Myr (vents only: 15-16 of 16).

## If life collapses

- Lower **`extinction_biomass`**. Sparse populations are removed less often.
- Raise **`chemo_yield`**. Vent life is the bootstrap; if it can't hold on,
  nothing else follows.
- Lower **`tolerance_cost`**, **`reproduction_cost`** and
  **`dispersal_cost`**. Every trait divides energy; when costs are too high,
  no genome breaks even.
- Raise **`dispersal_rate`**, or lower **`min_migrant_factor`**, so
  populations can reach new tiles and refill empty ones.
- Check **plates**: high `vent_decay_per_myr` with few ridges starves vent life.

## If one species takes over

- Narrow **`niche_width`**.
- Lower **`speciation_distance`**, or raise the mutation settings.
- Raise **`tolerance_cost`**. Generalists pay more, so specialists win locally.
- Lower **`size_advantage`**. Big bodies win competition; a lower value
  weakens that edge.
- Lower **`dispersal_rate`**. Isolation gives local species time to diverge.

## Bodies

All life is single-celled at first. A body needs cells that stay stuck together
when they divide (group **Bodies**):

- **`sticky_delay_years`** (1 billion): how long after the first microbe that
  becomes possible.
- **`sticky_chance`** (0.01): from then on, the chance that a new variant of a
  single-celled population has sticking cells. Its descendants always do.
- **`eater_sticky_chance`** (0.1) and **`predator_sticky_chance`** (0.5): the same chance
  for prey and for predator cells. Eaters are few, so at 0.01 hardly any animals form;
  predators are fewer still, and at 0.1 nearly all of them stay single-celled.
- **`eater_predator_chance`** (0.1): the chance that a single cell that starts to eat is a
  predator, which hunts other eaters. The rest are prey, which graze on mats, plants and
  other microbes. The role is permanent for all its descendants, also once they form bodies.
  Cells that do not live by eating become plants when they form a body.
- **`predator_cunning`** (0.5): how much more food predators catch than an equally built
  eater would. **`predator_tracking`** (0.75): the share of their migrating groups that
  head for the neighbouring place with the most prey. With both at 0 predator species last
  about 10 million years instead of about 30. Much higher values thin out the prey.
- **`lone_hunter_chance`** (0.1): the chance that a predator that forms a body is a lone hunter: twice as
  long as other predators, and never hunted. **`lone_hunter_strength`** (2) multiplies how
  well it hunts and competes; **`lone_hunter_appetite`** (2) is how much more food it needs.
  If as many are born, at an appetite of 1.5 they outweigh other predators; at 2.5 they soon die out.

`eater_predator_chance` and `lone_hunter_chance` are the chances at birth, not the mix alive later: selection decides who lasts, and
predators stay few because they need animals to eat. `tools/roles_headless.gd` checks the
roles and prints who is alive.

Lineages without it cannot grow past a single cell. To see animals sooner in a test
run, lower the delay: `--set sticky_delay_years=0.0`.

## Eating and animals

Consumers live off the other life on their tile (group **Eating**):

- **`hetero_yield`**: how good a plain eater is at it. With skill *s* it supports
  *s / (1 + s)* times its food's biomass, so eaters never outweigh their food.
  Oxygen multiplies the skill. 0 switches eating off.
- **`hetero_threshold`** / **`hetero_full`**: the heterotrophy gene at which
  eating starts to work and works fully. Raise them to make eaters appear later.
- **`hunt_yield`**: how well meat feeds a hunter (diet gene 1) compared with
  grazing (diet gene 0). Hunters need grazers to live on.
- **`grazing_pressure`**: how much being eaten costs the prey;
  **`grazing_defence`**: how much of that a full shell or spikes prevent.
- **`hetero_size_bonus`** / **`hetero_mobility_bonus`**: extra skill for big
  complex-celled bodies, and for a front end and limbs. These push eaters toward
  animal bodies. The front-end bonus works from the first many-celled bodies on
  (a few mm), which is what makes worms common.

- **`engulfing_chance_per_myr`**, **`engulfing_host_eukaryote`**: how often, and in how
  complex a cell, eaters arise. It takes a jump: a half-eater does worse than
  either way of life, so small mutations rarely get there.
- **`body_plan_jump`**: share of a many-celled eater's mutants whose symmetry
  rises, or whose segments or limbs change, in one step. This is what turns blobs into jellies,
  worms and swimmers in good time; selection keeps what works.
- **`eater_rarity`**: eaters are few by nature, so their numbers count for more when
  populations are compared by size (being crowded out, mutating, settling on a full
  tile). At 0 they keep dying out.

The headless run prints `eaters` (species living by eating), `animals` (those with
many-celled bodies) and `eater mass` (their share of all biomass; about 5-10% is
healthy). Grazers thin out the first photosynthesisers, so oxygen builds up more
slowly than with eating switched off.

## Photosynthesis and land

- **`photo_threshold`** / **`photo_full`** set how much light photosynthesis
  needs. A lower threshold makes it appear sooner.
- **`photo_yield`** compared with **`chemo_yield`** decides how much
  photosynthesis pays off. It needs to beat chemosynthesis away from vents.
- Land is hard on purpose: dryness, UV and the habitat gene all count against
  it. To make land easier, lower **`uv_base`**, lower
  **`uv_tolerance_cost`**, or raise **`coast_moisture_hops`**. Land
  colonisation is rare with the defaults.

### Land colonisation pressure

Cells are nudged toward the shore (group **Land colonisation**, each knob 0 = off):

- **`shore_bonus`**: capacity bonus in the tidal shallows and wet beaches.
- **`tidal_habitat_slack`**: across the shore band (habitat 0.3-0.7) a habitat
  mismatch is forgiven, so sea and land genomes both live on a beach.
- **`tidal_uv_exposure`**: tidal flats get a share of land UV, so UV tolerance
  and pigment pay off in the shallows before life ever steps ashore.
- **`land_pioneer_pull`**: crowded populations send migrants to their most
  landward neighbour.
- **`land_mutation_bias`**: mutants born crowded on a shore lean toward the
  neighbouring land's habitat, moisture and UV. Selection still decides.

Check with `life_headless.gd` over about 1.1 Gyr (`--ticks 11000`): the
"most landward habitat gene" line rises from ~0.38 to ~0.55, and species in the
shallows (`medium=1`) go from 15 to 26. Land stays sparse until photosynthesis
and an ozone layer arrive.

## Body plan and species descriptions

Symmetry, segments, limbs and pigment density are genes under selection (the
**Body plan** group in the config). Their effects fade in with body size
(**`body_gate_lo`** / **`body_gate_hi`**), so microbes are unaffected:

- Pigment: **`pigment_uv_shield`** blocks UV, **`pigment_light_cost`** costs
  photosynthesis (dark under strong UV, pale in dim light).
- **`segment_size_relief`** makes being big cheaper, **`symmetry_dispersal_relief`**
  makes dispersal cheaper, **`limb_land_bonus`** / **`limb_sea_cost`** reward limbs
  on land and penalise them in open water, and **`body_upkeep`** charges for
  elaborate bodies. Setting all of them to 0 switches the body plan off.

### Body features

Eight more genes add body parts: **spikes, wings, fangs, a long neck, a shell,
horns, a tail** and **insulation** (scales, then feathers, then fur). They use
the same size gate as the body plan, each pays for itself differently, and they
show up in the species text, the 2D pictures and the 3D viewer (bilateral
animals). The **Body features** group in the config holds the numbers:

| Gene | Benefit | Cost |
|---|---|---|
| Spikes | `spike_defence`: competitive weight | upkeep |
| Shell | `shell_defence` weight, `shell_uv_shield` blocks UV | `shell_growth_cost` slows growth |
| Horns | `horn_defence`: competitive weight | upkeep |
| Fangs | `fang_bite` weight and `fang_energy_bonus` capacity, both scaled by the heterotroph share | upkeep (wasted on non-consumers) |
| Wings | `wing_land_bonus` capacity on land, `wing_dispersal_relief` cheaper dispersal | `wing_sea_cost` drag in open water |
| Long neck | `neck_reach_bonus` capacity on land | upkeep |
| Tail | `tail_sea_bonus` capacity in open water | `tail_land_cost` on land |
| Insulation | `coat_swing_relief` softens seasonal temperature swings | `coat_heat_cost` overheating in warm places |

**`feature_upkeep`** charges every body for the features it carries. Set a
benefit to 0 to switch that feature's effect off. Like the body plan, these genes
start at 0 and stay near it until bodies get big, so use the lowered gate above
to see them evolve.

#### Thirty more features

A second batch of 30 genes is table-driven: each is one row of `LIST` in
`scripts/life/body_features.gd`, which holds its wording, where and how it is
drawn, and what it does. Edit a row to retune or rename a feature.

- **Defence and attack:** claws, tusks, stinger, venom glands, crest, pincers, barbs, digging claws
- **Water and air:** webbed feet, flippers, gills, lungs, filter mouth, tentacles
- **Senses:** antennae, compound eyes, echolocation, electric organ, bioluminescence
- **Climate and survival:** dorsal sail, blubber, big ears, thick hide, water-storing hump, hibernation, sealed skin, symbiotic algae
- **Body:** camouflage, trunk, prehensile tail

Each gene adds to shared channels (competitive weight, energy, capacity on land
or in the sea, cold, heat, dryness, UV, growth, seasonal swing). Costs are
negative energy entries. **`trait_strength`** scales all 30 at once (0 switches
them off). These genes take a fixed 15% share of mutations
(`Genome.FEATURE_MUTATION_SHARE`), so adding more of them doesn't slow down the
ecological genes.

With the defaults, the first many-celled animals appear after roughly 1.1 to 1.8 Gyr
and life hardly leaves the sea, so before that these genes stay near zero and
descriptions stay microbial. To see body plans sooner, lower the gate (e.g.
`--set body_gate_lo=0.05,body_gate_hi=0.25`) or make size and land easier.

Describing life never changes it: `species_traits.gd` uses no simulation
randomness, so checksums are the same with or without it. Print a species'
profile and its ancestors with
`godot --headless -s tools/life_headless.gd -- --ticks 5500 --lineage deep`
(`top` = largest living species, or give a species id). `--prompt ID` prints
the AI prompt. The run also prints how many living species fall in each trait tier.

## Step size and the clock

Growth, dispersal and die-off are defined per **reference tick**
(`reference_tick_years`, 100,000 years) and converted for other tick lengths, and
the `*_interval_ticks` settings count reference ticks of evolution time. At the
reference step results are identical to the old fixed-tick engine.

In the app, `adaptive_step` picks the tick length from the clock speed (about
`target_tick_seconds` of viewing per tick, between `min_years_per_tick` and
`max_years_per_tick`, 2 Myr), so at slow speeds life follows the clock closely and at
high speeds the step grows to 2 Myr. A tick longer than the crust may move in
one step (about 1.45 Myr) takes the plates in equal sub-steps. Headless, a 2 Myr
tick costs about 115 ms once life has spread, so 5 Gyr takes about 5 minutes of
compute; in the app the evolution share of each frame (`frame_budget_ms`, 16 ms)
sets the real speed. Headless runs use the fixed `years_per_tick`.

**Coarse plates at speed.** Ticks longer than the crust may move in one step
(about 1.45 Myr) would need several plate sub-steps. Instead `plate_max_substeps`
(1) caps them and `plate_coarse_years` (4 Myr) spaces plate steps further apart,
so continents drift in rougher jumps at high clock speeds (a 2 Myr tick costs
about 75 ms instead of 120 ms). Set both to 0 for the exact, slower behavior.
Ticks of 1.45 Myr or less are unaffected.

**Catching up.** Years that don't fit in the frame budget are kept as a backlog.
When life is more than `catch_up_ticks` (2) ticks behind the clock, ticks grow with
the backlog, up to `catch_up_max_years_per_tick` (20 Myr). A long tick costs about as
much as a short one, so ticks settle at the length the machine needs, and life stays
within a few ticks of the clock. Meanwhile the app also raises the frame budget from
`frame_budget_ms` (16) towards `catch_up_budget_ms` (26) while frames stay under 37 ms.

Ticks over 2 Myr (`FULL_DETAIL_TICKS`) make up for the steps they skip: mutations are
bigger, migrants move several tiles, and rare events get all the chances they missed.
They remain an approximation. On the default seed at 1,400 Myr, 2 Myr ticks gave 341
species and biomass 166; 8 Myr ticks gave 602 species and biomass 106 (before the limit on
new species below): life spreads more slowly. At 20 Myr/s with only 4 ms per
frame, ticks averaged 8-11 Myr and life stayed under 2 seconds of viewing behind.

**New species in long ticks.** A speciation pass stands for all the years since the last
one, so its new species are dated evenly over those years instead of all branching off the
family tree at one instant. In ticks over 2 Myr at most `catch_up_split_share_per_myr`
(1%) of the living species, and always up to `catch_up_split_min_per_myr` (0.5), split off
per million years; the rest wait for a later pass. On the default seed with fixed 20 Myr
ticks, that gave 291 species at 1,400 Myr (740 without the limit) and never more than
134 new ones per tick. Raise the share for a bushier tree at high speed.

Lower `catch_up_max_years_per_tick` to 2e6 for finer evolution that may fall behind.
From 100,000 years a second, disasters are drawn in batches ten times a second.

Check that no years are lost and that life catches up with (`--budget 5` imitates a
slower machine):

```bash
godot --headless -s tools/life_headless.gd -- --clock 1e7 --frames 600
```

Mutation scales with the step too: when `mutation_rate_per_myr * years` exceeds
one event per population, up to four events happen in a tick
(`MAX_MUTATIONS_PER_TICK`). Without this, long steps lose most of their
mutation and diversity collapses. Measured on the default seed (600 Myr):
0.1 Myr steps give 119 species (eff 18) in 205 s, 1 Myr steps 90 (eff 27) in
52 s, 2 Myr steps 174 (eff 30) in 21 s; at 2,000 Myr, 0.1 Myr steps take 909 s
and 2 Myr steps 106 s with more species and more body-plan variety.

Other step sizes follow the reference run only roughly (a different step is a
different random history); compare several seeds before trusting one run.

## Species cap and speed

- **`max_species`** (2000, was 200). With the old default of 200 the cap was reached around
  450–500 Myr. After that, near-identical species merge (within
  **`cap_merge_distance`**). A higher cap costs CPU: tick time grows with
  species count.
- **`slots_per_tile`** (6). This is how many populations a tile can hold. It
  is the biggest single cost in the hot loop.
- **`speciation_interval_ticks`** and **`environment_interval_ticks`** control
  how often the expensive passes run.

## Plates

- **`plate_count`** and **`plate_speed_*`** set how fast basins open and
  close. Splitting and joining continents drives speciation by isolation.
- **`collision_uplift_km_per_myr`**, **`erosion_per_myr`** and
  **`slope_smoothing_per_myr`** together set mountain height. Check them with
  `tools/plates_headless.gd`.
- Set **`plates_enabled`** to false to freeze the terrain. This makes runs
  cheaper and easier to compare.
