module testing

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts

pub struct EditPart {
pub:
	element bool
	text    string
}

// Node -1 addresses a gap between children. Other offsets are UTF-16
// code units within one text node, as in a browser Selection.
pub struct EditPoint {
pub:
	node   int = -1
	offset int
}

pub struct EditSelection {
pub:
	field string
	start EditPoint
	end   EditPoint
}

pub struct TextInputEvent {
pub:
	kind       string
	input_type string = 'insertText'
	data       string
	bubbles    bool = true
	composed   bool = true
	cancelable bool
	prevented  bool
}

pub struct EditField {
pub:
	parts   []EditPart
	prevent ?fn (TextInputEvent) bool
}

// A single document owns the caret. Inline elements (such as mention
// chips) are atomic children. This test helper has no browser connection.
@[noinit]
pub struct PageEditor {
mut:
	fields   map[string]EditField
	selected ?EditSelection
	log      map[string][]TextInputEvent
	dispatch bool
	closed   bool
}

fn edit_size(parts []EditPart) !int {
	if parts.len > 256 { return error(unavailable) }
	mut size := 0
	for part in parts {
		if part.text.len > 65536 - size || part.text.contains('\x00') || !utf8.validate_str(part.text) {
			return error(unavailable)
		}
		size += part.text.len
	}
	return size
}

pub fn page_editor(fields map[string]EditField) !PageEditor {
	if fields.len !in 1 .. 65 { return error(unavailable) }
	mut owned := map[string]EditField{}
	for name, field in fields {
		if !label(name) { return error(unavailable) }
		edit_size(field.parts)!
		owned[name] = EditField{ ...field, parts: field.parts.clone() }
	}
	return PageEditor{ fields: owned }
}

pub fn (editor &PageEditor) parts(field string) ![]EditPart {
	value := editor.fields[field] or { return error(unavailable) }
	return value.parts.clone()
}

pub fn (editor &PageEditor) events(field string) ![]TextInputEvent {
	if field !in editor.fields { return error(unavailable) }
	return editor.log[field].clone()
}

pub fn (editor &PageEditor) selection() ?EditSelection {
	return editor.selected
}

fn (point EditPoint) valid(parts []EditPart) bool {
	if point.node == -1 {
		return contracts.edit_point(true, point.node, parts.len, point.offset, 0, false, true)
	}
	if point.node < 0 || point.node >= parts.len { return false }
	part := parts[point.node]
	units := utf16.encode(part.text)
	boundary := point.offset >= 0 && point.offset <= units.len
		&& (point.offset == units.len || units[point.offset] !in 0xdc00 .. 0xe000)
	return contracts.edit_point(false, point.node, parts.len, point.offset, units.len, !part.element, boundary)
}

fn (sel EditSelection) cuts() (int, int) {
	left := if sel.start.node == -1 { sel.start.offset } else { sel.start.node + 1 }
	right := if sel.end.node == -1 { sel.end.offset } else { sel.end.node }
	return left, right
}

fn (sel EditSelection) within_text() bool {
	return sel.start.node >= 0 && sel.start.node == sel.end.node
}

pub fn (mut editor PageEditor) select_range(sel EditSelection) ! {
	if editor.closed || editor.dispatch { return error(unavailable) }
	field := editor.fields[sel.field] or { return error(unavailable) }
	if !sel.start.valid(field.parts) || !sel.end.valid(field.parts) { return error(unavailable) }
	left, right := sel.cuts()
	if !contracts.edit_range(sel.within_text(), sel.start.offset, sel.end.offset, left, right, field.parts.len) {
		return error(unavailable)
	}
	editor.selected = sel
}

pub fn (mut editor PageEditor) caret(field string, point EditPoint) ! {
	editor.select_range(EditSelection{field, point, point})!
}

pub fn (mut editor PageEditor) clear_selection() ! {
	if editor.dispatch || editor.closed { return error(unavailable) }
	editor.selected = none
}

// Stage the entire replacement before dispatch. A rejected edit cannot
// mutate a text node or publish a partial change.
fn (sel EditSelection) replace(parts []EditPart, data string) !([]EditPart, EditPoint) {
	mut next := parts.clone()
	mut node := sel.start.node
	mut base := 0
	if sel.within_text() {
		old := utf16.encode(parts[node].text)
		base = sel.start.offset
		next[node] = EditPart{ text: utf16.decode(old[..base]) + data + utf16.decode(old[sel.end.offset..]) }
	} else {
		left, right := sel.cuts()
		node = left
		if sel.start.node >= 0 {
			units := utf16.encode(parts[sel.start.node].text)
			next[sel.start.node] = EditPart{ text: utf16.decode(units[..sel.start.offset]) }
		}
		if sel.end.node >= 0 {
			units := utf16.encode(parts[sel.end.node].text)
			next[sel.end.node] = EditPart{ text: utf16.decode(units[sel.end.offset..]) }
		}
		if right > left { next.delete_many(left, right - left) }
		next.insert(left, EditPart{ text: data })
	}
	size := edit_size(next)!
	offset := contracts.edit_caret(base, utf16.encode(data).len, size, next.len)
	if offset < 0 { return error(unavailable) }
	return next, EditPoint{node, offset}
}

// One beforeinput, then (unless prevented) one input, with no keystrokes.
pub fn (mut editor PageEditor) insert_text(field string, data string) !bool {
	sel := editor.selected or { EditSelection{} }
	active := !editor.closed && !editor.dispatch && field in editor.fields
	valid := data.len <= 4096 && !data.contains('\x00') && utf8.validate_str(data) && editor.log[field].len <= 4094
	if contracts.edit_delivery(active, editor.selected != none, sel.field == field, valid, false) == 0 {
		if active && sel.field != field { return error('insertText: no caret in the element') }
		return error(unavailable)
	}
	current := editor.fields[field] or { return error(unavailable) }
	parts, point := sel.replace(current.parts, data)!
	intent := TextInputEvent{ kind: 'beforeinput', data: data, cancelable: true }
	editor.dispatch = true
	defer { editor.dispatch = false }
	mut prevented := false
	if check := current.prevent { prevented = check(intent) }
	editor.log[field] << TextInputEvent{ ...intent, prevented: prevented }
	if contracts.edit_delivery(active, true, true, valid, prevented) != 2 { return false }
	editor.fields[field] = EditField{ ...current, parts: parts }
	editor.selected = EditSelection{field, point, point}
	editor.log[field] << TextInputEvent{ kind: 'input', data: data }
	return true
}

pub fn (mut editor PageEditor) close() ! {
	if editor.dispatch { return error(unavailable) }
	editor.closed = true
	editor.selected = none
	editor.log.clear()
	editor.fields.clear()
}
