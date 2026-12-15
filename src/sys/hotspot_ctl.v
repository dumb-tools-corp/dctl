module sys

import common

import os

fn ensure_ap0_iface(sta_if string) bool {
	if os.exists('/sys/class/net/ap0') {
		return true
	}
	if sta_if == '' || !common.command_exists('iw') {
		return false
	}
	r := common.capture_timeout(['iw', 'dev', sta_if, 'interface', 'add', 'ap0', 'type', '__ap'], 4000)
	if r.exit_code == 0 && os.exists('/sys/class/net/ap0') {
		return true
	}
	if common.command_exists('pkexec') {
		pr := common.capture_timeout(['pkexec', 'iw', 'dev', sta_if, 'interface', 'add', 'ap0', 'type', '__ap'],
			15000)
		return pr.exit_code == 0 && os.exists('/sys/class/net/ap0')
	}
	return false
}

fn remove_ap0_iface() {
	if !os.exists('/sys/class/net/ap0') || !common.command_exists('iw') {
		return
	}
	r := common.capture_timeout(['iw', 'dev', 'ap0', 'del'], 4000)
	if r.exit_code != 0 && common.command_exists('pkexec') {
		common.capture_timeout(['pkexec', 'iw', 'dev', 'ap0', 'del'], 15000)
	}
}

fn hotspot_stop() int {
	conn := common.env_or('HS_CONN', 'dshell-hotspot')
	for name in [conn, 'dshell-hotspot', 'Hotspot'] {
		if name == '' {
			continue
		}
		common.capture_timeout(['nmcli', 'connection', 'down', name], 5000)
	}
	remove_ap0_iface()
	println('{"ok":true,"stopped":true}')
	return 0
}

fn hotspot_start() int {
	ssid := common.env_or('HS_SSID', 'dshell-hotspot').trim_space()
	pass := os.getenv('HS_PASS')
	mode := common.env_or('HS_MODE', 'exclusive')
	mut band := common.env_or('HS_BAND', 'bg')
	caps := detect_hotspot_caps()
	mut sta_if := common.env_or('HS_IFNAME', caps.wifi_if)
	if sta_if == '' {
		sta_if = caps.wifi_if
	}
	if ssid == '' || sta_if == '' {
		println('{"ok":false,"error":"No Wi-Fi interface or SSID provided"}')
		return 1
	}
	mut target_if := sta_if
	mut concurrent := false
	if mode == 'concurrent' && caps.ap_sta_supported {
		if ensure_ap0_iface(sta_if) {
			target_if = 'ap0'
			concurrent = true
			if caps.same_channel_only && caps.sta_band != '' {
				band = caps.sta_band
			}
		}
	}
	conn := 'dshell-hotspot'
	common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
	mut add_cmd := ['nmcli', 'connection', 'add', 'type', 'wifi', 'ifname', target_if, 'con-name',
		conn, 'autoconnect', 'no', 'ssid', ssid, '802-11-wireless.mode', 'ap', '802-11-wireless.band',
		band, 'ipv4.method', 'shared']
	if concurrent && caps.same_channel_only && caps.sta_channel > 0 {
		add_cmd << ['802-11-wireless.channel', '${caps.sta_channel}']
	}
	r_add := common.capture_timeout(add_cmd, 8000)
	if r_add.exit_code != 0 {
		if concurrent {
			remove_ap0_iface()
		}
		println('{"ok":false,"error":${common.json_str(r_add.output.trim_space())}}')
		return 1
	}
	if pass.len >= 8 {
		r_sec := common.capture_timeout(['nmcli', 'connection', 'modify', conn, 'wifi-sec.key-mgmt',
			'wpa-psk', 'wifi-sec.psk', pass], 5000)
		if r_sec.exit_code != 0 {
			common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
			if concurrent {
				remove_ap0_iface()
			}
			println('{"ok":false,"error":"Failed to set hotspot security"}')
			return 1
		}
	}
	r_up := common.capture_timeout(['nmcli', 'connection', 'up', conn], 15000)
	if r_up.exit_code != 0 {
		common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
		if concurrent {
			remove_ap0_iface()
		}
		println('{"ok":false,"error":${common.json_str(r_up.output.trim_space())}}')
		return 1
	}
	println('{"ok":true,"ssid":${common.json_str(ssid)},"ifname":${common.json_str(target_if)},"concurrent":${concurrent}}')
	return 0
}

pub fn cmd_hotspot_ctl(args []string) int {
	if args.len < 1 {
		eprintln('Usage: dctl hotspot-ctl {capabilities|start|stop}')
		return 2
	}
	return match args[0] {
		'capabilities' { cmd_hotspot_capabilities() }
		'start' { hotspot_start() }
		'stop' { hotspot_stop() }
		else {
			eprintln('Usage: dctl hotspot-ctl {capabilities|start|stop}')
			2
		}
	}
}
