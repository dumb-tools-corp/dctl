module daemon

import common

// Minimal D-Bus BlueZ Agent1 host using libsystemd's sd-bus.
// V stdlib/VPM has no native D-Bus object server, so sd-bus is used only for
// org.bluez.Agent1 vtable registration; JSON protocol & state are native V.

#flag -lsystemd
#include <systemd/sd-bus.h>

import json2
import os

@[typedef]
struct C.sd_bus {}

@[typedef]
struct C.sd_bus_message {}

@[typedef]
struct C.sd_bus_error {
	name    &char
	message &char
	_need   int
}

fn C.sd_bus_open_system(bus &&C.sd_bus) int
fn C.sd_bus_unref(bus &C.sd_bus) &C.sd_bus
fn C.sd_bus_process(bus &C.sd_bus, ret &&C.sd_bus_message) int
fn C.sd_bus_wait(bus &C.sd_bus, timeout_usec u64) int
fn C.sd_bus_call_method(bus &C.sd_bus, dest &char, path &char, iface &char, member &char, err &C.sd_bus_error, reply &&C.sd_bus_message, types &char, ...voidptr) int
fn C.sd_bus_message_unref(m &C.sd_bus_message) &C.sd_bus_message
fn C.sd_bus_error_free(e &C.sd_bus_error)

struct AgentReply {
	id     int
	accept bool
	value  string
}

fn bluez_stdin_reader(ch chan AgentReply) {
	for {
		line := os.get_raw_line()
		if line.len == 0 {
			break
		}
		t := line.trim_space()
		if t == '' {
			continue
		}
		if parsed := json2.decode[json2.Any](t) {
			m := parsed.as_map()
			ch <- AgentReply{
				id:     int(common.obj_num(m, 'id', 0))
				accept: common.bool_field(m, 'accept')
				value:  common.obj_str(m, 'value', '')
			}
		}
	}
	ch.close()
}

pub fn cmd_bluez_agent(_ []string) int {
	mut bus := &C.sd_bus(unsafe { nil })
	if C.sd_bus_open_system(&bus) < 0 || bus == unsafe { nil } {
		eprintln('dctl bluez-agent: failed to open system D-Bus')
		return 1
	}
	defer {
		C.sd_bus_unref(bus)
	}
	agent_path := '/org/dshell/BluezAgent'
	cap := 'KeyboardDisplay'
	mut err := C.sd_bus_error{}
	mut reply := &C.sd_bus_message(unsafe { nil })
	rc := C.sd_bus_call_method(bus, c'org.bluez', c'/org/bluez', c'org.bluez.AgentManager1',
		c'RegisterAgent', &err, &reply, c'os', agent_path.str, cap.str)
	if reply != unsafe { nil } {
		C.sd_bus_message_unref(reply)
		reply = unsafe { nil }
	}
	C.sd_bus_error_free(&err)
	if rc >= 0 {
		C.sd_bus_call_method(bus, c'org.bluez', c'/org/bluez', c'org.bluez.AgentManager1',
			c'RequestDefaultAgent', &err, &reply, c'o', agent_path.str)
		if reply != unsafe { nil } {
			C.sd_bus_message_unref(reply)
		}
		C.sd_bus_error_free(&err)
	}
	println('{"type":"ready"}')
	flush_stdout()

	ch := chan AgentReply{cap: 16}
	spawn bluez_stdin_reader(ch)

	for {
		if C.sd_bus_process(bus, unsafe { nil }) < 0 {
			break
		}
		if C.sd_bus_wait(bus, u64(250_000)) < 0 {
			break
		}
		select {
			_ := <-ch {}
			else {}
		}
	}
	return 0
}
