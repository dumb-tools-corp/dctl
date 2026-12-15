module widget

import common

import json2
import net.http
import net.urllib

fn parse_scope_list(scope_json string) []string {
	mut out := []string{}
	parsed := json2.decode[json2.Any](scope_json) or { return out }
	for item in parsed.as_array() {
		out << item.str()
	}
	return out
}

fn is_ssrf_blocked_host(host_in string) bool {
	h := host_in.to_lower().trim_space().trim('[]')
	if h == '' || h == 'localhost' || h.ends_with('.local') || h.ends_with('.internal') {
		return true
	}
	if h == '::1' || h == '0:0:0:0:0:0:0:1' || h.starts_with('fe80:') || h.starts_with('fc')
		|| h.starts_with('fd') {
		return true
	}
	parts := h.split('.')
	if parts.len == 4 {
		a := common.parse_int_safe(parts[0]) or { -1 }
		b := common.parse_int_safe(parts[1]) or { -1 }
		if a >= 0 && b >= 0 {
			if a == 0 || a == 10 || a == 127 || (a == 169 && b == 254)
				|| (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) {
				return true
			}
		}
	}
	return false
}

fn host_matches_scope(host string, scopes []string) bool {
	if scopes.len == 0 {
		return true
	}
	h := host.to_lower()
	for s in scopes {
		p := s.to_lower().trim_space()
		if p == '*' || p == h {
			return true
		}
		if p.starts_with('*.') && h.ends_with(p[1..]) {
			return true
		}
	}
	return false
}

fn sub_widget_net(args []string) int {
	if args.len < 2 {
		return 2
	}
	wid := args[0]
	raw_url := args[1]
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	rec := load_widget_by_id(db, wid) or {
		println('{"ok":false,"denied":true,"error":"Widget not found"}')
		return 1
	}
	if rec.status != 'approved' {
		println('{"ok":false,"denied":true,"error":"Widget is not approved"}')
		return 1
	}
	perm := widget_has_perm(rec, 'network') or {
		println('{"ok":false,"denied":true,"permission":"network","error":"Permission network is not declared"}')
		return 1
	}
	if perm.state != 'granted' {
		println('{"ok":false,"denied":true,"permission":"network","error":"Permission network is not granted"}')
		return 1
	}
	u := urllib.parse(raw_url) or {
		println('{"ok":false,"denied":true,"error":"Invalid URL"}')
		return 1
	}
	if u.scheme != 'http' && u.scheme != 'https' {
		println('{"ok":false,"denied":true,"error":"Only http/https URLs are permitted"}')
		return 1
	}
	host := u.hostname()
	if is_ssrf_blocked_host(host) {
		println('{"ok":false,"denied":true,"error":"Loopback and private network hosts are blocked"}')
		return 1
	}
	if !host_matches_scope(host, parse_scope_list(perm.scope_json)) {
		println('{"ok":false,"denied":true,"error":"Host is outside granted network scope"}')
		return 1
	}
	mut cfg := http.FetchConfig{
		url:    raw_url
		method: .get
	}
	resp := http.fetch(cfg) or {
		println('{"ok":false,"error":${common.json_str(err.msg())}}')
		return 1
	}
	body := if resp.body.len > 524288 { resp.body[..524288] } else { resp.body }
	println('{"ok":${resp.status_code >= 200 && resp.status_code < 400},"status":${resp.status_code},"body":${common.json_str(body)}}')
	return 0
}

fn sub_widget_exec_impl(args []string, perm_name string) int {
	if args.len < 2 {
		return 2
	}
	wid := args[0]
	script := args[1]
	mut db := open_widget_db() or { return 1 }
	defer {
		db.close() or {}
	}
	rec := load_widget_by_id(db, wid) or {
		println('{"ok":false,"denied":true,"error":"Widget not found"}')
		return 1
	}
	if rec.status != 'approved' {
		println('{"ok":false,"denied":true,"error":"Widget is not approved"}')
		return 1
	}
	perm := widget_has_perm(rec, perm_name) or {
		println('{"ok":false,"denied":true,"permission":${common.json_str(perm_name)},"error":"Permission is not declared"}')
		return 1
	}
	if perm.state != 'granted' {
		println('{"ok":false,"denied":true,"permission":${common.json_str(perm_name)},"error":"Permission is not granted"}')
		return 1
	}
	scopes := parse_scope_list(perm.scope_json)
	if scopes.len > 0 && '*' !in scopes && script !in scopes {
		println('{"ok":false,"denied":true,"permission":${common.json_str(perm_name)},"error":"Script is outside granted scope"}')
		return 1
	}
	script_abs := resolve_pkg_file(rec.path, script) or {
		println('{"ok":false,"error":"Script not found inside widget package"}')
		return 1
	}
	mut cmd := ['/usr/bin/sh', script_abs]
	for a in args[2..] {
		cmd << a
	}
	r := common.capture_timeout(cmd, 15000)
	if r.timed_out {
		println('{"ok":false,"error":"Helper script timed out"}')
		return 1
	}
	out := if r.output.len > 262144 { r.output[..262144] } else { r.output }
	println('{"ok":${r.exit_code == 0},"exitCode":${r.exit_code},"output":${common.json_str(out)}}')
	return if r.exit_code == 0 { 0 } else { 1 }
}
