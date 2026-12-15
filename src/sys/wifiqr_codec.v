module sys

import common

struct QrVersion {
	ver     int
	total   int
	data    int
	ec      int
	blocks  int
	align   []int
}

const qr_versions = [
	QrVersion{
		ver:    1
		total:  26
		data:   19
		ec:     7
		blocks: 1
		align:  []int{}
	},
	QrVersion{
		ver:    2
		total:  44
		data:   34
		ec:     10
		blocks: 1
		align:  [6, 18]
	},
	QrVersion{
		ver:    3
		total:  70
		data:   55
		ec:     15
		blocks: 1
		align:  [6, 22]
	},
	QrVersion{
		ver:    4
		total:  100
		data:   80
		ec:     20
		blocks: 1
		align:  [6, 26]
	},
	QrVersion{
		ver:    5
		total:  134
		data:   108
		ec:     26
		blocks: 1
		align:  [6, 30]
	},
	QrVersion{
		ver:    6
		total:  172
		data:   136
		ec:     18
		blocks: 2
		align:  [6, 34]
	},
	QrVersion{
		ver:    7
		total:  196
		data:   156
		ec:     20
		blocks: 2
		align:  [6, 22, 38]
	},
	QrVersion{
		ver:    8
		total:  242
		data:   194
		ec:     24
		blocks: 2
		align:  [6, 24, 42]
	},
	QrVersion{
		ver:    9
		total:  292
		data:   232
		ec:     30
		blocks: 2
		align:  [6, 26, 46]
	},
]




// gf_mul multiplies in GF(2^8) with primitive polynomial 0x11D.
fn gf_mul(a u8, b u8) u8 {
	mut x := int(a)
	mut y := int(b)
	mut r := 0
	for y > 0 {
		if (y & 1) != 0 {
			r ^= x
		}
		x <<= 1
		if (x & 0x100) != 0 {
			x ^= 0x11D
		}
		y >>= 1
	}
	return u8(r)
}

fn rs_divisor(degree int) []u8 {
	mut result := []u8{len: degree}
	result[degree - 1] = 1
	mut root := u8(1)
	for _ in 0 .. degree {
		for j in 0 .. degree {
			result[j] = gf_mul(result[j], root)
			if j + 1 < degree {
				result[j] ^= result[j + 1]
			}
		}
		root = gf_mul(root, 0x02)
	}
	return result
}

fn rs_remainder(data []u8, divisor []u8) []u8 {
	degree := divisor.len
	mut result := []u8{len: degree}
	for b in data {
		factor := b ^ result[0]
		for i in 0 .. degree - 1 {
			result[i] = result[i + 1]
		}
		result[degree - 1] = 0
		for i in 0 .. degree {
			result[i] ^= gf_mul(divisor[i], factor)
		}
	}
	return result
}

fn build_data_codewords(payload string, data_cw int) []u8 {
	mut bits := []int{}
	push_bits(mut bits, 0b0100, 4)
	push_bits(mut bits, payload.len, 8)
	for c in payload.bytes() {
		push_bits(mut bits, int(c), 8)
	}
	cap_bits := data_cw * 8
	mut terminator := common.imin(4, cap_bits - bits.len)
	for _ in 0 .. terminator {
		bits << 0
	}
	for bits.len % 8 != 0 {
		bits << 0
	}
	mut out := []u8{}
	mut i := 0
	for i < bits.len {
		mut v := 0
		for j in 0 .. 8 {
			v = (v << 1) | bits[i + j]
		}
		out << u8(v)
		i += 8
	}
	mut alt := u8(0xEC)
	for out.len < data_cw {
		out << alt
		alt = if alt == 0xEC { u8(0x11) } else { u8(0xEC) }
	}
	return out
}

fn push_bits(mut bits []int, value int, count int) {
	for i := count - 1; i >= 0; i-- {
		bits << ((value >> i) & 1)
	}
}

fn build_codewords(data []u8, v QrVersion) []u8 {
	block_len := v.data / v.blocks
	mut data_blocks := [][]u8{}
	for b in 0 .. v.blocks {
		data_blocks << data[b * block_len .. (b + 1) * block_len].clone()
	}
	divisor := rs_divisor(v.ec)
	mut ec_blocks := [][]u8{}
	for b in 0 .. v.blocks {
		ec_blocks << rs_remainder(data_blocks[b], divisor)
	}
	mut out := []u8{}
	for i in 0 .. block_len {
		for b in 0 .. v.blocks {
			out << data_blocks[b][i]
		}
	}
	for i in 0 .. v.ec {
		for b in 0 .. v.blocks {
			out << ec_blocks[b][i]
		}
	}
	return out
}

