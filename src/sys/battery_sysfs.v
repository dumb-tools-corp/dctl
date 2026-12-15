module sys

import common

import math
import os

struct HistPoint {
	ts    i64
	pct   f64
	state int
}

struct Interval {
	start i64
	end   i64
}

struct BootRec {
	index       i64
	first_entry i64
	last_entry  i64
}

struct BatteryLimit {
	supported            bool
	kind                 string
	path                 string
	enabled              bool
	limit                int
	writable             bool
	calibration_supported bool
}

struct SysfsBattery {
	present    bool
	full_wh    f64
	design_wh  f64
	health     int
	cycles     int
	power_w    f64
	capacity   int
	status     string
}

fn sysfs_trim(path string) string {
	return (os.read_file(path) or { '' }).trim_space()
}

fn first_battery() string {
	base := '/sys/class/power_supply'
	if !os.exists(base) {
		return ''
	}
	for name in common.list_dir_sorted(base) {
		if name.starts_with('BAT') && os.is_dir(os.join_path(base, name)) {
			return os.join_path(base, name)
		}
	}
	return ''
}

fn read_battery_sysfs() SysfsBattery {
	bat := first_battery()
	if bat == '' {
		return SysfsBattery{
			health: 100
			status: 'Unknown'
		}
	}
	voltage_now := common.leading_i64(sysfs_trim(os.join_path(bat, 'voltage_now')), 0)
	voltage_design := common.leading_i64(sysfs_trim(os.join_path(bat, 'voltage_min_design')), 0)
	voltage := if voltage_now > 0 { voltage_now } else { voltage_design }

	mut full := 0.0
	mut design := 0.0
	energy_full := common.leading_i64(sysfs_trim(os.join_path(bat, 'energy_full')), 0)
	if energy_full > 0 {
		full = f64(energy_full) / 1_000_000.0
		ed := common.leading_i64(sysfs_trim(os.join_path(bat, 'energy_full_design')), 0)
		design = if ed > 0 { f64(ed) / 1_000_000.0 } else { full }
	} else {
		charge_full := common.leading_i64(sysfs_trim(os.join_path(bat, 'charge_full')), 0)
		charge_design := common.leading_i64(sysfs_trim(os.join_path(bat, 'charge_full_design')), 0)
		ref := if voltage_design > 0 {
			voltage_design
		} else if voltage_now > 0 {
			voltage_now
		} else {
			i64(11_400_000)
		}
		full = f64(charge_full) * f64(ref) / 1e12
		design = if charge_design > 0 { f64(charge_design) * f64(ref) / 1e12 } else { full }
	}

	mut health := 100
	if design > 0.1 && full > 0.1 {
		health = int(math.round(full / design * 100.0))
		health = if health < 1 { 1 } else if health > 100 { 100 } else { health }
	}

	mut power := 0.0
	power_now := common.leading_i64(sysfs_trim(os.join_path(bat, 'power_now')), 0)
	if power_now > 0 {
		power = f64(power_now) / 1_000_000.0
	} else {
		cur := common.leading_i64(sysfs_trim(os.join_path(bat, 'current_now')), 0)
		power = f64(if cur < 0 { -cur } else { cur }) * f64(voltage) / 1e12
	}

	mut status := sysfs_trim(os.join_path(bat, 'status'))
	if status == '' {
		status = 'Unknown'
	}
	return SysfsBattery{
		present:   true
		full_wh:   round1(full)
		design_wh: round1(design)
		health:    health
		cycles:    int(common.leading_i64(sysfs_trim(os.join_path(bat, 'cycle_count')), 0))
		power_w:   round1(power)
		capacity:  int(common.leading_i64(sysfs_trim(os.join_path(bat, 'capacity')), 0))
		status:    status
	}
}

fn read_battery_limit() BatteryLimit {
	acer := '/sys/bus/wmi/drivers/acer-wmi-battery/health_mode'
	if os.exists(acer) {
		return BatteryLimit{
			supported:             true
			kind:                  'acer'
			path:                  acer
			enabled:               sysfs_trim(acer) == '1'
			limit:                 80
			writable:              os.is_writable(acer)
			calibration_supported: os.exists('/sys/bus/wmi/drivers/acer-wmi-battery/calibration_mode')
		}
	}
	bat := first_battery()
	if bat != '' {
		thresh := os.join_path(bat, 'charge_control_end_threshold')
		if os.exists(thresh) {
			v := int(common.leading_i64(sysfs_trim(thresh), 100))
			return BatteryLimit{
				supported: true
				kind:      'threshold'
				path:      thresh
				enabled:   v > 0 && v <= 85
				limit:     if v > 0 && v <= 100 { v } else { 80 }
				writable:  os.is_writable(thresh)
			}
		}
	}
	return BatteryLimit{
		limit: 80
	}
}

fn round1(v f64) f64 {
	return math.round(v * 10.0) / 10.0
}

