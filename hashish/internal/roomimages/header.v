module roomimages

// Header decisions follow Pi's durable image and EXIF helpers. See
// docs/vroom/PI-LICENSE. A header is only a preflight, never a decode.
import encoding.binary
import hashish.internal.contracts

struct Size {
	width  int
	height int
}

struct Header {
	mime        string
	size        Size
	orientation int = 1
}

fn matches(data []u8, at int, value string) bool {
	if at < 0 || at > data.len - value.len { return false }
	for i, ch in value {
		if data[at + i] != ch { return false }
	}
	return true
}

fn u16_at(data []u8, index int, little bool) int {
	return if little {
		int(binary.little_endian_u16_at(data, index))
	} else {
		int(binary.big_endian_u16_at(data, index))
	}
}

fn u32_at(data []u8, index int, little bool) int {
	n := if little {
		binary.little_endian_u32_at(data, index)
	} else {
		binary.big_endian_u32_at(data, index)
	}
	// No valid offset or dimension in these bounded inputs needs bit 31.
	return if n > 0x7fffffff { -1 } else { int(n) }
}

fn orientation(data []u8) int {
	if data.len < 8 { return 1 }
	little := matches(data, 0, 'II')
	if (!little && !matches(data, 0, 'MM')) || u16_at(data, 2, little) != 42 { return 1 }
	dir := u32_at(data, 4, little)
	if dir < 8 || dir > data.len - 2 { return 1 }
	count := u16_at(data, dir, little)
	for i in 0 .. count {
		pos := dir + 2 + i * 12
		if pos > data.len - 12 { return 1 }
		if u16_at(data, pos, little) == 0x112 {
			value := u16_at(data, pos + 8, little)
			return if value >= 1 && value <= 8 { value } else { 1 }
		}
	}
	return 1
}

fn jpeg_header(data []u8) !Header {
	mut pos := 2
	mut turn := 1
	mut size := Size{}
	if !matches(data, data.len - 2, '\xff\xd9') { return error(invalid) }
	for pos <= data.len - 4 {
		if data[pos] != 255 { return error(invalid) }
		marker := data[pos + 1]
		if marker == 255 {
			pos++
			continue
		}
		length := u16_at(data, pos + 2, false)
		if length < 2 || length > data.len - pos - 2 { return error(invalid) }
		part := data[pos + 4..pos + 2 + length]
		if marker == 0xe1 && matches(part, 0, 'Exif\x00\x00') {
			turn = orientation(part[6..])
		} else if marker == 0xda {
			return Header{'image/jpeg', size, turn}
		} else if marker >= 0xc0 && marker <= 0xcf && marker !in [0xc4, 0xc8, 0xcc] {
			if size.width != 0 || part.len < 6 { return error(invalid) }
			size = Size{u16_at(part, 3, false), u16_at(part, 1, false)}
		}
		pos += length + 2
	}
	return error(invalid)
}

fn png_header(data []u8) !Header {
	if data.len < 33 || !matches(data, 8, '\x00\x00\x00\rIHDR') { return error(invalid) }
	mut pos := 33
	for pos <= data.len - 12 {
		n := u32_at(data, pos, false)
		if n < 0 || n > data.len - pos - 12 || matches(data, pos + 4, 'acTL')
			|| matches(data, pos + 4, 'IHDR') { return error(invalid) }
		if matches(data, pos + 4, 'IEND') {
			if n != 0 || pos + 12 != data.len { return error(invalid) }
			return Header{'image/png', Size{u32_at(data, 16, false), u32_at(data, 20, false)}, 1}
		}
		pos += n + 12
	}
	return error(invalid)
}

fn bmp_header(data []u8) !Header {
	if data.len < 26 { return error(invalid) }
	dib := u32_at(data, 14, true)
	start := u32_at(data, 10, true)
	if (dib != 12 && (dib < 40 || dib > 124)) || start < 14 + dib || start >= data.len {
		return error(invalid)
	}
	if dib == 12 {
		return Header{'image/bmp', Size{u16_at(data, 18, true), u16_at(data, 20, true)}, 1}
	}
	h := i64(i32(binary.little_endian_u32_at(data, 22)))
	if h < -16384 || h > 16384 { return error(invalid) }
	return Header{'image/bmp', Size{u32_at(data, 18, true), int(if h < 0 { -h } else { h })}, 1}
}

