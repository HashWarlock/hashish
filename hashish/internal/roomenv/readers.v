module roomenv

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativefs
import os

pub struct Info {
pub:
	name     string
	path     string
	kind     string
	size     i64
	mtime_ms i64
}

fn metadata(path string) !Info {
	st := os.lstat(path) or { return error('not_found') }
	kind := if os.is_link(path) {
		'symlink'
	} else if st.get_filetype() == .directory {
		'directory'
	} else if st.get_filetype() == .regular {
		'file'
	} else {
		return error(invalid)
	}
	return Info{os.base(path), path, kind, i64(st.size), st.mtime * 1000}
}

@[noinit]
pub struct Binary {
	env  Environment
	req  Request
	info Info
mut:
	data   string
	closed bool
}

// A bounded snapshot from a single checked file handle. A later rename
// or a new file at the same path cannot silently redirect an open reader.
pub fn (e Environment) open_binary(path string, no_follow bool) !&Binary {
	req := e.selection.request('read', path)
	e.require_access(req)!
	original := e.absolute(path)!
	if no_follow && os.is_link(original) { return error(invalid) }
	full := rooted(e.directory, path, true, false)!
	info := metadata(full)!
	if info.kind == 'directory' { return error('is_directory') }
	if info.kind != 'file' { return error(invalid) }
	parts := path_parts(e.directory, full)!
	snap := nativefs.snapshot_under(e.directory, parts, maximum, none) or { return error(invalid) }
	e.require_access(req)!
	return &Binary{
		env:  e
		req:  req
		info: Info{ ...info, name: os.base(original), path: original, size: snap.file.size }
		data: snap.data.bytestr()
	}
}

pub fn (r &Binary) info() !Info {
	if r.closed { return error(invalid) }
	r.env.require_access(r.req)!
	return r.info
}

pub fn (r &Binary) read(offset i64, length i64, aborted bool) ![]u8 {
	count := contracts.env_read(r.closed, aborted, r.data.len, offset, length)
	if count == -2 { return error('aborted') }
	if count < 0 { return error(invalid) }
	r.env.require_access(r.req)!
	if count == 0 { return []u8{} }
	return r.data[int(offset)..int(offset) + count].bytes()
}

pub fn (mut r Binary) close() {
	r.closed = true
	r.data = ''
}

// Decode maximal ill-formed subsequences once. The prefix of an unfinished
// character remains private to one stream until the next read or EOF.
fn decode_bytes(input string, final bool, skip_bom bool) (string, string) {
	if utf8.validate_str(input) {
		if skip_bom && input.starts_with('\xef\xbb\xbf') { return input[3..], '' }
		return input, ''
	}
	mut data := []u8{cap: input.len}
	mut i := 0
	for i < input.len {
		b := input[i]
		if b < 128 {
			data << b
			i++
			continue
		}
		width := if b in 0xc2 .. 0xe0 {
			2
		} else if b in 0xe0 .. 0xf0 {
			3
		} else if b in 0xf0 .. 0xf5 {
			4
		} else {
			0
		}
		mut n := 1
		for n < width && i + n < input.len {
			next := input[i + n]
			if next < 0x80 || next > 0xbf || (n == 1 && ((b == 0xe0 && next < 0xa0)
				|| (b == 0xed && next > 0x9f) || (b == 0xf0 && next < 0x90) || (b == 0xf4 && next > 0x8f))) {
				break
			}
			n++
		}
		if !final && n < width && i + n == input.len { break }
		if n == width {
			if !(i == 0 && skip_bom && input.starts_with('\xef\xbb\xbf')) {
				data << input[i..i + n].bytes()
			}
		} else {
			data << [u8(0xef), 0xbf, 0xbd]
		}
		i += n
	}
	return data.bytestr(), input[i..]
}

pub struct LineScan {
pub:
	newlines         int
	start            int
	end              int
	first_line_end   int
	last_line_start  int
	selected_bytes   int
	first_line_bytes int
}

