module core

import common

import os
import strings
import time

fn fmt_size(n i64) string {
	units := ['B', 'KB', 'MB', 'GB', 'TB']
	mut v := f64(if n < 0 { 0 } else { n })
	for i in 0 .. 5 {
		if v < 1024.0 || i == 4 {
			if i == 0 {
				return '${v:.0f}${units[i]}'
			}
			return '${v:.1f}${units[i]}'
		}
		v /= 1024.0
	}
	return '0B'
}

struct PeekEntry {
	mtime  i64
	name   string
	path   string
	is_dir bool
	size   i64
}

// folder-peek <dir> [limit]
pub fn cmd_folder_peek(args []string) int {
	empty := '{"ok":false,"total":0,"items":[]}\n'
	if args.len < 1 || args[0] == '' {
		print(empty)
		return 0
	}
	dir := common.expand_home(args[0])
	mut limit := 8
	if args.len >= 2 {
		if parsed := common.parse_int_safe(args[1]) {
			limit = if parsed < 1 { 1 } else if parsed > 64 { 64 } else { parsed }
		}
	}
	if !os.is_dir(dir) {
		print(empty)
		return 0
	}

	mut rows := []PeekEntry{}
	for name in os.ls(dir) or { []string{} } {
		if name == '' || name.starts_with('.') {
			continue
		}
		full := os.join_path(dir, name)
		st := os.stat(full) or { continue }
		rows << PeekEntry{
			mtime:  st.mtime
			name:   name
			path:   full
			is_dir: os.is_dir(full)
			size:   i64(st.size)
		}
	}

	total := rows.len
	rows.sort_with_compare(fn (a &PeekEntry, b &PeekEntry) int {
		if a.mtime != b.mtime {
			return if a.mtime > b.mtime { -1 } else { 1 }
		}
		if a.name < b.name {
			return -1
		}
		if a.name > b.name {
			return 1
		}
		return 0
	})
	if rows.len > limit {
		rows = rows[..limit]
	}

	now := time.unix_now()
	mut sb := strings.new_builder(256)
	sb.write_string('{"ok":true,"total":${total},"items":[')
	for i, r in rows {
		if i > 0 {
			sb.write_string(',')
		}
		mut age := ''
		d := if now > r.mtime { now - r.mtime } else { 0 }
		if d < 60 {
			age = 'now'
		} else if d < 3600 {
			age = '${d / 60}m'
		} else if d < 86400 {
			age = '${d / 3600}h'
		} else if d < 86400 * 30 {
			age = '${d / 86400}d'
		} else {
			age = '${d / (86400 * 30)}mo'
		}
		meta := if r.is_dir { 'Folder' } else { fmt_size(r.size) } + ' · ${age}'
		sb.write_string('{"name":${common.json_str(r.name)},"path":${common.json_str(r.path)},"isDir":${r.is_dir},"meta":${common.json_str(meta)}}')
	}
	sb.write_string(']}\n')
	print(sb.str())
	return 0
}
