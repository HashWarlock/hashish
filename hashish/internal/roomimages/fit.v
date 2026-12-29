module roomimages

// Pi's durable fit and encoding policy. See docs/vroom/PI-LICENSE.
import encoding.base64
import hashish.internal.contracts
import math

const invalid = 'Cannot prepare image'
const types = ['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'image/bmp']

pub struct Limits {
pub:
	max_width  int = 2000
	max_height int = 2000
	max_bytes  int = 4718592
}

pub fn (limits Limits) valid() bool {
	return contracts.image_limits(limits.max_width, limits.max_height, limits.max_bytes)
}

pub struct Prepared {
pub:
	data           string
	mime           string
	notes          []string
	converted_from string
	from_size      Size
	to_size        Size
}

fn fitted_size(size Size, limits Limits) Size {
	scale := math.min(1.0, math.min(f64(limits.max_width) / size.width,
		f64(limits.max_height) / size.height))
	return Size{contracts.image_edge(size.width, limits.max_width, int(math.round(size.width * scale))), contracts.image_edge(size.height, limits.max_height, int(math.round(size.height * scale)))}
}

fn notes(mime string, format string, from Size, to Size) []string {
	mut messages := []string{}
	if mime != format { messages << 'Converted from ${mime} to ${format}.' }
	if from != to {
		scale := f64(from.width) / to.width
		messages << 'Resized from ${from.width}x${from.height} to ${to.width}x${to.height}. Multiply coordinates by ${scale:.2f} to map them to the original.'
	}
	return messages
}

// Error details, source paths and unsupported type names must not become
// model input or diagnostics. Only use a recognized media type in a note.
fn omitted(declared string, malformed bool) Prepared {
	mime := if declared in types { declared } else { 'unknown' }
	reason := if malformed { ': Invalid character' } else { '' }
	return Prepared{
		notes: ['An image (${mime}) cannot be prepared for the model and was left out${reason}.']
	}
}

fn fit(bytes []u8, limits Limits, declared string) !Prepared {
	if !limits.valid() { return error(invalid) }
	h := header(bytes)!
	mime := if declared == '' { h.mime } else { declared }
	decoded := decode(h, bytes)!
	within := h.size.width <= limits.max_width && h.size.height <= limits.max_height
	if contracts.image_original(decoded.rgba.len > 0, mime == h.mime && h.mime != 'image/bmp', h.orientation, within,
		contracts.image_base64(bytes.len), limits.max_bytes) {
		return Prepared{ data: base64.encode(bytes), mime: h.mime }
	}
	source := upright(decoded, h.orientation)
	from := Size{source.rect.dx(), source.rect.dy()}
	mut size := fitted_size(from, limits)
	for {
		// Start from upright source pixels each round to avoid cumulative loss.
		pixels := resample(source, size)
		for index in 0 .. 5 {
			quality := contracts.image_candidate(index, mime == 'image/jpeg')
			encoded := encode_pixels(pixels, quality) or { continue }
			wire := contracts.image_base64(encoded.len)
			if wire < 0 || wire > limits.max_bytes { continue }
			format := if quality == 0 { 'image/png' } else { 'image/jpeg' }
			return Prepared{
				data:           base64.encode(encoded)
				mime:           format
				notes:          notes(mime, format, from, size)
				converted_from: if format != mime { mime } else { '' }
				from_size:      from
				to_size:        size
			}
		}
		if size.width == 1 && size.height == 1 { break }
		size = Size{contracts.image_smaller(size.width), contracts.image_smaller(size.height)}
	}
	return error(invalid)
}

pub fn prepare(bytes []u8, declared string, limits Limits) Prepared {
	return fit(bytes, limits, '') or { omitted(declared, false) }
}
