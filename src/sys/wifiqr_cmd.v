module sys

import common

import os
import strings

fn escape_wifi(s string) string {
	mut out := ''
	for c in s.bytes() {
		if c == `\\` || c == `;` || c == `,` || c == `:` || c == `"` {
			out += '\\'
		}
		out += c.ascii_str()
	}
	return out
}

fn split_terse(line string) []string {
	mut fields := []string{}
	mut cur := ''
	mut esc := false
	for c in line.bytes() {
		if esc {
			cur += c.ascii_str()
			esc = false
			continue
		}
		if c == `\\` {
			esc = true
			continue
		}
		if c == `:` {
			fields << cur
			cur = ''
			continue
		}
		cur += c.ascii_str()
	}
	fields << cur
	return fields
}

struct WifiCreds {
	found    bool
	ssid     string
	security string
	password string
}

fn nmcli_query(target_in string) WifiCreds {
	mut target := target_in
	// 1. Pick the active Wi-Fi connection when no name was supplied.
	if target == '' {
		r := common.capture_stdout_timeout(['nmcli', '-t', '-f', 'NAME,TYPE,ACTIVE', 'connection',
			'show', '--active'], 3000)
		if r.exit_code == 0 {
			for line in r.output.split('\n') {
				if line.trim_space() == '' {
					continue
				}
				fields := split_terse(line)
				if fields.len >= 3 && fields[1] == '802-11-wireless' && fields[2] == 'yes' {
					target = fields[0]
					break
				}
			}
		}
	}

	// 2. Hotspot credentials written by dshell's hotspot helper.
	if target == 'dshell-hotspot-ap0' {
		mut rt := os.getenv('XDG_RUNTIME_DIR')
		if rt == '' {
			rt = '/tmp'
		}
		raw := os.read_file(os.join_path(rt, 'dshell-hotspot-creds')) or { '' }
		lines := raw.split('\n')
		if lines.len >= 3 && lines[0].trim_space() != '' {
			mut sec := lines[1].trim_space()
			if sec == '' {
				sec = 'WPA'
			}
			return WifiCreds{
				found:    true
				ssid:     lines[0].trim_space()
				security: sec
				password: lines[2].trim_space()
			}
		}
	}

	mut ssid := ''
	mut key_mgmt := ''
	mut psk := ''

	// 3. Ask NetworkManager for the stored profile fields.
	if target != '' {
		r := common.capture_stdout_timeout(['nmcli', '-s', '-g',
			'802-11-wireless.ssid,802-11-wireless-security.key-mgmt,802-11-wireless-security.psk',
			'connection', 'show', '--', target], 3000)
		if r.exit_code == 0 {
			lines := r.output.split('\n')
			if lines.len == 0 || lines[0].trim_space() == '' {
				ssid = target
			} else {
				ssid = lines[0].trim_space()
			}
			if lines.len >= 2 {
				key_mgmt = lines[1].trim_space().to_lower()
			}
			if lines.len >= 3 {
				psk = lines[2].trim_space()
			}
		}
	}

	// 4. Fall back to the currently displayed network.
	if ssid == '' {
		r := common.capture_stdout_timeout(['nmcli', 'device', 'wifi', 'show-password'], 3000)
		if r.exit_code == 0 {
			for line in r.output.split('\n') {
				t := line.trim_space()
				if t.starts_with('SSID:') {
					ssid = t[5..].trim_space()
				} else if t.starts_with('Security:') {
					key_mgmt = t[9..].trim_space().to_lower()
				} else if t.starts_with('Password:') {
					psk = t[9..].trim_space()
				}
			}
		}
	}

	if ssid == '' {
		return WifiCreds{}
	}

	mut sec := 'WPA'
	if psk == '' || key_mgmt.contains('none') {
		sec = 'nopass'
	} else if key_mgmt.contains('wep') {
		sec = 'WEP'
	}
	return WifiCreds{
		found:    true
		ssid:     ssid
		security: sec
		password: psk
	}
}

fn qr_payload_error(n int) string {
	return 'Wi-Fi QR payload too long (${n} bytes; max 230 bytes)'
}

pub fn cmd_wifi_qr(args []string) int {
	conn := if args.len >= 1 { args[0] } else { '' }
	creds := nmcli_query(conn)
	if !creds.found {
		print('{"ok": false, "error": "No active Wi-Fi credentials found"}\n')
		return 0
	}

	payload := 'WIFI:T:${escape_wifi(creds.security)};S:${escape_wifi(creds.ssid)};P:${escape_wifi(creds.password)};;'
	mut chosen := -1
	for v in qr_versions {
		if payload.len + 2 <= v.data {
			chosen = v.ver
			break
		}
	}
	if chosen < 0 {
		msg := qr_payload_error(payload.len)
		print('{"ok": false, "error": ${common.json_str(msg)}}\n')
		return 0
	}
	ver := qr_versions[chosen - 1]
	canvas := qr_build(payload, ver)
	svg := qr_svg(canvas)
	uri := 'data:image/svg+xml;utf8,' + common.url_encode(svg)

	mut sb := strings.new_builder(256 + uri.len)
	sb.write_string('{"ok": true, "ssid": ')
	sb.write_string(common.json_str(creds.ssid))
	sb.write_string(', "security": ')
	sb.write_string(common.json_str(creds.security))
	sb.write_string(', "password": ')
	sb.write_string(common.json_str(creds.password))
	sb.write_string(', "svgUri": ')
	sb.write_string(common.json_str(uri))
	sb.write_string('}\n')
	print(sb.str())
	return 0
}
