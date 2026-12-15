module daemon

import sys

import common

import os

pub fn cmd_nm_monitor(_ []string) int {
	bin := os.find_abs_path_of_executable('nmcli') or {
		eprintln('dctl nm-monitor: nmcli not found')
		return 1
	}
	os.execvp(bin, ['monitor']) or {
		eprintln('dctl nm-monitor: exec failed: ${err}')
		return 1
	}
	return 0
}

pub fn cmd_nm_connect(_ []string) int {
	ssid := common.env_or('NM_SSID', '').trim_space()
	pass := os.getenv('NM_PASS')
	sec := common.env_or('NM_SEC', 'wpa-psk').trim_space().to_lower()
	ident := common.env_or('NM_IDENT', '').trim_space()
	anon_ident := common.env_or('NM_ANON_IDENT', '').trim_space()
	eap := common.env_or('NM_EAP', 'peap').trim_space().to_lower()
	ifname := common.env_or('NM_IFNAME', '').trim_space()
	hidden := common.env_or('NM_HIDDEN', '0') == '1'

	if ssid == '' {
		eprintln('NM_SSID is required')
		return 2
	}
	if !common.command_exists('nmcli') {
		eprintln('nmcli not found')
		return 1
	}

	mut target_if := ifname
	if target_if == '' {
		det, _, _, _ := sys.detect_wifi_interface()
		target_if = det
	}

	// Remove stale conflicting profile with same name before recreating
	common.capture_timeout(['nmcli', 'connection', 'delete', 'id', ssid], 3000)

	mut add_cmd := ['nmcli', 'connection', 'add', 'type', 'wifi', 'con-name', ssid, 'ssid', ssid]
	if target_if != '' {
		add_cmd << ['ifname', target_if]
	}
	if hidden {
		add_cmd << ['802-11-wireless.hidden', 'yes']
	}
	r_add := common.capture_timeout(add_cmd, 8000)
	if r_add.exit_code != 0 {
		eprintln(r_add.output.trim_space())
		return 1
	}

	if sec == 'wpa-psk' && pass != '' {
		r_mod := common.capture_timeout(['nmcli', 'connection', 'modify', ssid, 'wifi-sec.key-mgmt',
			'wpa-psk', 'wifi-sec.psk', pass], 5000)
		if r_mod.exit_code != 0 {
			common.capture_timeout(['nmcli', 'connection', 'delete', 'id', ssid], 3000)
			eprintln(r_mod.output.trim_space())
			return 1
		}
	} else if sec == 'wpa-eap' {
		mut mod_cmd := ['nmcli', 'connection', 'modify', ssid, 'wifi-sec.key-mgmt', 'wpa-eap',
			'802-1x.eap', eap, '802-1x.identity', ident, '802-1x.password', pass]
		if eap == 'peap' || eap == 'ttls' {
			mod_cmd << ['802-1x.phase2-auth', 'mschapv2']
		}
		if anon_ident != '' {
			mod_cmd << ['802-1x.anonymous-identity', anon_ident]
		}
		r_mod := common.capture_timeout(mod_cmd, 5000)
		if r_mod.exit_code != 0 {
			common.capture_timeout(['nmcli', 'connection', 'delete', 'id', ssid], 3000)
			eprintln(r_mod.output.trim_space())
			return 1
		}
	}

	r_up := common.capture_timeout(['nmcli', 'connection', 'up', 'id', ssid], 25000)
	if r_up.exit_code != 0 {
		common.capture_timeout(['nmcli', 'connection', 'delete', 'id', ssid], 3000)
		eprintln(r_up.output.trim_space())
		return 1
	}
	println(r_up.output.trim_space())
	return 0
}
