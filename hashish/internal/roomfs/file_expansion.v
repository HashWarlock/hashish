module roomfs

import encoding.utf8

pub struct AttachmentText {
pub:
	content   string
	lines     int
	truncated bool
}

const attachment_bytes = 4096
const attachment_lines = 120

// Expand only text already supplied by the authorized room snapshot.
// Reject binary data anywhere in the source, even past the displayed cut.
pub fn attachment_text(content string) !AttachmentText {
	if content.len > attachment_bytes && (content.contains_u8(0) || !utf8.validate_str(content)) {
		return error('Invalid attachment text')
	}
	return bounded_attachment(content, attachment_bytes, attachment_lines)
}

// A workspace reader supplies only the bytes within budget. Preserve the
// streaming decoder's treatment of a split scalar when there is more data.
pub fn attachment_prefix(prefix string, more bool, max_lines int) !AttachmentText {
	if !more { return bounded_attachment(prefix, prefix.len, max_lines) }
	return bounded_attachment(prefix + '\x00', prefix.len, max_lines)
}

// Roam textIn uses a streaming fatal UTF-8 decoder when more bytes follow.
// Only a possible unfinished scalar may be dropped. The second byte can
// already prove an overlong encoding, surrogate or value above U+10FFFF.
fn attachment_end(content string, limit int) int {
	if content.len <= limit { return content.len }
	if limit == 0 { return 0 }
	mut start := limit - 1
	for start > 0 && limit - start < 4 && content[start] in 0x80 .. 0xc0 { start-- }
	first := content[start]
	if first !in 0xc2 .. 0xf5 || utf8_char_len(first) <= limit - start { return limit }
	if limit - start > 1 {
		second := content[start + 1]
		if (first == 0xe0 && second < 0xa0) || (first == 0xed && second >= 0xa0)
			|| (first == 0xf0 && second < 0x90) || (first == 0xf4 && second >= 0x90) {
			return limit
		}
	}
	return start
}

// Apply the byte limit before decoding, then remove one initial BOM.
// Like textOf, split only on LF and count an empty final line.
fn bounded_attachment(content string, max_bytes int, max_lines int) !AttachmentText {
	if max_bytes < 0 || max_lines < 0 { return error('Invalid attachment limits') }
	end := attachment_end(content, max_bytes)
	prefix := content[..end]
	if prefix.contains_u8(0) || !utf8.validate_str(prefix) {
		return error('Invalid attachment text')
	}
	if max_lines == 0 { return AttachmentText{'', 0, true} }
	start := if prefix.starts_with('\xef\xbb\xbf') { 3 } else { 0 }
	mut lines := 1
	for i in start .. end {
		if prefix[i] != `\n` { continue }
		if lines == max_lines { return AttachmentText{prefix[start..i], lines, true} }
		lines++
	}
	return AttachmentText{prefix[start..], lines, end < content.len}
}
