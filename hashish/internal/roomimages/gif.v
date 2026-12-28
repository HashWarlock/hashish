module roomimages

import hashish.internal.contracts
import image.decoders.common
import image.decoders.gif

fn skip_table(flags u8) int {
	return if flags & 128 == 0 { 0 } else { 6 << (flags & 7) }
}

struct Frame {
	start int
	stop  int
}

// Validate the frame rectangles too. A small logical screen alone cannot
// bound the decoder's scratch space or the sum of composited frames.
fn gif_frames(data []u8, size Size) ![]Frame {
	area := contracts.image_pixels(size.width, size.height)
	if area == 0 || data.len < 14 { return error(invalid) }
	mut at := 13 + skip_table(data[10])
	mut frames := []Frame{}
	for at < data.len {
		kind := data[at]
		at++
		if kind == 0x3b {
			if at != data.len || frames.len == 0 { return error(invalid) }
			return frames
		}
		if kind == 0x2c {
			if at > data.len - 9 || frames.len >= 256 || frames.len >= 16777216 / area {
				return error(invalid)
			}
			x, y := u16_at(data, at, true), u16_at(data, at + 2, true)
			w, h := u16_at(data, at + 4, true), u16_at(data, at + 6, true)
			if w == 0 || h == 0 || x + w > size.width || y + h > size.height {
				return error(invalid)
			}
			at += 9 + skip_table(data[at + 8])
			if at >= data.len || data[at] < 2 || data[at] > 8 { return error(invalid) }
		} else if kind != 0x21 {
			return error(invalid)
		}
		start := at
		at++
		for {
			if at >= data.len { return error(invalid) }
			n := int(data[at])
			at++
			if n == 0 { break }
			at += n
		}
		if kind == 0x2c { frames << Frame{start, at - 1} }
	}
	return error(invalid)
}

// Some GIF writers stop after the last pixel and only emit the low bits
// of the LZW end code. Walk code boundaries without guessing pixel data.
// The ordinary V decoder still has to reconstruct exactly w*h pixels.
fn gif_terminated(data []u8, frame Frame) ![]u8 {
	if frame.stop - frame.start > 1048576 { return error(invalid) }
	mut stream := []u8{}
	for at := frame.start + 1; at < frame.stop; {
		n := int(data[at])
		stream << data[at + 1..at + 1 + n]
		at += 1 + n
	}
	minimum := int(data[frame.start])
	clear := 1 << minimum
	end := clear + 1
	mut reader := common.new_bitreader_lsb(stream)
	mut bits := stream.len * 8
	mut width := minimum + 1
	mut next := end + 1
	mut previous := false
	for bits >= width {
		code := int(reader.read_bits(width)!)
		bits -= width
		if code == end { return error(invalid) }
		if code == clear {
			width = minimum + 1
			next = end + 1
			previous = false
		} else {
			if previous && next < 4096 {
				next++
				if next == 1 << width && width < 12 { width++ }
			}
			previous = true
		}
	}
	if !previous || bits == 0 || width - bits > 8 || int(reader.read_bits(bits)!) != end & ((1 << bits) - 1) {
		return error(invalid)
	}
	mut terminated := data[..frame.stop].clone()
	terminated << [u8(1), u8(end >> bits)]
	terminated << data[frame.stop..]
	return terminated
}

fn gif_pixels(data []u8, size Size) !common.Image {
	frames := gif_frames(data, size)!
	if frames.len > 1 {
		animation := gif.decode_animation(data)!
		if animation.frames.len != frames.len { return error(invalid) }
		return animation.frames[0].image
	}
	return gif.decode(data) or { gif.decode(gif_terminated(data, frames[0])!)! }
}
