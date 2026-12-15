module media

import common

import os
import strings
import time

pub fn cmd_scroll_capture(args []string) int {
	mut geometry := ''
	mut out_path := ''
	mut preview_path := ''
	mut interval := 0.16

	mut i := 0
	for i < args.len {
		a := args[i]
		if a == '--geometry' && i + 1 < args.len {
			geometry = args[i + 1]
			i += 2
			continue
		}
		if a == '--out' && i + 1 < args.len {
			out_path = args[i + 1]
			i += 2
			continue
		}
		if a == '--preview' && i + 1 < args.len {
			preview_path = args[i + 1]
			i += 2
			continue
		}
		if a == '--interval' && i + 1 < args.len {
			interval = args[i + 1].f64()
			i += 2
			continue
		}
		i++
	}

	if geometry == '' || out_path == '' {
		return 2
	}
	ensure_parent(out_path)

	scroll_stop = 0
	os.signal_opt(os.Signal.term, scroll_signal_handler) or {}
	os.signal_opt(os.Signal.int, scroll_signal_handler) or {}

	first := grab_frame(geometry) or {
		emit_line('{"type":"error","message":"Failed to capture initial frame"}')
		return 1
	}

	mut last_sticky_bot_px := 0
	mut body_chunks := [][]u8{}
	body_chunks << first.rgb
	canvas_width := first.width
	mut total_height := first.height
	row_bytes := canvas_width * 3

	mut last_frame := first
	mut frames := 1
	mut no_overlap_streak := 0
	mut cancel_requested := false

	mut preview_ch := chan PreviewJob{cap: 1}
	mut has_preview := preview_path != ''
	magick := if common.command_exists('magick') {
		'magick'
	} else if common.command_exists('convert') {
		'convert'
	} else {
		''
	}
	if has_preview && magick == '' {
		has_preview = false
	}
	if has_preview {
		spawn preview_worker(preview_ch, preview_path, magick)
		submit_preview(preview_ch, body_chunks, total_height, canvas_width)
	}

	mut sb := strings.new_builder(160)
	sb.write_string('{"type":"progress","frames":${frames},"width":${canvas_width},"height":${total_height},"delta":0,"status":"ready","preview":')
	sb.write_string(common.json_str(preview_path))
	sb.write_string('}')
	emit_line(sb.str())

	mut last_capture := time.sys_mono_now()
	mut last_preview := last_capture
	interval_ns := u64(interval * 1_000_000_000.0)

	mut in_ch := chan string{cap: 8}
	spawn stdin_line_reader(in_ch)

	for scroll_stop == 0 && !cancel_requested {
		mut force_snap := false
		select {
			cmd_line := <-in_ch {
				// The original reads a whole stdin chunk and handles every complete
				// line in one pass, so several queued SNAPs collapse into one capture.
				mut pending := [cmd_line]
				for {
					mut next := ''
					if in_ch.try_pop(mut next) != .success {
						break
					}
					pending << next
				}
				for line in pending {
					cmd := line.trim_space().to_upper()
					if cmd == '__EOF__' || cmd == 'DONE' {
						scroll_stop = 1
						break
					} else if cmd == 'CANCEL' {
						cancel_requested = true
						break
					} else if cmd == 'SNAP' {
						force_snap = true
					}
				}
			}
			25 * time.millisecond {}
		}
		if scroll_stop != 0 || cancel_requested {
			break
		}

		now := time.sys_mono_now()
		elapsed := now - last_capture
		if !force_snap && elapsed < interval_ns {
			continue
		}
		last_capture = now

		curr := grab_frame(geometry) or { continue }
		if curr.width != last_frame.width || curr.height != last_frame.height {
			continue
		}

		mut sr := find_vertical_shift(last_frame, curr)
		if sr.valid && sr.dy == 0 {
			continue
		}

		mut forced_append := false
		if !sr.valid {
			if force_snap {
				forced_append = true
				sr.dy = common.imax(1, curr.height - sr.top_px - sr.bot_px)
				sr.valid = true
			} else {
				no_overlap_streak++
				if no_overlap_streak >= 2 {
					emit_line('{"type":"status","status":"too_fast","message":"Scroll slightly slower (or click Snap)","frames":${frames},"width":${canvas_width},"height":${total_height}}')
				}
				continue
			}
		}

		no_overlap_streak = 0
		dy := sr.dy
		h := curr.height
		sticky_bot_px := common.imin(sr.bot_px, h / 5)

		strip_footer := !forced_append && last_sticky_bot_px > 0 && sticky_bot_px > 0
			&& total_height > last_sticky_bot_px + dy
		base_height := if strip_footer { total_height - last_sticky_bot_px } else { total_height }
		mut slice_start := if forced_append {
			common.imin(h - 1, sr.top_px)
		} else if strip_footer {
			h - sticky_bot_px - dy
		} else {
			h - dy
		}
		slice_start = common.imax(0, common.imin(h - 1, slice_start))
		slice_rows := h - slice_start
		if slice_rows <= 0 {
			continue
		}

		if base_height + slice_rows > 32000 {
			emit_line('{"type":"status","status":"limit","message":"Max height reached","frames":${frames},"width":${canvas_width},"height":${total_height}}')
			scroll_stop = 1
			break
		}

		if strip_footer {
			trim_tail_rows(mut body_chunks, canvas_width, last_sticky_bot_px)
			total_height -= last_sticky_bot_px
		}

		seam := common.imin(common.imin(4, total_height), slice_rows)
		if !forced_append && seam >= 2 && sticky_bot_px == 0 && (h - dy - seam) >= 0 {
			tail := trim_tail_rows(mut body_chunks, canvas_width, seam)
			ref_off := (h - dy - seam) * row_bytes
			if tail.len == seam * row_bytes && ref_off + tail.len <= curr.rgb.len {
				mut blended := []u8{len: tail.len}
				for r in 0 .. seam {
					alpha := f32(0.2) + (f32(0.6) * f32(r) / f32(seam - 1))
					ro := r * row_bytes
					for b in 0 .. row_bytes {
						tv := f32(tail[ro + b])
						rv := f32(curr.rgb[ref_off + ro + b])
						blended[ro + b] = u8(tv * (f32(1.0) - alpha) + rv * alpha)
					}
				}
				body_chunks << blended
			} else {
				body_chunks << tail
			}
		}

		s_off := slice_start * row_bytes
		s_bytes := slice_rows * row_bytes
		body_chunks << curr.rgb[s_off..s_off + s_bytes].clone()
		total_height += slice_rows
		last_sticky_bot_px = sticky_bot_px
		last_frame = curr
		frames++

		pnow := time.sys_mono_now()
		if has_preview && f64(pnow - last_preview) / 1e9 >= 0.30 {
			submit_preview(preview_ch, body_chunks, total_height, canvas_width)
			last_preview = pnow
		}
		emit_line('{"type":"progress","frames":${frames},"width":${canvas_width},"height":${total_height},"delta":${dy},"status":"ok","preview":${common.json_str(preview_path)}}')
	}

	if has_preview {
		preview_ch.close()
	}

	if cancel_requested {
		emit_line('{"type":"cancelled"}')
		return 0
	}

	if !save_canvas_png(body_chunks, canvas_width, total_height, out_path) {
		emit_line('{"type":"error","message":"Failed to encode output PNG"}')
		return 1
	}

	copy_png_to_clipboard(out_path)
	emit_line('{"type":"done","path":${common.json_str(out_path)},"width":${canvas_width},"height":${total_height},"frames":${frames}}')
	return 0
}

