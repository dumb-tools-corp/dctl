module daemon

import common

import encoding.binary
import json2
import os
import time

fn dtheme_build_payload(theme_path string) string {
	raw := common.read_file_trimmed(theme_path)
	if raw == '' {
		return ''
	}
	doc := json2.decode[json2.Any](raw) or { return '' }
	m := doc.as_map()
	colors := m['colors'] or { return '' }
	if colors.as_map().len == 0 {
		return ''
	}
	c_json := json2.encode(colors)
	if props := m['properties'] {
		if props.as_map().len > 0 {
			return '{"type":"theme","theme":{"colors":${c_json},"properties":${json2.encode(props)}}}'
		}
	}
	return '{"type":"theme","theme":{"colors":${c_json}}}'
}

fn dtheme_write_frame(payload string) bool {
	if payload == '' {
		return true
	}
	mut hdr := []u8{len: 4}
	binary.little_endian_put_u32(mut hdr, u32(payload.len))
	mut out := os.stdout()
	out.write(hdr) or { return false }
	out.write(payload.bytes()) or { return false }
	out.flush()
	return true
}

fn dtheme_stdin_watcher(done chan bool) {
	mut inp := os.stdin()
	mut hdr := []u8{len: 4}
	for {
		n := inp.read(mut hdr) or { break }
		if n < 4 {
			break
		}
		mlen := int(binary.little_endian_u32(hdr))
		if mlen <= 0 || mlen > 1048576 {
			break
		}
		mut body := []u8{len: mlen}
		mut got := 0
		for got < mlen {
			r := inp.read(mut body[got..]) or {
				got = -1
				break
			}
			if r <= 0 {
				got = -1
				break
			}
			got += r
		}
		if got < 0 {
			break
		}
	}
	done <- true
}

pub fn cmd_dtheme_host(_ []string) int {
	mut theme_env := os.getenv('DTHEME_FIREFOX_JSON')
	if theme_env == '' {
		theme_env = os.getenv('GEIST_THEME_JSON')
	}
	if theme_env == '' {
		theme_env = '~/.config/theme/firefox/theme.json'
	}
	theme_path := common.expand_home(theme_env)
	mut last_sent := ''
	mut last_mtime := i64(-1)
	mut last_size := u64(0)

	initial := dtheme_build_payload(theme_path)
	if initial != '' {
		if !dtheme_write_frame(initial) {
			return 0
		}
		last_sent = initial
		last_mtime = os.file_last_mod_unix(theme_path)
		last_size = os.file_size(theme_path)
	}

	done := chan bool{cap: 1}
	spawn dtheme_stdin_watcher(done)

	for {
		select {
			_ := <-done {
				return 0
			}
			350 * time.millisecond {
				if os.is_file(theme_path) {
					mt := os.file_last_mod_unix(theme_path)
					sz := os.file_size(theme_path)
					if mt != last_mtime || sz != last_size {
						last_mtime = mt
						last_size = sz
						payload := dtheme_build_payload(theme_path)
						if payload != '' && payload != last_sent {
							if !dtheme_write_frame(payload) {
								return 0
							}
							last_sent = payload
						}
					}
				}
			}
		}
	}
	return 0
}
