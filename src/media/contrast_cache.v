module media

import common

import json2
import os

struct RegionStat {
	id      string
	is_light bool
	score   f64
	luma    f64
	spread  f64
	busy    bool
	split   bool
}

struct ContrastSpec {
mut:
	monitor  string
	screen_w f64 = 1600.0
	screen_h f64 = 900.0
	wallpaper string
	regions  []RegionSpec
}

struct RegionSpec {
mut:
	id string
	x  f64
	y  f64
	w  f64 = 1.0
	h  f64 = 1.0
}

fn any_f64(v json2.Any, dflt f64) f64 {
	return match v {
		f64 { v }
		f32 { f64(v) }
		i64 { f64(v) }
		int { f64(v) }
		i32 { f64(v) }
		i16 { f64(v) }
		i8 { f64(v) }
		u64 { f64(v) }
		u32 { f64(v) }
		u16 { f64(v) }
		u8 { f64(v) }
		else { dflt }
	}
}

fn any_string(v json2.Any, dflt string) string {
	return match v {
		string { v }
		else { dflt }
	}
}

fn real_or(path string) string {
	rp := os.real_path(path)
	if rp != '' {
		return rp
	}
	return path
}

// file_mtime_ns returns st_mtim as nanoseconds. V's os.Stat only exposes whole
// seconds, so use coreutils stat for the exact stamp used in the cache key.
fn file_mtime_ns(path string) i64 {
	r := common.capture_stdout_timeout(['stat', '-c', '%.9Y', '--', path], 2000)
	if r.exit_code != 0 {
		return 0
	}
	s := r.output.trim_space()
	dot := s.index('.') or { -1 }
	sec := common.leading_i64(s, 0)
	if dot < 0 {
		return sec * 1_000_000_000
	}
	frac := s[dot + 1..]
	mut ns := i64(0)
	for i in 0 .. 9 {
		d := if i < frac.len && frac[i] >= `0` && frac[i] <= `9` { i64(frac[i] - `0`) } else { i64(0) }
		ns = ns * 10 + d
	}
	return sec * 1_000_000_000 + ns
}

fn luma_cache_dir() string {
	rt := os.getenv('XDG_RUNTIME_DIR')
	dir := if rt != '' {
		os.join_path(rt, 'qs-wp-luma')
	} else {
		'/tmp/qs-wp-luma-${os.getuid()}'
	}
	os.mkdir_all(dir, mode: 0o700) or {}
	os.chmod(dir, 0o700) or {}
	return dir
}

fn ppm_parse(data string, want_w int, want_h int) ?[]u8 {
	mut idx := 0
	mut tokens := []string{}
	for tokens.len < 4 {
		// skip whitespace and comments
		for idx < data.len {
			c := data[idx]
			if c == ` ` || c == `\t` || c == `\n` || c == `\r` || c == 0x0b || c == 0x0c {
				idx++
			} else if c == `#` {
				for idx < data.len && data[idx] != `\n` {
					idx++
				}
			} else {
				break
			}
		}
		if idx >= data.len {
			return none
		}
		start := idx
		for idx < data.len {
			c := data[idx]
			if c == ` ` || c == `\t` || c == `\n` || c == `\r` || c == 0x0b || c == 0x0c {
				break
			}
			idx++
		}
		tokens << data[start..idx]
	}
	if tokens.len != 4 || tokens[0] != 'P6' {
		return none
	}
	w := common.parse_int_safe(tokens[1]) or { return none }
	h := common.parse_int_safe(tokens[2]) or { return none }
	if w <= 0 || h <= 0 || w != want_w || h != want_h {
		return none
	}
	// Consume exactly one whitespace byte after the maxval token.
	if idx >= data.len {
		return none
	}
	idx++
	need := w * h * 3
	if data.len - idx < need {
		return none
	}
	return data[idx..idx + need].bytes()
}

fn valid_luma_cache(path string, cw int, ch int) ?[]u8 {
	st := os.stat(path) or { return none }
	if !os.is_file(path) {
		return none
	}
	if i64(st.size) <= i64(cw * ch * 3) {
		return none
	}
	data := os.read_file(path) or { return none }
	return ppm_parse(data, cw, ch)
}

fn prune_luma_cache(dir string, keep string) {
	mut files := []string{}
	for name in os.ls(dir) or { []string{} } {
		if name.ends_with('.ppm') {
			p := os.join_path(dir, name)
			if os.is_file(p) {
				files << p
			}
		}
	}
	if files.len <= 10 {
		return
	}
	files.sort_with_compare(fn (a &string, b &string) int {
		sa := os.stat(a) or { os.Stat{} }
		sb := os.stat(b) or { os.Stat{} }
		if sa.mtime != sb.mtime {
			return if sa.mtime > sb.mtime { -1 } else { 1 }
		}
		return 0
	})
	keep_norm := os.norm_path(keep)
	for i := 8; i < files.len; i++ {
		if os.norm_path(files[i]) == keep_norm {
			continue
		}
		os.rm(files[i]) or {}
	}
}

fn write_luma_cache(dir string, key string, cw int, ch int, rgb []u8) string {
	cache_path := os.join_path(dir, key + '.ppm')
	header := 'P6\n${cw} ${ch}\n255\n'
	common.atomic_write_bytes(cache_path, header + rgb.bytestr(), false, 0o644)
	prune_luma_cache(dir, cache_path)
	return cache_path
}

fn decode_luma(wp string, cw int, ch int) ?[]u8 {
	dir := luma_cache_dir()
	key := cache_key_hex('${wp}|${os.stat(wp) or { os.Stat{} }.size}|${file_mtime_ns(wp)}|${cw}x${ch}')
	cache_path := os.join_path(dir, key + '.ppm')
	if rgb := valid_luma_cache(cache_path, cw, ch) {
		return rgb
	}

	tool := if common.command_exists('magick') {
		'magick'
	} else if common.command_exists('convert') {
		'convert'
	} else {
		''
	}
	if tool != '' {
		argv := [tool, wp + '[0]', '-auto-orient', '-resize', '${cw}x${ch}^', '-gravity',
			'center', '-extent', '${cw}x${ch}', '-depth', '8', 'ppm:-']
		r := common.capture_stdout_timeout(argv, 5000)
		if r.exit_code == 0 {
			if rgb := ppm_parse(r.output, cw, ch) {
				write_luma_cache(dir, key, cw, ch, rgb)
				return rgb
			}
		}
	}

	if common.command_exists('ffmpeg') {
		argv := ['ffmpeg', '-v', 'error', '-i', wp, '-frames:v', '1', '-vf',
			'scale=${cw}:${ch}:force_original_aspect_ratio=increase,crop=${cw}:${ch}', '-f',
			'rawvideo', '-pix_fmt', 'rgb24', 'pipe:1']
		r := common.capture_stdout_timeout(argv, 5000)
		need := cw * ch * 3
		if r.exit_code == 0 && r.output.len >= need {
			rgb := r.output[..need].bytes()
			write_luma_cache(dir, key, cw, ch, rgb)
			return rgb
		}
	}
	return none
}

