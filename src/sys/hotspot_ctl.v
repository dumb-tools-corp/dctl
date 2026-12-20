module sys

import common

import os

fn locally_admin_mac(sta_if string) string {
	raw := (os.read_file('/sys/class/net/${sta_if}/address') or { return '' }).trim_space()
	parts := raw.split(':')
	if parts.len != 6 {
		return ''
	}
	first := int(parts[0].parse_uint(16, 8) or { return '' })
	// Set locally-administered bit (0x02) and clear multicast bit (0x01) so ap0 has a distinct MAC.
	mod := (first | 0x02) & 0xFE
	return '${mod:02x}:${parts[1]}:${parts[2]}:${parts[3]}:${parts[4]}:${parts[5]}'
}

fn run_priv_script(script string, args []string, timeout_ms int) common.CmdResult {
	mut cmd := []string{}
	if os.getuid() != 0 && common.command_exists('pkexec') {
		cmd << 'pkexec'
	}
	cmd << ['sh', '-c', script, '_']
	cmd << args
	return common.capture_timeout(cmd, timeout_ms)
}

fn save_creds_file(ssid string, band string, pass string) {
	p := os.join_path(common.user_runtime_dir(), 'dshell-hotspot-creds')
	os.write_file(p, '${ssid}\n${band}\n${pass}\n') or { return }
	os.chmod(p, 0o600) or {}
}

fn remove_creds_file() {
	p := os.join_path(common.user_runtime_dir(), 'dshell-hotspot-creds')
	os.rm(p) or {}
}

fn hotspot_stop() int {
	conn := common.env_or('HS_CONN', 'dshell-hotspot')
	for name in [conn, 'dshell-hotspot', 'Hotspot'] {
		if name == '' || name == 'dshell-hotspot-ap0' {
			continue
		}
		common.capture_timeout(['nmcli', 'connection', 'down', name], 5000)
	}
	if os.exists('/run/dshell-hotspot') || os.exists('/sys/class/net/ap0') {
		stop_script := r'
if command -v systemctl >/dev/null 2>&1; then
  systemctl stop dshell-ap0-dnsmasq.service dshell-ap0-hostapd.service 2>/dev/null || true
  systemctl reset-failed dshell-ap0-dnsmasq.service dshell-ap0-hostapd.service 2>/dev/null || true
fi
if [ -f /run/dshell-hotspot/hostapd.pid ]; then kill "$(cat /run/dshell-hotspot/hostapd.pid)" 2>/dev/null || true; fi
if [ -f /run/dshell-hotspot/dnsmasq.pid ]; then kill "$(cat /run/dshell-hotspot/dnsmasq.pid)" 2>/dev/null || true; fi
if command -v nft >/dev/null 2>&1; then nft delete table ip dshell_ap0 2>/dev/null || true; fi
if command -v iptables >/dev/null 2>&1; then
  STA=$(cat /run/dshell-hotspot/sta_if 2>/dev/null || true)
  if [ -n "$STA" ]; then
    iptables -t nat -D POSTROUTING -s 10.42.99.0/24 -o "$STA" -j MASQUERADE 2>/dev/null || true
    iptables -D FORWARD -i ap0 -o "$STA" -j ACCEPT 2>/dev/null || true
    iptables -D FORWARD -i "$STA" -o ap0 -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
  fi
fi
if [ -e /sys/class/net/ap0 ]; then iw dev ap0 del 2>/dev/null || true; fi
rm -rf /run/dshell-hotspot
'
		run_priv_script(stop_script, [], 15000)
	}
	remove_creds_file()
	println('{"ok":true,"stopped":true}')
	return 0
}

