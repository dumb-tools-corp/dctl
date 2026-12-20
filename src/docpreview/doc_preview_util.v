module docpreview

import common

import crypto.sha256
import os
import strings

struct DocEntry {
mut:
	name           string
	display_name   string
	path           string
	kind           string = 'file'
	is_dir         bool
	format         string
	title          string
	size           i64
	size_text      string
	mtime          i64
	thumb_path     string
	excerpt        string
	source_excerpt string
	lines          []string
	page_count     int
	icon           string
	exec           string
	child_count    int
}

struct DesktopInfo {
mut:
	name    string
	icon    string
	exec    string
	comment string
}

fn doc_ext_in(ext string, list []string) bool {
	return ext in list
}

fn is_image_ext(ext string) bool {
	return ext in ['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.svg', '.ico', '.avif', '.tif', '.tiff']
}

fn is_transcoded_image_ext(ext string) bool {
	return ext in ['.webp', '.avif', '.tif', '.tiff']
}

fn is_html_ext(ext string) bool {
	return ext in ['.html', '.htm', '.xhtml']
}

fn is_pdf_ext(ext string) bool {
	return ext == '.pdf'
}

fn is_ps_ext(ext string) bool {
	return ext == '.ps' || ext == '.eps'
}

fn is_note_ext(ext string) bool {
	return ext in ['.scrvn', '.xopp', '.excalidraw', '.rnote', '.svgz']
}

fn is_office_ext(ext string) bool {
	return ext in ['.docx', '.odt', '.pptx', '.odp', '.xlsx', '.ods', '.odg', '.odf', '.epub', '.rtf']
}

fn is_archive_ext(ext string) bool {
	return ext in ['.zip', '.tar', '.gz', '.tgz', '.xz', '.bz2', '.zst', '.7z', '.rar']
}

fn is_video_ext(ext string) bool {
	return ext in ['.mp4', '.mkv', '.webm', '.mov', '.avi', '.m4v', '.flv', '.wmv']
}

fn is_audio_ext(ext string) bool {
	return ext in ['.mp3', '.flac', '.ogg', '.opus', '.wav', '.m4a', '.aac']
}

fn is_known_text_ext(ext string) bool {
	return ext in ['.txt', '.md', '.markdown', '.rst', '.org', '.tex', '.csv', '.tsv', '.log', '.json',
		'.toml', '.yaml', '.yml', '.xml', '.ini', '.conf', '.cfg', '.env', '.py', '.rs', '.js', '.ts',
		'.jsx', '.tsx', '.qml', '.c', '.h', '.cpp', '.hpp', '.go', '.java', '.kt', '.rb', '.php', '.lua',
		'.sh', '.bash', '.fish', '.zsh', '.css', '.scss', '.sql', '.nix', '.vim', '.el', '.zig', '.v',
		'.dockerfile', '.makefile', '.gitignore', '.editorconfig']
}

fn doc_thumb_cache_dir() string {
	d := os.join_path(common.user_runtime_dir(), 'qs-thumbs')
	os.mkdir_all(d, mode: 0o700) or {}
	os.chmod(d, 0o700) or {}
	entries := os.ls(d) or { return d }
	if entries.len > 64 {
		mut files := []struct {
			mtime i64
			path  string
		}{}
		for name in entries {
			p := os.join_path(d, name)
			if os.is_file(p) {
				files << struct {
					mtime: os.file_last_mod_unix(p)
					path:  p
				}
			}
		}
		files.sort(a.mtime < b.mtime)
		if files.len > 64 {
			for i in 0 .. files.len - 48 {
				os.rm(files[i].path) or {}
			}
		}
	}
	return d
}

fn persistent_cache_subdir(sub string, max_files int, trim_to int) string {
	xdg := common.env_or('XDG_CACHE_HOME', '')
	d := if xdg != '' {
		os.join_path(xdg, 'dshell', sub)
	} else {
		os.join_path(common.expand_home('~'), '.cache', 'dshell', sub)
	}
	os.mkdir_all(d, mode: 0o700) or {}
	os.chmod(d, 0o700) or {}
	entries := os.ls(d) or { return d }
	if entries.len > max_files {
		mut files := []struct {
			mtime i64
			path  string
		}{}
		for name in entries {
			p := os.join_path(d, name)
			if os.is_file(p) {
				files << struct {
					mtime: os.file_last_mod_unix(p)
					path:  p
				}
			}
		}
		files.sort(a.mtime < b.mtime)
		if files.len > max_files {
			for i in 0 .. files.len - trim_to {
				os.rm(files[i].path) or {}
			}
		}
	}
	return d
}

