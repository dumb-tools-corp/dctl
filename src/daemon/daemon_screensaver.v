module daemon

import common

import os
import time

fn pause_active_audio_for_sleep() {
	if common.command_exists('playerctl') {
		common.capture_timeout(['playerctl', '--all-players', 'pause'], 2000)
	}
	if common.command_exists('wpctl') {
		common.capture_timeout(['wpctl', 'set-mute', '@DEFAULT_AUDIO_SINK@', '1'], 1500)
	}
}

fn trigger_lockscreen_for_sleep() {
	if common.command_exists('quickshell') {
		r := common.capture_timeout(['quickshell', 'ipc', 'call', 'lockscreen', 'lock'], 2500)
		if r.exit_code == 0 {
			return
		}
	}
	if common.command_exists('hyprlock') {
		common.run_silent(['hyprlock'])
	}
}

pub fn cmd_screensaver_bridge(_ []string) int {
	if !common.command_exists('dbus-monitor') {
		eprintln('dctl screensaver-bridge: dbus-monitor not found')
		return 1
	}
	bin := os.find_abs_path_of_executable('dbus-monitor') or { return 1 }
	mut p := os.new_process(bin)
	p.set_args(['--system', "type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'",
		"type='signal',interface='org.freedesktop.login1.Session'"])
	p.set_redirect_stdio()
	p.run()
	defer {
		p.signal_term()
		p.wait()
		p.close()
	}
	mut saw_prepare_sleep := false
	for p.is_alive() {
		chunk := p.stdout_read()
		if chunk.len == 0 {
			time.sleep(100 * time.millisecond)
			continue
		}
		for ln in chunk.split_into_lines() {
			t := ln.trim_space()
			if t.contains('member=PrepareForSleep') {
				saw_prepare_sleep = true
				continue
			}
			if saw_prepare_sleep && t.starts_with('boolean ') {
				saw_prepare_sleep = false
				if t.contains('true') {
					pause_active_audio_for_sleep()
					trigger_lockscreen_for_sleep()
				}
				continue
			}
			if t.contains('member=Lock') {
				pause_active_audio_for_sleep()
				trigger_lockscreen_for_sleep()
			}
		}
	}
	return 0
}
