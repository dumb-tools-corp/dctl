module core

import media

import common

import os
import rand
import time

const shader_2700 = '#version 300 es\nprecision mediump float;\nin vec2 v_texcoord;\nuniform sampler2D tex;\nout vec4 fragColor;\n\nvoid main() {\n    vec4 c = texture(tex, v_texcoord);\n    c.rgb *= vec3(1.0, 0.72, 0.46);\n    fragColor = c;\n}\n'

const shader_3400 = '#version 300 es\nprecision mediump float;\nin vec2 v_texcoord;\nuniform sampler2D tex;\nout vec4 fragColor;\n\nvoid main() {\n    vec4 c = texture(tex, v_texcoord);\n    c.rgb *= vec3(1.0, 0.82, 0.62);\n    fragColor = c;\n}\n'

const shader_4200 = '#version 300 es\nprecision mediump float;\nin vec2 v_texcoord;\nuniform sampler2D tex;\nout vec4 fragColor;\n\nvoid main() {\n    vec4 c = texture(tex, v_texcoord);\n    c.rgb *= vec3(1.0, 0.90, 0.78);\n    fragColor = c;\n}\n'

fn materialize_nightlight_shader(k int) string {
	mut tag := '3400k'
	mut src := shader_3400
	if k >= 3800 {
		tag = '4200k'
		src = shader_4200
	} else if k <= 3000 {
		tag = '2700k'
		src = shader_2700
	}
	out_path := os.join_path(common.user_runtime_dir(), 'dshell-nightlight-${tag}.glsl')
	if !os.exists(out_path) {
		common.atomic_write_bytes(out_path, src, true, 0o644)
	}
	return out_path
}

fn escape_lua(s string) string {
	mut out := ''
	for c in s {
		if c == `\\` || c == `'` || c == `"` {
			out += '\\'
		}
		if c == `\r` {
			out += '\\r'
			continue
		}
		if c == `\n` {
			out += '\\n'
			continue
		}
		out += c.ascii_str()
	}
	return out
}

// nightlight <on <kelvin> | off | shader-path <kelvin>>
pub fn cmd_nightlight(args []string) int {
	if args.len < 1 {
		eprintln('usage: dctl nightlight <on <kelvin> | off | shader-path <kelvin>>')
		return 2
	}
	mode := args[0]
	clear_lua := "hl.config({ decoration = { screen_shader = '' } })"

	if mode == 'shader-path' {
		k := if args.len >= 2 { common.parse_kelvin(args[1]) } else { 3400 }
		println(materialize_nightlight_shader(k))
		return 0
	}
	if mode == 'off' {
		common.run_silent(['pkill', '-x', 'hyprsunset'])
		common.run_silent(['hyprctl', 'eval', clear_lua])
		return 0
	}
	if mode == 'on' {
		k := if args.len >= 2 { common.parse_kelvin(args[1]) } else { 3400 }
		if common.command_exists('hyprsunset') {
			common.run_silent(['pkill', '-x', 'hyprsunset'])
			for _ in 0 .. 6 {
				if common.run_silent(['pgrep', '-x', 'hyprsunset']) != 0 {
					break
				}
				time.sleep(50 * time.millisecond)
			}
			common.run_silent(['hyprctl', 'eval', clear_lua])
			// Detached spawn; the C++ version used execlp, which leaves this
			// process replaced by hyprsunset. A detached child is equivalent for
			// callers and lets dctl return.
			os.exec(['sh', '-c', 'hyprsunset -t ${k} >/dev/null 2>&1 &'])
			return 0
		}
		shader := materialize_nightlight_shader(k)
		set_lua := "hl.config({ decoration = { screen_shader = '${escape_lua(shader)}' } })"
		common.run_silent(['hyprctl', 'eval', set_lua])
		return 0
	}
	eprintln('usage: dctl nightlight <on <kelvin> | off | shader-path <kelvin>>')
	return 2
}

// annotate-ops <ops_json> <editor_path>
pub fn cmd_annotate_ops(args []string) int {
	if args.len < 2 {
		eprintln('usage: dctl annotate-ops <ops_json> <editor_path>')
		return 2
	}
	ops_json := args[0]
	editor_path := args[1]
	ops_file := os.join_path(common.user_runtime_dir(), 'qs_annotate_ops_${os.getpid()}_${rand.u32()}')
	os.write_file(ops_file, ops_json) or { return 1 }
	rc := media.cmd_annotate_image(['annotate', '--src', editor_path, '--out', editor_path,
		'--ops-json', ops_file, '--copy'])
	os.rm(ops_file) or {}
	return rc
}

fn json_id(line string) ?i64 {
	s := line.trim_space()
	if !s.starts_with('{') {
		return none
	}
	idx := s.index('"id"') or { return none }
	mut rest := s[idx + 4..].trim_left(' \t')
	if rest == '' || rest[0] != `:` {
		return none
	}
	rest = rest[1..].trim_left(' \t')
	mut i := 0
	mut neg := false
	if i < rest.len && rest[i] == `-` {
		neg = true
		i++
	}
	mut n := i64(0)
	mut digits := 0
	for i < rest.len && rest[i] >= `0` && rest[i] <= `9` {
		n = n * 10 + i64(rest[i] - `0`)
		i++
		digits++
	}
	if digits == 0 {
		return none
	}
	return if neg { -n } else { n }
}

// tail-jsonl <path> <offset> [max_chunk_bytes]
pub fn cmd_tail_jsonl(args []string) int {
	if args.len < 2 {
		eprintln('usage: dctl tail-jsonl <path> <offset> [max_chunk_bytes]')
		return 2
	}
	path := common.expand_home(args[0])
	mut off := args[1].i64()
	mut max_chunk := i64(65536)
	if args.len >= 3 {
		if mc := common.parse_int_safe(args[2]) {
			if mc > 0 {
				max_chunk = i64(if mc < 1024 { 1024 } else if mc > 1048576 { 1048576 } else { mc })
			}
		}
	}

	st := os.stat(path) or {
		println('META 0 0')
		return 0
	}
	if !os.is_file(path) {
		println('META 0 0')
		return 0
	}
	size := i64(st.size)

	if off < 0 {
		start := if size > 16384 { size - 16384 } else { 0 }
		mut f := os.open(path) or {
			println('META 0 0')
			return 0
		}
		mut buf := []u8{len: int(size - start)}
		n := f.read_bytes_into(u64(start), mut buf) or { 0 }
		f.close()
		chunk := buf[..n].bytestr()
		mut last_id := i64(0)
		lines := chunk.split('\n')
		for i := lines.len - 1; i >= 0; i-- {
			line := lines[i]
			if line.trim_space() == '' {
				continue
			}
			if id := json_id(line) {
				last_id = id
				break
			}
		}
		println('INIT ${size} ${last_id}')
		return 0
	}

	if size < off {
		off = size - max_chunk
		if off < 0 {
			off = 0
		}
	} else if size - off > max_chunk {
		off = size - max_chunk
	}
	if size == off {
		println('META ${size} 0')
		return 0
	}

	mut f := os.open(path) or {
		println('META 0 0')
		return 0
	}
	read_len := int(if size - off < max_chunk { size - off } else { max_chunk })
	mut buf := []u8{len: read_len}
	n := f.read_bytes_into(u64(off), mut buf) or { 0 }
	f.close()
	raw := buf[..n].bytestr()
	new_off := off + i64(n)
	println('META ${new_off} 1')
	for line in raw.split('\n') {
		s := line.trim_space()
		if s != '' {
			println(s)
		}
	}
	return 0
}

