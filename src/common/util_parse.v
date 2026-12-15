module common

import json2
import os

pub struct CmdResult {
pub:
	output    string
	exit_code int
	timed_out bool
}

pub fn env_or(name string, fallback string) string {
	v := os.getenv(name)
	return if v != '' { v } else { fallback }
}

pub fn user_runtime_dir() string {
	dir := os.getenv('XDG_RUNTIME_DIR')
	if dir != '' {
		return dir
	}
	uid := os.getuid()
	run_user := '/run/user/${uid}'
	if os.is_dir(run_user) {
		return run_user
	}
	fallback := '/tmp/dshell-runtime-${uid}'
	os.mkdir_all(fallback, mode: 0o700) or {}
	os.chmod(fallback, 0o700) or {}
	return fallback
}

pub fn expand_home(path string) string {
	if path == '~' {
		return env_or('HOME', '/tmp')
	}
	if path.starts_with('~/') {
		return env_or('HOME', '/tmp') + path[1..]
	}
	return path
}

pub fn trim(s string) string {
	return s.trim_space()
}

pub fn to_lower(s string) string {
	return s.to_lower()
}

// parse_int_safe mirrors std::from_chars: optional sign, digits only, no
// trailing garbage or whitespace inside the number.
pub fn parse_int_safe(raw string) ?int {
	s := raw.trim_space()
	if s == '' {
		return none
	}
	mut i := 0
	mut neg := false
	if s[0] == `-` || s[0] == `+` {
		neg = s[0] == `-`
		i = 1
		if s.len == 1 {
			return none
		}
	}
	mut n := i64(0)
	for ; i < s.len; i++ {
		if s[i] < `0` || s[i] > `9` {
			return none
		}
		n = n * 10 + i64(s[i] - `0`)
		if n > 2_147_483_647 {
			return none
		}
	}
	return int(if neg { -n } else { n })
}

pub fn parse_octal_safe(raw string) ?u32 {
	s := raw.trim_space()
	if s == '' {
		return none
	}
	mut n := u64(0)
	for i in 0 .. s.len {
		c := s[i]
		if c < `0` || c > `7` {
			return none
		}
		n = n * 8 + u64(c - `0`)
		if n > 0o7777 {
			return none
		}
	}
	return u32(n)
}

// leading_i64 mirrors strtoll(base 10): skips leading whitespace, accepts an
// optional sign, consumes digits, and tolerates trailing junk. Returns `dflt`
// when no digit is present.
pub fn leading_i64(raw string, dflt i64) i64 {
	mut i := 0
	for i < raw.len && (raw[i] == ` ` || raw[i] == `\t` || raw[i] == `\n` || raw[i] == `\r`
		|| raw[i] == 0x0b || raw[i] == 0x0c) {
		i++
	}
	mut neg := false
	if i < raw.len && (raw[i] == `-` || raw[i] == `+`) {
		neg = raw[i] == `-`
		i++
	}
	mut seen := false
	mut n := i64(0)
	for i < raw.len && raw[i] >= `0` && raw[i] <= `9` {
		n = n * 10 + i64(raw[i] - `0`)
		i++
		seen = true
	}
	if !seen {
		return dflt
	}
	return if neg { -n } else { n }
}

// leading_f64 mirrors strtod() for the plain decimal forms used by sysfs and
// command output. Invalid input yields `dflt`.
pub fn leading_f64(raw string, dflt f64) f64 {
	s := raw.trim_space()
	if s == '' {
		return dflt
	}
	mut i := 0
	if s[i] == `+` || s[i] == `-` {
		i++
	}
	mut digits := 0
	for i < s.len && s[i] >= `0` && s[i] <= `9` {
		i++
		digits++
	}
	if i < s.len && s[i] == `.` {
		i++
		for i < s.len && s[i] >= `0` && s[i] <= `9` {
			i++
			digits++
		}
	}
	if digits == 0 {
		return dflt
	}
	if i < s.len && (s[i] == `e` || s[i] == `E`) {
		mut j := i + 1
		if j < s.len && (s[j] == `+` || s[j] == `-`) {
			j++
		}
		mut ed := 0
		for j < s.len && s[j] >= `0` && s[j] <= `9` {
			j++
			ed++
		}
		if ed > 0 {
			i = j
		}
	}
	return s[..i].f64()
}

pub fn command_exists(bin string) bool {
	return os.exists_in_system_path(bin)
}

pub fn json_str(s string) string {
	return json2.encode(s, escape_unicode: false)
}

pub fn read_file_trimmed(path string) string {
	return (os.read_file(path) or { '' }).trim_space()
}
