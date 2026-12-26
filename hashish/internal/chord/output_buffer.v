module chord

import encoding.utf8
import hashish.internal.contracts
import strings

// Counts describe the decoded, unsanitized text omitted before a tail
// chunk. Its producer supplies enough following text to cover the window.
pub struct OutputSkip {
pub:
	bytes             i64
	newlines          i64
	ends_with_newline bool
}

pub struct BoundedOutput {
pub:
	text          string
	dropped_bytes i64
	dropped_lines i64
}

struct RetainedHead {
	text  string
	bytes int
	lines int
}

struct OutputChunk {
	text     string
	newlines int
}

pub struct OutputBuffer {
	limits OutputLimits
mut:
	decoder           OutputDecoder
	started           bool
	chunks            []OutputChunk
	first             int
	stored            int
	stored_newlines   int
	full              bool
	cached_head       ?RetainedHead
	total_bytes       i64
	total_newlines    i64
	ends_with_newline bool = true
}

pub fn output_buffer(limits OutputLimits) !OutputBuffer {
	if limits.max_bytes < 0 || limits.max_lines < 0 { return error('Invalid output limits') }
	return OutputBuffer{ limits: limits }
}

pub fn (b OutputBuffer) stored_bytes() int {
	return b.stored
}

// Keep at most three pending UTF-8 bytes. TextDecoder replaces a malformed
// prefix once, then reprocesses the first byte that could not continue it.
struct OutputDecoder {
mut:
	prefix [4]u8
	have   int
	need   int
}

fn (d OutputDecoder) continues(c u8) bool {
	if c < 0x80 || c > 0xbf { return false }
	if d.have != 1 { return true }
	return match d.prefix[0] {
		0xe0 { c >= 0xa0 }
		0xed { c <= 0x9f }
		0xf0 { c >= 0x90 }
		0xf4 { c <= 0x8f }
		else { true }
	}
}

fn (mut d OutputDecoder) decode(chunk []u8) !string {
	// Most chunks are self-contained UTF-8. Copy into owned storage once.
	// Fall back to incremental decoding for malformed or split characters.
	if d.have == 0 {
		text := chunk.bytestr()
		if utf8.validate_str(text) { return text }
	}
	mut out := strings.new_builder(chunk.len)
	for c in chunk {
		if out.len > max_int - 6 { return error('Decoded chunk too large') }
		if d.have > 0 {
			if d.continues(c) {
				d.prefix[d.have] = c
				d.have++
				if d.have == d.need {
					for i in 0 .. d.need { out.write_u8(d.prefix[i]) }
					d.have = 0
				}
				continue
			}
			out.write_string('\ufffd')
			d.have = 0
		}
		if c < 0x80 {
			out.write_u8(c)
		} else if c >= 0xc2 && c <= 0xf4 {
			d.prefix[0] = c
			d.have = 1
			d.need = if c < 0xe0 {
				2
			} else if c < 0xf0 {
				3
			} else {
				4
			}
		} else {
			out.write_string('\ufffd')
		}
	}
	return out.str()
}

pub fn (mut b OutputBuffer) push_text(chunk string, skipped ?OutputSkip) !bool {
	if !utf8.validate_str(chunk) { return error('Expected UTF-8 text') }
	return b.push(chunk, OutputDecoder{}, true, skipped)!
}

pub fn (mut b OutputBuffer) push_bytes(chunk []u8, skipped ?OutputSkip) !bool {
	mut decoder := if skipped == none { b.decoder } else { OutputDecoder{} }
	decoded := decoder.decode(chunk)!
	return b.push(decoded, decoder, false, skipped)!
}

fn (b OutputBuffer) check_space(bytes i64, skipped i64) ! {
	if bytes > max_i64 - b.total_bytes || skipped > max_i64 - b.total_bytes - bytes {
		return error('Output counter overflow')
	}
	if bytes > max_int || (!b.full && bytes > max_int - b.stored) {
		return error('Output window too large')
	}
}

fn (mut b OutputBuffer) push(decoded string, decoder OutputDecoder, string_chunk bool, skipped ?OutputSkip) !bool {
	pending := if (string_chunk || skipped != none) && b.decoder.have > 0 { '\ufffd' } else { '' }
	first := !b.started && pending == '' && skipped == none
	text := if first && !string_chunk && decoded.starts_with('\ufeff') {
		decoded[3..]
	} else {
		decoded
	}
	// Validate the whole push before changing the decoder or any counters.
	mut omitted := i64(0)
	if skip := skipped {
		if !contracts.output_skip_valid(b.limits.retain == .tail, skip.bytes, skip.newlines, skip.ends_with_newline) {
			if b.limits.retain != .tail { return error('Skipped output requires tail retention') }
			return error('Invalid skipped output counts')
		}
		omitted = skip.bytes
	}
	b.check_space(i64(pending.len) + text.len, omitted)!
	b.decoder = decoder
	if decoded != '' || pending != '' || skipped != none { b.started = true }
	if skip := skipped {
		b.accept(pending)
		if skip.bytes != 0 {
			b.total_bytes += skip.bytes
			b.total_newlines += skip.newlines
			b.ends_with_newline = skip.ends_with_newline
			b.compact('')
		}
		b.accept(text)
		return true
	}
	if pending != '' { return b.accept(pending + text) }
	return b.accept(text)
}

