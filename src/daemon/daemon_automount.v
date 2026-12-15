module daemon

import common

import os
import time

pub fn cmd_automount(_ []string) int {
	if !common.command_exists('udisksctl') {
		eprintln('dctl automount: udisksctl not found')
		return 1
	}
	bin := os.find_abs_path_of_executable('udisksctl') or { return 1 }
	mut p := os.new_process(bin)
	p.set_args(['monitor'])
	p.set_redirect_stdio()
	p.run()
	defer {
		p.signal_term()
		p.wait()
		p.close()
	}
	mut cur_dev := ''
	mut removable := false
	for p.is_alive() {
		chunk := p.stdout_read()
		if chunk.len == 0 {
			time.sleep(100 * time.millisecond)
			continue
		}
		for ln in chunk.split_into_lines() {
			t := ln.trim_space()
			if t.starts_with('Added /org/freedesktop/UDisks2/block_devices/') {
				dev := t.all_after_last('/')
				if dev != '' && !dev.starts_with('loop') && !dev.starts_with('zram') {
					cur_dev = '/dev/' + dev
					removable = false
				}
			} else if t.contains('HintSystem:') && t.contains('false') {
				removable = true
			} else if t.contains('IdUsage:') && t.contains('filesystem') && cur_dev != '' && removable {
				common.capture_timeout(['udisksctl', 'mount', '-b', cur_dev, '--no-user-interaction'], 8000)
				cur_dev = ''
				removable = false
			}
		}
	}
	return 0
}
