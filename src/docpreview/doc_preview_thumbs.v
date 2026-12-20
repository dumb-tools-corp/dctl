module docpreview

import common
import strings

fn run_doc_thumbnail(args []string) int {
	mut scale := 128
	mut page := 1
	mut paths := []string{}
	for i := 0; i < args.len; i++ {
		if args[i] == '--scale' && i + 1 < args.len {
			i++
			scale = common.imax(32, common.parse_int_safe(args[i]) or { 128 })
		} else if args[i] == '--page' && i + 1 < args.len {
			i++
			page = common.imax(1, common.parse_int_safe(args[i]) or { 1 })
		} else if args[i] == '--' {
			for j := i + 1; j < args.len; j++ {
				paths << args[j]
			}
			break
		} else {
			paths << args[i]
		}
	}
	mut sb := strings.new_builder(1024)
	sb.write_string('{"ok": true, "thumbDir": ${common.json_str(persistent_thumb_cache_dir())}, "items": [')
	for i, raw_path in paths {
		p := common.expand_home(raw_path)
		it := inspect_doc_entry(p, true, false, page, scale, 0, true)
		if i > 0 {
			sb.write_string(', ')
		}
		sb.write_string('{"path": ${common.json_str(p)}, "kind": ${common.json_str(it.kind)}, "thumbPath": ${common.json_str(it.thumb_path)}}')
	}
	sb.write_string(']}')
	println(sb.str())
	return 0
}

pub fn cmd_doc_thumbnail(args []string) int {
	return run_doc_thumbnail(args)
}
