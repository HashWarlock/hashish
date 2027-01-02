module roomboard

// A truecolor PNG for an authorized board view. Pi canvas/png.ts and
// docs/vroom/PI-LICENSE. V's zlib implementation may choose other blocks.
import compress.zlib
import encoding.binary
import hash.crc32

fn chunk(mut out []u8, name string, data []u8) {
	out << binary.big_endian_get_u32(u32(data.len))
	start := out.len
	out << name.bytes()
	out << data
	check := crc32.sum(out[start..])
	out << binary.big_endian_get_u32(check)
}

pub fn (pic Picture) png() ![]u8 {
	if pic.width < 1 || pic.width > 1600 || pic.height < 1 || pic.height > 1600
		|| pic.pixels.len != pic.width * pic.height * 3 {
		return error(invalid)
	}
	mut out := [u8(137), 80, 78, 71, 13, 10, 26, 10]
	mut header := binary.big_endian_get_u32(u32(pic.width))
	header << binary.big_endian_get_u32(u32(pic.height))
	header << [u8(8), 2, 0, 0, 0]
	chunk(mut out, 'IHDR', header)
	stride := pic.width * 3
	mut rows := []u8{cap: (stride + 1) * pic.height}
	for y in 0 .. pic.height {
		rows << u8(0)
		rows << pic.pixels[y * stride..(y + 1) * stride]
	}
	chunk(mut out, 'IDAT', zlib.compress(rows)!)
	chunk(mut out, 'IEND', [])
	return out
}
