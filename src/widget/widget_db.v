module widget

import common

import db.sqlite
import os
import strings

struct WidgetPerm {
mut:
	id         string
	scope_json string = '[]'
	reason     string
	state      string = 'pending'
}

struct WidgetRec {
mut:
	id              string
	name            string
	description     string
	category        string = 'Utilities'
	icon            string = '󰕮'
	version         string = '1.0.0'
	source          string = 'user'
	path            string
	entry_qml       string = 'Widget.qml'
	settings_qml    string
	setup_hook      string
	geometry_json   string = '{}'
	schema_json     string = '[]'
	manifest_sha256 string
	qml_sha256      string
	audit_flags     string = '[]'
	status          string = 'pending'
	installed_at    i64
	updated_at      i64
	perms           []WidgetPerm
}

fn widget_data_dir() string {
	xdg := os.getenv('XDG_DATA_HOME')
	base := if xdg != '' { xdg } else { common.expand_home('~/.local/share') }
	return os.join_path(base, 'quickshell')
}

fn widget_db_path() string {
	return os.join_path(widget_data_dir(), 'widgets.db')
}

fn widget_user_dir() string {
	return os.join_path(widget_data_dir(), 'widgets')
}

fn sql_quote(s string) string {
	return "'" + s.replace("'", "''") + "'"
}

fn open_widget_db() !sqlite.DB {
	db_path := widget_db_path()
	os.mkdir_all(os.dir(db_path)) or {}
	mut db := sqlite.connect(db_path)!
	db.busy_timeout(3000)
	db.exec('PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;')!
	db.exec('CREATE TABLE IF NOT EXISTS widgets (
		id TEXT PRIMARY KEY,
		name TEXT NOT NULL,
		description TEXT NOT NULL DEFAULT "",
		category TEXT NOT NULL DEFAULT "Utilities",
		icon TEXT NOT NULL DEFAULT "󰕮",
		version TEXT NOT NULL DEFAULT "1.0.0",
		source TEXT NOT NULL DEFAULT "user",
		path TEXT NOT NULL,
		entry_qml TEXT NOT NULL DEFAULT "Widget.qml",
		settings_qml TEXT NOT NULL DEFAULT "",
		setup_hook TEXT NOT NULL DEFAULT "",
		geometry_json TEXT NOT NULL DEFAULT "{}",
		schema_json TEXT NOT NULL DEFAULT "[]",
		manifest_sha256 TEXT NOT NULL DEFAULT "",
		qml_sha256 TEXT NOT NULL DEFAULT "",
		audit_flags_json TEXT NOT NULL DEFAULT "[]",
		status TEXT NOT NULL DEFAULT "pending",
		installed_at INTEGER NOT NULL,
		updated_at INTEGER NOT NULL
	);')!
	db.exec('CREATE TABLE IF NOT EXISTS widget_permissions (
		widget_id TEXT NOT NULL REFERENCES widgets(id) ON DELETE CASCADE,
		permission TEXT NOT NULL,
		scope TEXT NOT NULL DEFAULT "[]",
		reason TEXT NOT NULL DEFAULT "",
		state TEXT NOT NULL DEFAULT "pending",
		updated_at INTEGER NOT NULL,
		PRIMARY KEY (widget_id, permission)
	);')!
	db.exec('CREATE TABLE IF NOT EXISTS widget_kv (
		widget_id TEXT NOT NULL REFERENCES widgets(id) ON DELETE CASCADE,
		namespace TEXT NOT NULL,
		key TEXT NOT NULL,
		value_json TEXT NOT NULL,
		updated_at INTEGER NOT NULL,
		PRIMARY KEY (widget_id, namespace, key)
	);')!
	return db
}

fn load_widget_perms(db sqlite.DB, id string) []WidgetPerm {
	mut out := []WidgetPerm{}
	rows := db.exec('SELECT permission, scope, reason, state FROM widget_permissions WHERE widget_id = ${sql_quote(id)} ORDER BY permission;') or {
		return out
	}
	for row in rows {
		if row.vals.len >= 4 {
			out << WidgetPerm{
				id:         row.vals[0]
				scope_json: if row.vals[1] != '' { row.vals[1] } else { '[]' }
				reason:     row.vals[2]
				state:      row.vals[3]
			}
		}
	}
	return out
}

