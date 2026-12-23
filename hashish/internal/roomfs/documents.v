module roomfs

import encoding.utf8
import hashish.internal.contracts
import strings

pub struct Edit {
pub:
	old string
	new string
}

// Each edit targets the text left by its predecessors. Search again one
// byte after the match starts so overlapping matches also count. Valid
// UTF-8 guarantees a complete needle never starts on a continuation byte.
pub fn replace_exact(content string, edits []Edit) !string {
	if !contracts.document_batch(true, edits.len) {
		return error('Expected 1 to 100 document edits')
	}
	if content.len > 4096 || !utf8.validate_str(content) {
		return error('Invalid document source')
	}
	mut result := content
	for edit in edits {
		if !contracts.document_replace(result.len, edit.old.len, edit.new.len)
			|| !utf8.validate_str(edit.old) || !utf8.validate_str(edit.new) {
			return error('Invalid document replacement or file size')
		}
		at := result.index(edit.old) or { return error('Document text was not found') }
		if _ := result.index_after(edit.old, at + 1) {
			return error('Document text occurs more than once')
		}
		result = result[..at] + edit.new + result[at + edit.old.len..]
	}
	return result
}

pub struct Comment {
pub:
	start int
	end   int
	text  string
}

pub struct Quoted {
pub:
	start int
	end   int
	text  string
	quote string
}

// The browser sends UTF-16 offsets in the original file, including CRLF.
// Map each boundary to a byte offset once. Only supplementary characters
// span two code units, with no legal boundary between them.
fn document_offsets(content string) []int {
	// A UTF-8 byte never accounts for more than one UTF-16 unit.
	mut offsets := []int{len: content.len + 1}
	mut pos := 0
	mut unit := 0
	for pos < content.len {
		width := utf8_char_len(content[pos])
		if width == 4 {
			unit++
			offsets[unit] = -1
		}
		pos += width
		unit++
		offsets[unit] = pos
	}
	return offsets[..unit + 1]
}

// Derive every quote from the same saved file. Preserve the full range
// even when the quoted excerpt is capped at 2,000 UTF-16 code units.
pub fn quote_comments(content string, comments []Comment) ![]Quoted {
	if !contracts.document_batch(false, comments.len) {
		return error('Expected 1 to 50 document comments')
	}
	if content.len > 4096 || !utf8.validate_str(content) {
		return error('Invalid document source')
	}
	offsets := document_offsets(content)
	mut result := []Quoted{cap: comments.len}
	for comment in comments {
		if comment.text.len == 0 || comment.text.len > 16000 || !utf8.validate_str(comment.text)
			|| comment.text.len_utf8() > 4000 {
			return error('Expected 1 to 4,000 characters of comment text')
		}
		mut end := contracts.document_quote_end(comment.start, comment.end, offsets.len - 1)
		if end < 0 || offsets[comment.start] < 0 || offsets[comment.end] < 0 {
			return error('Invalid document selection')
		}
		if offsets[end] < 0 { end-- }
		quote := content[offsets[comment.start]..offsets[end]]
		result << Quoted{
			start: comment.start
			end:   comment.end
			text:  comment.text
			quote: if end == comment.end { quote } else { quote + '…' }
		}
	}
	return result
}

// Append directly to the same buffer instead of allocating intermediate
// strings for each replacement. The four delimiters are single ASCII bytes.
fn append_escaped(mut out strings.Builder, text string) {
	for b in text {
		match b {
			`&` { out.write_string('&amp;') }
			`"` { out.write_string('&quot;') }
			`<` { out.write_string('&lt;') }
			`>` { out.write_string('&gt;') }
			else { out.write_u8(b) }
		}
	}
}

// Match the pinned Roam Markdown comments projection. Values are escaped
// once whether they appear as element text or as a double-quoted attribute.
pub fn comments_text(document string, name string, comments []Quoted) string {
	mut out := strings.new_builder(128 + document.len + name.len + 128 * comments.len)
	out.write_string('<document-comments document="')
	append_escaped(mut out, document)
	out.write_string('" name="')
	append_escaped(mut out, name)
	out.writeln('">')
	for comment in comments {
		out.write_string('<comment>\n<quote>')
		append_escaped(mut out, comment.quote)
		out.write_string('</quote>\n<text>')
		append_escaped(mut out, comment.text)
		out.writeln('</text>\n</comment>')
	}
	out.write_string('</document-comments>')
	return out.str()
}
