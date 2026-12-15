module sys

import common


struct QrCanvas {
mut:
	size int
	mod  [][]bool
	fnc  [][]bool
}

fn new_canvas(size int) QrCanvas {
	mut mod := [][]bool{cap: size}
	mut fnc := [][]bool{cap: size}
	for _ in 0 .. size {
		mod << []bool{len: size}
		fnc << []bool{len: size}
	}
	return QrCanvas{
		size: size
		mod:  mod
		fnc:  fnc
	}
}

fn (mut c QrCanvas) set_fn(x int, y int, dark bool) {
	if x < 0 || y < 0 || x >= c.size || y >= c.size {
		return
	}
	c.mod[y][x] = dark
	c.fnc[y][x] = true
}

fn (mut c QrCanvas) draw_finder(cx int, cy int) {
	for dy in -4 .. 5 {
		for dx in -4 .. 5 {
			dist := common.imax(common.iabs(dx), common.iabs(dy))
			dark := dist != 2 && dist != 4
			c.set_fn(cx + dx, cy + dy, dark)
		}
	}
}

fn (mut c QrCanvas) draw_align(cx int, cy int) {
	for dy in -2 .. 3 {
		for dx in -2 .. 3 {
			dark := common.imax(common.iabs(dx), common.iabs(dy)) != 1
			c.set_fn(cx + dx, cy + dy, dark)
		}
	}
}

fn bit_at(value int, i int) bool {
	return ((value >> i) & 1) != 0
}

fn (mut c QrCanvas) draw_format(bits int) {
	for i in 0 .. 6 {
		c.set_fn(8, i, bit_at(bits, i))
	}
	c.set_fn(8, 7, bit_at(bits, 6))
	c.set_fn(8, 8, bit_at(bits, 7))
	c.set_fn(7, 8, bit_at(bits, 8))
	for i in 9 .. 15 {
		c.set_fn(14 - i, 8, bit_at(bits, i))
	}
	for i in 0 .. 8 {
		c.set_fn(c.size - 1 - i, 8, bit_at(bits, i))
	}
	for i in 8 .. 15 {
		c.set_fn(8, c.size - 15 + i, bit_at(bits, i))
	}
	c.set_fn(8, c.size - 8, true)
}

fn (mut c QrCanvas) draw_version(ver int) {
	if ver < 7 {
		return
	}
	mut rem := ver
	for _ in 0 .. 12 {
		rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
	}
	bits := (ver << 12) | rem
	for i in 0 .. 18 {
		b := bit_at(bits, i)
		a := c.size - 11 + i % 3
		bb := i / 3
		c.set_fn(a, bb, b)
		c.set_fn(bb, a, b)
	}
}

fn qr_build(payload string, v QrVersion) QrCanvas {
	size := 17 + 4 * v.ver
	mut c := new_canvas(size)

	for i in 0 .. size {
		c.set_fn(6, i, i % 2 == 0)
		c.set_fn(i, 6, i % 2 == 0)
	}
	c.draw_finder(3, 3)
	c.draw_finder(size - 4, 3)
	c.draw_finder(3, size - 4)

	na := v.align.len
	for i in 0 .. na {
		for j in 0 .. na {
			cx := v.align[i]
			cy := v.align[j]
			// Match dshell-ctl: skip alignment patterns whose centre already
			// belongs to a finder or timing pattern.
			if c.fnc[cy][cx] {
				continue
			}
			c.draw_align(cx, cy)
		}
	}

	c.draw_format(0x77C4)
	c.draw_version(v.ver)

	data := build_data_codewords(payload, v.data)
	codewords := build_codewords(data, v)

	mut bitidx := 0
	mut right := size - 1
	for right >= 1 {
		if right == 6 {
			right = 5
		}
		for vert in 0 .. size {
			for j in 0 .. 2 {
				x := right - j
				upward := ((right + 1) & 2) == 0
				y := if upward { size - 1 - vert } else { vert }
				if !c.fnc[y][x] {
					mut dark := false
					if bitidx < codewords.len * 8 {
						dark = ((codewords[bitidx >> 3] >> (7 - (bitidx & 7))) & 1) != 0
					}
					c.mod[y][x] = dark
					bitidx++
				}
			}
		}
		right -= 2
	}

	for y in 0 .. size {
		for x in 0 .. size {
			if !c.fnc[y][x] && (x + y) % 2 == 0 {
				c.mod[y][x] = !c.mod[y][x]
			}
		}
	}
	return c
}

fn qr_svg(c QrCanvas) string {
	dim := c.size + 8
	mut paths := ''
	for y in 0 .. c.size {
		mut x := 0
		for x < c.size {
			if !c.mod[y][x] {
				x++
				continue
			}
			start := x
			for x < c.size && c.mod[y][x] {
				x++
			}
			run := x - start
			paths += 'M${start + 4} ${y + 4}h${run}v1h-${run}z'
		}
	}
	return "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 ${dim} ${dim}' shape-rendering='crispEdges'><rect width='${dim}' height='${dim}' fill='#ffffff'/><path fill='#111111' d='${paths}'/></svg>"
}

