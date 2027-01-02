module roomboard

import encoding.base64
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model { encode, field, valid_uuid }
import json2

// JS uses 1 for an integral coordinate, including when it came from a
// floating point computation. Normalize such numbers before byte counting.
fn board_numeric(value f64) json2.Any {
	if value == f64(i64(value)) { return json2.Any(i64(value)) }
	return json2.Any(value)
}

fn rect_data(r dashboard.BoardRect) json2.Any {
	return {
		'x': board_numeric(r.x)
		'y': board_numeric(r.y)
		'w': board_numeric(r.w)
		'h': board_numeric(r.h)
	}
}

fn tool_item(row json2.Any) !json2.Any {
	item := shown(row)!
	m := item.as_map()
	mut data := {
		'id':   field(m, 'id')
		'kind': field(m, 'kind')
	}
	for key in placement_keys { data[key] = board_numeric(field(m, key).f64()) }
	for key in ['color', 'stroke', 'fill', 'by', 'text', 'size', 'arrow', 'points'] {
		if key in m {
			data[key] = if key == 'size' {
				board_numeric(field(m, key).f64())
			} else {
				field(m, key)
			}
		}
	}
	return data
}

struct Compact {
	items []json2.Any
	more  int
	next  i64
}

// A mention starts with the UTF-8 cost of the region and empty item list.
// Its caller supplies a budget. Normal pages use a fixed 50 KiB budget.
fn compact_rows(page Page, after i64, initial i64, limit i64, mention bool) !Compact {
	mut kept := []json2.Any{}
	mut bytes := initial
	mut eligible := 0
	mut last := i64(-1)
	mut full := false
	for raw in page.items {
		z := field(raw.as_map(), 'z').i64()
		if z <= after { continue }
		eligible++
		if full { continue }
		item := tool_item(raw)!
		cost := contracts.board_worker_charge(bytes, encode(item).len, limit, kept.len == 0, mention)
		if cost < 0 {
			full = true
			continue
		}
		kept << item
		bytes = cost
		last = z
	}
	left := contracts.board_worker_left(eligible, kept.len, page.more)
	if left < 0 { return error(unavailable) }
	next := if mention { i64(-1) } else { contracts.board_worker_next(left, kept.len, after, last) }
	if next == -2 { return error(unavailable) }
	return Compact{kept, left, next}
}

fn worker_picture(items []json2.Any, r dashboard.BoardRect) !(json2.Any, int) {
	pic := render(items, r, picture_scale(r)!)!
	image := json2.Any({
		'type':     json2.Any('image')
		'data':     base64.encode(pic.png()!)
		'mimeType': 'image/png'
	})
	return image, pic.left
}

fn view_window(d map[string]json2.Any) !(i64, ?dashboard.BoardRect) {
	mut after := i64(-1)
	if 'after' in d {
		n := number(field(d, 'after'), -9007199254740991.0, 9007199254740991.0)!
		after = i64(n)
		if f64(after) != n { return error(invalid) }
	}
	mut r := ?dashboard.BoardRect(none)
	if 'region' in d {
		value := field(d, 'region')
		viewport_of(value)!
		m := value.as_map()
		r = dashboard.BoardRect{field(m, 'x').f64(), field(m, 'y').f64(), field(m, 'w').f64(), field(m, 'h').f64(), 0}
	}
	return after, r
}

fn (c Call) inspect(d map[string]json2.Any) !Answer {
	after, frame := view_window(d)!
	// The view cursor pages the JSON side of the answer only.
	window := Read{ after: if c.slot == 2 { i64(-1) } else { after }, region: frame, first: contracts.board_worker_fetch(c.slot) }
	page := c.hold.read(window)!
	compact := compact_rows(page, after, 0, 51200, false)!
	mut content := map[string]json2.Any{}
	mut image := ?json2.Any(none)
	if c.slot == 2 {
		r := frame or { region(page.items)! }
		pic, left := worker_picture(page.items, r)!
		image = pic
		content['region'] = rect_data(r)
		content['left'] = left
	}
	content['items'] = compact.items
	content['more'] = compact.more
	if compact.more > 0 { content['next'] = compact.next }
	return c.answer(content, image)!
}

// Expand one explicit reference on demand. A missing, unreadable or
// revoked board exposes the same unavailable outcome. No background feed.
pub fn (w Worker) mention(board string, bytes i64, images int) !json2.Any {
	if !valid_uuid(board) || bytes < 0 || bytes > 9007199254740991 || images < 0 {
		return error(invalid)
	}
	hidden := json2.Any({
		'kind': json2.Any('unavailable')
	})
	c := w.open_call(2, board, '', '') or { return hidden }
	defer { c.hold.release() }
	page := c.hold.read(Read{}) or { return hidden }
	frame := region(page.items)!
	mut content := {
		'region': rect_data(frame)
		'items':  json2.Any([]json2.Any{})
	}
	compact := compact_rows(page, -1, encode(content).len, bytes, true)!
	content['items'] = compact.items
	mut blocks := []json2.Any{}
	if images > 0 {
		pic, _ := worker_picture(page.items, frame)!
		blocks << pic
	}
	blocks << json2.Any({
		'type': json2.Any('text')
		'text': encode(content)
	})
	mut answer := {
		'kind':    json2.Any('expanded')
		'content': json2.Any(blocks)
	}
	if compact.more > 0 {
		answer['cut'] = compact.more.str() + ' more items; ' + worker_names[2] + ' pages through them'
	}
	c.hold.b.active() or { return hidden }
	if !c.current() { return hidden }
	return answer
}