fn hotspot_start_concurrent(sta_if string, ssid string, pass string, band string, channel int) int {
	if !common.command_exists('hostapd') || !common.command_exists('dnsmasq') || !common.command_exists('iw') {
		println('{"ok":false,"error":"Concurrent Wi-Fi extender requires hostapd, dnsmasq, and iw"}')
		return 1
	}
	hw_mode := if band == 'a' { 'a' } else { 'g' }
	ch := if channel > 0 { channel } else if hw_mode == 'a' { 36 } else { 6 }
	alt_mac := locally_admin_mac(sta_if)

	mut hostapd_cfg := 'interface=ap0\ndriver=nl80211\nssid=${ssid}\nhw_mode=${hw_mode}\nchannel=${ch}\nieee80211n=1\nwmm_enabled=1\nauth_algs=1\nignore_broadcast_ssid=0\n'
	if pass.len >= 8 {
		hostapd_cfg += 'wpa=2\nwpa_passphrase=${pass}\nwpa_key_mgmt=WPA-PSK\nrsn_pairwise=CCMP\n'
	}

	start_script := r'
set -e
STA="$1"
ALT_MAC="$2"
SSID="$3"
HOSTAPD_CFG="$4"
DIR="/run/dshell-hotspot"

cleanup_prev() {
  if command -v systemctl >/dev/null 2>&1; then
    systemctl stop dshell-ap0-dnsmasq.service dshell-ap0-hostapd.service 2>/dev/null || true
    systemctl reset-failed dshell-ap0-dnsmasq.service dshell-ap0-hostapd.service 2>/dev/null || true
  fi
  if [ -f "$DIR/hostapd.pid" ]; then kill "$(cat "$DIR/hostapd.pid")" 2>/dev/null || true; fi
  if [ -f "$DIR/dnsmasq.pid" ]; then kill "$(cat "$DIR/dnsmasq.pid")" 2>/dev/null || true; fi
  if command -v nft >/dev/null 2>&1; then nft delete table ip dshell_ap0 2>/dev/null || true; fi
  if [ -e /sys/class/net/ap0 ]; then iw dev ap0 del 2>/dev/null || true; fi
  rm -rf "$DIR"
}

fail_and_clean() {
  MSG="$1"
  cleanup_prev
  echo "$MSG" >&2
  exit 1
}

cleanup_prev
mkdir -p "$DIR"
chmod 755 "$DIR"

# Create virtual AP interface and keep NetworkManager/wpa_supplicant off it
iw dev "$STA" interface add ap0 type __ap || fail_and_clean "Failed to create ap0 interface"
if command -v nmcli >/dev/null 2>&1; then nmcli device set ap0 managed no 2>/dev/null || true; fi
ip link set dev ap0 down 2>/dev/null || true
if [ -n "$ALT_MAC" ]; then ip link set dev ap0 address "$ALT_MAC" 2>/dev/null || true; fi
iw dev ap0 set type __ap 2>/dev/null || true

printf "%s" "$HOSTAPD_CFG" > "$DIR/hostapd.conf"
chmod 600 "$DIR/hostapd.conf"
printf "%s\n" "$STA" > "$DIR/sta_if"

# Start hostapd in its own system.slice systemd unit (survives Quickshell reloads + auto-restarts on failure)
if command -v systemd-run >/dev/null 2>&1; then
  systemd-run --quiet --unit=dshell-ap0-hostapd \
    --property=Restart=on-failure --property=RestartSec=2 \
    --property=StandardOutput=file:"$DIR/hostapd.log" \
    --property=StandardError=file:"$DIR/hostapd.log" \
    -- /usr/bin/hostapd -P "$DIR/hostapd.pid" "$DIR/hostapd.conf" \
    || fail_and_clean "Failed to launch hostapd unit"
  sleep 0.5
  if ! systemctl is-active --quiet dshell-ap0-hostapd.service; then
    ERR=$(tail -n 3 "$DIR/hostapd.log" 2>/dev/null | tr "\n" " ")
    fail_and_clean "${ERR:-hostapd failed to start on ap0}"
  fi
else
  if ! setsid hostapd -B -P "$DIR/hostapd.pid" "$DIR/hostapd.conf" </dev/null > "$DIR/hostapd.log" 2>&1; then
    ERR=$(tail -n 3 "$DIR/hostapd.log" 2>/dev/null | tr "\n" " ")
    fail_and_clean "${ERR:-hostapd failed to start on ap0}"
  fi
fi

ip addr replace 10.42.99.1/24 dev ap0 || fail_and_clean "Failed to assign IP to ap0"
ip link set dev ap0 up 2>/dev/null || true

: > "$DIR/dnsmasq.leases"
chmod 644 "$DIR/dnsmasq.leases"

if command -v systemd-run >/dev/null 2>&1; then
  systemd-run --quiet --unit=dshell-ap0-dnsmasq \
    --property=Restart=on-failure --property=RestartSec=2 \
    --property=StandardOutput=file:"$DIR/dnsmasq.log" \
    --property=StandardError=file:"$DIR/dnsmasq.log" \
    -- /usr/bin/dnsmasq --keep-in-foreground --interface=ap0 --bind-interfaces --except-interface=lo \
      --dhcp-range=10.42.99.10,10.42.99.200,255.255.255.0,12h \
      --dhcp-option=option:router,10.42.99.1 \
      --dhcp-option=option:dns-server,10.42.99.1 \
      --dhcp-leasefile="$DIR/dnsmasq.leases" \
      --pid-file="$DIR/dnsmasq.pid" \
      --no-resolv --server=1.1.1.1 --server=8.8.8.8 \
    || fail_and_clean "Failed to launch dnsmasq unit"
  sleep 0.3
  if ! systemctl is-active --quiet dshell-ap0-dnsmasq.service; then
    ERR=$(tail -n 2 "$DIR/dnsmasq.log" 2>/dev/null | tr "\n" " ")
    fail_and_clean "${ERR:-dnsmasq failed to start on ap0}"
  fi
else
  if ! setsid dnsmasq --interface=ap0 --bind-interfaces --except-interface=lo \
    --dhcp-range=10.42.99.10,10.42.99.200,255.255.255.0,12h \
    --dhcp-option=option:router,10.42.99.1 \
    --dhcp-option=option:dns-server,10.42.99.1 \
    --dhcp-leasefile="$DIR/dnsmasq.leases" \
    --pid-file="$DIR/dnsmasq.pid" \
    --no-resolv --server=1.1.1.1 --server=8.8.8.8 </dev/null > "$DIR/dnsmasq.log" 2>&1; then
    ERR=$(tail -n 2 "$DIR/dnsmasq.log" 2>/dev/null | tr "\n" " ")
    fail_and_clean "${ERR:-dnsmasq failed to start on ap0}"
  fi
fi

sysctl -qw net.ipv4.ip_forward=1
if command -v nft >/dev/null 2>&1; then
  nft delete table ip dshell_ap0 2>/dev/null || true
  nft -f - <<EOF
table ip dshell_ap0 {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr 10.42.99.0/24 oifname "$STA" masquerade
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname "ap0" oifname "$STA" accept
    iifname "$STA" oifname "ap0" ct state related,established accept
  }
}
EOF
elif command -v iptables >/dev/null 2>&1; then
  iptables -t nat -C POSTROUTING -s 10.42.99.0/24 -o "$STA" -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -s 10.42.99.0/24 -o "$STA" -j MASQUERADE
  iptables -C FORWARD -i ap0 -o "$STA" -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i ap0 -o "$STA" -j ACCEPT
  iptables -C FORWARD -i "$STA" -o ap0 -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
    iptables -A FORWARD -i "$STA" -o ap0 -m state --state RELATED,ESTABLISHED -j ACCEPT
