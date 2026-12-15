module docpreview

import common

import json2
import os

fn render_transcoded_image_thumb(path string, size i64, mtime i64, scale int) string {
	cache_dir := doc_thumb_cache_dir()
	key := doc_cache_key(path, size, mtime, 1, scale)
	out_png := os.join_path(cache_dir, 'img-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	tmp_png := os.join_path(cache_dir, 'img-${key}.${os.getpid()}.tmp.png')
	dim := '${common.imax(120, scale)}x${common.imax(120, scale)}>'
	if common.command_exists('magick') {
		common.capture_timeout(['magick', '${path}[0]', '-auto-orient', '-thumbnail', dim, tmp_png], 5000)
	} else if common.command_exists('convert') {
		common.capture_timeout(['convert', '${path}[0]', '-auto-orient', '-thumbnail', dim, tmp_png], 5000)
	} else if common.command_exists('ffmpeg') {
		common.capture_timeout(['ffmpeg', '-y', '-v', 'error', '-i', path, '-frames:v', '1', tmp_png], 5000)
	}
	if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
		os.mv(tmp_png, out_png) or {}
		if os.is_file(out_png) {
			return out_png
		}
	}
	os.rm(tmp_png) or {}
	return path
}

fn render_pdf_thumb(path string, size i64, mtime i64, page int, scale int) string {
	if !common.command_exists('pdftoppm') {
		return ''
	}
	cache_dir := doc_thumb_cache_dir()
	key := doc_cache_key(path, size, mtime, page, scale)
	out_png := os.join_path(cache_dir, 'pdf-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	prefix := os.join_path(cache_dir, 'pdf-${key}')
	common.capture_timeout(['pdftoppm', '-png', '-singlefile', '-f', '${page}', '-l', '${page}',
		'-scale-to', '${common.imax(64, scale)}', path, prefix], 8000)
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	return ''
}

fn pdf_meta_and_text(path string, page int, want_text bool, max_chars int) (int, string, string) {
	mut pages := 0
	mut title := ''
	mut excerpt := ''
	if common.command_exists('pdfinfo') {
		r := common.capture_timeout(['pdfinfo', path], 3000)
		if r.exit_code == 0 {
			for line in r.output.split_into_lines() {
				if line.starts_with('Pages:') {
					pages = common.parse_int_safe(line[6..]) or { 0 }
				} else if line.starts_with('Title:') {
					title = line[6..].trim_space()
				}
			}
		}
	}
	if want_text && common.command_exists('pdftotext') {
		r := common.capture_timeout(['pdftotext', '-f', '${page}', '-l', '${page}', path, '-'], 4000)
		if r.exit_code == 0 {
			txt := r.output.trim_space()
			excerpt = if txt.len > max_chars { txt[..max_chars] } else { txt }
		}
	}
	return pages, title, excerpt
}

fn resolve_scrvn2write_bin() string {
	if common.command_exists('scrvn2write') {
		return 'scrvn2write'
	}
	local := common.expand_home('~/.local/bin/scrvn2write')
	if os.is_executable(local) {
		return local
	}
	return ''
}

fn render_note_thumb(path string, ext string, size i64, mtime i64, page int, scale int) string {
	cache_dir := doc_thumb_cache_dir()
	key := doc_cache_key(path, size, mtime, page, scale)
	out_png := os.join_path(cache_dir, 'note-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	bin := resolve_scrvn2write_bin()
	if bin != '' {
		common.capture_timeout([bin, 'render', path, '-p', '${page}', '-o', out_png, '--scale-to', '${scale}'],
			8000)
		if os.is_file(out_png) && os.file_size(out_png) > 0 {
			return out_png
		}
	}
	if ext == '.svgz' && common.command_exists('rsvg-convert') {
		common.capture_timeout(['rsvg-convert', '-w', '${scale}', '-o', out_png, path], 5000)
		if os.is_file(out_png) && os.file_size(out_png) > 0 {
			return out_png
		}
	}
	return ''
}

fn note_meta_and_text(path string, page int, want_text bool, max_chars int) (int, string) {
	mut pages := 0
	mut excerpt := ''
	bin := resolve_scrvn2write_bin()
	if bin == '' {
		return pages, excerpt
	}
	r := common.capture_timeout([bin, 'info', path], 4000)
	if r.exit_code == 0 {
		if raw := json2.decode[json2.Any](r.output) {
			m := raw.as_map()
			if pv := m['pages'] {
				pages = pv.int()
			}
		}
	}
	if want_text {
		tr := common.capture_timeout([bin, 'text', path, '-p', '${page}'], 4000)
		if tr.exit_code == 0 {
			t := tr.output.trim_space()
			excerpt = if t.len > max_chars { t[..max_chars] } else { t }
		}
	}
	return pages, excerpt
}

fn render_html_thumb(path string, size i64, mtime i64, scale int) string {
	cache_dir := doc_thumb_cache_dir()
	key := doc_cache_key(path, size, mtime, 1, scale)
	out_png := os.join_path(cache_dir, 'html-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	uri := 'file://' + path
	for browser in ['chromium', 'google-chrome-stable', 'google-chrome', 'brave'] {
		if common.command_exists(browser) {
			common.capture_timeout([browser, '--headless=new', '--disable-gpu', '--no-sandbox',
				'--window-size=960,720', '--screenshot=${out_png}', uri], 10000)
			if os.is_file(out_png) && os.file_size(out_png) > 0 {
				return out_png
			}
		}
	}
	if common.command_exists('wkhtmltoimage') {
		common.capture_timeout(['wkhtmltoimage', '--quiet', '--width', '960', path, out_png], 8000)
		if os.is_file(out_png) && os.file_size(out_png) > 0 {
			return out_png
		}
	}
	return ''
}

fn render_video_thumb(path string, size i64, mtime i64, scale int) string {
	cache_dir := doc_thumb_cache_dir()
	key := doc_cache_key(path, size, mtime, 1, scale)
	out_png := os.join_path(cache_dir, 'vid-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	if common.command_exists('ffmpegthumbnailer') {
		common.capture_timeout(['ffmpegthumbnailer', '-i', path, '-o', out_png, '-s', '${scale}'], 5000)
	} else if common.command_exists('ffmpeg') {
		common.capture_timeout(['ffmpeg', '-y', '-v', 'error', '-ss', '00:00:02', '-i', path, '-frames:v', '1',
			out_png], 6000)
	}
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	return ''
}
