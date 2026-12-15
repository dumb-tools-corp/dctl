module widget

import common

import crypto.sha256
import json2
import os
import strings

fn is_valid_widget_id(id string) bool {
	if id.len < 2 || id.len > 64 {
		return false
	}
	for c in id.bytes() {
		ok := (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
			|| c == `_` || c == `-`
		if !ok {
			return false
		}
	}
	return true
}

fn resolve_pkg_file(pkg_dir string, rel string) ?string {
	if rel == '' || rel.starts_with('/') || rel.contains('..') {
		return none
	}
	base := os.real_path(pkg_dir)
	full := os.real_path(os.join_path(base, rel))
	if !full.starts_with(base + '/') && full != base {
		return none
	}
	if !os.is_file(full) {
		return none
	}
	return full
}

fn collect_pkg_files(dir string, base string, mut out []string) {
	entries := os.ls(dir) or { return }
	for name in entries {
		if name.starts_with('.') {
			continue
		}
		p := os.join_path(dir, name)
		if os.is_dir(p) {
			collect_pkg_files(p, base, mut out)
		} else if os.is_file(p) {
			ext := os.file_ext(name).to_lower()
			if ext in ['.qml', '.js', '.mjs', '.sh'] {
				rel := if p.starts_with(base + '/') { p[base.len + 1..] } else { name }
				out << rel
			}
		}
	}
}

fn hash_package_sources(pkg_dir string) (string, []string) {
	base := os.real_path(pkg_dir)
	mut files := []string{}
	collect_pkg_files(base, base, mut files)
	files.sort()
	mut combined := strings.new_builder(1024)
	mut flags := []string{}
	for rel in files {
		full := os.join_path(base, rel)
		content := os.read_file(full) or { continue }
		combined.write_string(rel)
		combined.write_u8(0)
		combined.write_string(sha256.hexhash(content))
		combined.write_u8(`\n`)
		if rel.ends_with('.qml') || rel.ends_with('.js') {
			audit_source_text(rel, content, mut flags)
		}
	}
	return sha256.hexhash(combined.str()), flags
}

fn audit_source_text(rel string, txt string, mut flags []string) {
	checks := {
		'Quickshell.Io':   'direct_io_import'
		'Process {':       'direct_process_spawn'
		'FileView {':      'direct_file_view'
		'execDetached':    'direct_exec_detached'
		'XMLHttpRequest':  'direct_xhr'
	}
	for pat, flag in checks {
		if txt.contains(pat) {
			entry := '${flag}:${rel}'
			if entry !in flags {
				flags << entry
			}
		}
	}
}

fn encode_str_array(items []string) string {
	mut sb := strings.new_builder(64)
	sb.write_u8(`[`)
	for i, s in items {
		if i > 0 {
			sb.write_u8(`,`)
		}
		sb.write_string(common.json_str(s))
	}
	sb.write_u8(`]`)
	return sb.str()
}

fn parse_widget_manifest(pkg_dir string, source string) !(WidgetRec, string) {
	mpath := os.join_path(pkg_dir, 'manifest.json')
	raw := os.read_file(mpath) or { return error('manifest.json not found') }
	parsed := json2.decode[json2.Any](raw) or { return error('manifest.json is invalid JSON') }
	obj := parsed.as_map()
	id := common.obj_str(obj, 'id', '').trim_space()
	if !is_valid_widget_id(id) {
		return error('Invalid widget id')
	}
	entry := common.obj_str(obj, 'entry', 'Widget.qml')
	resolve_pkg_file(pkg_dir, entry) or { return error('Entry QML not found in package') }
	settings_qml := common.obj_str(obj, 'settingsView', '')
	if settings_qml != '' {
		resolve_pkg_file(pkg_dir, settings_qml) or { return error('settingsView not found in package') }
	}
	qml_hash, audit_flags := hash_package_sources(pkg_dir)
	mut perms := []WidgetPerm{}
	if pv := obj['permissions'] {
		for item in pv.as_array() {
			pm := item.as_map()
			pid := common.obj_str(pm, 'id', '').trim_space()
			if pid == '' {
				continue
			}
			mut scope_json := '[]'
			if sv := pm['scope'] {
				scope_json = json2.encode(sv)
			}
			perms << WidgetPerm{
				id:         pid
				scope_json: scope_json
				reason:     common.obj_str(pm, 'reason', '')
				state:      if source == 'builtin' { 'granted' } else { 'pending' }
			}
		}
	}
	geom_json := if gv := obj['geometry'] { json2.encode(gv) } else { '{}' }
	schema_json := if sv := obj['settingsSchema'] { json2.encode(sv) } else { '[]' }
	rec := WidgetRec{
		id:              id
		name:            common.obj_str(obj, 'name', id)
		description:     common.obj_str(obj, 'description', '')
		category:        common.obj_str(obj, 'category', 'Utilities')
		icon:            common.obj_str(obj, 'icon', '󰕮')
		version:         common.obj_str(obj, 'version', '1.0.0')
		source:          source
		path:            os.real_path(pkg_dir)
		entry_qml:       entry
		settings_qml:    settings_qml
		setup_hook:      common.obj_str(obj, 'setupHook', '')
		geometry_json:   geom_json
		schema_json:     schema_json
		manifest_sha256: sha256.hexhash(raw)
		qml_sha256:      qml_hash
		audit_flags:     if source == 'builtin' { '[]' } else { encode_str_array(audit_flags) }
		status:          if source == 'builtin' { 'approved' } else { 'pending' }
		perms:           perms
	}
	return rec, ''
}
