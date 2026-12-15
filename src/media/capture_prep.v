module media

import common

import json2
import os
import strings

struct CapWindow {
mut:
	x        f64
	y        f64
	w        f64
	h        f64
	title    string
	class    string
	floating bool
}

struct CapMonitor {
mut:
	name         string
	x            f64
	y            f64
	w            f64
	h            f64
	scale        f64
	transform    int
	freeze_path  string
	windows      []CapWindow
}

struct FreezeJob {
	name string
	path string
}

fn grim_one(job FreezeJob) bool {
	r := common.capture_timeout(['grim', '-o', job.name, job.path], 5000)
	return r.exit_code == 0 && !r.timed_out
}

fn safe_monitor_name(name string) string {
	mut out := ''
	for c in name.bytes() {
		if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
			|| c == `.` || c == `_` || c == `-` {
			out += c.ascii_str()
		} else {
			out += '_'
		}
	}
	return out
}


pub fn cmd_capture_prep(args []string) int {
	runtime := if args.len >= 1 && args[0] != '' { args[0] } else { common.user_runtime_dir() }

	mon_r := common.capture_timeout(['hyprctl', 'monitors', '-j'], 5000)
	if mon_r.exit_code != 0 || mon_r.timed_out {
		return 1
	}
	clients_r := common.capture_timeout(['hyprctl', 'clients', '-j'], 5000)
	clients_text := if clients_r.exit_code == 0 && !clients_r.timed_out {
		clients_r.output
	} else {
		'[]'
	}

	mon_root := json2.decode[json2.Any](mon_r.output) or { return 1 }
	mon_arr := match mon_root {
		[]json2.Any { mon_root }
		else { return 1 }
	}
	if mon_arr.len == 0 {
		return 1
	}
	mut clients := []map[string]json2.Any{}
	if cr := json2.decode[json2.Any](clients_text) {
		for cv in json_array(cr) {
			if co := json_obj_map(cv) {
				clients << co
			}
		}
	}

	mut monitors := []CapMonitor{}
	mut focused := ''
	for mv in mon_arr {
		mo := json_obj_map(mv) or { continue }
		name := common.obj_str(mo, 'name', '')
		if name == '' {
			continue
		}
		is_focused := common.bool_field(mo, 'focused')
		if focused == '' || is_focused {
			if is_focused {
				focused = name
			} else if focused == '' {
				focused = name
			}
		}
		mut scale := common.obj_num(mo, 'scale', 1.0)
		if scale <= 0.0 {
			scale = 1.0
		}
		transform := int(common.obj_num(mo, 'transform', 0.0))
		mut pw := common.obj_num(mo, 'width', 1920.0)
		mut ph := common.obj_num(mo, 'height', 1080.0)
		if transform == 1 || transform == 3 || transform == 5 || transform == 7 {
			tmp := pw
			pw = ph
			ph = tmp
		}
		mx := common.obj_num(mo, 'x', 0.0)
		my := common.obj_num(mo, 'y', 0.0)
		mut ws_id := i64(-999999)
		if wsv := mo['activeWorkspace'] {
			if wo := json_obj_map(wsv) {
				ws_id = i64(common.obj_num(wo, 'id', -999999.0))
			}
		}
		mut wins := []CapWindow{}
		for co in clients {
			if !common.bool_field(co, 'mapped') || common.bool_field(co, 'hidden') {
				continue
			}
			mut cws := i64(-999998)
			if wsv := co['workspace'] {
				if wo := json_obj_map(wsv) {
					cws = i64(common.obj_num(wo, 'id', -999998.0))
				}
			}
			if cws != ws_id {
				continue
			}
			at := json_array(co['at'] or { json2.Any(json2.Null{}) })
			size := json_array(co['size'] or { json2.Any(json2.Null{}) })
			if at.len < 2 || size.len < 2 {
				continue
			}
			sw := any_f64(size[0], 0.0)
			sh := any_f64(size[1], 0.0)
			if sw < 10.0 || sh < 10.0 {
				continue
			}
			ax := any_f64(at[0], 0.0)
			ay := any_f64(at[1], 0.0)
			mut title := common.obj_str(co, 'title', '')
			cls := common.obj_str(co, 'class', '')
			if title == '' {
				title = if cls == '' { 'Window' } else { cls }
			}
			wins << CapWindow{
				x:        ax - mx
				y:        ay - my
				w:        sw
				h:        sh
				title:    title
				class:    cls
				floating: common.bool_field(co, 'floating')
			}
		}
		wins.sort_with_compare(fn (a &CapWindow, b &CapWindow) int {
			fa := if a.floating { 0 } else { 1 }
			fb := if b.floating { 0 } else { 1 }
			return fa - fb
		})
		freeze := os.join_path(runtime, 'qs_capture_freeze_${safe_monitor_name(name)}.png')
		monitors << CapMonitor{
			name:        name
			x:           mx
			y:           my
			w:           pw / scale
			h:           ph / scale
			scale:       scale
			transform:   transform
			freeze_path: freeze
			windows:     wins
		}
	}
	if monitors.len == 0 {
		return 1
	}

	mut ok_all := true
	if monitors.len == 1 {
		ok_all = grim_one(FreezeJob{
			name: monitors[0].name
			path: monitors[0].freeze_path
		})
	} else {
		mut threads := []thread bool{cap: monitors.len}
		for m in monitors {
			threads << spawn grim_one(FreezeJob{
				name: m.name
				path: m.freeze_path
			})
		}
		for t in threads {
			if !t.wait() {
				ok_all = false
			}
		}
	}
	if !ok_all {
		return 1
	}

	mut sb := strings.new_builder(512)
	sb.write_string('{"focused":${common.json_str(focused)},"monitors":{')
	for mi, m in monitors {
		if mi > 0 {
			sb.write_string(',')
		}
		sb.write_string('${common.json_str(m.name)}:{"name":${common.json_str(m.name)},"x":${m.x:.6g},"y":${m.y:.6g},"w":${m.w:.6g},"h":${m.h:.6g},"scale":${m.scale:.6g},"freezePath":${common.json_str(m.freeze_path)},"windows":[')
		for wi, w in m.windows {
			if wi > 0 {
				sb.write_string(',')
			}
			sb.write_string('{"x":${w.x:.6g},"y":${w.y:.6g},"w":${w.w:.6g},"h":${w.h:.6g},"title":${common.json_str(w.title)},"class":${common.json_str(w.class)},"floating":${w.floating}}')
		}
		sb.write_string(']}')
	}
	sb.write_string('},"freezePaths":[')
	for mi, m in monitors {
		if mi > 0 {
			sb.write_string(',')
		}
		sb.write_string(common.json_str(m.freeze_path))
	}
	sb.write_string(']}\n')
	print(sb.str())
	return 0
}

// ---------------------------------------------------------------------------
// sample-color
// ---------------------------------------------------------------------------

