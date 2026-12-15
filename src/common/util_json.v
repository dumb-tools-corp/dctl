module common

import json2

pub fn imin(a int, b int) int {
	return if a < b { a } else { b }
}

pub fn imax(a int, b int) int {
	return if a > b { a } else { b }
}

pub fn iabs(a int) int {
	return if a < 0 { -a } else { a }
}

pub fn magick_tool() string {
	if command_exists('magick') {
		return 'magick'
	}
	if command_exists('convert') {
		return 'convert'
	}
	return ''
}

pub fn obj_num(o map[string]json2.Any, key string, dflt f64) f64 {
	v := o[key] or { return dflt }
	return match v {
		f64 { v }
		f32 { f64(v) }
		int { f64(v) }
		i64 { f64(v) }
		u64 { f64(v) }
		else { dflt }
	}
}

pub fn obj_str(o map[string]json2.Any, key string, dflt string) string {
	v := o[key] or { return dflt }
	return match v {
		string { v }
		else { dflt }
	}
}

pub fn bool_field(o map[string]json2.Any, key string) bool {
	v := o[key] or { return false }
	return match v {
		bool { v }
		else { false }
	}
}
