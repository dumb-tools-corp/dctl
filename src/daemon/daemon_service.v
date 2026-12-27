module daemon

import common

import net.unix
import os
import time

const dctl_unit_name = 'dctl.service'

fn dctl_sock_path() string {
	return os.join_path(common.user_runtime_dir(), 'dctl.sock')
}

fn dctl_pid_path() string {
	return os.join_path(common.user_runtime_dir(), 'dctl.pid')
}

fn dctl_unit_path() string {
	return common.expand_home('~/.config/systemd/user/' + dctl_unit_name)
}

fn ensure_systemd_unit() {
	path := dctl_unit_path()
	if os.is_file(path) {
		return
	}
	unit := '[Unit]\n' + 'Description=dctl Desktop Shell Helper Service\n' +
		'PartOf=graphical-session.target\n' + 'After=graphical-session.target\n\n' + '[Service]\n' +
		'Type=simple\n' + 'ExecStart=%h/.local/bin/dctl service run\n' + 'Restart=on-failure\n' +
		'RestartSec=2\n' + 'MemoryHigh=32M\n' + 'Environment=MALLOC_TRIM_THRESHOLD_=65536\n\n' +
		'[Install]\n' + 'WantedBy=graphical-session.target\n'
	common.atomic_write_bytes(path, unit, true, 0o644)
	if common.command_exists('systemctl') {
		common.capture_timeout(['systemctl', '--user', 'daemon-reload'], 4000)
	}
}

fn handle_service_client(mut conn unix.StreamConn) {
	defer {
		conn.close() or {}
	}
	mut buf := []u8{len: 256}
	n := conn.read(mut buf) or { return }
	cmd := if n > 0 { buf[..n].bytestr().trim_space() } else { '' }
	resp := match cmd {
		'ping' { '{"ok":true,"pong":true,"pid":${os.getpid()}}\n' }
		'status' { '{"ok":true,"running":true,"pid":${os.getpid()},"socket":${common.json_str(dctl_sock_path())}}\n' }
		else { '{"ok":true,"pid":${os.getpid()},"commands":["ping","status"]}\n' }
	}
	conn.write_string(resp) or {}
}

fn service_run() int {
	sock := dctl_sock_path()
	pid_file := dctl_pid_path()
	os.rm(sock) or {}
	common.atomic_write_bytes(pid_file, '${os.getpid()}\n', true, 0o600)
	defer {
		os.rm(sock) or {}
		os.rm(pid_file) or {}
	}

	mut listener := unix.listen_stream(sock) or {
		eprintln('dctl service: failed listening on ${sock}: ${err}')
		return 1
	}
	os.chmod(sock, 0o600) or {}
	defer {
		listener.close() or {}
	}

	// Supervise screensaver-bridge and automount inside the unified service,
	// unless the dedicated dshell-screensaver.service unit is already active.
	mut dedicated_bridge := false
	if common.command_exists('systemctl') {
		sr := common.capture_timeout(['systemctl', '--user', 'is-active', '--quiet',
			'dshell-screensaver.service'], 1500)
		dedicated_bridge = sr.exit_code == 0
	}
	if !dedicated_bridge {
		spawn cmd_screensaver_bridge([]string{})
	}
	spawn cmd_automount([]string{})

	for {
		mut conn := listener.accept() or {
			time.sleep(100 * time.millisecond)
			continue
		}
		handle_service_client(mut conn)
	}
	return 0
}

fn service_ping_running() bool {
	sock := dctl_sock_path()
	if !os.exists(sock) {
		return false
	}
	mut conn := unix.connect_stream(sock) or { return false }
	defer {
		conn.close() or {}
	}
	conn.write_string('ping\n') or { return false }
	mut buf := []u8{len: 128}
	n := conn.read(mut buf) or { return false }
	return n > 0 && buf[..n].bytestr().contains('"pong":true')
}

fn service_start() int {
	ensure_systemd_unit()
	if common.command_exists('systemctl') {
		r := common.capture_timeout(['systemctl', '--user', 'enable', '--now', dctl_unit_name], 6000)
		if r.exit_code == 0 {
			println('{"ok":true,"started":true,"unit":${common.json_str(dctl_unit_name)}}')
			return 0
		}
	}
	if service_ping_running() {
		println('{"ok":true,"alreadyRunning":true}')
		return 0
	}
	exe := os.executable()
	mut p := os.new_process(exe)
	p.set_args(['service', 'run'])
	p.run()
	println('{"ok":true,"started":true,"pid":${p.pid}}')
	return 0
}

fn service_stop() int {
	if common.command_exists('systemctl') {
		common.capture_timeout(['systemctl', '--user', 'stop', dctl_unit_name], 5000)
	}
	pid := common.parse_int_safe(common.read_file_trimmed(dctl_pid_path())) or { 0 }
	if pid > 1 {
		common.capture_timeout(['kill', '-TERM', '${pid}'], 2000)
	}
	println('{"ok":true,"stopped":true}')
	return 0
}

fn service_status() int {
	running := service_ping_running()
	pid := common.parse_int_safe(common.read_file_trimmed(dctl_pid_path())) or { 0 }
	mut unit_state := 'unknown'
	if common.command_exists('systemctl') {
		r := common.capture_timeout(['systemctl', '--user', 'is-active', dctl_unit_name], 2000)
		unit_state = r.output.trim_space()
	}
	println('{"ok":true,"running":${running},"pid":${pid},"systemd":${common.json_str(unit_state)},"socket":${common.json_str(dctl_sock_path())}}')
	return if running { 0 } else { 1 }
}

pub fn cmd_service(args []string) int {
	if args.len < 1 {
		eprintln('usage: dctl service <start|stop|restart|status|run>')
		return 2
	}
	return match args[0] {
		'start' { service_start() }
		'stop' { service_stop() }
		'restart' {
			service_stop()
			service_start()
		}
		'status' { service_status() }
		'run' { service_run() }
		else {
			eprintln('usage: dctl service <start|stop|restart|status|run>')
			2
		}
	}
}