fn le24(data []u8, at int) int {
	return u16_at(data, at, true) + int(data[at + 2]) * 65536
}

fn webp_size(chunk []u8) !Size {
	if matches(chunk, 0, 'VP8 ') && chunk.len >= 18 {
		return Size{u16_at(chunk, 14, true) & 0x3fff, u16_at(chunk, 16, true) & 0x3fff}
	}
	if matches(chunk, 0, 'VP8L') && chunk.len >= 13 && chunk[8] == 0x2f {
		bits := binary.little_endian_u32_at(chunk, 9)
		return Size{int(bits & 0x3fff) + 1, int((bits >> 14) & 0x3fff) + 1}
	}
	return error(invalid)
}

fn webp_next(data []u8, start int) !int {
	if start > data.len - 8 { return error(invalid) }
	n := u32_at(data, start + 4, true)
	if n < 0 || n + n % 2 > data.len - start - 8 { return error(invalid) }
	return start + 8 + n + n % 2
}

fn webp_frame(frame []u8, canvas Size) ! {
	if frame.len < 24 { return error(invalid) }
	x, y := le24(frame, 0) * 2, le24(frame, 3) * 2
	w, h := le24(frame, 6) + 1, le24(frame, 9) + 1
	if x + w > canvas.width || y + h > canvas.height { return error(invalid) }
	start := if matches(frame, 16, 'ALPH') { webp_next(frame, 16)! } else { 16 }
	if webp_next(frame, start)! != frame.len { return error(invalid) }
	size := webp_size(frame[start..])!
	if size.width != w || size.height != h { return error(invalid) }
}

fn webp_header(data []u8) !Header {
	if u32_at(data, 4, true) != data.len - 8 { return error(invalid) }
	mut canvas := Size{}
	mut size := Size{}
	mut animated := false
	mut animation_header := false
	mut frames := 0
	mut turn := 1
	for pos := 12; pos < data.len; {
		next := webp_next(data, pos)!
		n := u32_at(data, pos + 4, true)
		body := data[pos + 8..pos + 8 + n]
		if matches(data, pos, 'VP8X') {
			if n != 10 || pos != 12 { return error(invalid) }
			canvas = Size{le24(body, 4) + 1, le24(body, 7) + 1}
			if contracts.image_pixels(canvas.width, canvas.height) == 0 { return error(invalid) }
			animated = body[0] & 2 != 0
		} else if matches(data, pos, 'VP8 ') || matches(data, pos, 'VP8L') {
			if animated || size.width > 0 { return error(invalid) }
			size = webp_size(data[pos..pos + 8 + n])!
		} else if matches(data, pos, 'EXIF') {
			turn = orientation(if matches(body, 0, 'Exif\x00\x00') { body[6..] } else { body })
		} else if matches(data, pos, 'ANIM') {
			if !animated || animation_header || n != 6 { return error(invalid) }
			animation_header = true
		} else if matches(data, pos, 'ANMF') {
			frames++
			if !animation_header || frames > 256
				|| frames > 16777216 / (canvas.width * canvas.height) { return error(invalid) }
			webp_frame(body, canvas)!
			size = canvas
		}
		pos = next
	}
	if canvas.width > 0 && size != canvas { return error(invalid) }
	return Header{'image/webp', size, turn}
}

// Validate the declared type before retaining a provider's original bytes.
// No resizing or re-encoding takes place at this boundary.
pub fn matches_header(data []u8, declared string) bool {
	h := header(data) or { return false }
	return h.mime == declared
}

fn header(data []u8) !Header {
	if contracts.image_base64(data.len) < 0 { return error(invalid) }
	h := if matches(data, 0, '\x89PNG\r\n\x1a\n') {
		png_header(data)!
	} else if matches(data, 0, '\xff\xd8\xff') {
		jpeg_header(data)!
	} else if data.len >= 14 && (matches(data, 0, 'GIF87a') || matches(data, 0, 'GIF89a'))
		&& data.last() == 0x3b {
		Header{'image/gif', Size{u16_at(data, 6, true), u16_at(data, 8, true)}, 1}
	} else if matches(data, 0, 'RIFF') && matches(data, 8, 'WEBP') {
		webp_header(data)!
	} else if matches(data, 0, 'BM') {
		bmp_header(data)!
	} else {
		return error(invalid)
	}
	if contracts.image_pixels(h.size.width, h.size.height) == 0 { return error(invalid) }
	return h
}
