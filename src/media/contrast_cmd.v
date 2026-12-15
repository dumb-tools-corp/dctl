module media

import common

import json2
import math
import os
import strings

pub fn cmd_wallpaper_contrast(args []string) int {
	if args.len >= 1 && args[0] == '--cache-file' {
		monitor := if args.len >= 2 { args[1] } else { '' }
		println(find_awww_cache_file(monitor))
		return 0
	}

	mut raw := ''
	if args.len >= 2 && args[0] == '--spec' {
		raw = args[1]
	} else {
		raw = os.read_file('/dev/stdin') or { '' }
	}
	if raw.trim_space() == '' {
		raw = '{}'
	}
	root := json2.decode[json2.Any](raw) or {
		print('{"ok": false, "error": "invalid json"}\n')
		return 0
	}
	obj := match root {
		map[string]json2.Any { root }
		else {
			print('{"ok": false, "error": "invalid json"}\n')
			return 0
		}
	}

	mut spec := ContrastSpec{}
	if v := obj['monitor'] {
		spec.monitor = any_string(v, '')
	}
	if v := obj['screenW'] {
		spec.screen_w = any_f64(v, 1600.0)
	}
	if v := obj['screenH'] {
		spec.screen_h = any_f64(v, 900.0)
	}
	if v := obj['wallpaper'] {
		spec.wallpaper = any_string(v, '').trim_space()
	}
	if spec.screen_w < 100.0 {
		spec.screen_w = 100.0
	}
	if spec.screen_h < 100.0 {
		spec.screen_h = 100.0
	}
	if v := obj['regions'] {
		regions := match v {
			[]json2.Any { v }
			else { []json2.Any{} }
		}
		for rv in regions {
			robj := match rv {
				map[string]json2.Any { rv }
				else { continue }
			}
			mut rs := RegionSpec{}
			if idv := robj['id'] {
				rs.id = any_string(idv, '')
			}
			if rs.id == '' {
				continue
			}
			if xv := robj['x'] {
				rs.x = any_f64(xv, 0.0)
			}
			if yv := robj['y'] {
				rs.y = any_f64(yv, 0.0)
			}
			if wv := robj['w'] {
				rs.w = any_f64(wv, 1.0)
			}
			if hv := robj['h'] {
				rs.h = any_f64(hv, 1.0)
			}
			spec.regions << rs
		}
	}

	// Resolve the wallpaper path.
	mut wp := spec.wallpaper
	if wp != '' && os.is_file(wp) {
		wp = real_or(wp)
	} else {
		wp = wallpaper_from_awww(spec.monitor)
	}
	if wp == '' || !os.is_file(wp) {
		out_wp := if wp != '' { wp } else { spec.wallpaper }
		print('{"ok": false, "error": "no wallpaper", "wallpaper": ${common.json_str(out_wp)}}\n')
		return 0
	}

	cw := 320
	mut ch := int(math.round(320.0 * spec.screen_h / spec.screen_w))
	if ch < 80 {
		ch = 80
	}
	rgb := decode_luma(wp, cw, ch) or {
		print('{"ok": false, "error": "decode failed", "wallpaper": ${common.json_str(wp)}}\n')
		return 0
	}
	key := cache_key_hex('${wp}|${os.stat(wp) or { os.Stat{} }.size}|${file_mtime_ns(wp)}|${cw}x${ch}')

	mut stats := []RegionStat{}
	for reg in spec.regions {
		stats << analyze_region(reg, rgb, cw, ch, spec.screen_w, spec.screen_h)
	}

	mut sb := strings.new_builder(512)
	sb.write_string('{"ok": true, "wallpaper": ${common.json_str(wp)}, "wallpaperKey": ${common.json_str(key)}, "regions": {')
	for i, s in stats {
		if i > 0 {
			sb.write_string(', ')
		}
		sb.write_string('${common.json_str(s.id)}: {"isLight": ${s.is_light}, "score": ${s.score:.3f}, "luma": ${s.luma:.3f}, "spread": ${s.spread:.3f}, "busy": ${s.busy}, "split": ${s.split}}')
	}
	sb.write_string('}}\n')
	print(sb.str())
	return 0
}

fn clamp_i(v int, lo int, hi int) int {
	return if v < lo { lo } else if v > hi { hi } else { v }
}

fn analyze_region(reg RegionSpec, rgb []u8, cw int, ch int, screen_w f64, screen_h f64) RegionStat {
	sx := f64(cw) / math.max(1.0, screen_w)
	sy := f64(ch) / math.max(1.0, screen_h)
	x0 := clamp_i(int(reg.x * sx), 0, cw - 1)
	y0 := clamp_i(int(reg.y * sy), 0, ch - 1)
	x1 := common.imax(x0 + 1, common.imin(cw, int(math.round((reg.x + math.max(1.0, reg.w)) * sx))))
	y1 := common.imax(y0 + 1, common.imin(ch, int(math.round((reg.y + math.max(1.0, reg.h)) * sy))))

	mid := (x0 + x1) / 2
	mut lumas := []f64{}
	mut whites := []f64{}
	mut sum := 0.0
	mut left_sum := 0.0
	mut left_n := 0
	mut right_sum := 0.0
	mut right_n := 0
	for yy in y0 .. y1 {
		for xx in x0 .. x1 {
			off := (yy * cw + xx) * 3
			r := f64(rgb[off])
			g := f64(rgb[off + 1])
			b := f64(rgb[off + 2])
			luma := (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
			white := math.min(r, math.min(g, b)) / 255.0
			lumas << luma
			whites << white
			sum += luma
			if xx < mid {
				left_sum += luma
				left_n++
			} else {
				right_sum += luma
				right_n++
			}
		}
	}
	m := lumas.len
	lumas.sort()
	whites.sort()
	med := lumas[m / 2]
	mean := sum / f64(m)
	med_white := whites[m / 2]
	p15 := lumas[int(math.floor(f64(m) * 0.15))]
	p85 := lumas[int(math.floor(f64(m) * 0.85))]
	spread := p85 - p15
	score := 0.55 * mean + 0.25 * med + 0.20 * med_white

	left_avg := if left_n > 0 { left_sum / f64(left_n) } else { 0.0 }
	right_avg := if right_n > 0 { right_sum / f64(right_n) } else { 0.0 }
	lo := math.min(left_avg, right_avg)
	hi := math.max(left_avg, right_avg)
	seam := math.abs(left_avg - right_avg) > 0.40 && lo < 0.34 && hi > 0.66
	extreme := p15 < 0.26 && p85 > 0.74
	split := seam || extreme
	busy := !split && spread > 0.24

	return RegionStat{
		id:       reg.id
		is_light: score >= 0.48
		score:    math.round(score * 1000.0) / 1000.0
		luma:     math.round(mean * 1000.0) / 1000.0
		spread:   math.round(spread * 1000.0) / 1000.0
		busy:     busy
		split:    split
	}
}
