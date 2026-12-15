module media

import common

import math

fn find_vertical_shift(prev_rgb RgbFrame, curr_rgb RgbFrame) ShiftResult {
	h := prev_rgb.height
	w := prev_rgb.width
	if h < 40 || w < 40 {
		return ShiftResult{}
	}

	prev_g := to_luma_half(prev_rgb)
	curr_g := to_luma_half(curr_rgb)
	hh := prev_g.h
	hw := prev_g.w

	x0, x1 := detect_active_x_range(prev_g, curr_g)
	bw := x1 - x0
	if bw <= 8 {
		return ShiftResult{}
	}

	mut diff_sum := f64(0)
	mut diff_cnt := 0
	for y in 0 .. hh {
		ro := y * hw
		for x := x0; x < x1; x++ {
			diff_sum += f64(f_abs32(prev_g.data[ro + x] - curr_g.data[ro + x]))
			diff_cnt++
		}
	}
	if diff_cnt > 0 && (diff_sum / f64(diff_cnt)) < 0.85 {
		return ShiftResult{
			valid: true
		}
	}

	ts, bs := detect_static_margins(prev_g, curr_g, x0, x1)
	mut top_s := ts
	mut bot_s := bs
	mut body_h := hh - top_s - bot_s
	if body_h < 28 {
		top_s = 0
		bot_s = 0
		body_h = hh
	}

	mut p_prof := []f32{len: body_h * k_bins}
	mut c_prof := []f32{len: body_h * k_bins}
	for r in 0 .. body_h {
		ro := (top_s + r) * hw
		for b in 0 .. k_bins {
			mut bx0 := x0 + (bw * b) / k_bins
			mut bx1 := x0 + (bw * (b + 1)) / k_bins
			if bx1 <= bx0 {
				bx1 = common.imin(x1, bx0 + 1)
			}
			mut ps := f32(0)
			mut cs := f32(0)
			for x := bx0; x < bx1; x++ {
				ps += prev_g.data[ro + x]
				cs += curr_g.data[ro + x]
			}
			inv := f32(1.0) / f32(bx1 - bx0)
			p_prof[r * k_bins + b] = ps * inv
			c_prof[r * k_bins + b] = cs * inv
		}
	}

	min_dy := 3
	min_ov := common.imax(14, body_h / 9)
	max_dy := body_h - min_ov
	if max_dy < min_dy {
		return ShiftResult{
			top_px: top_s * 2
			bot_px: bot_s * 2
		}
	}

	mut coarse_cands := []ShiftCand{}
	for dy := min_dy; dy <= max_dy; dy++ {
		ov := body_h - dy
		mut mad_sum := f64(0)
		mut sum_p := f64(0)
		mut sum_p2 := f64(0)
		for r in 0 .. ov {
			pr := (dy + r) * k_bins
			cr := r * k_bins
			for b in 0 .. k_bins {
				pv := p_prof[pr + b]
				mad_sum += f64(f_abs32(pv - c_prof[cr + b]))
				sum_p += f64(pv)
				sum_p2 += f64(pv) * f64(pv)
			}
		}
		cnt := f64(ov * k_bins)
		mad := mad_sum / cnt
		mean_p := sum_p / cnt
		var_p := math.max(0.0, (sum_p2 / cnt) - mean_p * mean_p)
		if var_p < 4.0 && mad > 1.5 {
			continue
		}
		if mad <= 22.0 {
			coarse_cands << ShiftCand{
				dy_half:    dy
				coarse_mad: mad
			}
		}
	}

	if coarse_cands.len == 0 {
		return ShiftResult{
			top_px: top_s * 2
			bot_px: bot_s * 2
		}
	}

	coarse_cands.sort_with_compare(fn (a &ShiftCand, b &ShiftCand) int {
		if a.coarse_mad < b.coarse_mad {
			return -1
		}
		if a.coarse_mad > b.coarse_mad {
			return 1
		}
		return 0
	})

	mut verify_dys := []int{}
	for c in coarse_cands {
		mut near_existing := false
		for existing in verify_dys {
			if common.iabs(existing - c.dy_half) < 4 {
				near_existing = true
				break
			}
		}
		if !near_existing {
			verify_dys << c.dy_half
			if verify_dys.len >= 6 {
				break
			}
		}
	}


	return verify_and_refine_shift(prev_rgb, curr_rgb, prev_g, curr_g, hw, x0, x1, top_s, bot_s, body_h, verify_dys)
}
