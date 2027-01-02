module roomimages

import hashish.internal.contracts
import image
import image.decoders.bmp
import image.decoders.common
import image.decoders.jpeg as jpeg_decoder
import image.decoders.png as png_decoder
import image.decoders.webp
import image.jpeg
import image.png
import math

// Match the expected viewport before allocating the decoded RGBA buffer.
// The browser fixture accepts a single still PNG with no resizing.
pub fn screenshot_pixels(bytes []u8, width int, height int) ![]u8 {
	h := header(bytes)!
	if h.mime != 'image/png' || h.size != Size{width, height} { return error(invalid) }
	return decode(h, bytes)!.rgba
}

// Use the pinned V standard library's in-memory decoders. No filename
// or model-supplied format name reaches a codec.
fn decode(h Header, bytes []u8) !common.Image {
	decoded := match h.mime {
		'image/png' { png_decoder.decode(bytes)! }
		'image/jpeg' { jpeg_decoder.decode(bytes)! }
		'image/gif' { gif_pixels(bytes, h.size)! }
		'image/bmp' { bmp.decode(bytes)! }
		'image/webp' { webp.decode(bytes)! }
		else { return error(invalid) }
	}
	pixels := contracts.image_pixels(h.size.width, h.size.height)
	if !contracts.image_buffer(pixels, decoded.width == h.size.width, decoded.height == h.size.height,
		decoded.rgba.len) {
		return error(invalid)
	}
	return decoded
}

fn upright(src common.Image, turn int) image.NRGBA {
	swap := turn >= 5
	w := if swap { src.height } else { src.width }
	h := if swap { src.width } else { src.height }
	horizontal := contracts.image_reflect(turn, true)
	vertical := contracts.image_reflect(turn, false)
	xs := []int{len: w, init: contracts.image_coordinate(index, w, horizontal)}
	ys := []int{len: h, init: contracts.image_coordinate(index, h, vertical)}
	mut out := image.new_nrgba(image.rect(0, 0, w, h))
	for y in 0 .. src.height {
		for x in 0 .. src.width {
			start := (y * src.width + x) * 4
			to := if swap { (ys[x] * w + xs[y]) * 4 } else { (ys[y] * w + xs[x]) * 4 }
			for c in 0 .. 4 {
				out.pix[to + c] = src.rgba[start + c]
			}
		}
	}
	return out
}

struct Kernel {
	first   int
	weights []f64
}

fn sinc(x f64) f64 {
	if x == 0 { return 1 }
	return math.sin(math.pi * x) / (math.pi * x)
}

fn kernels(source int, target int) []Kernel {
	scale := f64(source) / target
	mut result := []Kernel{cap: target}
	for i in 0 .. target {
		center := (f64(i) + 0.5) * scale
		left := int_max(0, int(math.floor(center - 3 * scale)))
		right := int_min(source, int(math.ceil(center + 3 * scale)))
		mut weights := []f64{cap: right - left}
		mut sum := 0.0
		for j in left .. right {
			t := (f64(j) + 0.5 - center) / scale
			weight := if t >= 3 || t <= -3 { 0.0 } else { sinc(t) * sinc(t / 3) }
			sum += weight
			weights << weight
		}
		for j in 0 .. weights.len {
			weights[j] /= sum
		}
		result << Kernel{left, weights}
	}
	return result
}

// Separable Lanczos3, like Photon's sampling policy. Reuse one intermediate
// row instead of allocating an entire second floating-point image.
fn resample(src image.NRGBA, size Size) image.NRGBA {
	w, h := src.rect.dx(), src.rect.dy()
	if size.width == w && size.height == h { return src }
	horizontal := kernels(w, size.width)
	vertical := kernels(h, size.height)
	mut row := []f64{len: w * 4}
	mut out := image.new_nrgba(image.rect(0, 0, size.width, size.height))
	for y, filter in vertical {
		for i in 0 .. row.len {
			row[i] = 0
		}
		for k, weight in filter.weights {
			begin := (filter.first + k) * src.stride
			for i in 0 .. row.len {
				row[i] += f64(src.pix[begin + i]) * weight
			}
		}
		for x, sample in horizontal {
			for c in 0 .. 4 {
				mut v := 0.0
				for k, weight in sample.weights {
					v += row[(sample.first + k) * 4 + c] * weight
				}
				out.pix[y * out.stride + x * 4 + c] = u8(int_min(255, int_max(0, int(v + 0.5))))
			}
		}
	}
	return out
}

// These standard library writers use the compiler's bundled stb encoder.
fn encode_pixels(pixels image.NRGBA, quality int) ![]u8 {
	if quality == 0 { return png.encode_to_bytes(pixels)! }
	return jpeg.encode_to_bytes(pixels, quality: quality)!
}
