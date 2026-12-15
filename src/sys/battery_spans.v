module sys

import common

import time

fn read_sleep_spans(window_start i64, now i64) []Interval {
	mut since := window_start - 7200
	if since < 0 {
		since = 0
	}
	r := common.capture_stdout_timeout(['journalctl', '--since', '@${since}', '-u',
		'systemd-suspend.service', '-o', 'short-unix', '--no-pager'], 3000)
	mut out := []Interval{}
	mut start := i64(0)
	for line in r.output.split('\n') {
		if line.trim_space() == '' {
			continue
		}
		if line.contains('-- Boot ') {
			start = 0
			continue
		}
		tok := first_field(line)
		tsf := parse_full_float(tok) or { continue }
		ts := i64(tsf)
		if ts > now + 60 {
			continue
		}
		if line.contains('Performing sleep operation') || line.contains('Starting System Suspend') {
			start = ts
		} else if line.contains('System returned from sleep') || line.contains('Finished System Suspend') {
			if start > 0 && ts > start {
				s := if start > window_start { start } else { window_start }
				e := if ts < now { ts } else { now }
				if e > s {
					out << Interval{
						start: s
						end:   e
					}
				}
			}
			start = 0
		}
	}
	return out
}

fn read_boot_spans(window_start i64, now i64) []Interval {
	r := common.capture_stdout_timeout(['journalctl', '--list-boots', '-o', 'json'], 3000)
	if r.exit_code != 0 || r.output.trim_space() == '' {
		return []Interval{}
	}
	recs := json2.decode[[]BootRec](r.output) or { return []Interval{} }
	mut out := []Interval{}
	for rec in recs {
		if rec.first_entry <= 0 {
			continue
		}
		if rec.index != 0 && rec.last_entry <= 0 {
			continue
		}
		start := rec.first_entry / 1_000_000
		end := if rec.index == 0 { now } else { rec.last_entry / 1_000_000 }
		s := if start > window_start { start } else { window_start }
		e := if end < now { end } else { now }
		if e > s {
			out << Interval{
				start: s
				end:   e
			}
		}
	}
	return out
}

fn sort_intervals(mut list []Interval) {
	list.sort_with_compare(fn (a &Interval, b &Interval) int {
		if a.start < b.start {
			return -1
		}
		if a.start > b.start {
			return 1
		}
		return 0
	})
}

fn merge_intervals(list_in []Interval) []Interval {
	mut list := list_in.clone()
	sort_intervals(mut list)
	mut out := []Interval{}
	for iv in list {
		if iv.end <= iv.start {
			continue
		}
		if out.len == 0 {
			out << iv
			continue
		}
		last := out[out.len - 1]
		if iv.start <= last.end {
			if iv.end > last.end {
				out[out.len - 1] = Interval{
					start: last.start
					end:   iv.end
				}
			}
		} else {
			out << iv
		}
	}
	return out
}

fn subtract_intervals(base_in []Interval, cuts_in []Interval) []Interval {
	mut base := merge_intervals(base_in)
	cuts := merge_intervals(cuts_in)
	mut out := []Interval{}
	for b in base {
		mut cursor := b.start
		for c in cuts {
			if c.end <= cursor {
				continue
			}
			if c.start >= b.end {
				break
			}
			cs := if c.start > cursor { c.start } else { cursor }
			ce := if c.end < b.end { c.end } else { b.end }
			if ce > cs {
				if cs > cursor {
					out << Interval{
						start: cursor
						end:   cs
					}
				}
				cursor = ce
			}
		}
		if cursor < b.end {
			out << Interval{
				start: cursor
				end:   b.end
			}
		}
	}
	return out
}

fn overlap_seconds(spans []Interval, start i64, end i64) f64 {
	mut total := i64(0)
	for s in spans {
		a := if s.start > start { s.start } else { start }
		b := if s.end < end { s.end } else { end }
		if b > a {
			total += b - a
		}
	}
	return f64(total)
}

fn hour_label(ts i64) string {
	t := time.unix(ts).local()
	h := t.hour
	if h < 10 {
		return '0${h}:00'
	}
	return '${h}:00'
}

