extends RefCounted
## Formatting helpers for durations, the simulation clock and time speeds.
##
## Calendar units are Earth-standard (86,400 s days, 365.25-day years) so the
## clock means the same thing whatever the planet's own day length is.

const MINUTE := 60.0
const HOUR := 3600.0
const DAY := 86400.0
const YEAR := 365.25 * DAY


## A duration such as a day length or orbital period: "23.9 h", "27.3 days".
static func duration(s: float) -> String:
	if is_inf(s):
		return "never (no spin)"
	if s < 2.0 * MINUTE:
		return "%.0f s" % s
	if s < HOUR:
		return "%.0f min" % (s / MINUTE)
	if s < 72.0 * HOUR:
		return "%.1f h" % (s / HOUR)
	if s < 3.0 * YEAR:
		return "%.1f days" % (s / DAY)
	return "%s years" % thousands(s / YEAR)


## The simulation clock, getting coarser as time goes on.
static func clock(s: float) -> String:
	if s < YEAR:
		var day := int(s / DAY)
		var rem := s - float(day) * DAY
		var h := int(rem / HOUR)
		var m := int((rem - h * HOUR) / MINUTE)
		var sec := int(rem - h * HOUR - m * MINUTE)
		return "Day %d  %02d:%02d:%02d" % [day, h, m, sec]
	var years := s / YEAR
	if years < 10000.0:
		var y := int(years)
		var d := int((s - float(y) * YEAR) / DAY)
		return "Year %s, day %d" % [thousands(y), d]
	if years < 1.0e6:
		return "Year %s" % thousands(years)
	if years < 1.0e9:
		return "%.3f million years" % (years / 1.0e6)
	return "%.4f billion years" % (years / 1.0e9)


## Simulated time per real second: "Real time (1:1)", "1 h / s", "12.5 kyr / s".
static func speed(sim_per_sec: float) -> String:
	if sim_per_sec < 1.05:
		return "Real time (1:1)"
	return "%s / s" % _span(sim_per_sec)


static func _span(s: float) -> String:
	if s < MINUTE:
		return "%.0f s" % s
	if s < HOUR:
		return _trim(s / MINUTE) + " min"
	if s < DAY:
		return _trim(s / HOUR) + " h"
	if s < YEAR:
		return _trim(s / DAY) + (" day" if s < 1.05 * DAY else " days")
	var y := s / YEAR
	if y < 1000.0:
		return _trim(y) + " yr"
	if y < 1.0e6:
		return _trim(y / 1000.0) + " kyr"
	return _trim(y / 1.0e6) + " Myr"


## 1 -> "1", 2.5 -> "2.5", 12.3 -> "12", 250 -> "250".
static func _trim(v: float) -> String:
	if v >= 10.0 or absf(v - roundf(v)) < 0.05:
		return str(int(roundf(v)))
	return "%.1f" % v


## A slow rate in metres per second shown per year: "3.8 cm/yr", "12 m/yr".
static func drift(m_per_s: float) -> String:
	var v := absf(m_per_s) * YEAR
	if v < 0.01:
		return "%.2f mm/yr" % (v * 1000.0)
	if v < 1.0:
		return "%.1f cm/yr" % (v * 100.0)
	if v < 1000.0:
		return "%.1f m/yr" % v
	return "%s km/yr" % thousands(v / 1000.0)


static func thousands(v: float) -> String:
	var s := str(int(round(v)))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		count += 1
		if count % 3 == 0 and i > 0 and s[i - 1] != "-":
			out = "," + out
	return out
