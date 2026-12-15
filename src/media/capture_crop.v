module media

import common

import math
import os
import rand

struct Dims {
	w int
	h int
}

fn get_image_dimensions(path string) ?Dims {
	mut f := os.open(path) or { return none }
	mut buf := []u8{len: 24}
	n := f.read_bytes_into(0, mut buf) or { 0 }
	f.close()
	if n >= 24 && buf[0] == 0x89 && buf[1] == 0x50 && buf[2] == 0x4e && buf[3] == 0x47
		&& buf[12] == `I` && buf[13] == `H` && buf[14] == `D` && buf[15] == `R` {
		w := (int(buf[16]) << 24) | (int(buf[17]) << 16) | (int(buf[18]) << 8) | int(buf[19])
		h := (int(buf[20]) << 24) | (int(buf[21]) << 16) | (int(buf[22]) << 8) | int(buf[23])
		if w > 0 && h > 0 {
			return Dims{
				w: w
				h: h
			}
		}
	}
	if common.command_exists('magick') {
		if d := identify_dims('magick', path) {
			return d
		}
	}
	if common.command_exists('identify') {
		if d := identify_dims('identify', path) {
			return d
		}
	}
	return none
}

fn identify_dims(tool string, path string) ?Dims {
	r := common.capture_stdout_timeout([tool, 'identify', '-format', '%w %h', path], 3000)
	if r.exit_code != 0 {
		return none
	}
	parts := r.output.split(' ')
	if parts.len < 2 {
		return none
	}
	w := int(common.leading_i64(parts[0], 0))
	h := int(common.leading_i64(parts[1], 0))
	if w > 0 && h > 0 {
		return Dims{
			w: w
			h: h
		}
	}
	return none
}

fn ensure_parent(path string) {
	abs := os.abs_path(path)
	parent := os.dir(abs)
	if parent != '' && parent != '.' {
		os.mkdir_all(parent, mode: 0o755) or {}
	}
}


fn copy_png_to_clipboard(path string) {
	data := os.read_file(path) or { return }
	if data == '' {
		return
	}
	rt := common.user_runtime_dir()
	tmp := os.join_path(rt, 'dctl-clip-${os.getpid()}-${rand.u32()}.png')
	os.write_file(tmp, data) or { return }
	common.run_silent(['sh', '-c', 'wl-copy -t image/png < ${os.quoted_path(tmp)}'])
	os.rm(tmp) or {}
}


pub fn cmd_annotate_image(args []string) int {
	if args.len < 1 {
		return 2
	}
	if args[0] == 'crop' {
		return run_annotate_crop(args[1..])
	}
	if args[0] == 'annotate' {
		return run_annotate_draw(args[1..])
	}
	return 2
}

fn run_annotate_crop(args []string) int {
	mut src := ''
	mut out_path := ''
	mut x := 0.0
	mut y := 0.0
	mut w := 0.0
	mut h := 0.0
	mut logical_w := 0.0
	mut logical_h := 0.0
	mut do_copy := false
	mut i := 0
	for i < args.len {
		a := args[i]
		if a == '--src' && i + 1 < args.len {
			src = args[i + 1]
			i += 2
			continue
		}
		if a == '--out' && i + 1 < args.len {
			out_path = args[i + 1]
			i += 2
			continue
		}
		if a == '--x' && i + 1 < args.len {
			x = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--y' && i + 1 < args.len {
			y = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--w' && i + 1 < args.len {
			w = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--h' && i + 1 < args.len {
			h = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--logical-w' && i + 1 < args.len {
			logical_w = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--logical-h' && i + 1 < args.len {
			logical_h = args[i + 1].f64()
			i += 2
			continue
		}
		if a == '--copy' {
			do_copy = true
			i++
			continue
		}
		i++
	}
	if src == '' || out_path == '' {
		return 2
	}
	dims := get_image_dimensions(src) or { return 1 }
	ensure_parent(out_path)
	sx := if logical_w > 0.0 { f64(dims.w) / logical_w } else { 1.0 }
	sy := if logical_h > 0.0 { f64(dims.h) / logical_h } else { 1.0 }
	x1 := clamp_i(int(math.round(x * sx)), 0, dims.w - 1)
	y1 := clamp_i(int(math.round(y * sy)), 0, dims.h - 1)
	x2 := common.imax(x1 + 1, common.imin(dims.w, int(math.round((x + w) * sx))))
	y2 := common.imax(y1 + 1, common.imin(dims.h, int(math.round((y + h) * sy))))
	cw := x2 - x1
	ch := y2 - y1
	tool := common.magick_tool()
	rc := common.run_silent([tool, src, '-crop', '${cw}x${ch}+${x1}+${y1}', '+repage',
		'PNG24:' + out_path])
	if rc != 0 {
		return 1
	}
	if do_copy {
		copy_png_to_clipboard(out_path)
	}
	print('{"path": ${common.json_str(out_path)}, "width": ${cw}, "height": ${ch}}\n')
	return 0
}

