module chord

// Owner-side operations from Pi packages/chord/src/link/part.ts (MIT, see
// docs/vroom/PI-LICENSE). Relays and codecs never invoke these implicitly.
import compress.deflate
import encoding.base64
import hashish.internal.contracts
import json2

const link_compress_above = 16 * 1024
const link_wire_limit_error = 'Link part exceeds wire limit'
const link_decoded_limit_error = 'Link part exceeds decoded limit'

// Pi defaults to 16 MiB on the wire and 64 MiB decoded for untrusted links.
// Both defaults, including on a local link, are capped by the Vroom frame limit.
// Wire bytes are UTF-8 JSON or raw DEFLATE bytes, excluding any base64 wrapper.
pub struct LinkPartLimits {
pub:
	wire    int = max_link_bytes
	decoded int = max_link_bytes
}

// origin_part produces the tuple accepted by either link codec. Measure the
// actual compact JSON, including its quotes and escapes, before compressing.
pub fn origin_part(value json2.Any, compression bool) !json2.Any {
	text := link_json(value)!
	if compression && text.len > link_compress_above {
		packed := deflate.compress(text.bytes(), format: .raw_deflate, level: 1) or {
			return error('Unable to deflate link part')
		}
		if contracts.link_deflate(text.len, packed.len, compression) {
			return json2.Any([json2.Any(1), json2.Any(base64.encode(packed))])
		}
	}
	return json2.Any([json2.Any(0), value])
}

// open_part validates a single owned part. A zero-byte bound is meaningful.
// A compressed part must contain precisely one raw stream and one JSON value.
pub fn open_part(part json2.Any, compression bool, limits LinkPartLimits) !json2.Any {
	if limits.wire < 0 || limits.wire > max_link_bytes || limits.decoded < 0
		|| limits.decoded > max_link_bytes {
		return error('Invalid link part limits')
	}
	if part !is []json2.Any {
		return error('Invalid link part')
	}
	pair := part.as_array()
	if pair.len != 2 || !link_integer(pair[0], 0) {
		return error('Invalid link part')
	}
	if pair[0].i64() == 0 {
		size := link_json(pair[1])!.len
		if size > limits.wire {
			return error(link_wire_limit_error)
		}
		if size > limits.decoded {
			return error(link_decoded_limit_error)
		}
		return pair[1]
	}
	if pair[0].i64() != 1 || pair[1] !is string {
		return error('Invalid link part')
	}
	data := pair[1].str()
	// Bound input before the decoder allocates. The final quartet can carry
	// one to three bytes, so also check the precise compressed length.
	if data.len > ((limits.wire + 2) / 3) * 4 {
		return error(link_wire_limit_error)
	}
	raw := base64.decode_strict(data) or { return error('Invalid link part base64') }
	if raw.len > limits.wire {
		return error(link_wire_limit_error)
	}
	if base64.encode(raw) != data {
		return error('Invalid link part base64')
	}
	if !compression {
		return error('Link compression disabled')
	}
	// V's bounded RFC 1951 inflater stops at its first over-limit chunk.
	// Never inflate first and compare the size afterwards.
	result := deflate.decompress_raw_bounded(raw, limits.decoded) or {
		if err.msg().starts_with('inflate: output exceeds ') {
			return error(link_decoded_limit_error)
		}
		return error('Invalid raw DEFLATE link part')
	}
	if result.consumed != raw.len {
		return error('Trailing link part bytes')
	}
	return link_parse(result.decoded)
}