// Byte boundaries refer to the original file, even when UTF-8 replacement
// or a leading byte-order mark changes the decoded size.
pub fn (r &Binary) scan_lines(start_line i64, end_line i64) !LineScan {
	if !contracts.env_lines(r.closed, start_line, end_line) { return error(invalid) }
	r.env.require_access(r.req)!
	size := r.data.len
	mut count := 0
	mut start := if start_line == 0 { 0 } else { size }
	mut end := size
	mut first := size
	mut last := start
	for pos, b in r.data {
		if b != 10 { continue }
		if count == start_line { first = pos }
		count++
		if count == end_line { end = pos }
		if count == start_line { start = pos + 1 }
		if count >= start_line && count < end_line { last = pos + 1 }
	}
	selection, _ := decode_bytes(r.data[start..end], true, start == 0)
	line, _ := decode_bytes(r.data[start..first], true, start == 0)
	r.env.require_access(r.req)!
	return LineScan{count, start, end, first, last, selection.len, line.len}
}

pub fn (e Environment) read_text(path string) !string {
	mut reader := e.open_binary(path, false)!
	defer { reader.close() }
	text, _ := decode_bytes(reader.data, true, false)
	e.require_access(reader.req)!
	return text
}

@[noinit]
pub struct Directory {
	env   Environment
	req   Request
	path  string
	names []string
mut:
	index  int
	closed bool
}

pub struct Page {
pub:
	entries []Info
	done    bool
}

pub fn (e Environment) open_dir(path string) !&Directory {
	req := e.selection.request('list', path)
	e.require_access(req)!
	full := rooted(e.directory, path, true, false)!
	if !os.is_dir(full) { return error('not_directory') }
	names := os.ls(full) or { return error('permission_denied') }
	if names.len > 100000 { return error(invalid) }
	e.require_access(req)!
	return &Directory{ env: e, req: req, path: full, names: names }
}

pub fn (mut r Directory) next(limit int) !Page {
	n := contracts.env_page(r.closed, limit, r.names.len - r.index)
	if n < 0 { return error(invalid) }
	r.env.require_access(r.req)!
	if rooted(r.env.directory, r.path, false, false)! != r.path { return error(invalid) }
	mut batch := []Info{}
	for batch.len < n && r.index < r.names.len {
		path := os.join_path(r.path, r.names[r.index])
		r.index++
		if info := metadata(path) { batch << info }
	}
	r.env.require_access(r.req)!
	return Page{batch, r.index == r.names.len}
}

pub fn (mut r Directory) close() {
	r.closed = true
}

pub fn (e Environment) read_binary(path string) ![]u8 {
	mut reader := e.open_binary(path, false)!
	defer { reader.close() }
	return reader.read(0, maximum, false)!
}

pub struct TextLine {
pub:
	text       string
	terminated bool
	done       bool
}

@[noinit]
pub struct LineReader {
	data string
mut:
	reader &Binary
	offset int
}

pub fn (e Environment) open_lines(path string) !&LineReader {
	reader := e.open_binary(path, false)!
	data, _ := decode_bytes(reader.data, true, true)
	return &LineReader{ data: data, reader: reader }
}

pub fn (mut r LineReader) next() !TextLine {
	r.reader.info()!
	if r.offset >= r.data.len { return TextLine{ done: true } }
	start := r.offset
	pos := r.data.index_after('\n', start) or { r.data.len }
	r.offset = pos + 1
	return TextLine{r.data[start..pos], pos < r.data.len, false}
}

pub fn (mut r LineReader) close() {
	r.reader.close()
}

pub fn (e Environment) read_lines(path string, limit int) ![]string {
	if limit <= 0 { return []string{} }
	mut reader := e.open_lines(path)!
	defer { reader.close() }
	mut result := []string{}
	for result.len < limit {
		line := reader.next()!
		if line.done { break }
		result << line.text
	}
	return result
}
