module core

import common

import os
import strings

pub fn cmd_atomic_write(args []string) int {
	if args.len < 1 || common.trim(args[0]) == '' {
		eprintln('usage: dctl atomic-write <target_path> [mode_octal]')
		return 2
	}

	mut has_mode := false
	mut mode := u32(0o644)
	if args.len >= 2 && common.trim(args[1]) != '' {
		m := common.parse_octal_safe(args[1]) or {
			eprintln('invalid mode: ${args[1]}')
			return 2
		}
		mode = m
		has_mode = true
	}

	mut sb := strings.new_builder(4096)
	mut inp := os.stdin()
	mut buf := []u8{len: 8192}
	for {
		n := inp.read(mut buf) or { break }
		if n <= 0 {
			break
		}
		sb.write(buf[..n]) or {
			eprintln('atomic-write: stdin read error')
			return 1
		}
	}
	payload := sb.str()

	if !common.atomic_write_bytes(common.expand_home(args[0]), payload, has_mode, mode) {
		eprintln('atomic-write: failed writing ${args[0]}')
		return 1
	}
	return 0
}

struct ClipItem {
	path   string
	is_file bool
}

fn parse_clip_candidates(raw string) []ClipItem {
	mut out := []ClipItem{}
	mut seen := map[string]bool{}
	for line in raw.split('\n') {
		mut s := line.trim_space()
		for s.len > 0 && (s.starts_with('"') || s.starts_with("'")) {
			s = s[1..]
		}
		for s.len > 0 && (s.ends_with('"') || s.ends_with("'")) {
			s = s[..s.len - 1]
		}
		if s == '' || s.starts_with('#') || s == 'copy' || s == 'cut' {
			continue
		}

		if s.starts_with('file://') {
			rest := s[7..]
			slash := rest.index('/') or { -1 }
			if slash < 0 {
				continue
			}
			s = common.url_decode(rest[slash..])
		} else if !s.starts_with('/') && s != '~' && !s.starts_with('~/') {
			continue
		}

		s = common.expand_home(s)
		if !os.exists(s) {
			continue
		}
		mut norm := os.norm_path(s)
		for norm.len > 1 && norm.ends_with('/') {
			norm = norm[..norm.len - 1]
		}
		if norm in seen {
			continue
		}
		seen[norm] = true
		out << ClipItem{
			path:    norm
			is_file: !os.is_dir(norm)
		}
	}
	return out
}

// clipboard-folders [--parse <arg>...]
pub fn cmd_clipboard_folders(args []string) int {
	mut items := []ClipItem{}
	if args.len >= 1 && args[0] == '--parse' {
		mut parts := []string{cap: args.len - 1}
		for i in 1 .. args.len {
			parts << args[i]
		}
		items = parse_clip_candidates(parts.join('\n'))
	} else {
		mimes := [
			'x-special/gnome-copied-files',
			'text/uri-list',
			'text/plain;charset=utf-8',
			'text/plain',
		]
		for mime in mimes {
			r := common.capture_timeout(['wl-paste', '--no-newline', '--type', mime], 1500)
			if r.exit_code == 0 && r.output.trim_space() != '' {
				candidate := parse_clip_candidates(r.output)
				if candidate.len > 0 {
					items = candidate.clone()
					break
				}
			}
		}
	}

	mut sb := strings.new_builder(128)
	sb.write_string('{"paths":[')
	for i, item in items {
		if i > 0 {
			sb.write_string(',')
		}
		sb.write_string(common.json_str(item.path))
	}
	sb.write_string('],"items":[')
	for i, item in items {
		if i > 0 {
			sb.write_string(',')
		}
		sb.write_string('{"path":${common.json_str(item.path)},"isFile":${item.is_file}}')
	}
	sb.write_string(']}\n')
	print(sb.str())
	return 0
}

