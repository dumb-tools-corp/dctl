module core

import common

import os

fn write_sysfs_val(path string, val string) bool {
	if os.is_writable(path) {
		os.write_file(path, val + '\n') or { return false }
		return true
	}
	rc := common.run_silent(['pkexec', '/bin/sh', '-c', 'printf "%s\\n" "$1" > "$2"', '_', val, path])
	return rc == 0
}

fn find_battery_threshold() string {
	base := '/sys/class/power_supply'
	if !os.exists(base) {
		return ''
	}
	mut fallback := ''
	for name in common.list_dir_sorted(base) {
		dir := os.join_path(base, name)
		if !os.is_dir(dir) {
			continue
		}
		if common.read_file_trimmed(os.join_path(dir, 'type')) != 'Battery' {
			continue
		}
		thresh := os.join_path(dir, 'charge_control_end_threshold')
		if !os.exists(thresh) {
			continue
		}
		mut scope := common.read_file_trimmed(os.join_path(dir, 'scope')).to_lower()
		if scope == '' {
			scope = 'system'
		}
		if scope != 'device' {
			return thresh
		}
		if fallback == '' {
			fallback = thresh
		}
	}
	return fallback
}

// battery-limit [get|on|off|1|0|true|false]
pub fn cmd_battery_limit(args []string) int {
	action := if args.len >= 1 { args[0] } else { 'get' }
	acer_path := '/sys/bus/wmi/drivers/acer-wmi-battery/health_mode'

	if os.exists(acer_path) {
		if action == 'get' {
			println(common.read_file_trimmed(acer_path))
			return 0
		}
		if action == 'on' || action == '1' || action == 'true' {
			if !write_sysfs_val(acer_path, '1') {
				return 1
			}
			actual := common.read_file_trimmed(acer_path)
			println(actual)
			return if actual == '1' { 0 } else { 1 }
		}
		if action == 'off' || action == '0' || action == 'false' {
			if !write_sysfs_val(acer_path, '0') {
				return 1
			}
			actual := common.read_file_trimmed(acer_path)
			println(actual)
			return if actual == '0' { 0 } else { 1 }
		}
		eprintln('Usage: dctl battery-limit {get|on|off}')
		return 2
	}

	thresh := find_battery_threshold()
	if thresh != '' && os.exists(thresh) {
		if action == 'get' {
			cur := common.parse_int_safe(common.read_file_trimmed(thresh)) or { 100 }
			println(if cur <= 85 { '1' } else { '0' })
			return 0
		}
		if action == 'on' || action == '1' || action == 'true' {
			if !write_sysfs_val(thresh, '80') {
				return 1
			}
			cur := common.parse_int_safe(common.read_file_trimmed(thresh)) or { 100 }
			ok := cur <= 85
			println(if ok { '1' } else { '0' })
			return if ok { 0 } else { 1 }
		}
		if action == 'off' || action == '0' || action == 'false' {
			if !write_sysfs_val(thresh, '100') {
				return 1
			}
			cur := common.parse_int_safe(common.read_file_trimmed(thresh)) or { 0 }
			ok := cur >= 95
			println(if ok { '0' } else { '1' })
			return if ok { 0 } else { 1 }
		}
		eprintln('Usage: dctl battery-limit {get|on|off}')
		return 2
	}

	eprintln('unsupported')
	return 1
}

fn is_discharging() bool {
	base := '/sys/class/power_supply'
	if !os.exists(base) {
		return false
	}
	mut saw_battery := false
	for name in common.list_dir_sorted(base) {
		dir := os.join_path(base, name)
		if !os.is_dir(dir) {
			continue
		}
		if common.read_file_trimmed(os.join_path(dir, 'type')) == 'Battery' {
			saw_battery = true
			status := common.read_file_trimmed(os.join_path(dir, 'status'))
			if status == 'Discharging' {
				return true
			}
			if status == 'Charging' || status == 'Full' {
				return false
			}
		}
	}
	if !saw_battery {
		return false
	}
	for name in common.list_dir_sorted(base) {
		dir := os.join_path(base, name)
		if !os.is_dir(dir) {
			continue
		}
		if common.read_file_trimmed(os.join_path(dir, 'type')) == 'Mains' {
			if common.read_file_trimmed(os.join_path(dir, 'online')) == '1' {
				return false
			}
		}
	}
	return true
}

// acquire_pid_lock is a native replacement for flock(LOCK_EX|LOCK_NB): the lock
// file records the owner pid and stale locks from dead processes are replaced.
fn acquire_pid_lock(path string) bool {
	if os.exists(path) {
		old := common.read_file_trimmed(path)
		if pid := common.parse_int_safe(old) {
			if pid > 0 && os.exists('/proc/${pid}') {
				return false
			}
		}
	}
	os.write_file(path, '${os.getpid()}\n') or { return false }
	return true
}

// graceful-sleep [--dry-run] [--force]
pub fn cmd_graceful_sleep(args []string) int {
	mut dry_run := false
	mut force := false
	for a in args {
		if a == '--dry-run' {
			dry_run = true
		} else if a == '--force' {
			force = true
		}
	}

	lock_path := os.join_path(common.user_runtime_dir(), 'quickshell-battery-sleep.lock')
	if !acquire_pid_lock(lock_path) {
		return 0
	}
	defer {
		os.rm(lock_path) or {}
	}

	if !force && !is_discharging() {
		return 0
	}
	if dry_run {
		println('Dry run: would sync disk buffers and run systemctl suspend (keeping all apps open).')
		return 0
	}
	common.run_silent(['sync'])
	if !force && !is_discharging() {
		return 0
	}
	return common.run_sync(['systemctl', 'suspend'])
}