fi

printf "dshell-hotspot-ap0\t%s\tap0\n" "$SSID" > "$DIR/state.tab"
chmod 644 "$DIR/state.tab" "$DIR/hostapd.pid" 2>/dev/null || true
'
	r := run_priv_script(start_script, [sta_if, alt_mac, ssid, hostapd_cfg], 25000)
	if r.exit_code != 0 {
		err := r.output.trim_space()
		msg := if err != '' { err } else { 'Failed to start concurrent Wi-Fi extender on ap0' }
		println('{"ok":false,"error":${common.json_str(msg)}}')
		return 1
	}
	save_creds_file(ssid, band, pass)
	println('{"ok":true,"ssid":${common.json_str(ssid)},"ifname":"ap0","concurrent":true}')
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
	if mode == 'concurrent' {
		if !caps.ap_sta_supported {
			println('{"ok":false,"error":"Wi-Fi adapter does not support concurrent Wi-Fi + AP mode"}')
			return 1
		}
		if caps.same_channel_only && caps.sta_band != '' {
			band = caps.sta_band
		}
		return hotspot_start_concurrent(sta_if, ssid, pass, band, caps.sta_channel)
	}

	conn := 'dshell-hotspot'
	common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
	r_add := common.capture_timeout(['nmcli', 'connection', 'add', 'type', 'wifi', 'ifname',
		sta_if, 'con-name', conn, 'autoconnect', 'no', 'ssid', ssid, '802-11-wireless.mode',
		'ap', '802-11-wireless.band', band, 'ipv4.method', 'shared'], 8000)
	if r_add.exit_code != 0 {
		println('{"ok":false,"error":${common.json_str(r_add.output.trim_space())}}')
		return 1
	}
	if pass.len >= 8 {
		r_sec := common.capture_timeout(['nmcli', 'connection', 'modify', conn, 'wifi-sec.key-mgmt',
			'wpa-psk', 'wifi-sec.psk', pass], 5000)
		if r_sec.exit_code != 0 {
			common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
			println('{"ok":false,"error":"Failed to set hotspot security"}')
			return 1
		}
	}
	r_up := common.capture_timeout(['nmcli', 'connection', 'up', conn], 15000)
	if r_up.exit_code != 0 {
		common.capture_timeout(['nmcli', 'connection', 'delete', 'id', conn], 3000)
		println('{"ok":false,"error":${common.json_str(r_up.output.trim_space())}}')
		return 1
	}
	println('{"ok":true,"ssid":${common.json_str(ssid)},"ifname":${common.json_str(sta_if)},"concurrent":false}')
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
