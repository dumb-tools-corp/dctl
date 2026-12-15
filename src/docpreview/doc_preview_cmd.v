module docpreview

import common

import os
import strings

fn inspect_doc_entry(path string, want_thumb bool, want_text bool, page int, scale int, max_chars int) DocEntry {
	mut name := os.base(path)
	if name == '' {
		name = path
	}
	ext := os.file_ext(path).to_lower()
	fmt_upper := if ext.len > 1 { ext[1..].to_upper() } else { 'FILE' }
	mut it := DocEntry{
		name:         name
		display_name: name
		path:         path
		format:       fmt_upper
	}
	if !os.exists(path) {
		it.kind = 'missing'
		return it
	}
	is_dir := os.is_dir(path)
	it.is_dir = is_dir
	it.size = if is_dir { i64(0) } else { i64(os.file_size(path)) }
	it.size_text = if is_dir { '' } else { doc_human_size(it.size) }
	it.mtime = os.file_last_mod_unix(path)
	if is_dir {
		it.kind = 'dir'
		it.format = 'FOLDER'
		children := os.ls(path) or { []string{} }
		it.child_count = children.len
		return it
	}
	if ext == '.desktop' {
		di := parse_desktop_file(path)
		it.kind = 'desktop'
		it.format = 'APP'
		if di.name != '' {
			it.display_name = di.name
		}
		it.icon = di.icon
		it.exec = di.exec
		it.excerpt = if di.comment != '' { di.comment } else { di.exec }
		return it
	}
	if is_image_ext(ext) {
		it.kind = 'image'
		it.thumb_path = if want_thumb && is_transcoded_image_ext(ext) {
			render_transcoded_image_thumb(path, it.size, it.mtime, scale)
		} else {
			path
		}
		return it
	}
	if is_html_ext(ext) {
		it.kind = 'html'
		it.format = 'HTML'
		if want_thumb {
			it.thumb_path = render_html_thumb(path, it.size, it.mtime, scale)
		}
		if want_text {
			src, lns := read_text_preview(path, max_chars)
			it.source_excerpt = src
			it.lines = lns
			it.excerpt = strip_markup_tags(src, max_chars)
		}
		return it
	}
	if is_pdf_ext(ext) || is_ps_ext(ext) {
		it.kind = 'pdf'
		if want_thumb && is_pdf_ext(ext) {
			it.thumb_path = render_pdf_thumb(path, it.size, it.mtime, page, scale)
		}
		pages, title, exc := pdf_meta_and_text(path, page, want_text, max_chars)
		it.page_count = pages
		it.title = title
		it.excerpt = exc
		return it
	}
	if is_note_ext(ext) {
		it.kind = 'note'
		if want_thumb {
			it.thumb_path = render_note_thumb(path, ext, it.size, it.mtime, page, scale)
		}
		pages, exc := note_meta_and_text(path, page, want_text, max_chars)
		it.page_count = pages
		it.excerpt = exc
		return it
	}
	if is_office_ext(ext) {
		it.kind = 'office'
		if want_text {
			it.excerpt = extract_office_text(path, ext, max_chars)
		}
		return it
	}
	if is_archive_ext(ext) {
		it.kind = 'archive'
		if want_text {
			it.lines = extract_archive_listing(path, ext)
			it.excerpt = it.lines.join('\n')
		}
		return it
	}
	if is_video_ext(ext) {
		it.kind = 'video'
		if want_thumb {
			it.thumb_path = render_video_thumb(path, it.size, it.mtime, scale)
		}
		return it
	}
	if is_audio_ext(ext) {
		it.kind = 'audio'
		if want_text {
			it.excerpt = extract_audio_meta(path)
		}
		return it
	}
	if want_text && is_known_text_ext(ext) {
		it.kind = 'text'
		exc, lns := read_text_preview(path, max_chars)
		it.excerpt = exc
		it.lines = lns
	}
	return it
}