// end flushes an incomplete final character exactly once. Snapshots never
// flush it, since a future chunk can still supply its continuation bytes.
pub fn (mut b OutputBuffer) end() ! {
	if b.decoder.have == 0 { return }
	b.check_space(3, 0)!
	b.accept('\ufffd')
	b.decoder = OutputDecoder{}
}

fn (mut b OutputBuffer) accept(text string) bool {
	if text == '' { return false }
	newlines := text.count('\n')
	b.total_bytes += text.len
	b.total_newlines += newlines
	b.ends_with_newline = text.ends_with('\n')
	if b.full { return true }
	b.chunks << OutputChunk{text, newlines}
	b.stored += text.len
	b.stored_newlines += newlines
	if b.limits.retain == .head {
		b.full = b.stored > b.limits.max_bytes || b.stored_newlines >= b.limits.max_lines
		return true
	}
	// Once the rest holds more than a window plus one, the oldest
	// chunk cannot be needed. Advance a cursor instead of shifting on
	// every push. Drop the references immediately and reuse slots in bulk.
	for b.first + 1 < b.chunks.len {
		old := b.chunks[b.first]
		after := b.stored - old.text.len
		lines := b.stored_newlines - old.newlines
		if !contracts.drop_output_chunk(after, lines, b.limits.max_bytes, b.limits.max_lines) { break }
		b.chunks[b.first] = OutputChunk{}
		b.first++
		b.stored = after
		b.stored_newlines = lines
	}
	if b.first >= 32 && b.first >= b.chunks.len - b.first {
		b.chunks = b.chunks[b.first..].clone()
		b.first = 0
	}
	return true
}

fn (mut b OutputBuffer) compact(text string) {
	b.chunks = []OutputChunk{}
	b.first = 0
	b.stored = text.len
	b.stored_newlines = text.count('\n')
	if text.len > 0 { b.chunks << OutputChunk{text, b.stored_newlines} }
}

fn (b OutputBuffer) joined() string {
	if b.first == b.chunks.len { return '' }
	if b.first + 1 == b.chunks.len { return b.chunks[b.first].text }
	mut out := strings.new_builder(b.stored)
	for i in b.first .. b.chunks.len {
		out.write_string(b.chunks[i].text)
	}
	return out.str()
}

// Keep the shortest suffix exceeding either limit, rounded out to a
// character boundary. Its leading byte or LF determines where a later
// window's first line can begin.
fn tail_margin(text string, limits OutputLimits) string {
	mut start := if text.len > limits.max_bytes {
		previous_boundary(text, text.len - limits.max_bytes - 1)
	} else {
		0
	}
	mut lines := 0
	for i := text.len - 1; i > start; i-- {
		if text[i] == 10 {
			lines++
			if lines > limits.max_lines {
				start = i
				break
			}
		}
	}
	return if start == 0 { text } else { text[start..] }
}

pub fn (mut b OutputBuffer) snapshot() !BoundedOutput {
	total_lines := b.total_newlines + if b.ends_with_newline { 0 } else { 1 }
	// After the head fills, only the dropped counts can change.
	if head := b.cached_head {
		return BoundedOutput{head.text, b.total_bytes - head.bytes, total_lines - head.lines}
	}
	stored := b.joined()
	kept := bound_output(stored, b.limits)!
	stored_lines := b.stored_newlines + if stored == '' || stored.ends_with('\n') { 0 } else { 1 }
	if b.limits.retain == .tail {
		b.compact(tail_margin(stored, b.limits))
	} else if b.chunks.len > 1 {
		b.compact(stored)
	}
	text := sanitize_output(kept.text)
	kept_lines := stored_lines - kept.dropped_lines
	if b.full { b.cached_head = RetainedHead{text, kept.bytes, kept_lines} }
	return BoundedOutput{
		text:          text
		dropped_bytes: b.total_bytes - kept.bytes
		dropped_lines: total_lines - kept_lines
	}
}

// Includes discarded and skipped bytes, excluding an incomplete UTF-8 prefix.
pub fn (b OutputBuffer) observed_bytes() i64 {
	return b.total_bytes
}
