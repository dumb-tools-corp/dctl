module media

import common

import math

fn verify_and_refine_shift(prev_rgb RgbFrame, curr_rgb RgbFrame, prev_g LumaHalf, curr_g LumaHalf, hw int, x0 int, x1 int, top_s int, bot_s int, body_h int, verify_dys []int) ShiftResult {
	w := prev_rgb.width
	h := prev_rgb.height
	mut has_best := false
	mut best_verified_dy_half := 0
	mut best_verified_score := f64(-1e9)

	for dy_h in verify_dys {
		ov_h := body_h - dy_h
		if ov_h < 12 {
			continue
		}
		rstep := common.imax(1, ov_h / 72)

		mut mad_sum := f64(0)
		mut sum_p := f64(0)
		mut sum_c := f64(0)
		mut cnt := 0
		for r := 0; r < ov_h; r += rstep {
			ro_p := (top_s + dy_h + r) * hw
			ro_c := (top_s + r) * hw
			for x := x0; x < x1; x++ {
				pv := f64(prev_g.data[ro_p + x])
				cv := f64(curr_g.data[ro_c + x])
				mad_sum += math.abs(pv - cv)
				sum_p += pv
				sum_c += cv
				cnt++
			}
		}
		if cnt == 0 {
			continue
		}
		mad := mad_sum / f64(cnt)
		if mad > 16.5 {
			continue
		}

		mp := sum_p / f64(cnt)
		mc := sum_c / f64(cnt)
		mut np2 := f64(0)
		mut nc2 := f64(0)
		mut dot := f64(0)
		for r := 0; r < ov_h; r += rstep {
			ro_p := (top_s + dy_h + r) * hw
			ro_c := (top_s + r) * hw
			for x := x0; x < x1; x++ {
				dp := f64(prev_g.data[ro_p + x]) - mp
				dc := f64(curr_g.data[ro_c + x]) - mc
				np2 += dp * dp
				nc2 += dc * dc
				dot += dp * dc
			}
		}
		denom := math.sqrt(np2 * nc2)
		ncc := if denom > 1e-3 { dot / denom } else { if mad < 1.5 { 1.0 } else { 0.0 } }
		if ncc < 0.72 && mad > 3.5 {
			continue
		}

		score := ncc - (mad / 40.0)
		if score > best_verified_score {
			best_verified_score = score
			best_verified_dy_half = dy_h
			has_best = true
			if mad < 1.8 && ncc > 0.96 {
				break
			}
		}
	}

	if !has_best {
		return ShiftResult{
			top_px: top_s * 2
			bot_px: bot_s * 2
		}
	}

	top_px := top_s * 2
	bot_px := bot_s * 2
	fx0 := common.imax(0, x0 * 2)
	fx1 := common.imin(w, common.imax(fx0 + 16, x1 * 2))
	body_px := h - top_px - bot_px
	base_dy := best_verified_dy_half * 2

	mut best_full_dy := base_dy
	mut best_full_err := f64(9999.0)

	dy_lo := common.imax(4, base_dy - 3)
	dy_hi := common.imin(body_px - 12, base_dy + 3)
	for dy := dy_lo; dy <= dy_hi; dy++ {
		ov := body_px - dy
		step := common.imax(1, ov / 80)
		mut err_sum := f64(0)
		mut err_cnt := 0
		for r := 0; r < ov; r += step {
			ro_p := (top_px + dy + r) * w * 3
			ro_c := (top_px + r) * w * 3
			for x := fx0; x < fx1; x++ {
				xo := x * 3
				err_sum += f64(common.iabs(int(prev_rgb.rgb[ro_p + xo]) - int(curr_rgb.rgb[ro_c + xo])))
				err_sum += f64(common.iabs(int(prev_rgb.rgb[ro_p + xo + 1]) - int(curr_rgb.rgb[ro_c + xo + 1])))
				err_sum += f64(common.iabs(int(prev_rgb.rgb[ro_p + xo + 2]) - int(curr_rgb.rgb[ro_c + xo + 2])))
				err_cnt += 3
			}
		}
		err := if err_cnt > 0 { err_sum / f64(err_cnt) } else { f64(9999.0) }
		if err < best_full_err {
			best_full_err = err
			best_full_dy = dy
		}
	}

	if best_full_err > 17.0 {
		return ShiftResult{
			top_px: top_px
			bot_px: bot_px
		}
	}
	return ShiftResult{
		valid:  true
		dy:     best_full_dy
		top_px: top_px
		bot_px: bot_px
	}
}