fn run_doc_list(args []string) int {
	if args.len < 1 {
		return 2
	}
	target := common.expand_home(args[0])
	mut show_hidden := false
	mut limit := 48
	mut thumbs := false
	mut thumb_scale := 280
	for i := 1; i < args.len; i++ {
		if args[i] == '--show-hidden' {
			show_hidden = true
		} else if args[i] == '--thumbs' {
			thumbs = true
		} else if args[i] == '--limit' && i + 1 < args.len {
			i++
			limit = common.imax(1, common.parse_int_safe(args[i]) or { 48 })
		} else if args[i] == '--thumb-scale' && i + 1 < args.len {
			i++
			thumb_scale = common.imax(32, common.parse_int_safe(args[i]) or { 280 })
		}
	}
	if !os.is_dir(target) {
		println('{"ok": false, "error": "Not a directory", "path": ${common.json_str(target)}, "entries": []}')
		return 0
	}
	names := os.ls(target) or {
		println('{"ok": false, "error": "Failed to read directory", "path": ${common.json_str(target)}, "entries": []}')
		return 0
	}
	mut raw := []struct {
		is_file bool
		lower   string
		path    string
	}{}
	for fn_name in names {
		if !show_hidden && fn_name.starts_with('.') {
			continue
		}
		ep := os.join_path(target, fn_name)
		raw << struct {
			is_file: !os.is_dir(ep)
			lower:   fn_name.to_lower()
			path:    ep
		}
	}
	raw.sort_with_compare(fn (a &struct { is_file bool lower string path string }, b &struct { is_file bool lower string path string }) int {
		if a.is_file != b.is_file {
			return if a.is_file { 1 } else { -1 }
		}
		return if a.lower < b.lower { -1 } else if a.lower > b.lower { 1 } else { 0 }
	})
	cap := common.imin(raw.len, limit)
	mut sb := strings.new_builder(1024)
	parent := os.dir(target)
	dir_name := if os.base(target) != '' { os.base(target) } else { target }
	sb.write_string('{"ok": true, "path": ${common.json_str(target)}, "parent": ${common.json_str(if parent != target { parent } else { '' })}, "name": ${common.json_str(dir_name)}, "total": ${raw.len}, "entries": [')
	mut pdf_rendered := 0
	for i in 0 .. cap {
		ep := raw[i].path
		ext := os.file_ext(ep).to_lower()
		allow_thumb := thumbs && !is_html_ext(ext) && ((!is_pdf_ext(ext) && !is_note_ext(ext)) || pdf_rendered < 16)
		want_txt := is_office_ext(ext) || is_known_text_ext(ext) || ext == '.desktop'
		it := inspect_doc_entry(ep, allow_thumb, want_txt, 1, thumb_scale, 480)
		if (is_pdf_ext(ext) || is_note_ext(ext)) && it.thumb_path != '' {
			pdf_rendered++
		}
		if i > 0 {
			sb.write_string(', ')
		}
		sb.write_string(serialize_doc_entry(it))
	}
	sb.write_string(']}')
	println(sb.str())
	return 0
}

fn run_doc_file(args []string) int {
	if args.len < 1 {
		return 2
	}
	target := common.expand_home(args[0])
	mut page := 1
	mut scale := 600
	for i := 1; i < args.len; i++ {
		if args[i] == '--page' && i + 1 < args.len {
			i++
			page = common.imax(1, common.parse_int_safe(args[i]) or { 1 })
		} else if args[i] == '--scale' && i + 1 < args.len {
			i++
			scale = common.imax(32, common.parse_int_safe(args[i]) or { 600 })
		}
	}
	it := inspect_doc_entry(target, true, true, page, scale, 4000)
	println(serialize_doc_entry(it))
	return 0
}

pub fn cmd_doc_preview(args []string) int {
	if args.len < 1 {
		return 2
	}
	if args[0] == 'list' {
		return run_doc_list(args[1..])
	}
	if args[0] == 'file' {
		return run_doc_file(args[1..])
	}
	return 2
}