fn row_to_widget(db sqlite.DB, vals []string) WidgetRec {
	id := vals[0]
	return WidgetRec{
		id:              id
		name:            vals[1]
		description:     vals[2]
		category:        vals[3]
		icon:            vals[4]
		version:         vals[5]
		source:          vals[6]
		path:            vals[7]
		entry_qml:       vals[8]
		settings_qml:    vals[9]
		setup_hook:      vals[10]
		geometry_json:   if vals[11] != '' { vals[11] } else { '{}' }
		schema_json:     if vals[12] != '' { vals[12] } else { '[]' }
		manifest_sha256: vals[13]
		qml_sha256:      vals[14]
		audit_flags:     if vals[15] != '' { vals[15] } else { '[]' }
		status:          vals[16]
		installed_at:    common.leading_i64(vals[17], 0)
		updated_at:      common.leading_i64(vals[18], 0)
		perms:           load_widget_perms(db, id)
	}
}

fn load_widget_by_id(db sqlite.DB, id string) ?WidgetRec {
	rows := db.exec('SELECT id,name,description,category,icon,version,source,path,entry_qml,settings_qml,setup_hook,geometry_json,schema_json,manifest_sha256,qml_sha256,audit_flags_json,status,installed_at,updated_at FROM widgets WHERE id = ${sql_quote(id)} LIMIT 1;') or {
		return none
	}
	if rows.len == 0 || rows[0].vals.len < 19 {
		return none
	}
	return row_to_widget(db, rows[0].vals)
}

fn load_all_widgets(db sqlite.DB) []WidgetRec {
	mut out := []WidgetRec{}
	rows := db.exec('SELECT id,name,description,category,icon,version,source,path,entry_qml,settings_qml,setup_hook,geometry_json,schema_json,manifest_sha256,qml_sha256,audit_flags_json,status,installed_at,updated_at FROM widgets ORDER BY source ASC, name ASC;') or {
		return out
	}
	for row in rows {
		if row.vals.len >= 19 {
			out << row_to_widget(db, row.vals)
		}
	}
	return out
}

fn serialize_widget_rec(w WidgetRec) string {
	entry_path := os.join_path(w.path, w.entry_qml)
	settings_url := if w.settings_qml != '' {
		'file://' + os.join_path(w.path, w.settings_qml)
	} else {
		''
	}
	mut sb := strings.new_builder(512)
	sb.write_string('{"id":${common.json_str(w.id)},"name":${common.json_str(w.name)},"description":${common.json_str(w.description)},')
	sb.write_string('"category":${common.json_str(w.category)},"icon":${common.json_str(w.icon)},"version":${common.json_str(w.version)},')
	sb.write_string('"source":${common.json_str(w.source)},"path":${common.json_str(w.path)},"entry":${common.json_str(w.entry_qml)},')
	sb.write_string('"entryPath":${common.json_str(entry_path)},"sourceUrl":${common.json_str('file://' + entry_path)},')
	sb.write_string('"settingsView":${common.json_str(w.settings_qml)},"settingsUrl":${common.json_str(settings_url)},')
	sb.write_string('"setupHook":${common.json_str(w.setup_hook)},"geometry":${w.geometry_json},"settingsSchema":${w.schema_json},')
	sb.write_string('"manifestSha256":${common.json_str(w.manifest_sha256)},"qmlSha256":${common.json_str(w.qml_sha256)},')
	sb.write_string('"auditFlags":${w.audit_flags},"status":${common.json_str(w.status)},')
	sb.write_string('"installedAt":${w.installed_at},"updatedAt":${w.updated_at},"permissions":[')
	for i, p in w.perms {
		if i > 0 {
			sb.write_u8(`,`)
		}
		sb.write_string('{"id":${common.json_str(p.id)},"scope":${p.scope_json},"reason":${common.json_str(p.reason)},"state":${common.json_str(p.state)}}')
	}
	sb.write_string(']}')
	return sb.str()
}
