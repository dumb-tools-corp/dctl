module portal

import common

import os
import strings

fn path_to_file_uri(abs_path string) string {
	parts := abs_path.split('/')
	mut sb := strings.new_builder(abs_path.len + 16)
	sb.write_string('file://')
	for i, seg in parts {
		if i > 0 {
			sb.write_u8(`/`)
		}
		if seg != '' {
			sb.write_string(common.url_encode(seg))
		}
	}
	return sb.str()
}

fn emit_paths_json(paths []string) {
	mut sb := strings.new_builder(128)
	sb.write_string('{"paths":[')
	for i, p in paths {
		if i > 0 {
			sb.write_u8(`,`)
		}
		sb.write_string(common.json_str(p))
	}
	sb.write_string(']}')
	println(sb.str())
}

pub fn cmd_pick_folder(args []string) int {
	title := if args.len > 0 && args[0] != '' { args[0] } else { 'Select Folder' }
	mut paths := []string{}
	if common.command_exists('zenity') {
		r := common.capture_stdout_timeout(['zenity', '--file-selection', '--directory', '--multiple',
			'--separator=\n', '--title=${title}'], 300000)
		if r.exit_code == 0 {
			for ln in r.output.split_into_lines() {
				t := ln.trim_space()
				if t != '' {
					paths << t
				}
			}
		}
	} else if common.command_exists('kdialog') {
		r := common.capture_stdout_timeout(['kdialog', '--getexistingdirectory', common.expand_home('~'), '--title',
			title], 300000)
		if r.exit_code == 0 && r.output.trim_space() != '' {
			paths << r.output.trim_space()
		}
	}
	emit_paths_json(paths)
	return 0
}

pub fn cmd_pick_image(args []string) int {
	title := if args.len > 0 && args[0] != '' { args[0] } else { 'Select Image' }
	mut paths := []string{}
	if common.command_exists('zenity') {
		r := common.capture_stdout_timeout(['zenity', '--file-selection', '--title=${title}',
			'--file-filter=Images | *.png *.jpg *.jpeg *.webp *.gif *.bmp *.svg'], 300000)
		if r.exit_code == 0 && r.output.trim_space() != '' {
			paths << r.output.trim_space()
		}
	} else if common.command_exists('kdialog') {
		r := common.capture_stdout_timeout(['kdialog', '--getopenfilename', common.expand_home('~/Pictures'),
			'*.png *.jpg *.jpeg *.webp *.gif|Images', '--title', title], 300000)
		if r.exit_code == 0 && r.output.trim_space() != '' {
			paths << r.output.trim_space()
		}
	}
	emit_paths_json(paths)
	return 0
}

pub fn cmd_set_avatar(args []string) int {
	home := os.getenv('HOME')
	if home == '' {
		println('{"ok":false,"error":"HOME not set"}')
		return 1
	}
	face_path := os.join_path(home, '.face')
	sddm_dir := '/var/lib/sddm-quickshell'
	sddm_face := os.join_path(sddm_dir, 'face')
	if args.len >= 1 && args[0] == '--clear' {
		os.rm(face_path) or {}
		os.rm(sddm_face) or {}
		println('{"ok":true,"cleared":true}')
		return 0
	}
	if args.len < 1 || args[0] == '' {
		println('{"ok":false,"error":"Missing image path"}')
		return 2
	}
	src := common.expand_home(args[0])
	if !os.is_file(src) {
		println('{"ok":false,"error":"Image file not found"}')
		return 1
	}
	tmp_png := os.join_path(common.user_runtime_dir(), 'qs_avatar_${os.getpid()}.png')
	tool := common.magick_tool()
	mut converted := false
	if tool != '' {
		r := common.capture_timeout([tool, src, '-auto-orient', '-resize', '512x512^', '-gravity',
			'center', '-extent', '512x512', 'PNG:${tmp_png}'], 15000)
		converted = r.exit_code == 0 && os.is_file(tmp_png) && os.file_size(tmp_png) > 0
	}
	read_from := if converted { tmp_png } else { src }
	bytes := os.read_file(read_from) or {
		if converted {
			os.rm(tmp_png) or {}
		}
		println('{"ok":false,"error":"Failed to read processed avatar"}')
		return 1
	}
	if converted {
		os.rm(tmp_png) or {}
	}
	if bytes.len == 0 || !common.atomic_write_bytes(face_path, bytes, true, 0o644) {
		println('{"ok":false,"error":"Failed to write ~/.face"}')
		return 1
	}
	mut sddm_synced := false
	if os.is_dir(sddm_dir) && os.is_writable(sddm_dir) {
		sddm_synced = common.atomic_write_bytes(sddm_face, bytes, true, 0o664)
	}
	println('{"ok":true,"path":${common.json_str(face_path)},"sddmSynced":${sddm_synced}}')
	return 0
}

pub fn cmd_show_in_folder(args []string) int {
	if args.len < 1 || args[0] == '' {
		return 2
	}
	abs_path := os.real_path(common.expand_home(args[0]))
	uri := path_to_file_uri(abs_path)
	mut shown := false
	if common.command_exists('gdbus') {
		r := common.capture_timeout(['gdbus', 'call', '--session', '--dest', 'org.freedesktop.FileManager1',
			'--object-path', '/org/freedesktop/FileManager1', '--method',
			'org.freedesktop.FileManager1.ShowItems', "['${uri}']", ''], 4000)
		shown = r.exit_code == 0
	}
	if !shown && common.command_exists('xdg-open') {
		target := if os.is_dir(abs_path) { abs_path } else { os.dir(abs_path) }
		common.run_silent(['xdg-open', target])
	}
	return 0
}
