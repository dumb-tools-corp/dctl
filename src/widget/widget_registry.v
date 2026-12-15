module widget

import common

import os
import strings
import time

fn upsert_widget_rec(mut rec WidgetRec) !WidgetRec {
	mut db := open_widget_db()!
	defer {
		db.close() or {}
	}
	now := time.now().unix()
	existing := load_widget_by_id(db, rec.id)
	rec.installed_at = if e := existing { e.installed_at } else { now }
	rec.updated_at = now
	if e := existing {
		if e.qml_sha256 == rec.qml_sha256 && e.status == 'approved' && rec.source == e.source {
			rec.status = 'approved'
		}
	}
	db.exec('INSERT INTO widgets (id,name,description,category,icon,version,source,path,entry_qml,settings_qml,setup_hook,geometry_json,schema_json,manifest_sha256,qml_sha256,audit_flags_json,status,installed_at,updated_at) VALUES (${sql_quote(rec.id)},${sql_quote(rec.name)},${sql_quote(rec.description)},${sql_quote(rec.category)},${sql_quote(rec.icon)},${sql_quote(rec.version)},${sql_quote(rec.source)},${sql_quote(rec.path)},${sql_quote(rec.entry_qml)},${sql_quote(rec.settings_qml)},${sql_quote(rec.setup_hook)},${sql_quote(rec.geometry_json)},${sql_quote(rec.schema_json)},${sql_quote(rec.manifest_sha256)},${sql_quote(rec.qml_sha256)},${sql_quote(rec.audit_flags)},${sql_quote(rec.status)},${rec.installed_at},${rec.updated_at}) ON CONFLICT(id) DO UPDATE SET name=excluded.name,description=excluded.description,category=excluded.category,icon=excluded.icon,version=excluded.version,source=excluded.source,path=excluded.path,entry_qml=excluded.entry_qml,settings_qml=excluded.settings_qml,setup_hook=excluded.setup_hook,geometry_json=excluded.geometry_json,schema_json=excluded.schema_json,manifest_sha256=excluded.manifest_sha256,qml_sha256=excluded.qml_sha256,audit_flags_json=excluded.audit_flags_json,status=excluded.status,updated_at=excluded.updated_at;')!
	mut prev_states := map[string]string{}
	if e := existing {
		for p in e.perms {
			prev_states[p.id] = p.state
		}
	}
	db.exec('DELETE FROM widget_permissions WHERE widget_id = ${sql_quote(rec.id)};')!
	for p in rec.perms {
		st := if rec.source == 'builtin' {
			'granted'
		} else if prev := prev_states[p.id] {
			prev
		} else {
			p.state
		}
		db.exec('INSERT INTO widget_permissions (widget_id,permission,scope,reason,state,updated_at) VALUES (${sql_quote(rec.id)},${sql_quote(p.id)},${sql_quote(p.scope_json)},${sql_quote(p.reason)},${sql_quote(st)},${now});')!
	}
	return load_widget_by_id(db, rec.id) or { rec }
}

fn sub_widget_register(args []string) int {
	if args.len < 1 {
		eprintln('usage: dctl widget register <dir> [--builtin] [--no-notify]')
		return 2
	}
	pkg_dir := common.expand_home(args[0])
	source := if '--builtin' in args { 'builtin' } else { 'user' }
	mut rec, _ := parse_widget_manifest(pkg_dir, source) or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	saved := upsert_widget_rec(mut rec) or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	println('{"ok":true,"widget":${serialize_widget_rec(saved)}}')
	return 0
}

fn sub_widget_scan(args []string, source string) int {
	dir := if args.len > 0 && !args[0].starts_with('--') {
		common.expand_home(args[0])
	} else if source == 'builtin' {
		common.expand_home('~/.config/quickshell/widgets/builtin')
	} else {
		widget_user_dir()
	}
	mut count := 0
	if os.is_dir(dir) {
		for name in common.list_dir_sorted(dir) {
			p := os.join_path(dir, name)
			if os.is_dir(p) && os.is_file(os.join_path(p, 'manifest.json')) {
				mut rec, _ := parse_widget_manifest(p, source) or { continue }
				upsert_widget_rec(mut rec) or { continue }
				count++
			}
		}
	}
	println('{"ok":true,"scanned":${count},"dir":${common.json_str(dir)}}')
	return 0
}

fn sub_widget_list() int {
	mut db := open_widget_db() or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	defer {
		db.close() or {}
	}
	ws := load_all_widgets(db)
	mut sb := strings.new_builder(1024)
	sb.write_string('{"ok":true,"db":${common.json_str(widget_db_path())},"widgetsDir":${common.json_str(widget_user_dir())},"widgets":[')
	for i, w in ws {
		if i > 0 {
			sb.write_u8(`,`)
		}
		sb.write_string(serialize_widget_rec(w))
	}
	sb.write_string(']}')
	println(sb.str())
	return 0
}

fn sub_widget_get(args []string) int {
	if args.len < 1 {
		eprintln('usage: dctl widget get <id>')
		return 2
	}
	mut db := open_widget_db() or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	defer {
		db.close() or {}
	}
	w := load_widget_by_id(db, args[0]) or {
		println('{"ok":false,"error":"Widget not found"}')
		return 1
	}
	println('{"ok":true,"widget":${serialize_widget_rec(w)}}')
	return 0
}

fn sub_widget_approve(args []string) int {
	if args.len < 1 {
		return 2
	}
	id := args[0]
	grant_all := '--all' in args
	now := time.now().unix()
	mut db := open_widget_db() or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	defer {
		db.close() or {}
	}
	db.exec('UPDATE widgets SET status = "approved", updated_at = ${now} WHERE id = ${sql_quote(id)};') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	if grant_all {
		db.exec('UPDATE widget_permissions SET state = "granted", updated_at = ${now} WHERE widget_id = ${sql_quote(id)};') or {}
	}
	w := load_widget_by_id(db, id) or {
		println('{"ok":false,"error":"Widget not found"}')
		return 1
	}
	println('{"ok":true,"widget":${serialize_widget_rec(w)}}')
	return 0
}

fn sub_widget_set_perm(args []string) int {
	if args.len < 3 {
		return 2
	}
	now := time.now().unix()
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	db.exec('UPDATE widget_permissions SET state = ${sql_quote(args[2])}, updated_at = ${now} WHERE widget_id = ${sql_quote(args[0])} AND permission = ${sql_quote(args[1])};') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	println('{"ok":true}')
	return 0
}

fn sub_widget_set_status(args []string) int {
	if args.len < 2 {
		return 2
	}
	now := time.now().unix()
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	db.exec('UPDATE widgets SET status = ${sql_quote(args[1])}, updated_at = ${now} WHERE id = ${sql_quote(args[0])};') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	println('{"ok":true}')
	return 0
}

fn sub_widget_remove(args []string) int {
	if args.len < 1 {
		return 2
	}
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	db.exec('DELETE FROM widgets WHERE id = ${sql_quote(args[0])};') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	println('{"ok":true,"removed":${common.json_str(args[0])}}')
	return 0
}
