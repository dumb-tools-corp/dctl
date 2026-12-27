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

fn is_hypridle_running() bool {
	if !common.command_exists('pidof') {
		return false
	}
	r := common.capture_timeout(['pidof', 'hypridle'], 1000)
	return r.exit_code == 0
}

fn is_session_already_locked() bool {
	if common.command_exists('quickshell') {
		r := common.capture_timeout(['quickshell', 'ipc', 'call', 'lockscreen', 'isLocked'],
			1000)
		if r.exit_code == 0 && r.output.trim_space() == 'true' {
			return true
		}
	}
	if common.command_exists('pidof') {
		r := common.capture_timeout(['pidof', 'hyprlock'], 1000)
		if r.exit_code == 0 {
			return true
		}
	}
	return false
}

fn expire_lockscreen_grace() {
	if common.command_exists('quickshell') {
		common.capture_timeout(['quickshell', 'ipc', 'call', 'lockscreen', 'expireGrace'], 1000)
	}
}

fn spawn_hyprlock_fallback() {
	if !common.command_exists('hyprlock') || is_session_already_locked() {
		return
	}
	bin := os.find_abs_path_of_executable('hyprlock') or { return }
	mut hp := os.new_process(bin)
	hp.set_args(['--immediate-render'])
	hp.run()
}

fn trigger_lockscreen_for_sleep() {
	// When hypridle is running, it owns lock_cmd and holds the systemd sleep
	// inhibitor (inhibit_sleep = 3). Racing a second lock/timeout across
	// user.slice freeze causes GNU timeout to expire on resume and spawn a
	// competing hyprlock process.
	if is_hypridle_running() {
		expire_lockscreen_grace()
		return
	}
	if is_session_already_locked() {
		expire_lockscreen_grace()
		return
	}
	if common.command_exists('quickshell') {
		r := common.capture_timeout(['quickshell', 'ipc', 'call', 'lockscreen', 'lockImmediate'],
			2500)
		if r.exit_code == 0 {
			return
		}
		// Fallback for older shell revisions without lockImmediate.
		r2 := common.capture_timeout(['quickshell', 'ipc', 'call', 'lockscreen', 'lock'], 2500)
		if r2.exit_code == 0 {
			return
		}
	}
	// Never launch hyprlock if a lockscreen already took the lock while IPC timed out.
	spawn_hyprlock_fallback()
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
						trigger_lockscreen_for_sleep()
					}
				} else if t.contains('false') {
					// On resume from sleep, ensure no stale grace window survives.
					expire_lockscreen_grace()
				}
				continue
			}
			if t.contains('member=Lock') {
				now_ms := time.now().unix_milli()
				if now_ms - last_sleep_guard_ms >= 3000 || now_ms < last_sleep_guard_ms {
					last_sleep_guard_ms = now_ms
					pause_active_audio_for_sleep()
					trigger_lockscreen_for_sleep()
				}
			}
		}
	}
	return 0
}
