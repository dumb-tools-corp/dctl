module media

import common

import math

const k_bins = 16

// scroll-capture — stitched screenshot of a scrolling viewport.
//
// This is a direct port of the C++ implementation in dshell-ctl: frames are
// grabbed from grim as PPM, reduced to half-resolution luma for shift
// detection, verified with NCC, refined at full resolution, then stitched with
// header/footer trimming and a small seam blend.
//
// The float paths deliberately use f32 wherever the original used `float`, so
// the thresholds and candidate ordering behave the same.

struct RgbFrame {
mut:
	width  int
	height int
	rgb    []u8
}

struct LumaHalf {
mut:
	w    int
	h    int
	data []f32
}

struct ShiftResult {
mut:
	valid  bool
	dy     int
	top_px int
	bot_px int
}

struct ShiftCand {
	dy_half    int
	coarse_mad f64
}

fn f_abs32(v f32) f32 {
	return if v < 0 { -v } else { v }
}

// parse_p6_dynamic parses a binary PPM (P6) buffer, returning its dimensions
// and RGB payload without copying the header.
fn parse_p6_dynamic(data string) ?RgbFrame {
	mut idx := 0
	n := data.len
	mut tokens := []string{}
	for tokens.len < 4 && idx < n {
		c := data[idx]
		if c == `\t` || c == `\n` || c == `\r` || c == ` ` {
			idx++
			continue
		}
		if c == `#` {
			for idx < n && data[idx] != `\n` {
				idx++
			}
			continue
		}
		start := idx
		for idx < n {
			ch := data[idx]
			if ch == `\t` || ch == `\n` || ch == `\r` || ch == ` ` || ch == `#` {
				break
			}
			idx++
		}
		tokens << data[start..idx]
	}
	if tokens.len < 4 || tokens[0] != 'P6' {
		return none
	}
	if idx < n {
		c := data[idx]
		if c == `\t` || c == `\n` || c == `\r` || c == ` ` {
			idx++
		}
	}
	w := common.parse_int_safe(tokens[1]) or { return none }
	h := common.parse_int_safe(tokens[2]) or { return none }
	if w <= 0 || h <= 0 {
		return none
	}
	expected := w * h * 3
	if idx + expected > data.len {
		return none
	}
	return RgbFrame{
		width:  w
		height: h
		rgb:    data[idx..idx + expected].bytes()
	}
}

fn grab_frame(geometry string) ?RgbFrame {
	r := common.capture_stdout_timeout(['grim', '-g', geometry, '-t', 'ppm', '-'], 2500)
	if r.exit_code != 0 || r.timed_out || r.output == '' {
		return none
	}
	return parse_p6_dynamic(r.output)
}

fn to_luma_half(f RgbFrame) LumaHalf {
	mut out := LumaHalf{
		w: (f.width + 1) / 2
		h: (f.height + 1) / 2
	}
	out.data = []f32{len: out.w * out.h}
	for y in 0 .. out.h {
		sy := y * 2
		src_row := sy * f.width * 3
		dst_row := y * out.w
		for x in 0 .. out.w {
			so := src_row + (x * 2) * 3
			out.data[dst_row + x] = f32(0.299) * f32(f.rgb[so]) + f32(0.587) * f32(f.rgb[so + 1]) +
				f32(0.114) * f32(f.rgb[so + 2])
		}
	}
	return out
}

fn detect_active_x_range(prev_g LumaHalf, curr_g LumaHalf) (int, int) {
	h := prev_g.h
	w := prev_g.w
	margin_l := common.imax(1, int(f64(w) * 0.03))
	margin_r := common.imin(w, common.imax(margin_l + 8, int(f64(w) * 0.96)))
	y0 := int(f64(h) * 0.10)
	y1 := common.imax(y0 + 8, int(f64(h) * 0.90))
	yspan := common.imax(1, y1 - y0)

	mut active := []u8{len: w}
	for x := margin_l; x < margin_r; x++ {
		mut sum := f32(0)
		for y := y0; y < y1; y++ {
			idx := y * w + x
			sum += f_abs32(prev_g.data[idx] - curr_g.data[idx])
		}
		if sum / f32(yspan) >= f32(0.9) {
			active[x] = 1
		}
	}

	mut best_l := -1
	mut best_r := -1
	mut cur_l := -1
	mut cur_r := -1
	mut gap := 0
	for x := margin_l; x < margin_r; x++ {
		if active[x] != 0 {
			if cur_l < 0 {
				cur_l = x
			}
			cur_r = x + 1
			gap = 0
		} else if cur_l >= 0 {
			gap++
			if gap > 24 {
				if cur_r - cur_l > best_r - best_l {
					best_l = cur_l
					best_r = cur_r
				}
				cur_l = -1
				cur_r = -1
				gap = 0
			}
		}
	}
	if cur_l >= 0 && (cur_r - cur_l > best_r - best_l) {
		best_l = cur_l
		best_r = cur_r
	}

	if best_l >= 0 && (best_r - best_l) >= common.imax(24, w / 6) {
		return best_l, best_r
	}
	fb_l := common.imax(1, int(f64(w) * 0.06))
	fb_r := common.imin(w, common.imax(fb_l + 8, int(f64(w) * 0.92)))
	return fb_l, fb_r
}

fn detect_static_margins(prev_g LumaHalf, curr_g LumaHalf, x0 int, x1 int) (int, int) {
	h := prev_g.h
	w := prev_g.w
	span := common.imax(1, x1 - x0)

	mut row_diff := []f32{len: h}
	mut row_std := []f32{len: h}
	for y in 0 .. h {
		ro := y * w
		mut dsum := f32(0)
		mut sum := f64(0)
		mut sum_sq := f64(0)
		for x := x0; x < x1; x++ {
			pv := prev_g.data[ro + x]
			cv := curr_g.data[ro + x]
			dsum += f_abs32(pv - cv)
			sum += f64(cv)
			sum_sq += f64(cv) * f64(cv)
		}
		row_diff[y] = dsum / f32(span)
		mean := sum / f64(span)
		variance := math.max(0.0, (sum_sq / f64(span)) - mean * mean)
		row_std[y] = f32(math.sqrt(variance))
	}

	max_top := int(f64(h) * 0.22)
	mut top_run := 0
	mut top_last_textured := -1
	for top_run < max_top && row_diff[top_run] < f32(1.3) {
		if row_std[top_run] >= f32(4.5) {
			top_last_textured = top_run
		}
		top_run++
	}
	top_static := if top_last_textured >= 4 { common.imin(max_top, top_last_textured + 3) } else { 0 }

	max_bot := int(f64(h) * 0.16)
	mut bot_run := 0
	mut bot_last_textured := -1
	for bot_run < max_bot && row_diff[h - 1 - bot_run] < f32(1.3) {
		if row_std[h - 1 - bot_run] >= f32(4.5) {
			bot_last_textured = bot_run
		}
		bot_run++
	}
	bot_static := if bot_last_textured >= 4 { common.imin(max_bot, bot_last_textured + 3) } else { 0 }
	return top_static, bot_static
}