fn persistent_thumb_cache_dir() string {
	return persistent_cache_subdir('thumbs', 512, 384)
}

fn persistent_preview_meta_dir() string {
	return persistent_cache_subdir('previews', 512, 384)
}

fn thumb_cache_dir_for(persist bool) string {
	return if persist { persistent_thumb_cache_dir() } else { doc_thumb_cache_dir() }
}

fn doc_cache_key(path string, size i64, mtime i64, page int, scale int) string {
	raw := '${path}|${size}|${mtime}|p${page}|s${scale}'
	return sha256.hexhash(raw)[..20]
}

fn doc_human_size(size i64) string {
	units := ['B', 'KB', 'MB', 'GB', 'TB']
	mut val := if size > 0 { f64(size) } else { 0.0 }
	for i, u in units {
		if val < 1024.0 || i == units.len - 1 {
			if i == 0 {
				return '${i64(val)} B'
			}
			return '${val:.1f} ${u}'
		}
		val /= 1024.0
	}
	return '0 B'
}

fn parse_desktop_file(path string) DesktopInfo {
	mut info := DesktopInfo{}
	raw := os.read_file(path) or { return info }
	mut in_entry := false
	for line in raw.split_into_lines() {
		t := line.trim_space()
		if t.starts_with('[') {
			in_entry = t == '[Desktop Entry]'
			continue
		}
		if !in_entry {
			continue
		}
		if t.starts_with('Name=') && info.name == '' {
			info.name = t[5..].trim_space()
		} else if t.starts_with('Icon=') && info.icon == '' {
			info.icon = t[5..].trim_space()
		} else if t.starts_with('Exec=') && info.exec == '' {
			info.exec = t[5..].trim_space()
		} else if t.starts_with('Comment=') && info.comment == '' {
			info.comment = t[8..].trim_space()
		}
	}
	return info
}

fn strip_markup_tags(raw string, max_chars int) string {
	mut sb := strings.new_builder(common.imin(raw.len, max_chars))
	mut in_tag := false
	mut prev_space := true
	for b in raw.bytes() {
		if sb.len >= max_chars {
			break
		}
		if b == `<` {
			in_tag = true
			if !prev_space {
				sb.write_u8(` `)
				prev_space = true
			}
			continue
		}
		if b == `>` {
			in_tag = false
			continue
		}
		if in_tag {
			continue
		}
		if b == ` ` || b == `\t` || b == `\n` || b == `\r` {
			if !prev_space {
				sb.write_u8(if b == `\n` { `\n` } else { ` ` })
				prev_space = true
			}
		} else {
			sb.write_u8(b)
			prev_space = false
		}
	}
	return sb.str().trim_space()
}

fn serialize_doc_entry(it DocEntry) string {
	mut sb := strings.new_builder(512)
	sb.write_string('{"name": ${common.json_str(it.name)}, "displayName": ${common.json_str(it.display_name)}, ')
	sb.write_string('"path": ${common.json_str(it.path)}, "kind": ${common.json_str(it.kind)}, ')
	sb.write_string('"isDir": ${it.is_dir}, "format": ${common.json_str(it.format)}, ')
	sb.write_string('"title": ${common.json_str(it.title)}, "size": ${it.size}, ')
	sb.write_string('"sizeText": ${common.json_str(it.size_text)}, "mtime": ${it.mtime}, ')
	sb.write_string('"thumbPath": ${common.json_str(it.thumb_path)}, "excerpt": ${common.json_str(it.excerpt)}, ')
	sb.write_string('"source": ${common.json_str(it.source_excerpt)}, "lines": [')
	for i, ln in it.lines {
		if i > 0 {
			sb.write_string(', ')
		}
		sb.write_string(common.json_str(ln))
	}
	sb.write_string('], "pageCount": ${it.page_count}, "icon": ${common.json_str(it.icon)}, ')
	sb.write_string('"exec": ${common.json_str(it.exec)}, "childCount": ${it.child_count}}')
	return sb.str()
}
