extends RefCounted
## Planetary chemistry: ocean carbonate equilibria and the methane budget.
##
## Ocean carbonate system (CO2 + H2O <-> H2CO3 <-> HCO3- <-> CO3 2-)
##   Henry's law   [CO2aq] = KH(T) * pCO2             (colder water holds more)
##   K1 = [H+][HCO3-]/[CO2aq],  K2 = [H+][CO3 2-]/[HCO3-]   (seawater values)
##   alkalinity    Alk = [HCO3-] + 2 [CO3 2-]          (charge balance, borate ignored)
## Given pCO2, temperature and alkalinity this gives the pH and the dissolved
## inorganic carbon (DIC). The sea holds ~30x more carbon than the air, so it
## soaks up most of a CO2 pulse (volcanoes, impacts) and releases CO2 as it
## warms. Over geological time, carbonate precipitation and dissolution pull
## the carbonate ion toward saturation with calcite ("carbonate compensation"),
## so the alkalinity relaxes toward the value that keeps [CO3 2-] at CO3_SAT.
##
## Methane
##   Sources: serpentinisation and volcanoes (abiotic), methanogens (life that
##   neither breathes oxygen nor makes it), and wetlands once plants cover land.
##   Sink: oxidation by hydroxyl radicals. Without oxygen CH4 lives ~10,000
##   years; with Earth's air about 9. The lifetime is far shorter than any
##   evolution tick, so the amount follows its steady state, S * tau.
##
## Not modelled: ocean layering and circulation, borate and other buffers,
## calcium supply, carbonate burial as a carbon sink (the weathering
## thermostat in biosphere.gd stands in for it), methane clathrates, and the
## carbon and oxygen the methane itself consumes.

const KH25 := 0.0283           ## mol/(L atm), CO2 in seawater at 25 °C
const KH_DLOG := 2400.0        ## d ln KH / d(1/T)
const PK1_25 := 5.84           ## Seawater (S = 35) first dissociation constant at 25 °C
const PK2_25 := 8.92
const PK1_SLOPE := -0.0112     ## pK per kelvin
const PK2_SLOPE := -0.0150
## Carbonate ion (mol/L) in sea water kept near calcite saturation by
## carbonate compensation: Earth's surface sea at pH ~8.1.
const CO3_SAT := 2.4e-4
const P_STD := 101325.0        ## Pa per atm
const M_AIR := 0.029           ## kg/mol
const OCEAN_MIN_K := 271.5
const OCEAN_MAX_K := 400.0


# --- Ocean carbonate system -----------------------------------------------------

static func kh(t_k: float) -> float:
	return KH25 * exp(KH_DLOG * (1.0 / t_k - 1.0 / 298.15))


static func k1(t_k: float) -> float:
	return pow(10.0, -(PK1_25 + PK1_SLOPE * (t_k - 298.15)))


static func k2(t_k: float) -> float:
	return pow(10.0, -(PK2_25 + PK2_SLOPE * (t_k - 298.15)))


## Dissolved CO2 (mol/L) in equilibrium with a partial pressure (atm).
static func co2_aq(pco2_atm: float, t_k: float) -> float:
	return kh(t_k) * maxf(pco2_atm, 1.0e-12)


## 1/[H+] for a given alkalinity (eq/L): positive root of
## 2 K1K2 c x² + K1 c x - Alk = 0.
static func _inv_h(pco2_atm: float, alk: float, t_k: float) -> float:
	var c := co2_aq(pco2_atm, t_k)
	var a := 2.0 * k1(t_k) * k2(t_k) * c
	var b := k1(t_k) * c
	return (-b + sqrt(b * b + 4.0 * a * maxf(alk, 1.0e-9))) / (2.0 * a)


## pH of the sea for a CO2 partial pressure (atm), temperature (K) and alkalinity (eq/L).
static func ph(pco2_atm: float, alk: float, t_k: float) -> float:
	return log(_inv_h(pco2_atm, alk, t_k)) / log(10.0)


## Dissolved inorganic carbon (mol/L): CO2 + HCO3- + CO3 2-.
static func dic(pco2_atm: float, alk: float, t_k: float) -> float:
	var c := co2_aq(pco2_atm, t_k)
	var x := _inv_h(pco2_atm, alk, t_k)
	return c * (1.0 + k1(t_k) * x + k1(t_k) * k2(t_k) * x * x)


## The alkalinity that carbonate compensation settles on: the one that holds
## [CO3 2-] at CO3_SAT while the air has this pCO2.
static func alk_saturated(pco2_atm: float, t_k: float) -> float:
	var c := co2_aq(pco2_atm, t_k)
	var x := sqrt(CO3_SAT / (k1(t_k) * k2(t_k) * c))
	return k1(t_k) * c * x + 2.0 * CO3_SAT


## Moles of gas in the whole atmosphere.
static func air_moles(pressure_atm: float, radius_m: float, gravity: float) -> float:
	return pressure_atm * P_STD * 4.0 * PI * radius_m * radius_m / (maxf(gravity, 0.1) * M_AIR)


## Total carbon (mol) held by the air and the sea together.
## frac: CO2 mole fraction of the air; sea_l: litres of ocean.
static func total_carbon(frac: float, pressure_atm: float, alk: float, t_k: float,
		air_mol: float, sea_l: float) -> float:
	return frac * air_mol + dic(frac * pressure_atm, alk, t_k) * sea_l


## The CO2 mole fraction of the air that holds `total_mol` of carbon between
## air and sea at temperature t_k (the carbon in the sea rises with pCO2, so
## the total is monotonic and a bisection finds it).
static func partition(total_mol: float, pressure_atm: float, alk: float, t_k: float,
		air_mol: float, sea_l: float) -> float:
	var lo := -12.0   # log10 of the fraction
	var hi := 0.0
	for _i in 48:
		var mid := 0.5 * (lo + hi)
		var f := pow(10.0, mid)
		if total_carbon(f, pressure_atm, alk, t_k, air_mol, sea_l) < total_mol:
			lo = mid
		else:
			hi = mid
	return pow(10.0, 0.5 * (lo + hi))


## Ocean temperature (K) from the global mean surface temperature.
static func sea_temperature(t_global_k: float) -> float:
	return clampf(t_global_k, OCEAN_MIN_K, OCEAN_MAX_K)


# --- Methane --------------------------------------------------------------------

## Lifetime (years) of methane against oxidation, falling steeply with O2.
static func ch4_lifetime_years(o2_percent: float, anoxic_years: float, o2_half: float) -> float:
	return anoxic_years / (1.0 + maxf(o2_percent, 0.0) / maxf(o2_half, 1.0e-6))
