module media

import common

import json2
import math
import os

fn run_annotate_draw(args []string) int {
	mut src := ''
	mut out_path := ''
	mut ops_json_path := ''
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
		if a == '--ops-json' && i + 1 < args.len {
			ops_json_path = args[i + 1]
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
	if src == '' || out_path == '' || ops_json_path == '' {
		return 2
	}
	dims := get_image_dimensions(src) or { return 1 }
	ops_text := os.read_file(ops_json_path) or { return 1 }
	root := json2.decode[json2.Any](ops_text) or { return 1 }
	ops := match root {
		[]json2.Any { root }
		else { return 1 }
	}
	ensure_parent(out_path)
	iw := dims.w
	ih := dims.h
	font := pick_font()
	tool := common.magick_tool()
	mut argv := [tool, src]

	for raw_op in ops {
		op := json_obj_map(raw_op) or { continue }
		kind := common.obj_str(op, 'tool', '')
		raw_w := common.obj_num(op, 'width', 4.0)
		scale := math.max(1.0, f64(iw) / 900.0)
		stroke := common.imax(1, int(math.round(raw_w * scale)))
		col_hex := common.obj_str(op, 'color', '#ef4444')
		if kind == 'blur' {
			x1 := clamp_i(int(math.round(common.obj_num(op, 'x1', 0.0) * f64(iw))), 0, iw)
			y1 := clamp_i(int(math.round(common.obj_num(op, 'y1', 0.0) * f64(ih))), 0, ih)
			x2 := clamp_i(int(math.round(common.obj_num(op, 'x2', 0.0) * f64(iw))), 0, iw)
			y2 := clamp_i(int(math.round(common.obj_num(op, 'y2', 0.0) * f64(ih))), 0, ih)
			lx := common.imin(x1, x2)
			rx := common.imax(x1, x2)
			ty := common.imin(y1, y2)
			by := common.imax(y1, y2)
			rw := rx - lx
			rh := by - ty
			if rw >= 4 && rh >= 4 {
				pw := common.imax(2, rw / 14)
				ph := common.imax(2, rh / 14)
				argv << ['(', '+clone', '-crop', '${rw}x${rh}+${lx}+${ty}', '+repage', '-scale',
					'${pw}x${ph}!', '-sample', '${rw}x${rh}!', '-blur', '0x3', ')', '-geometry',
					'+${lx}+${ty}', '-composite']
			}
		} else if kind == 'rect' {
			x1 := common.obj_num(op, 'x1', 0.0) * f64(iw)
			y1 := common.obj_num(op, 'y1', 0.0) * f64(ih)
			x2 := common.obj_num(op, 'x2', 0.0) * f64(iw)
			y2 := common.obj_num(op, 'y2', 0.0) * f64(ih)
			lx := math.min(x1, x2)
			rx := math.max(x1, x2)
			ty := math.min(y1, y2)
			by := math.max(y1, y2)
			draw := 'rectangle ${lx:.2f},${ty:.2f} ${rx:.2f},${by:.2f}'
			argv << ['-fill', 'none', '-stroke', parse_rgba_css(col_hex, 255), '-strokewidth',
				'${stroke}', '-draw', draw]
		} else if kind == 'arrow' {
			x1 := common.obj_num(op, 'x1', 0.0) * f64(iw)
			y1 := common.obj_num(op, 'y1', 0.0) * f64(ih)
			x2 := common.obj_num(op, 'x2', 0.0) * f64(iw)
			y2 := common.obj_num(op, 'y2', 0.0) * f64(ih)
			col := parse_rgba_css(col_hex, 255)
			line := 'line ${x1:.2f},${y1:.2f} ${x2:.2f},${y2:.2f}'
			argv << ['-fill', 'none', '-stroke', col, '-strokewidth', '${stroke}', '-draw',
				line]
			ang := math.atan2(y2 - y1, x2 - x1)
			head := math.max(14.0, f64(stroke) * 4.2)
			pi := 3.14159265358979323846
			p1x := x2 + head * math.cos(ang + pi * 0.82)
			p1y := y2 + head * math.sin(ang + pi * 0.82)
			p2x := x2 + head * math.cos(ang - pi * 0.82)
			p2y := y2 + head * math.sin(ang - pi * 0.82)
			poly := 'polygon ${x2:.2f},${y2:.2f} ${p1x:.2f},${p1y:.2f} ${p2x:.2f},${p2y:.2f}'
			argv << ['-fill', col, '-stroke', 'none', '-draw', poly]
		} else if kind == 'pen' || kind == 'highlight' {
			pts := json_array(op['points'] or { json2.Any(json2.Null{}) })
			if pts.len < 2 {
				continue
			}
			alpha := if kind == 'highlight' { 105 } else { 255 }
			width := if kind == 'highlight' { stroke * 4 } else { stroke }
			mut poly := 'stroke-linecap round stroke-linejoin round polyline'
			for pv in pts {
				pt := json_array(pv)
				if pt.len < 2 {
					continue
				}
				px := any_f64(pt[0], 0.0) * f64(iw)
				py := any_f64(pt[1], 0.0) * f64(ih)
				poly += ' ${px:.2f},${py:.2f}'
			}
			argv << ['-fill', 'none', '-stroke', parse_rgba_css(col_hex, alpha), '-strokewidth',
				'${width}', '-draw', poly]
		} else if kind == 'text' {
			raw_txt := common.obj_str(op, 'text', '').trim_space()
			if raw_txt == '' {
				continue
			}
			mut txt := raw_txt.replace('%', '%%')
			if txt.starts_with('@') {
				txt = '\\' + txt
			}
			x := int(math.round(common.obj_num(op, 'x1', 0.0) * f64(iw)))
			y := int(math.round(common.obj_num(op, 'y1', 0.0) * f64(ih)))
			fsize := common.imax(16, int(math.round(f64(stroke) * 5.2)))
			baseline := y + fsize
			pos := '+${x}+${baseline}'
			col := parse_rgba_css(col_hex, 255)
			if font != '' {
				argv << ['-font', font]
			}
			argv << ['-pointsize', '${fsize}', '-stroke', 'rgba(0,0,0,0.75)', '-strokewidth',
				'3', '-fill', col, '-annotate', pos, txt]
			argv << ['-stroke', 'none', '-fill', col, '-annotate', pos, txt]
		}
	}
	argv << ['-alpha', 'remove', '-alpha', 'off', 'PNG24:' + out_path]
	rc := common.run_silent(argv)
	if rc != 0 {
		return 1
	}
	if do_copy {
		copy_png_to_clipboard(out_path)
	}
	print('{"path": ${common.json_str(out_path)}, "width": ${iw}, "height": ${ih}}\n')
	return 0
}

// ---------------------------------------------------------------------------
// capture-prep
// ---------------------------------------------------------------------------

