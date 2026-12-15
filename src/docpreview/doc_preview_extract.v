module docpreview

import common

import os
import strings

fn read_text_preview(path string, max_chars int) (string, []string) {
	mut f := os.open(path) or { return '', []string{} }
	defer {
		f.close()
	}
	mut buf := []u8{len: common.imin(max_chars + 512, 32768)}
	n := f.read(mut buf) or { return '', []string{} }
	if n <= 0 {
		return '', []string{}
	}
	slice := buf[..n]
	for b in slice {
		if b == 0 {
			return '', []string{}
		}
	}
	raw := slice.bytestr()
	trimmed := if raw.len > max_chars { raw[..max_chars] } else { raw }
	mut preview_lines := []string{}
	for i, ln in trimmed.split_into_lines() {
		if i >= 24 {
			break
		}
		preview_lines << ln
	}
	return trimmed, preview_lines
}

fn extract_office_text(path string, ext string, max_chars int) string {
	if ext == '.rtf' {
		txt, _ := read_text_preview(path, max_chars)
		return txt
	}
	if !common.command_exists('unzip') {
		return ''
	}
	member := match ext {
		'.docx' { 'word/document.xml' }
		'.odt', '.odp', '.ods', '.odg', '.odf' { 'content.xml' }
		'.pptx' { 'ppt/slides/slide1.xml' }
		'.xlsx' { 'xl/sharedStrings.xml' }
		else { '' }
	}
	if member != '' {
		r := common.capture_timeout(['unzip', '-p', path, member], 4000)
		if r.exit_code == 0 && r.output.len > 0 {
			return strip_markup_tags(r.output, max_chars)
		}
	}
	return ''
}

fn extract_archive_listing(path string, ext string) []string {
	mut lines := []string{}
	mut cmd := []string{}
	if ext == '.zip' && common.command_exists('unzip') {
		cmd = ['unzip', '-Z1', path]
	} else if ext in ['.tar', '.gz', '.tgz', '.xz', '.bz2', '.zst'] && common.command_exists('tar') {
		cmd = ['tar', '-tf', path]
	} else if ext == '.7z' && common.command_exists('7z') {
		cmd = ['7z', 'l', '-ba', path]
	}
	if cmd.len == 0 {
		return lines
	}
	r := common.capture_timeout(cmd, 4000)
	if r.exit_code == 0 {
		for ln in r.output.split_into_lines() {
			t := ln.trim_space()
			if t != '' {
				lines << t
				if lines.len >= 32 {
					break
				}
			}
		}
	}
	return lines
}

fn extract_audio_meta(path string) string {
	if !common.command_exists('ffprobe') {
		return ''
	}
	r := common.capture_timeout(['ffprobe', '-v', 'quiet', '-show_entries', 'format=duration,bit_rate:format_tags=title,artist,album',
		'-of', 'default=noprint_wrappers=1', path], 3000)
	if r.exit_code != 0 {
		return ''
	}
	mut sb := strings.new_builder(128)
	for ln in r.output.split_into_lines() {
		t := ln.trim_space()
		if t != '' {
			if sb.len > 0 {
				sb.write_u8(`\n`)
			}
			sb.write_string(t)
		}
	}
	return sb.str()
}
