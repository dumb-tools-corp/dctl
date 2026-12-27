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

// cmd_screensaver_bridge listens for logind PrepareForSleep/Lock signals and
// pauses/mutes active media before sleep. Screen locking is intentionally left
// solely to stock hypridle + hyprlock so no custom daemon sits on the lock path.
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
	mut last_sleep_guard_ms := i64(0)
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
					now_ms := time.now().unix_milli()
					if now_ms - last_sleep_guard_ms >= 3000 || now_ms < last_sleep_guard_ms {
						last_sleep_guard_ms = now_ms
						pause_active_audio_for_sleep()
					}
				}
				continue
			}
			if t.contains('member=Lock') {
				now_ms := time.now().unix_milli()
				if now_ms - last_sleep_guard_ms >= 3000 || now_ms < last_sleep_guard_ms {
					last_sleep_guard_ms = now_ms
					pause_active_audio_for_sleep()
				}
			}
		}
	}
	return 0
}
