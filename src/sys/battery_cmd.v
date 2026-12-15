module sys

import common

import math
import strings
import time

pub fn cmd_battery_history(_ []string) int {
	now := time.unix_now()
	sys := read_battery_sysfs()
	limit := read_battery_limit()

	path := upower_battery_path()
	history := read_history(path)
	window_start := now - 86400

	mut points := []HistPoint{}
	for p in history {
		if p.ts > now + 60 {
			continue
		}
		if p.pct == 0.0 && p.state == 0 {
			continue
		}
		points << p
	}

	sleep := read_sleep_spans(window_start, now)
	boots := read_boot_spans(window_start, now)

	mut awake := []Interval{}
	if boots.len > 0 {
		awake = subtract_intervals(boots, sleep)
	} else {
		awake = subtract_intervals([Interval{
			start: window_start
			end:   now
		}], sleep)
		mut gaps := []Interval{}
		for i in 1 .. points.len {
			gap := points[i].ts - points[i - 1].ts
			if gap >= 2700 {
				gaps << Interval{
					start: points[i - 1].ts
					end:   points[i].ts
				}
			}
		}
		awake = subtract_intervals(awake, gaps)
	}
	awake = merge_intervals(awake)
	mut screen_on := i64(math.round(overlap_seconds(awake, window_start, now)))
	if screen_on < 0 {
		screen_on = 0
	} else if screen_on > 86400 {
		screen_on = 86400
	}

	// Used percentage from descending discharge samples.
	mut used := 0.0
	for i in 1 .. points.len {
		prev := points[i - 1]
		cur := points[i]
		if prev.state != 2 || cur.state != 2 {
			continue
		}
		mut dt_min := f64(cur.ts - prev.ts) / 60.0
		if dt_min < 0.5 {
			dt_min = 0.5
		}
		drop := prev.pct - cur.pct
		if drop > 0.0 && drop <= math.max(4.0, dt_min * 3.0) {
			used += drop
		}
	}
	if sys.status == 'Discharging' && points.len > 0 {
		last := points[points.len - 1]
		if last.state == 2 && f64(sys.capacity) < last.pct {
			drop := last.pct - f64(sys.capacity)
			if drop <= 15.0 {
				used += drop
			}
		}
	}

	first_hour := now - (now % 3600) - 23 * 3600
	mut buckets := []string{}
	mut last_known := false
	mut last_pct := 0.0
	mut last_state := 0
	for idx in 0 .. 24 {
		start := first_hour + i64(idx) * 3600
		end := start + 3600
		mut bucket_points := []HistPoint{}
		for p in points {
			if p.ts >= start && p.ts < end {
				bucket_points << p
			}
		}
		mut level := 0.0
		mut charging := false
		mut plugged := false
		mut has_data := false
		if bucket_points.len > 0 {
			mut sorted := bucket_points.clone()
			sorted.sort_with_compare(fn (a &HistPoint, b &HistPoint) int {
				if a.pct < b.pct {
					return -1
				}
				if a.pct > b.pct {
					return 1
				}
				return 0
			})
			level = sorted[sorted.len / 2].pct
			has_data = true
			for p in bucket_points {
				if p.state == 1 {
					charging = true
				}
				if p.state == 1 || p.state == 4 || p.state == 5 {
					plugged = true
				}
			}
			lp := bucket_points[bucket_points.len - 1]
			last_known = true
			last_pct = lp.pct
			last_state = lp.state
		} else if idx == 23 {
			level = f64(sys.capacity)
			charging = sys.status == 'Charging'
			plugged = sys.status == 'Charging' || sys.status == 'Full' || sys.status == 'Not charging'
			has_data = true
		} else if last_known {
			level = last_pct
			charging = last_state == 1
			plugged = last_state == 1 || last_state == 4 || last_state == 5
			has_data = true
		}
		active := idx == 23 || overlap_seconds(awake, start, end) / 3600.0 >= 0.25
		mut lv := int(math.round(level))
		if lv < 0 {
			lv = 0
		} else if lv > 100 {
			lv = 100
		}
		buckets << '{"hour":"${hour_label(start)}","level":${lv},"active":${active},"charging":${charging},"plugged":${plugged},"hasData":${has_data}}'
	}

	calibration := sys.present && sys.design_wh > 0.1 && sys.health < 95 && (limit.enabled
		|| (limit.supported && sys.cycles > 0 && sys.cycles <= 120 && sys.health <= 92))

	mut sb := strings.new_builder(1024)
	sb.write_string('{"sysfs":{"present":${sys.present},"energyFullWh":${sys.full_wh:.1f},')
	sb.write_string('"energyDesignWh":${sys.design_wh:.1f},"healthPercent":${sys.health},')
	sb.write_string('"calibrationSuspected":${calibration},"cycleCount":${sys.cycles},')
	sb.write_string('"powerWatts":${sys.power_w:.1f},"capacity":${sys.capacity},')
	sb.write_string('"status":${common.json_str(sys.status)}},')
	sb.write_string('"limit":{"supported":${limit.supported},"kind":${common.json_str(limit.kind)},')
	sb.write_string('"path":${common.json_str(limit.path)},"enabled":${limit.enabled},"limit":${limit.limit},')
	sb.write_string('"writable":${limit.writable},"calibrationSupported":${limit.calibration_supported}},')
	sb.write_string('"history":[')
	for i, b in buckets {
		if i > 0 {
			sb.write_string(',')
		}
		sb.write_string(b)
	}
	sb.write_string('],"screenOnSeconds":${screen_on},')
	sb.write_string('"usedPercent":${int(math.round(used))}}\n')
	print(sb.str())
	return 0
}
