module roomterminal

import hashish.internal.chord
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import json2

// Actor data and task details never enter the projection. A second boundary
// removes control codes from each field before adding trusted palette codes.
fn snippet(text string, limit int) !string {
	if text.len > 4096 { return error('Invalid room text') }
	// Validate UTF-8 and consume C1 sequences before removing permitted terminal
	// styling. Normalize line endings before the plain-text sanitizer drops CR.
	safe := chord.filter_output(text)!
	mut out := []rune{}
	mut space := false
	for ch in chord.sanitize_output(safe.replace('\r', '\n')).runes() {
		if ch in [` `, `\t`, `\n`, `\r`, 0x2028, 0x2029] {
			space = out.len > 0
			continue
		}
		if ch < 32 || (ch >= 127 && ch <= 159) || (ch >= 0x202a && ch <= 0x202e)
			|| (ch >= 0x2066 && ch <= 0x206f) || ch in [0x061c, 0x200e, 0x200f, 0xfeff] {
			continue
		}
		if space {
			out << ` `
			space = false
		}
		out << ch
		if out.len > limit { return out[..limit].string().trim_right(' ') + '…' }
	}
	if out.len == 0 { return '[empty]' }
	return out.string()
}

struct Item {
	id    string
	label string
	text  string
}

fn directory(rows []json2.Any) ![]Item {
	mut lines := []Item{cap: rows.len}
	for row in rows {
		if row !is map[string]json2.Any { return error('Invalid Vroom directory') }
		room := row.as_map()
		id := str_field(room, 'id')
		archive := field(room, 'archived')
		if !roomfs.valid_room(id) || archive !is bool || field(room, 'title') !is string {
			return error('Invalid Vroom summary')
		}
		status := if archive.bool() { 'archived' } else { 'active' }
		title := snippet(str_field(room, 'title'), 120)!
		lines << Item{id, status, title}
	}
	return lines
}

fn messages(page map[string]json2.Any, last int, limit int) ![]Item {
	rows := field(page, 'items')
	total := field(page, 'total')
	if rows !is []json2.Any || total !is int || total.int() < 0 {
		return error('Invalid Vroom message page')
	}
	items := rows.as_array()
	n := items.len
	if last < 0 || last > total.int() || n != (if last < 20 { last } else { 20 }) {
		return error('Incomplete Vroom message page')
	}
	mut lines := []Item{cap: n}
	for offset, value in items {
		if value !is map[string]json2.Any { return error('Invalid Vroom message') }
		item := value.as_map()
		ordinal := last - n + offset + 1
		role := str_field(item, 'role')
		if field(item, 'id') != json2.Any(ordinal) || role !in ['assistant', 'user']
			|| field(item, 'message') !is string {
			return error('Invalid Vroom entry')
		}
		body := snippet(str_field(item, 'message'), limit)!
		lines << Item{ordinal.str(), role, body}
	}
	return lines
}

// Build and validate the entire snapshot before the CLI writes any bytes.
pub fn render(result json2.Any, color bool, truecolor bool) !string {
	if result !is map[string]json2.Any { return error('Missing Vroom result') }
	data := result.as_map()
	mut heading := 'Vroom  /  Room directory'
	mut items := []Item{}
	mut summary := ''
	if 'vrooms' in data {
		rows := field(data, 'vrooms')
		if rows !is []json2.Any || data.len != 1 { return error('Invalid Vroom directory') }
		list := rows.as_array()
		n := if list.len > 20 { 20 } else { list.len }
		items = directory(list[..n])!
		summary = 'Showing ${n} of ${list.len} rooms'
	} else {
		id := str_field(data, 'id')
		revision := field(data, 'revision')
		if !roomfs.valid_room(id) || revision !is int || revision.int() < 1 {
			return error('Invalid Vroom revision')
		}
		heading = 'Vroom  /  ${id}  /  revision ${revision.int()}'
		count := field(data, 'total').int()
		items = messages(data, count, 180)!
		summary = 'Showing ${items.len} of ${count} messages'
	}
	mut lines := [accent(heading, color, truecolor), summary, '']
	for item in items {
		lines << '${item.id}  ${item.label}  ${item.text}'
	}
	return filtered(lines.join('\n') + '\n')
}

fn accent(text string, color bool, truecolor bool) string {
	if !color { return text }
	palette := chord.Theme{
		id:     'vroom.gold'
		mode:   .dark
		colors: {
			'accent': '#d4a321'
		}
	}
	depth := if truecolor { chord.ColorDepth.truecolor } else { chord.ColorDepth.palette256 }
	code := chord.terminal_color(palette, 'accent', depth, .fg)
	return '\x1b[' + code + 'm' + text + '\x1b[39m'
}

fn filtered(text string) !string {
	mut clean := []string{}
	for frame in chord.split_frames(text)! {
		clean << chord.filter_output(frame)!
	}
	return clean.join('')
}
