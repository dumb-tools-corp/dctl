module media

import common


pub fn cmd_sample_color(args []string) int {
	if args.len < 3 {
		return 2
	}
	path := args[0]
	mut nx := args[1].f64()
	mut ny := args[2].f64()
	if nx < 0.0 {
		nx = 0.0
	} else if nx > 0.999999 {
		nx = 0.999999
	}
	if ny < 0.0 {
		ny = 0.0
	} else if ny > 0.999999 {
		ny = 0.999999
	}
	dims := get_image_dimensions(path) or { return 1 }
	px := clamp_i(int(nx * f64(dims.w)), 0, dims.w - 1)
	py := clamp_i(int(ny * f64(dims.h)), 0, dims.h - 1)
	tool := if common.command_exists('magick') {
		'magick'
	} else if common.command_exists('convert') {
		'convert'
	} else {
		''
	}
	if tool == '' {
		return 1
	}
	r := common.capture_stdout_timeout([tool, path, '-crop', '1x1+${px}+${py}', '+repage',
		'-depth', '8', 'RGB:-'], 5000)
	if r.exit_code != 0 || r.output.len < 3 {
		return 1
	}
	b := r.output.bytes()
	print('{"r":${b[0]},"g":${b[1]},"b":${b[2]}}\n')
	return 0
}
