module docpreview

import common

import json2
import os

fn render_transcoded_image_thumb(path string, size i64, mtime i64, scale int, persist bool) string {
	cache_dir := thumb_cache_dir_for(persist)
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

fn resolve_rawstroke_bin() string {
	if common.command_exists('rawstroke') {
		return 'rawstroke'
	}
	local := common.expand_home('~/.local/bin/rawstroke')
	if os.is_executable(local) {
		return local
	}
	if common.command_exists('scrvn2write') {
		return 'scrvn2write'
	}
	legacy := common.expand_home('~/.local/bin/scrvn2write')
	if os.is_executable(legacy) {
		return legacy
	}
	return ''
}

fn render_note_thumb(path string, ext string, size i64, mtime i64, page int, scale int, persist bool) string {
	cache_dir := thumb_cache_dir_for(persist)
	key := doc_cache_key(path, size, mtime, page, scale)
	out_png := os.join_path(cache_dir, 'note-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	tmp_png := os.join_path(cache_dir, 'note-${key}.${os.getpid()}.tmp.png')
	bin := resolve_rawstroke_bin()
	if bin != '' {
		common.capture_timeout([bin, 'render', path, '-p', '${page}', '-o', tmp_png, '--scale-to', '${scale}'],
			8000)
		if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
			os.mv(tmp_png, out_png) or {}
			if os.is_file(out_png) {
				return out_png
			}
		}
	}
	if ext == '.svgz' && common.command_exists('rsvg-convert') {
		common.capture_timeout(['rsvg-convert', '-w', '${scale}', '-o', tmp_png, path], 5000)
		if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
			os.mv(tmp_png, out_png) or {}
			if os.is_file(out_png) {
				return out_png
			}
		}
	}
	os.rm(tmp_png) or {}
	return ''
}

struct NoteMetaResult {
	pages   int
	title   string
	excerpt string
}

fn note_meta_and_text(path string, page int, want_text bool, max_chars int) NoteMetaResult {
	mut pages := 0
	mut title := ''
	mut text_count := -1
	mut excerpt := ''
	bin := resolve_rawstroke_bin()
	if bin == '' {
		return NoteMetaResult{}
	}
	r := common.capture_timeout([bin, 'info', path], 4000)
	if r.exit_code == 0 {
		if raw := json2.decode[json2.Any](r.output) {
			m := raw.as_map()
			if pv := m['pages'] {
				pages = pv.int()
			}
			if tv := m['title'] {
				title = tv.str().trim_space()
			}
			if txv := m['texts'] {
				text_count = txv.int()
			}
		}
	}
	// Skip spawning `rawstroke text` when `info` confirms there are 0 text objects.
	if want_text && text_count != 0 {
		tr := common.capture_timeout([bin, 'text', path], 4000)
		if tr.exit_code == 0 {
			raw_txt := tr.output
			parts := raw_txt.split('\f')
			idx := common.imax(0, page - 1)
			chosen := if idx < parts.len && parts[idx].trim_space() != '' {
				parts[idx].trim_space()
			} else {
				raw_txt.replace('\f', '\n').trim_space()
			}
			excerpt = if chosen.len > max_chars { chosen[..max_chars] } else { chosen }
		}
	}
	return NoteMetaResult{
		pages:   pages
		title:   title
		excerpt: excerpt
	}
}

fn render_html_thumb(path string, size i64, mtime i64, scale int, persist bool) string {
	cache_dir := thumb_cache_dir_for(persist)
	key := doc_cache_key(path, size, mtime, 1, scale)
	out_png := os.join_path(cache_dir, 'html-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	tmp_png := os.join_path(cache_dir, 'html-${key}.${os.getpid()}.tmp.png')
	uri := 'file://' + path
	for browser in ['chromium', 'google-chrome-stable', 'google-chrome', 'brave'] {
		if common.command_exists(browser) {
			common.capture_timeout([browser, '--headless=new', '--disable-gpu', '--no-sandbox',
				'--window-size=960,720', '--screenshot=${tmp_png}', uri], 10000)
			if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
				os.mv(tmp_png, out_png) or {}
				if os.is_file(out_png) {
					return out_png
				}
				os.rm(tmp_png) or {}
			}
		}
	}
	if common.command_exists('wkhtmltoimage') {
		common.capture_timeout(['wkhtmltoimage', '--quiet', '--width', '960', path, tmp_png], 8000)
		if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
			os.mv(tmp_png, out_png) or {}
			if os.is_file(out_png) {
				return out_png
			}
		}
	}
	os.rm(tmp_png) or {}
	return ''
}

fn render_video_thumb(path string, size i64, mtime i64, scale int, persist bool) string {
	cache_dir := thumb_cache_dir_for(persist)
	key := doc_cache_key(path, size, mtime, 1, scale)
	out_png := os.join_path(cache_dir, 'vid-${key}.png')
	if os.is_file(out_png) && os.file_size(out_png) > 0 {
		return out_png
	}
	tmp_png := os.join_path(cache_dir, 'vid-${key}.${os.getpid()}.tmp.png')
	if common.command_exists('ffmpegthumbnailer') {
		common.capture_timeout(['ffmpegthumbnailer', '-i', path, '-o', tmp_png, '-s', '${scale}'], 5000)
	} else if common.command_exists('ffmpeg') {
		common.capture_timeout(['ffmpeg', '-y', '-v', 'error', '-ss', '00:00:02', '-i', path, '-frames:v', '1',
			'-vf', 'scale=${scale}:${scale}:force_original_aspect_ratio=decrease', tmp_png], 6000)
		if !os.is_file(tmp_png) || os.file_size(tmp_png) == 0 {
			// Very short clips have no frame at the 2s mark; fall back to the first frame.
			common.capture_timeout(['ffmpeg', '-y', '-v', 'error', '-i', path, '-frames:v', '1',
				'-vf', 'scale=${scale}:${scale}:force_original_aspect_ratio=decrease', tmp_png], 6000)
		}
	}
	if os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
		os.mv(tmp_png, out_png) or {}
		if os.is_file(out_png) {
			return out_png
		}
	}
	os.rm(tmp_png) or {}
	return ''
}
