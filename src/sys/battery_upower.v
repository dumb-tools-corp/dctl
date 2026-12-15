module sys

import common


fn upower_battery_path() string {
	r := common.capture_stdout_timeout(['upower', '-e'], 3000)
	for line in r.output.split('\n') {
		t := line.trim_space()
		if t != '' && t.contains('battery_') {
			return t
		}
	}
	return '/org/freedesktop/UPower/devices/battery_BAT1'
}

// parse_gdbus_triples parses `a(udu)` output such as
// `([(uint32 1590000000, 57.3, uint32 2)],)`.
fn parse_gdbus_triples(text string) []HistPoint {
	mut out := []HistPoint{}
	scan_gdbus(text, mut out)
	out.sort_with_compare(fn (a &HistPoint, b &HistPoint) int {
		if a.ts < b.ts {
			return -1
		}
		if a.ts > b.ts {
			return 1
		}
		return 0
	})
	return out
}

fn scan_gdbus(text string, mut out []HistPoint) {
	mut i := 0
	for i < text.len {
		if text[i] != `(` {
			i++
			continue
		}
		mut j := i + 1
		mut depth := 0
		mut nested := false
		for j < text.len {
			c := text[j]
			if c == `(` {
				depth++
				nested = true
			} else if c == `)` {
				if depth == 0 {
					break
				}
				depth--
			} else if c == `[` || c == `{` {
				nested = true
			}
			j++
		}
		if j >= text.len {
			break
		}
		body := text[i + 1..j]
		if nested {
			scan_gdbus(body, mut out)
		} else {
			parts := body.split(',')
			if parts.len == 3 {
				ts := field_int(parts[0])
				pct := field_float(parts[1])
				st := field_int(parts[2])
				if ts > 0 && pct >= 0.0 {
					out << HistPoint{
						ts:    ts
						pct:   pct
						state: int(st)
					}
				}
			}
		}
		i = j + 1
	}
}

fn field_int(raw string) i64 {
	mut s := raw.trim_space()
	if idx := s.last_index(' ') {
		s = s[idx + 1..].trim_space()
	}
	mut end := 0
	for end < s.len && s[end] >= `0` && s[end] <= `9` {
		end++
	}
	if end == 0 {
		return 0
	}
	return s[..end].i64()
}

fn field_float(raw string) f64 {
	mut s := raw.trim_space()
	if idx := s.last_index(' ') {
		s = s[idx + 1..].trim_space()
	}
	mut end := 0
	for end < s.len && ((s[end] >= `0` && s[end] <= `9`) || s[end] == `.` || s[end] == `-`
		|| s[end] == `+` || s[end] == `e` || s[end] == `E`) {
		end++
	}
	if end == 0 {
		return 0.0
	}
	return s[..end].f64()
}

fn read_history(path string) []HistPoint {
	r := common.capture_stdout_timeout(['gdbus', 'call', '--system', '--dest', 'org.freedesktop.UPower',
		'--object-path', path, '--method', 'org.freedesktop.UPower.Device.GetHistory', 'charge',
		'90000', '2000'], 3000)
	if r.exit_code != 0 {
		return []HistPoint{}
	}
	return parse_gdbus_triples(r.output)
}

fn first_field(line string) string {
	for i, c in line.bytes() {
		if c == ` ` || c == `\t` {
			if i > 0 {
				return line[..i]
			}
		}
	}
	return line.trim_space()
}

fn parse_full_float(raw string) ?f64 {
	s := raw.trim_space()
	if s == '' {
		return none
	}
	mut i := 0
	if s[i] == `-` || s[i] == `+` {
		i++
	}
	mut digits := 0
	for i < s.len {
		c := s[i]
		if c >= `0` && c <= `9` {
			digits++
			i++
		} else if c == `.` || c == `e` || c == `E` || c == `-` || c == `+` {
			i++
		} else {
			return none
		}
	}
	if digits == 0 {
		return none
	}
	return s.f64()
}

