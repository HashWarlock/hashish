module roomterminal

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import json2

pub type Reader = fn (string, int, int) !json2.Any

// No identity, principal, credential or message source metadata is retained.
// The reader owns the binding and rechecks it before returning each page.
pub struct Browser {
	read Reader @[required]
mut:
	captions map[string]string
	room     string
	revision int
	total    int
	last     int
	history  durable.TranscriptView
	adjacent int
	rows     []Item
	index    int
	detail   bool
	offset   int
	closed   bool
}

pub fn open(room string, read Reader) !Browser {
	// One local conversation slot per reader. Never map external room IDs to
	// numeric IDs shared by other sessions.
	mut b := Browser{ read: read, history: durable.transcript_view(1, page_size: 20)! }
	if room == '' {
		b.rooms('')!
	} else {
		b.page(room, 0, 0)!
	}
	return b
}

fn (mut b Browser) rooms(selected string) ! {
	response := b.read('', 0, 0)!
	if response !is map[string]json2.Any { return error('Expected room list') }
	data := response.as_map()
	items := field(data, 'vrooms')
	if items !is []json2.Any || data.len != 1 { return error('Missing room list') }
	rows := directory(items.as_array())!
	mut index := 0
	mut seen := map[string]bool{}
	for i, row in rows {
		if row.id in seen { return error('Duplicate room') }
		seen[row.id] = true
		if row.id == selected { index = i }
	}
	b.drop_history()
	b.room = ''
	b.revision = 0
	b.total = rows.len
	b.last = 0
	b.rows = rows
	b.index = index
	b.detail = false
	b.offset = 0
}

fn (mut b Browser) page(room string, revision int, last int) ! {
	if !roomfs.valid_room(room) { return error('Invalid room') }
	if revision > 0 && (room != b.room || revision != b.revision || last < 1 || last > b.total) {
		return error('Invalid pinned page')
	}
	ticket := b.prepare_page(last)!
	maximum := if ticket.start { int(ticket.max_entry_id) } else { last }
	response := b.read(room, revision, maximum)!
	if response !is map[string]json2.Any { return error('Expected message page') }
	data := response.as_map()
	point := field(data, 'revision')
	count := field(data, 'total')
	if str_field(data, 'id') != room || point !is int || point.int() < 1
		|| count !is int || count.int() < 0 || (revision > 0 && point.int() != revision)
		|| (room == b.room && point.int() == b.revision && count.int() != b.total) {
		return error('Inconsistent message page')
	}
	end := if last == 0 { count.int() } else { last }
	fresh := messages(data, end, 4096)!
	if field(data, 'more') != json2.Any(end > fresh.len) {
		return error('Inconsistent continuation')
	}
	if room != b.room || point.int() != b.revision || (last == 0 && end != b.last && end != b.adjacent) {
		b.drop_history()
	}
	rows := b.accept_rows(end, fresh, ticket)!
	b.room = room
	b.revision = point.int()
	b.total = count.int()
	b.last = end
	b.rows = rows
	b.index = if rows.len == 0 { 0 } else { rows.len - 1 }
	b.detail = false
	b.offset = 0
}

fn (b Browser) follows() bool {
	return contracts.terminal_follow(b.detail, b.last == b.total, b.rows.len == 0
		|| b.index == b.rows.len - 1)
}

fn (mut b Browser) refresh() ! {
	if b.room == '' {
		selected := if b.rows.len == 0 { '' } else { b.rows[b.index].id }
		b.rooms(selected)!
	} else if b.follows() {
		b.page(b.room, 0, 0)!
	} else {
		selected, detail, offset := b.rows[b.index].id, b.detail, b.offset
		b.page(b.room, b.revision, b.last)!
		b.index = b.anchor(selected)!
		b.detail = detail
		b.offset = offset
	}
}

// A failed read permanently closes this browser. There is no cached-page
// fallback when the session or the product changes.
pub fn (mut b Browser) handle(key string, columns int, height int) !bool {
	if b.closed { return error('Terminal session closed') }
	keep := b.advance(key, columns, height) or {
		b.close()
		return error('Terminal read unavailable')
	}
	if !keep { b.close() }
	return keep
}

fn (mut b Browser) close() {
	b.closed = true
	b.drop_history()
	b.rows = []Item{}
	b.room = ''
	b.revision = 0
	b.last = 0
	b.total = 0
	b.index = 0
	b.detail = false
	b.offset = 0
}

fn (mut b Browser) advance(key string, columns int, height int) !bool {
	if key in ['q', 'ctrl+c'] { return false }
	if key == 'poll' {
		b.refresh()!
		return true
	}
	if key == 'r' {
		if b.room == '' { b.refresh()! } else { b.page(b.room, 0, 0)! }
		return true
	}
	width, body := dimensions(columns, height)
	if b.detail {
		if key in ['enter', 'escape'] {
			b.detail = false
			b.offset = 0
		} else {
			lines := wrap_text(b.rows[b.index].text, width)
			top := top_line(lines, b.offset, body)
			next := scroll_offset(key, top, lines.len, body)
			if key == 'end' || (next > 0 && next + body >= lines.len) {
				b.offset = b.rows[b.index].text.len
			} else if next != top || key == 'home' {
				b.offset = 0
				for line in lines[..next] {
					b.offset += line.len
				}
			}
		}
		return true
	}
	if b.room != '' && key in ['left', 'right'] {
		end := contracts.terminal_page(b.total, b.last, key == 'right')
		if end != b.last {
			b.page(b.room, b.revision, end)!
			if key == 'right' { b.index = 0 }
		}
		return true
	}
	if b.room != '' && key in ['pageup', 'pagedown'] {
		b.jump(key == 'pagedown', body)!
		return true
	}
	next := navigate(key, b.index, b.rows.len, body)
	b.index = next.index
	if next.back {
		if b.room == '' { return false }
		b.rooms(b.room)!
	} else if next.activate {
		if b.room == '' {
			b.page(b.rows[b.index].id, 0, 0)!
		} else {
			b.detail = true
			b.offset = 0
			b.refresh()!
		}
	}
	return true
}

// Store a byte boundary in the sanitized string. A terminal resize can
// rewrap every line. The end of the string represents a bottom anchor.
fn top_line(lines []string, anchor int, body int) int {
	mut offset := 0
	for i, line in lines {
		offset += line.len
		if offset > anchor { return scroll_offset('', i, lines.len, body) }
	}
	return scroll_offset('end', 0, lines.len, body)
}

fn scroll_offset(key string, offset int, lines int, body int) int {
	last := if lines > body { lines - body } else { 0 }
	current := if offset > last { last } else { offset }
	target := match key {
		'up' { current - 1 }
		'down' { current + 1 }
		'pageup' { current - body }
		'pagedown' { current + body }
		'home' { 0 }
		'end' { last }
		else { current }
	}
	if target < 0 { return 0 }
	return if target > last { last } else { target }
}
