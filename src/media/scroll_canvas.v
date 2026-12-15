module media

import common

import math
import os

fn trim_tail_rows(mut chunks [][]u8, width int, n_rows int) []u8 {
	if n_rows <= 0 || chunks.len == 0 || width <= 0 {
		return []u8{}
	}
	row_bytes := width * 3
	mut taken := [][]u8{}
	mut rem := n_rows
	for rem > 0 && chunks.len > 0 {
		mut last := chunks[chunks.len - 1]
		lh := last.len / row_bytes
		if lh <= rem {
			taken << last.clone()
			chunks.delete_last()
			rem -= lh
		} else {
			keep_bytes := (lh - rem) * row_bytes
			taken << last[keep_bytes..].clone()
			last = last[..keep_bytes].clone()
			chunks[chunks.len - 1] = last
			rem = 0
		}
	}
	taken.reverse()
	if taken.len == 1 {
		return taken[0]
	}
	mut flat := []u8{}
	for t in taken {
		flat << t
	}
	return flat
}

fn peek_tail_rows(chunks [][]u8, width int, n_rows int) []u8 {
	if n_rows <= 0 || chunks.len == 0 || width <= 0 {
		return []u8{}
	}
	row_bytes := width * 3
	mut parts := [][]u8{}
	mut rem := n_rows
	mut i := chunks.len
	for i > 0 && rem > 0 {
		i--
		c := chunks[i]
		lh := c.len / row_bytes
		if lh <= rem {
			parts << c.clone()
			rem -= lh
		} else {
			take_bytes := rem * row_bytes
			parts << c[c.len - take_bytes..].clone()
			rem = 0
		}
	}
	parts.reverse()
	mut flat := []u8{}
	for p in parts {
		flat << p
	}
	return flat
}

struct PreviewJob {
	strip []u8
	width int
	rows  int
}

fn preview_worker(ch chan PreviewJob, path string, tool string) {
	for {
		job := <-ch or { break }
		max_w := 240
		max_h := 480
		ratio := math.min(1.0, f64(max_w) / f64(job.width))
		header := 'P6\n${job.width} ${job.rows}\n255\n'
		tmp_png := path + '.tmp.png'
		tmp_ppm := path + '.tmp.ppm'
		os.write_file(tmp_ppm, header + job.strip.bytestr()) or { continue }
		mut cmd := [tool, tmp_ppm]
		mut out_h := job.rows
		if job.width > max_w {
			out_h = common.imax(1, int(math.round(f64(job.rows) * ratio)))
			cmd << ['-resize', '${max_w}x${out_h}!']
		}
		if out_h > max_h {
			top_off := out_h - max_h
			out_w := common.imin(job.width, max_w)
			cmd << ['-crop', '${out_w}x${max_h}+0+${top_off}', '+repage']
		}
		cmd << ['-quality', '10', 'PNG:' + tmp_png]
		if common.run_silent(cmd) == 0 {
			os.mv(tmp_png, path) or {}
		}
		os.rm(tmp_ppm) or {}
	}
}

fn save_canvas_png(chunks [][]u8, width int, total_height int, out_path string) bool {
	header := 'P6\n${width} ${total_height}\n255\n'
	magick := if common.command_exists('magick') {
		'magick'
	} else if common.command_exists('convert') {
		'convert'
	} else {
		''
	}
	if magick != '' {
		ensure_parent(out_path)
		tmp := out_path + '.tmp-dctl.ppm'
		mut f := os.create(tmp) or { return false }
		f.write_string(header) or {
			f.close()
			return false
		}
		for ch in chunks {
			if ch.len > 0 {
				f.write(ch) or {
					f.close()
					os.rm(tmp) or {}
					return false
				}
			}
		}
		f.close()
		mut p := os.new_process(magick)
		p.set_args(['ppm:-', 'PNG24:' + out_path])
		p.set_stdin_path(tmp)
		p.run()
		p.wait()
		code := p.code
		p.close()
		os.rm(tmp) or {}
		return code == 0
	}
	return false
}

__global (
	scroll_stop int
)

fn scroll_signal_handler(_ os.Signal) {
	scroll_stop = 1
}

fn stdin_line_reader(ch chan string) {
	for {
		// os.get_line returns an empty string at EOF; the capture protocol never
		// sends blank commands, so an empty line safely means end-of-input.
		line := os.get_line()
		if line == '' {
			ch.try_push('__EOF__')
			return
		}
		if ch.try_push(line) != .success {
			return
		}
	}
}

fn emit_line(s string) {
	println(s)
}


fn submit_preview(ch chan PreviewJob, chunks [][]u8, total_height int, width int) {
	if total_height <= 0 || width <= 0 || chunks.len == 0 {
		return
	}
	max_w := 240
	max_h := 480
	ratio := math.min(1.0, f64(max_w) / f64(width))
	src_rows := common.imin(total_height, int(math.ceil(f64(max_h) / math.max(1e-6, ratio))) + 2)
	strip := peek_tail_rows(chunks, width, src_rows)
	actual_rows := strip.len / (width * 3)
	if actual_rows <= 0 {
		return
	}
	ch.try_push(PreviewJob{
		strip: strip
		width: width
		rows:  actual_rows
	})
}
