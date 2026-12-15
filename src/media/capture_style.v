module media

import common
import json2
import os

fn json_obj_map(v json2.Any) ?map[string]json2.Any {
	return match v {
		map[string]json2.Any { v }
		else { none }
	}
}

fn json_array(v json2.Any) []json2.Any {
	return match v {
		[]json2.Any { v }
		else { []json2.Any{} }
	}
}



fn parse_rgba_css(spec string, alpha_override int) string {
	mut s := spec.trim_space()
	if s.starts_with('#') {
		s = s[1..]
	}
	mut r := 239
	mut g := 68
	mut b := 68
	mut a := 255
	if s.len == 6 {
		if rr := hex_pair(s, 0) {
			if gg := hex_pair(s, 2) {
				if bb := hex_pair(s, 4) {
					r = int(rr)
					g = int(gg)
					b = int(bb)
				}
			}
		}
	} else if s.len == 8 {
		if aa := hex_pair(s, 0) {
			if rr := hex_pair(s, 2) {
				if gg := hex_pair(s, 4) {
					if bb := hex_pair(s, 6) {
						a = int(aa)
						r = int(rr)
						g = int(gg)
						b = int(bb)
					}
				}
			}
		}
	}
	if alpha_override >= 0 {
		a = alpha_override
	}
	mut alpha := f64(a) / 255.0
	if alpha < 0.0 {
		alpha = 0.0
	} else if alpha > 1.0 {
		alpha = 1.0
	}
	return 'rgba(${r},${g},${b},${alpha:.3f})'
}

fn hex_pair(s string, i int) ?u8 {
	if i + 1 >= s.len {
		return none
	}
	hi := common.hex_val(s[i])
	lo := common.hex_val(s[i + 1])
	if hi < 0 || lo < 0 {
		return none
	}
	return u8(hi * 16 + lo)
}

fn pick_font() string {
	fonts := [
		'/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Bold.ttf',
		'/usr/share/fonts/TTF/JetBrainsMono-Bold.ttf',
		'/usr/share/fonts/TTF/DejaVuSans-Bold.ttf',
		'/usr/share/fonts/noto/NotoSans-Bold.ttf',
		'/usr/share/fonts/liberation/LiberationSans-Bold.ttf',
	]
	for f in fonts {
		if os.exists(f) {
			return f
		}
	}
	return ''
}

