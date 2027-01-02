module roomplugins

// Page-side batching for Pi Roam src/web/page-errors.ts. The embedding
// owns object identity, conversion to display text and the event loop.
// All clock values are milliseconds. There are no sleeps in this module.
import encoding.utf8
import hashish.internal.contracts
import json2

pub struct PageFault {
pub:
	kind       string
	message    string
	what       string
	stack      string
	components string
	object_id  i64 // A stable page-local handle. Zero represents a primitive.
	forwarded  bool
	filename   string
	line       i64
	column     i64
}

struct CapturedFault {
	key        string
	kind       string
	message    string
	frames     []IncidentFrame
	components []IncidentFrame
mut:
	count i64
}

pub struct PageCollector {
	page string
mut:
	pending   []CapturedFault
	known     []CapturedFault
	taken     []i64
	minute    i64
	news      int
	lost      i64
	sent      i64
	connected bool
	fresh     bool
	due       i64
}

pub fn new_collector(page string) !PageCollector {
	if page == '' || page.len > 192 || !utf8.validate_str(page) || prompt_units(page) > 64 {
		return error(report_denied)
	}
	return PageCollector{ page: page }
}

fn frame_coordinate(text string) ?i64 {
	if text.len == 0 || text.len > 16 || !text.bytes().all(it.is_digit()) { return none }
	value := text.i64()
	if value > 9007199254740991 { return none }
	return value
}

// Parse from the right so schemes, ports and drive letters are preserved.
fn collector_frame(text string) ?IncidentFrame {
	mut body := text.trim_space()
	mut name := ''
	if body.starts_with('at ') {
		body = body[3..]
		if body.contains(' (') {
			name = body.all_before(' (')
			body = body.all_after(' (')
		}
		if body.ends_with(')') { body = body[..body.len - 1] }
	} else if body.contains('@') {
		name = body.all_before('@')
		body = body.all_after('@')
	} else {
		return none
	}
	if !body.contains(':') { return none }
	column := frame_coordinate(body.all_after_last(':'))?
	rest := body.all_before_last(':')
	if !rest.contains(':') { return none }
	line := frame_coordinate(rest.all_after_last(':'))?
	url := rest.all_before_last(':')
	if url == '' || url.len > 6144 || name.len > 768 || prompt_units(name) > 256
		|| prompt_units(url) > 2048 || url.bytes().any(it <= 32) {
		return none
	}
	return IncidentFrame{name, url, line, column}
}

fn collector_frames(stack string, limit int) []IncidentFrame {
	mut out := []IncidentFrame{}
	for line in stack.split('\n') {
		if f := collector_frame(line) { out << f }
		if out.len == limit { break }
	}
	return out
}

fn collector_message(text string) string {
	mut end := 0
	mut units := 0
	for end < text.len {
		r, n := utf8.decode_rune_at(text, end)
		units += prompt_width(r)
		if units > 2000 { break }
		end += n
	}
	return text[..end].clone()
}

fn (mut c PageCollector) schedule(now i64, fresh bool) {
	match contracts.collector_timer(c.connected, fresh, c.fresh, c.due > 0) {
		2 {
			c.due = now + 1000
			c.fresh = true
		}
		3 { c.due = if now > c.sent + 10000 { now } else { c.sent + 10000 } }
		else {}
	}
}

pub fn (mut c PageCollector) connect(now i64) {
	c.connected = true
	c.schedule(now, c.pending.len > 0 || c.lost > 0)
}

pub fn (mut c PageCollector) scripts_changed() {
	c.known.clear()
}

pub fn (c &PageCollector) deadline() i64 { return c.due }

