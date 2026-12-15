module common

import os
import rand
import strconv

pub fn shell_join(argv []string) string {
	mut parts := []string{cap: argv.len}
	for a in argv {
		parts << os.quoted_path(a)
	}
	return parts.join(' ')
}

// run_sync runs a command with inherited stdio and returns its exit code.
pub fn run_sync(argv []string) int {
	if argv.len == 0 {
		return -1
	}
	return os.system_args(argv)
}

// run_silent runs a command with stdout/stderr discarded.
pub fn run_silent(argv []string) int {
	if argv.len == 0 {
		return -1
	}
	r := os.exec(['sh', '-c', '${shell_join(argv)} >/dev/null 2>&1'])
	return r.exit_code
}

// capture_timeout runs argv with a hard timeout (via coreutils `timeout`) and
// returns stdout+stderr merged, matching the C++ run_capture_timeout helper.
pub fn capture_timeout(argv []string, timeout_ms int) CmdResult {
	if argv.len == 0 {
		return CmdResult{
			exit_code: -1
		}
	}
	mut args := argv.clone()
	if timeout_ms > 0 {
		secs := f64(timeout_ms) / 1000.0
		mut prefixed := ['timeout', '-k', '1', '${secs}s']
		prefixed << args
		args = prefixed.clone()
	}
	mut p := os.new_process(args[0])
	p.set_args(args[1..])
	p.set_redirect_stdio_merged()
	p.run()
	out := p.stdout_slurp()
	p.wait()
	code := p.code
	p.close()
	return CmdResult{
		output:    out
		exit_code: code
		timed_out: code == 124
	}
}

// capture_stdout_timeout is like capture_timeout but discards stderr, matching
// run_capture_timeout(..., merge_stderr=false).
pub fn capture_stdout_timeout(argv []string, timeout_ms int) CmdResult {
	if argv.len == 0 {
		return CmdResult{
			exit_code: -1
		}
	}
	cmd := 'exec ${shell_join(argv)} 2>/dev/null'
	mut args := ['timeout', '-k', '1', '${f64(timeout_ms) / 1000.0}s', 'sh', '-c', cmd]
	mut p := os.new_process(args[0])
	p.set_args(args[1..])
	p.set_redirect_stdio()
	p.run()
	out := p.stdout_slurp()
	p.wait()
	code := p.code
	p.close()
	return CmdResult{
		output:    out
		exit_code: code
		timed_out: code == 124
	}
}

// atomic_write_bytes writes payload to a temp file in the target directory,
// flushes it to disk, then renames it over the target.
pub fn atomic_write_bytes(target_in string, payload string, has_explicit_mode bool, explicit_mode u32) bool {
	target := os.abs_path(target_in)
	mut parent := os.dir(target)
	if parent == '' {
		parent = '.'
	}
	os.mkdir_all(parent, mode: 0o755) or { return false }

	mut mode := u32(0o644)
	if has_explicit_mode {
		mode = explicit_mode & 0o7777
	} else {
		st := os.stat(target) or { os.Stat{} }
		if st.mode != 0 {
			mode = st.mode & 0o7777
		}
	}

	mut base := os.base(target)
	if base == '' {
		base = 'file'
	}
	tmp := os.join_path(parent, '.${base}.${os.getpid()}.${rand.u32()}.tmp')
	mut f := os.create(tmp) or { return false }
	f.write_string(payload) or {
		f.close()
		os.rm(tmp) or {}
		return false
	}
	f.flush()
	f.close()
	// `sync -d FILE` flushes just this file, equivalent to fsync(2).
	run_silent(['sync', '-d', tmp])
	os.chmod(tmp, int(mode)) or {
		os.rm(tmp) or {}
		return false
	}
	os.mv(tmp, target, overwrite: true) or {
		os.rm(tmp) or {}
		return false
	}
	return true
}

pub fn url_encode(s string) string {
	mut out := ''
	for c in s.bytes() {
		if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
			|| c == `-` || c == `_` || c == `.` || c == `~` {
			out += c.ascii_str()
		} else {
			out += '%' + [c].hex().to_upper()
		}
	}
	return out
}

pub fn hex_val(c u8) int {
	if c >= `0` && c <= `9` {
		return int(c - `0`)
	}
	if c >= `a` && c <= `f` {
		return int(c - `a`) + 10
	}
	if c >= `A` && c <= `F` {
		return int(c - `A`) + 10
	}
	return -1
}

pub fn url_decode(s string) string {
	mut out := ''
	mut i := 0
	for i < s.len {
		if s[i] == `%` && i + 2 < s.len {
			hi := hex_val(s[i + 1])
			lo := hex_val(s[i + 2])
			if hi >= 0 && lo >= 0 {
				out += u8((hi << 4) | lo).ascii_str()
				i += 3
				continue
			}
		}
		out += s[i].ascii_str()
		i++
	}
	return out
}

pub fn parse_kelvin(raw string) int {
	mut s := raw.trim_space()
	if s.len > 0 && (s.ends_with('k') || s.ends_with('K')) {
		s = s[..s.len - 1]
	}
	if s == '' {
		return 3400
	}
	for c in s.bytes() {
		if c < `0` || c > `9` {
			return 3400
		}
	}
	n := strconv.atoi(s) or { return 3400 }
	return if n < 2000 { 2000 } else if n > 6500 { 6500 } else { n }
}

// list_dir_sorted returns a sorted directory listing; used by sysfs scans.
pub fn list_dir_sorted(path string) []string {
	mut names := os.ls(path) or { return []string{} }
	names.sort()
	return names
}
