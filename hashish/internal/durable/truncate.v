module durable

import encoding.utf8

pub const default_max_lines = 2000
pub const default_max_bytes = 50 * 1024

@[params]
pub struct TruncationOptions {
pub:
	max_lines int = default_max_lines
	max_bytes int = default_max_bytes
}

pub struct TruncationResult {
pub:
	content                  string
	truncated                bool
	truncated_by             ?string
	total_lines              int
	total_bytes              int
	output_lines             int
	output_bytes             int
	last_line_partial        bool
	first_line_exceeds_limit bool
	max_lines                int
	max_bytes                int
}

// Count a final unterminated line, never a phantom line after the last LF.
fn counted_lines(text string, newlines int) int {
	if text.len == 0 || text.ends_with('\n') { return newlines }
	return newlines + 1
}

// truncate_head keeps complete lines. A final LF is preserved when the
// whole input fits, otherwise only LFs between retained lines count.
pub fn truncate_head(content string, options TruncationOptions) !TruncationResult {
	lines := counted_lines(content, content.count('\n'))
	return keep_head(content, lines, content.len, options)!
}

// truncate_head_of accepts known totals and a prefix sufficient to decide
// the head without rereading a whole tool response. The caller supplies
// either all bytes, more than max_bytes + 1 bytes, or max_lines LFs.
pub fn truncate_head_of(prefix string, total_lines int, total_bytes int, options TruncationOptions) !TruncationResult {
	if total_bytes < prefix.len { return error('Invalid byte count') }
	newlines := prefix.count('\n')
	if total_bytes == prefix.len {
		if counted_lines(prefix, newlines) != total_lines {
			return error('Inconsistent line count')
		}
	} else {
		remaining := total_bytes - prefix.len
		if total_lines <= newlines || total_lines > newlines + remaining || prefix.len == 0
			|| (newlines < options.max_lines && prefix.len - 1 <= options.max_bytes) {
			return error('Insufficient prefix or inconsistent totals')
		}
	}
	return keep_head(prefix, total_lines, total_bytes, options)!
}

fn keep_head(prefix string, total_lines int, total_bytes int, options TruncationOptions) !TruncationResult {
	if options.max_lines < 0 || options.max_bytes < 0 || !utf8.validate_str(prefix) {
		return error('Invalid truncation input')
	}
	base := TruncationResult{
		total_lines: total_lines
		total_bytes: total_bytes
		max_lines:   options.max_lines
		max_bytes:   options.max_bytes
	}
	if total_lines <= options.max_lines && total_bytes <= options.max_bytes {
		return TruncationResult{
			...base
			content:      prefix
			output_lines: total_lines
			output_bytes: total_bytes
		}
	}
	// Each LF's byte offset is the size of the joined lines ending
	// immediately before it. No need to allocate a list of all lines.
	mut start := 0
	mut count := 0
	mut end := 0
	mut reason := 'lines'
	mut too_long := false
	for start < prefix.len && (count == 0 || count < options.max_lines) {
		line_end := prefix.index_after('\n', start) or { prefix.len }
		if line_end > options.max_bytes {
			too_long = count == 0
			reason = 'bytes'
			break
		}
		if options.max_lines == 0 { break }
		end = line_end
		count++
		if line_end == prefix.len { break }
		start = line_end + 1
	}
	// Only the trailing newline exceeded the byte budget.
	if count == total_lines { reason = 'bytes' }
	return TruncationResult{
		...base
		content:                  prefix[..end]
		truncated:                true
		truncated_by:             reason
		output_lines:             count
		output_bytes:             end
		first_line_exceeds_limit: too_long
	}
}

// Use integer tenths so exact halfway values follow JS toFixed(1).
pub fn format_size(bytes int) string {
	if bytes < 1024 { return bytes.str() + 'B' }
	unit := if bytes < 1024 * 1024 { 1024 } else { 1024 * 1024 }
	tenths := (i64(bytes) * 10 + unit / 2) / unit
	suffix := if unit == 1024 { 'KB' } else { 'MB' }
	return '${tenths / 10}.${tenths % 10}${suffix}'
}

pub fn format_limit(bytes int) string {
	if bytes >= 1024 && bytes % 1024 == 0 { return (bytes / 1024).str() + 'KB' }
	return format_size(bytes)
}