fn (f PageFault) captured() !CapturedFault {
	if f.kind !in ['render', 'reported', 'uncaught', 'rejection'] || f.object_id < 0
		|| f.stack.len > 1048576 || f.components.len > 1048576 || f.message.len > 1048576
		|| f.what.len > 65536 || f.filename.len > 6144 {
		return error(report_denied)
	}
	for value in [f.stack, f.components, f.message, f.what, f.filename] {
		if !utf8.validate_str(value) { return error(report_denied) }
	}
	message := collector_message(if f.kind == 'reported' {
		f.what + ': ' + f.message
	} else {
		f.message
	})
	mut frames := collector_frames(f.stack, 20)
	if f.kind == 'uncaught' && f.filename != '' && f.stack == '' {
		if f.line < 0 || f.column < 0 || f.line > 9007199254740991 || f.column > 9007199254740991
			|| prompt_units(f.filename) > 2048 {
			return error(report_denied)
		}
		frames << IncidentFrame{'', f.filename, f.line, f.column}
	}
	components := if f.kind == 'render' {
		collector_frames(f.components, 10)
	} else {
		[]IncidentFrame{}
	}
	first := if frames.len == 0 { '' } else { frames[0].raw() }
	key := incident_key('', f.kind, message, first)
	return CapturedFault{ key: key, kind: f.kind, message: message, frames: frames, components: components, count: 1 }
}

pub fn (mut c PageCollector) capture(f PageFault, now i64) ! {
	if now < 0 || now > 253402300799999 { return error(report_denied) }
	seen := (f.kind == 'uncaught' && f.forwarded) || (f.object_id > 0 && f.object_id in c.taken)
	if seen { return }
	item := f.captured()!
	if f.object_id > 0 {
		if c.taken.len == 512 { c.taken.delete(0) }
		c.taken << f.object_id
	}
	pending := c.pending.index_by_key(item.key)
	known := c.known.index_by_key(item.key)
	if pending < 0 && known < 0 && now - c.minute >= 60000 {
		c.minute = now
		c.news = 0
	}
	match contracts.collector_action(seen, pending >= 0, known >= 0, c.news, c.pending.len) {
		1 { c.pending[pending].count = contracts.page_incident_sum(c.pending[pending].count, 1) }
		2 {
			c.known[known].count = contracts.page_incident_sum(c.known[known].count, 1)
			c.schedule(now, false)
		}
		3 {
			c.pending << item
			c.news++
			c.schedule(now, true)
		}
		4 {
			c.lost = contracts.page_incident_sum(c.lost, 1)
			c.schedule(now, false)
		}
		else {}
	}
}

fn (items []CapturedFault) index_by_key(key string) int {
	for i, row in items {
		if row.key == key { return i }
	}
	return -1
}

fn (f IncidentFrame) wire_frame() json2.Any {
	return json2.Any({
		'fn':     json2.Any(f.function)
		'url':    f.url
		'line':   f.line
		'column': f.column
	})
}

pub fn (mut c PageCollector) flush(now i64) ?json2.Any {
	if !contracts.collector_ready(c.connected, c.due, now) { return none }
	c.due = 0
	c.fresh = false
	mut errors := []json2.Any{}
	mut counts := []json2.Any{}
	for item in c.pending {
		errors << json2.Any({
			'kind':       json2.Any(item.kind)
			'message':    item.message
			'count':      item.count
			'frames':     item.frames.map(it.wire_frame())
			'components': item.components.map(it.wire_frame())
		})
		if c.known.len == 100 { c.known.delete(0) }
		first := if item.frames.len == 0 { []IncidentFrame{} } else { [item.frames[0]] }
		c.known << CapturedFault{ key: item.key, kind: item.kind, message: item.message, frames: first }
	}
	c.pending.clear()
	for mut item in c.known {
		if item.count == 0 { continue }
		frame := if item.frames.len == 0 {
			json2.Any(json2.null)
		} else {
			item.frames[0].wire_frame()
		}
		counts << json2.Any({
			'kind':    json2.Any(item.kind)
			'message': item.message
			'count':   item.count
			'frame':   frame
		})
		item.count = 0
	}
	if errors.len == 0 && counts.len == 0 && c.lost == 0 { return none }
	payload := json2.Any({
		'page':    json2.Any(c.page)
		'errors':  errors
		'counts':  counts
		'dropped': c.lost
	})
	c.sent = now
	c.lost = 0
	return payload
}
