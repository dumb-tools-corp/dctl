module media

import common

import os

fn awww_pick(base string, monitor string) string {
	if !os.is_dir(base) {
		return ''
	}
	mut best := ''
	mut best_mtime := i64(-9_223_372_036_854_775_808)
	for sub_name in common.list_dir_sorted(base) {
		sub := os.join_path(base, sub_name)
		if !os.is_dir(sub) {
			continue
		}
		if monitor != '' {
			cand := os.join_path(sub, monitor)
			if os.is_file(cand) {
				st := os.stat(cand) or { continue }
				if st.mtime > best_mtime {
					best_mtime = st.mtime
					best = cand
				}
			}
		} else {
			for fname in os.ls(sub) or { []string{} } {
				cand := os.join_path(sub, fname)
				if !os.is_file(cand) {
					continue
				}
				st := os.stat(cand) or { continue }
				if st.mtime > best_mtime {
					best_mtime = st.mtime
					best = cand
				}
			}
		}
	}
	return best
}

fn find_awww_cache_file(monitor string) string {
	base := common.expand_home('~/.cache/awww')
	mut cache_file := awww_pick(base, monitor)
	if cache_file == '' && monitor != '' {
		cache_file = awww_pick(base, '')
	}
	return cache_file
}

fn wallpaper_from_awww(monitor string) string {
	cache_file := find_awww_cache_file(monitor)
	if cache_file != '' {
		data := os.read_file(cache_file) or { '' }
		mut i := 0
		for i < data.len {
			if data[i] == `/` {
				mut j := i
				for j < data.len {
					c := data[j]
					if c < 0x20 || c == 0x7f {
						break
					}
					j++
				}
				cand := data[i..j].trim_space()
				if cand.len > 1 && os.is_file(cand) {
					return real_or(cand)
				}
			}
			i++
		}
	}

	for tool in ['awww', 'swww'] {
		if !common.command_exists(tool) {
			continue
		}
		r := common.capture_stdout_timeout([tool, 'query'], 1500)
		if r.exit_code != 0 {
			continue
		}
		mut fallback := ''
		for line in r.output.split('\n') {
			pos := line.index('image: ') or { continue }
			val := line[pos + 7..].trim_space()
			canon := if os.exists(val) { real_or(val) } else { val }
			if monitor != '' && (line.contains('": ${monitor}:"') || line.starts_with('${monitor}:')) {
				return canon
			}
			if fallback == '' && os.is_file(val) {
				fallback = canon
			}
		}
		if fallback != '' {
			return fallback
		}
	}
	return ''
}

