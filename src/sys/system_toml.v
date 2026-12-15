module sys

import common

import os

fn toml_value_end(lines []string, start int) int {
	// Returns the exclusive index of the last line belonging to the value that
	// starts on `start`. Handles multi-line arrays and triple-quoted strings.
	line := lines[start]
	eq := line.index('=') or { return start + 1 }
	val := line[eq + 1..].trim_space()
	if val.starts_with('[') {
		mut depth := 0
		mut in_quote := u8(0)
		mut i := start
		for i < lines.len {
			mut j := 0
			text := if i == start { val } else { lines[i] }
			for j < text.len {
				c := text[j]
				if in_quote != 0 {
					if in_quote == `"` && c == `\\` {
						j += 2
						continue
					}
					if c == in_quote {
						in_quote = 0
					}
					j++
					continue
				}
				if c == `"` || c == `'` {
					in_quote = c
				} else if c == `#` {
					break
				} else if c == `[` {
					depth++
				} else if c == `]` {
					depth--
					if depth == 0 {
						return i + 1
					}
				}
				j++
			}
			i++
		}
		return lines.len
	}
	if val.starts_with('"""') || val.starts_with("'''") {
		delim := val[..3]
		mut i := start
		first := if val.len > 3 { val[3..] } else { '' }
		if first.contains(delim) {
			return start + 1
		}
		i++
		for i < lines.len {
			if lines[i].contains(delim) {
				return i + 1
			}
			i++
		}
		return lines.len
	}
	return start + 1
}

fn update_toml_key(section string, key string, raw_value string) {
	xdg_cfg := os.getenv('XDG_CONFIG_HOME')
	cfg_path := if xdg_cfg != '' {
		os.join_path(xdg_cfg, 'dsearch', 'config.toml')
	} else {
		common.expand_home('~/.config/dsearch/config.toml')
	}
	os.mkdir_all(os.dir(cfg_path), mode: 0o755) or {}
	if !os.exists(cfg_path) {
		common.run_silent(['dsearch', 'config', 'init'])
	}
	text := os.read_file(cfg_path) or { '' }
	mut lines := text.split('\n')

	mut sec_idx := -1
	for i, line in lines {
		t := line.trim_space()
		if t.starts_with('[' + section + ']') {
			after := t[section.len + 2..].trim_space()
			if after == '' || after.starts_with('#') {
				sec_idx = i
				break
			}
		}
	}

	if sec_idx < 0 {
		mut out := text
		if out != '' && !out.ends_with('\n') {
			out += '\n'
		}
		out += '\n[${section}]\n${key} = ${raw_value}\n'
		common.atomic_write_bytes(cfg_path, out, false, 0o644)
		return
	}

	mut sec_end := lines.len
	for i in sec_idx + 1 .. lines.len {
		if lines[i].starts_with('[') {
			sec_end = i
			break
		}
	}

	mut key_idx := -1
	for i in sec_idx + 1 .. sec_end {
		t := lines[i].trim_left(' \t')
		if t.starts_with(key) {
			rest := t[key.len..]
			trimmed := rest.trim_left(' \t')
			if trimmed.starts_with('=') {
				key_idx = i
				break
			}
		}
	}

	if key_idx >= 0 {
		end := toml_value_end(lines, key_idx)
		mut new_lines := []string{}
		new_lines << lines[..key_idx]
		new_lines << '${key} = ${raw_value}'
		new_lines << lines[end..]
		lines = new_lines.clone()
	} else {
		lines.insert(sec_idx + 1, '${key} = ${raw_value}')
	}
	common.atomic_write_bytes(cfg_path, lines.join('\n'), false, 0o644)
}

fn sanitize_extensions(val string) []string {
	mut clean := []string{}
	mut cur := ''
	mut seen := map[string]bool{}
	for c in val {
		if c == `[` || c == `]` || c == `"` || c == `'` || c == `,` || c == ` ` || c == `\t`
			|| c == `\n` || c == `\r` {
			if cur != '' {
				mut e := cur.trim_left('.')
				e = e.to_lower()
				if e != '' && e !in seen {
					seen[e] = true
					clean << e
				}
				cur = ''
			}
		} else {
			cur += c.ascii_str()
		}
	}
	if cur != '' {
		mut e := cur.trim_left('.')
		e = e.to_lower()
		if e != '' && e !in seen {
			seen[e] = true
			clean << e
		}
	}
	return clean
}

pub fn cmd_dsearch_settings(args []string) int {
	if args.len < 1 || args[0] == 'get' {
		print(dsearch_effective_json())
		return 0
	}
	if args[0] == 'toml-set' && args.len >= 3 {
		dotted := args[1]
		dot := dotted.last_index('.') or { -1 }
		if dot <= 0 || dot + 1 >= dotted.len {
			eprintln('Invalid dotted key: ${dotted}')
			return 2
		}
		update_toml_key(dotted[..dot], dotted[dot + 1..], args[2])
		println('{"ok":true}')
		return 0
	}
	if args[0] == 'set' && args.len >= 3 {
		dotted := args[1]
		val := args[2]

		if dotted == 'search.excluded_extensions' {
			clean := sanitize_extensions(val)
			mut arr := '[]'
			if clean.len > 0 {
				arr = '[\n'
				for e in clean {
					arr += '    ' + common.json_str(e) + ',\n'
				}
				arr += ']'
			}
			update_toml_key('search', 'excluded_extensions', arr)
			print(dsearch_effective_json())
			return 0
		}

		r := common.capture_timeout(['dsearch', 'config', 'set', dotted, val], 10000)
		if r.exit_code != 0 {
			dot := dotted.last_index('.') or { -1 }
			if dot > 0 {
				section := dotted[..dot]
				key := dotted[dot + 1..]
				low := val.to_lower()
				mut toml_v := ''
				if low == 'true' || low == 'false' {
					toml_v = low
				} else if is_integer(val) {
					toml_v = val
				} else {
					toml_v = common.json_str(val)
				}
				update_toml_key(section, key, toml_v)
			}
		}
		print(dsearch_effective_json())
		return 0
	}
	return 1
}

// ============================================================================
// fetch-stocks <SYM1> [SYM2 ...]
// ============================================================================

