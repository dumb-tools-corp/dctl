module widget

import common

import os
import strings

fn read_proc_cpus() string {
	raw := os.read_file('/proc/stat') or { return '[]' }
	mut sb := strings.new_builder(256)
	sb.write_u8(`[`)
	mut first := true
	for ln in raw.split_into_lines() {
		if !ln.starts_with('cpu') {
			break
		}
		parts := ln.fields()
		if parts.len < 5 {
			continue
		}
		mut total := i64(0)
		for i := 1; i < parts.len; i++ {
			total += common.leading_i64(parts[i], 0)
		}
		idle := common.leading_i64(parts[4], 0) + if parts.len > 5 { common.leading_i64(parts[5], 0) } else { 0 }
		if !first {
			sb.write_u8(`,`)
		}
		first = false
		sb.write_string('{"key":${common.json_str(parts[0])},"total":${total},"idle":${idle}}')
	}
	sb.write_u8(`]`)
	return sb.str()
}

fn read_proc_mem() (i64, i64) {
	mut total := i64(0)
	mut avail := i64(0)
	raw := os.read_file('/proc/meminfo') or { return total, avail }
	for ln in raw.split_into_lines() {
		if ln.starts_with('MemTotal:') {
			total = common.leading_i64(ln[9..], 0)
		} else if ln.starts_with('MemAvailable:') {
			avail = common.leading_i64(ln[13..], 0)
		}
	}
	return total, avail
}

fn read_root_disk() (i64, i64) {
	r := common.capture_timeout(['df', '-B1', '/'], 2000)
	if r.exit_code != 0 {
		return 0, 0
	}
	lines := r.output.split_into_lines()
	if lines.len < 2 {
		return 0, 0
	}
	parts := lines[1].fields()
	if parts.len < 4 {
		return 0, 0
	}
	return common.leading_i64(parts[1], 0), common.leading_i64(parts[2], 0)
}

fn read_cpu_temp() int {
	zones := os.ls('/sys/class/thermal') or { return 0 }
	mut best := 0
	for z in zones {
		if !z.starts_with('thermal_zone') {
			continue
		}
		t_raw := common.read_file_trimmed('/sys/class/thermal/${z}/temp')
		mc := common.parse_int_safe(t_raw) or { continue }
		c := mc / 1000
		if c > 0 && c < 130 {
			ztype := common.read_file_trimmed('/sys/class/thermal/${z}/type').to_lower()
			if ztype.contains('x86_pkg') || ztype.contains('tctl') || ztype.contains('cpu') {
				return c
			}
			if best == 0 {
				best = c
			}
		}
	}
	return best
}

fn read_top_procs() string {
	r := common.capture_timeout(['ps', '-eo', 'comm=,%cpu=,%mem=', '--sort=-%cpu'], 2000)
	if r.exit_code != 0 {
		return '[]'
	}
	mut sb := strings.new_builder(256)
	sb.write_u8(`[`)
	mut count := 0
	for ln in r.output.split_into_lines() {
		parts := ln.fields()
		if parts.len < 3 {
			continue
		}
		if count > 0 {
			sb.write_u8(`,`)
		}
		sb.write_string('{"name":${common.json_str(parts[0])},"cpu":${common.json_str(parts[1])},"mem":${common.json_str(parts[2])}}')
		count++
		if count >= 4 {
			break
		}
	}
	sb.write_u8(`]`)
	return sb.str()
}

fn sub_widget_sys_stats(args []string) int {
	want_procs := '--procs' in args
	cpus := read_proc_cpus()
	mem_total, mem_avail := read_proc_mem()
	disk_total, disk_used := read_root_disk()
	load_fields := common.read_file_trimmed('/proc/loadavg').fields()
	load := if load_fields.len >= 3 {
		'${load_fields[0]} ${load_fields[1]} ${load_fields[2]}'
	} else {
		'0.00 0.00 0.00'
	}
	up_fields := common.read_file_trimmed('/proc/uptime').fields()
	uptime := if up_fields.len > 0 { common.leading_i64(up_fields[0].split('.')[0], 0) } else { i64(0) }
	temp_c := read_cpu_temp()
	mut sb := strings.new_builder(512)
	sb.write_string('{"ok":true,"cpus":${cpus},"memTotalKb":${mem_total},"memAvailKb":${mem_avail},')
	sb.write_string('"diskTotalBytes":${disk_total},"diskUsedBytes":${disk_used},')
	sb.write_string('"load":${common.json_str(load)},"uptimeSec":${uptime},"tempC":${temp_c}')
	if want_procs {
		sb.write_string(',"procs":${read_top_procs()}')
	}
	sb.write_u8(`}`)
	println(sb.str())
	return 0
}

pub fn cmd_widget(args []string) int {
	if args.len < 1 {
		eprintln('usage: dctl widget <register|scan|sync-builtins|migrate-legacy|list|get|approve|set-perm|set-status|remove|kv-get|kv-set|kv-clear|kv-dump|net|exec|host-exec|sys-stats> [args...]')
		return 2
	}
	action := args[0]
	rest := args[1..]
	return match action {
		'register' { sub_widget_register(rest) }
		'scan' { sub_widget_scan(rest, 'user') }
		'sync-builtins' { sub_widget_scan(rest, 'builtin') }
		'migrate-legacy' { sub_widget_migrate_legacy(rest) }
		'list' { sub_widget_list() }
		'get' { sub_widget_get(rest) }
		'approve' { sub_widget_approve(rest) }
		'set-perm' { sub_widget_set_perm(rest) }
		'set-status' { sub_widget_set_status(rest) }
		'remove' { sub_widget_remove(rest) }
		'kv-get' { sub_widget_kv_get(rest) }
		'kv-set' { sub_widget_kv_set(rest) }
		'kv-clear' { sub_widget_kv_clear(rest) }
		'kv-dump' { sub_widget_kv_dump(rest) }
		'net' { sub_widget_net(rest) }
		'exec' { sub_widget_exec_impl(rest, 'exec') }
		'host-exec' { sub_widget_exec_impl(rest, 'host_exec') }
		'sys-stats' { sub_widget_sys_stats(rest) }
		else {
			eprintln("dctl widget: unknown action '${action}'")
			2
		}
	}
}
