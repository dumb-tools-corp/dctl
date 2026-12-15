module widget

import common

import json2
import os
import strings
import time

fn widget_has_perm(w WidgetRec, perm string) ?WidgetPerm {
	for p in w.perms {
		if p.id == perm {
			return p
		}
	}
	return none
}

fn sub_widget_kv_get(args []string) int {
	if args.len < 3 {
		return 2
	}
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	rows := db.exec('SELECT value_json FROM widget_kv WHERE widget_id = ${sql_quote(args[0])} AND namespace = ${sql_quote(args[1])} AND key = ${sql_quote(args[2])} LIMIT 1;') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	if rows.len == 0 || rows[0].vals.len == 0 {
		println('{"ok":true,"found":false,"value":null}')
		return 0
	}
	println('{"ok":true,"found":true,"value":${rows[0].vals[0]}}')
	return 0
}

fn sub_widget_kv_set(args []string) int {
	if args.len < 4 {
		return 2
	}
	wid := args[0]
	ns := args[1]
	key := args[2]
	val_json := args[3]
	if val_json.len > 524288 {
		println('{"ok":false,"error":"Value exceeds 512KB limit"}')
		return 1
	}
	json2.decode[json2.Any](val_json) or {
		println('{"ok":false,"error":"value must be valid JSON"}')
		return 1
	}
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	now := time.now().unix()
	db.exec('INSERT INTO widget_kv (widget_id,namespace,key,value_json,updated_at) VALUES (${sql_quote(wid)},${sql_quote(ns)},${sql_quote(key)},${sql_quote(val_json)},${now}) ON CONFLICT(widget_id,namespace,key) DO UPDATE SET value_json=excluded.value_json,updated_at=excluded.updated_at;') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	println('{"ok":true}')
	return 0
}

fn sub_widget_kv_clear(args []string) int {
	if args.len < 1 {
		return 2
	}
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	if args.len >= 2 {
		db.exec('DELETE FROM widget_kv WHERE widget_id = ${sql_quote(args[0])} AND namespace = ${sql_quote(args[1])};') or {
			return 1
		}
	} else {
		db.exec('DELETE FROM widget_kv WHERE widget_id = ${sql_quote(args[0])};') or { return 1 }
	}
	println('{"ok":true}')
	return 0
}

fn sub_widget_kv_dump(args []string) int {
	mut db := open_widget_db() or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	defer {
		db.close() or {}
	}
	where := if args.len > 0 && args[0] != '' {
		' WHERE widget_id = ${sql_quote(args[0])}'
	} else {
		''
	}
	rows := db.exec('SELECT widget_id, namespace, key, value_json FROM widget_kv${where} ORDER BY widget_id, namespace, key;') or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	mut tree := map[string]map[string]map[string]string{}
	for row in rows {
		if row.vals.len < 4 {
			continue
		}
		wid, ns, k, v := row.vals[0], row.vals[1], row.vals[2], row.vals[3]
		if wid !in tree {
			tree[wid] = map[string]map[string]string{}
		}
		if ns !in tree[wid] {
			tree[wid][ns] = map[string]string{}
		}
		tree[wid][ns][k] = v
	}
	mut sb := strings.new_builder(512)
	sb.write_string('{"ok":true,"widgets":{')
	mut w_first := true
	for wid, ns_map in tree {
		if !w_first {
			sb.write_u8(`,`)
		}
		w_first = false
		sb.write_string('${common.json_str(wid)}:{')
		mut n_first := true
		for ns, kv_map in ns_map {
			if !n_first {
				sb.write_u8(`,`)
			}
			n_first = false
			sb.write_string('${common.json_str(ns)}:{')
			mut k_first := true
			for k, v in kv_map {
				if !k_first {
					sb.write_u8(`,`)
				}
				k_first = false
				sb.write_string('${common.json_str(k)}:${v}')
			}
			sb.write_u8(`}`)
		}
		sb.write_u8(`}`)
	}
	sb.write_string('}}')
	println(sb.str())
	return 0
}

fn sub_widget_migrate_legacy(args []string) int {
	if args.len < 1 {
		println('{"ok":true,"migrated":0}')
		return 0
	}
	path := common.expand_home(args[0])
	if !os.is_file(path) {
		println('{"ok":true,"migrated":0}')
		return 0
	}
	raw := os.read_file(path) or {
		println('{"ok":true,"migrated":0}')
		return 0
	}
	parsed := json2.decode[json2.Any](raw) or {
		println('{"ok":true,"migrated":0}')
		return 0
	}
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	now := time.now().unix()
	mut count := 0
	for wid, val in parsed.as_map() {
		if load_widget_by_id(db, wid) == none {
			continue
		}
		for k, kv in val.as_map() {
			vj := json2.encode(kv)
			db.exec('INSERT OR IGNORE INTO widget_kv (widget_id,namespace,key,value_json,updated_at) VALUES (${sql_quote(wid)},"data",${sql_quote(k)},${sql_quote(vj)},${now});') or {
				continue
			}
			count++
		}
	}
	println('{"ok":true,"migrated":${count}}')
	return 0
}
