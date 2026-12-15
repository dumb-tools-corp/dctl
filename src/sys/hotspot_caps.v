module sys

import common

import os

struct HotspotCaps {
mut:
	ap_sta_supported  bool
	hardware_ap_sta   bool
	same_channel_only bool = true
	wifi_if           string
	phy_name          string
	driver            string
	sta_channel       int
	sta_band          string = 'bg'
}

pub fn detect_wifi_interface() (string, string, int, string) {
	mut iface := ''
	mut phy := ''
	mut chan := 0
	mut band := 'bg'
	r := common.capture_timeout(['iw', 'dev'], 3000)
	if r.exit_code != 0 {
		return iface, phy, chan, band
	}
	mut cur_phy := ''
	mut cur_if := ''
	mut cur_type := ''
	mut cur_ch := 0
	mut cur_freq := 0
	for ln in r.output.split_into_lines() {
		t := ln.trim_space()
		if t.starts_with('phy#') {
			cur_phy = 'phy' + t[4..].trim_space()
		} else if t.starts_with('Interface ') {
			if cur_if != '' && cur_type == 'managed' && iface == '' {
				iface, phy, chan = cur_if, cur_phy, cur_ch
				band = if cur_freq >= 4900 { 'a' } else { 'bg' }
			}
			cur_if = t[10..].trim_space()
			cur_type = ''
			cur_ch = 0
			cur_freq = 0
		} else if t.starts_with('type ') {
			cur_type = t[5..].trim_space()
		} else if t.starts_with('channel ') {
			fields := t.fields()
			if fields.len >= 2 {
				cur_ch = common.parse_int_safe(fields[1]) or { 0 }
			}
			if lp := t.index('(') {
				cur_freq = int(common.leading_i64(t[lp + 1..], 0))
			}
		}
	}
	if cur_if != '' && cur_type == 'managed' && iface == '' {
		iface, phy, chan = cur_if, cur_phy, cur_ch
		band = if cur_freq >= 4900 { 'a' } else { 'bg' }
	}
	return iface, phy, chan, band
}

fn detect_iface_driver(iface string) string {
	if iface == '' {
		return ''
	}
	link := os.real_path('/sys/class/net/${iface}/device/driver')
	if link == '' || link.ends_with('/driver') {
		return ''
	}
	return os.base(link)
}

fn detect_hotspot_caps() HotspotCaps {
	mut c := HotspotCaps{}
	iface, phy, ch, band := detect_wifi_interface()
	c.wifi_if = iface
	c.phy_name = phy
	c.sta_channel = ch
	c.sta_band = band
	c.driver = detect_iface_driver(iface)
	if phy == '' || !common.command_exists('iw') {
		return c
	}
	r := common.capture_timeout(['iw', 'phy', phy, 'info'], 3000)
	if r.exit_code != 0 {
		return c
	}
	mut in_combos := false
	for ln in r.output.split_into_lines() {
		t := ln.trim_space()
		if t.starts_with('valid interface combinations:') {
			in_combos = true
			continue
		}
		if in_combos && !ln.starts_with('\t\t') && !ln.starts_with('    ') && t != '' && !t.starts_with('*') {
			in_combos = false
		}
		if !in_combos {
			continue
		}
		if t.contains('managed') && t.contains('AP') {
			c.hardware_ap_sta = true
			c.ap_sta_supported = true
			if idx := t.index('#channels <= ') {
				n := int(common.leading_i64(t[idx + 13..], 1))
				if n > 1 {
					c.same_channel_only = false
				}
			}
		}
	}
	return c
}

pub fn cmd_hotspot_capabilities() int {
	c := detect_hotspot_caps()
	println('{"apStaSupported":${c.ap_sta_supported},"hardwareApSta":${c.hardware_ap_sta},"sameChannelOnly":${c.same_channel_only},"wifiIf":${common.json_str(c.wifi_if)},"driver":${common.json_str(c.driver)},"staChannel":${c.sta_channel},"staBand":${common.json_str(c.sta_band)}}')
	return 0
}
