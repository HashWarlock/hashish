module roomterminal

// Pi terminals/screen.ts and selection-hold.ts (MIT, docs/vroom/PI-LICENSE).
// A display belongs to one pane and one incarnation of its feed. Use
// serially on that pane's event loop. No handle crosses a worker boundary.
import hashish.internal.contracts
import math
import strings

pub struct ScreenBox {
pub:
	width       f64
	height      f64
	cell_width  f64 = 8
	cell_height f64 = 16
	pan         bool
}

pub struct ScreenGrid {
pub:
	cols int
	rows int
}

pub fn screen_grid(box ScreenBox) !ScreenGrid {
	if !(box.width > 0 && box.height > 0 && box.width <= 1000000 && box.height <= 1000000
		&& box.cell_width >= 0.1 && box.cell_width <= 10000 && box.cell_height >= 0.1 && box.cell_height <= 10000) {
		return error(store_refused)
	}
	return ScreenGrid{contracts.display_size(int(box.width / box.cell_width), true), contracts.display_size(int(box.height / box.cell_height), false)}
}

pub struct ScreenCursor {
pub:
	visible bool
	x       int
	y       int
	style   string = 'block'
	color   int    = -1
}

pub struct ScreenScroll {
pub:
	total  i64
	offset i64
	length i64
}

pub struct ScreenFrame {
pub:
	sequence i64
	full     bool
	cols     int
	rows     int
	box      ScreenBox
	changed  []ScreenRow
	cursor   ScreenCursor
	scroll   ScreenScroll
}

pub struct ScreenPatch {
pub:
	y       int
	wrapped bool
	replace bool
	// A wrap-only update leaves the existing elements in place.
	spans []ScreenSpan
}

pub struct ScreenPaint {
pub:
	stream        string
	base          i64
	cell_width    f64
	cell_height   f64
	sequence      i64
	deferred      bool
	grid          ScreenGrid
	rows          int
	patches       []ScreenPatch
	scale         f64
	inline_width  f64
	pan_width     f64
	cursor        ScreenCursor
	cursor_color  string
	left          f64
	top           f64
	scrolling     bool
	scroll_top    f64
	scroll_height f64
}

@[noinit]
pub struct TerminalDisplay {
	state &ScreenBuffer
}

struct ScreenBuffer {
	stream string
mut:
	stopped       bool
	sequence      i64
	theme_version i64
	time          i64
	deadline      i64
	retained      int
	width         f64
	height        f64
	drawn         []PaintedRow
}

fn (d TerminalDisplay) stop() {
	mut s := d.state
	s.stopped = true
	s.drawn = []PaintedRow{}
	s.retained = 0
	s.deadline = 0
}

// Bind one presentation target per feed. The tag is public and carries no authority.
pub fn (d TerminalDisplay) stream() string {
	return d.state.stream
}

pub fn (d TerminalDisplay) live() bool {
	return !d.state.stopped
}

// A changed selection renews the hold. Copy, typing, scrolling or an
// ended selection can release it immediately. The owner calls ready
// before consuming a frame from the emulator, which retains dirty rows.
pub fn (d TerminalDisplay) selection(now i64, selecting bool) ! {
	mut s := d.state
	until := contracts.display_deadline(!s.stopped, s.time, now, selecting)
	if until < 0 { return error(store_refused) }
	s.time = now
	s.deadline = until
}

pub fn (d TerminalDisplay) ready(now i64) !bool {
	mut s := d.state
	result := contracts.display_ready(!s.stopped, s.time, now, s.deadline)
	if result < 0 { return error(store_refused) }
	s.time = now
	return result == 1
}

fn (f ScreenFrame) bounds() !ScreenPaint {
	grid := screen_grid(f.box)!
	if f.cols !in 1 .. 1001 || f.rows !in 1 .. 1001 || f.changed.len > f.rows
		|| (f.full && f.changed.len != f.rows) {
		return error(store_refused)
	}
	c := f.cursor
	if c.visible && (c.x < 0 || c.x >= f.cols || c.y < 0 || c.y >= f.rows
		|| c.color < -1 || c.color > 0xffffff || c.style !in ['bar', 'block', 'underline', 'hollow']) {
		return error(store_refused)
	}
	b := f.scroll
	if b.total < 0 || b.total > 9007199254740991 || b.offset < 0 || b.length < 0
		|| b.offset > b.total || b.length > b.total - b.offset {
		return error(store_refused)
	}
	w, h := f.box.cell_width * f.cols, f.box.cell_height * f.rows
	scale := if f.box.pan {
		1.0
	} else {
		math.min(1.0, math.min(f.box.width / w, f.box.height / h))
	}
	back := b.length > 0 && b.offset + b.length < b.total
	return ScreenPaint{
		sequence:      f.sequence
		grid:          grid
		rows:          f.rows
		scale:         scale
		inline_width:  if scale < 1 { w } else { 0 }
		cursor:        if c.visible { c } else { ScreenCursor{} }
		cursor_color:  if c.visible { display_color(c.color) } else { '' }
		left:          if c.visible { c.x * f.box.cell_width * scale } else { 0 }
		top:           if c.visible { c.y * f.box.cell_height * scale } else { 0 }
		scrolling:     back
		scroll_top:    if back { f64(b.offset) / f64(b.total) * h * scale } else { 0 }
		scroll_height: if back {
			math.max(0.04, f64(b.length) / f64(b.total)) * h * scale
		} else {
			0
		}
	}
}

// A deferred frame has not been consumed. The caller can retry that
// frame or submit a newer full snapshot. Validate the entire delta
// before committing any row, including a wrap-marker-only change.
pub fn (d TerminalDisplay) draw(f ScreenFrame, now i64) !ScreenPaint {
	mut s := d.state
	if !contracts.display_accept(!s.stopped, s.sequence, f.sequence, f.full) {
		return error(store_refused)
	}
	state := contracts.display_ready(!s.stopped, s.time, now, s.deadline)
	if state < 0 { return error(store_refused) }
	if state == 0 {
		s.time = now
		return ScreenPaint{ sequence: s.sequence, stream: s.stream, base: s.sequence, deferred: true }
	}
	result := f.bounds()!
	mut cache := []PaintedRow{len: f.rows}
	mut retained := s.retained
	for i, row in s.drawn {
		if i < f.rows {
			cache[i] = if row.width != f.box.cell_width {
				PaintedRow{ ...row, present: false }
			} else {
				row
			}
		} else {
			retained -= row.bytes
		}
	}
	mut previous := -1
	mut sizes := []int{cap: f.changed.len}
	for row in f.changed {
		if row.y <= previous || row.y >= f.rows { return error(store_refused) }
		previous = row.y
		retained -= cache[row.y].bytes
		sizes << row.validate(f.cols)!
	}
	mut patches := []ScreenPatch{cap: f.changed.len}
	mut emitted := 0
	for i, r in f.changed {
		retained = contracts.display_budget(retained, 0, sizes[i])
		if retained < 0 { return error(store_refused) }
		old := cache[r.y]
		change := contracts.display_row(old.present, old.width == f.box.cell_width, old.cells == r.cells,
			old.wrapped == r.wrapped)
		if change == 0 { continue }
		if change == 1 {
			cache[r.y] = PaintedRow{ ...old, wrapped: r.wrapped }
			patches << ScreenPatch{ y: r.y, wrapped: r.wrapped }
			continue
		}
		fresh, spans := r.paint(f.box.cell_width, sizes[i])
		for span in spans {
			mut cost := 32 + span.text.len
			for property, value in span.styles { cost += property.len + value.len + 6 }
			emitted = contracts.display_budget(emitted, 0, cost)
			if emitted < 0 { return error(store_refused) }
		}
		cache[r.y] = fresh
		patches << ScreenPatch{r.y, r.wrapped, true, spans}
	}
	s.drawn = cache
	s.width = f.box.cell_width * result.scale
	s.height = f.box.cell_height * result.scale
	s.retained = retained
	base := s.sequence
	s.sequence = f.sequence
	s.time = now
	return ScreenPaint{ ...result, patches: patches, base: base, stream: s.stream, cell_width: f.box.cell_width, cell_height: f.box.cell_height }
}

// Pass coordinates relative to the visible rows, after applying pan.
pub fn (d TerminalDisplay) text_at(x f64, y f64) bool {
	s := d.state
	if s.stopped || s.width <= 0 || s.height <= 0 || !(x >= 0 && y >= 0 && x < s.width * 1000 && y < s.height * s.drawn.len) {
		return false
	}
	i := int(y / s.height)
	if i >= s.drawn.len { return false }
	col := int(x / s.width)
	return col < s.drawn[i].hits.len && s.drawn[i].hits[col]
}

// The host checks that both endpoints are inside these rows and maps
// DOM offsets to UTF-16 units within each visible row. Reject an endpoint
// inside a surrogate pair. A negative end means the end of this row.
fn display_slice(text string, start int, end int) !string {
	if start == 0 && end < 0 { return text }
	mut unit := 0
	mut left := -1
	mut right := -1
	parts := text.runes()
	for i, r in parts {
		if unit == start { left = i }
		if unit == end { right = i }
		unit += if r > 65535 { 2 } else { 1 }
	}
	if unit == start { left = parts.len }
	if unit == end || end < 0 { right = parts.len }
	if left < 0 || right < left { return error(store_refused) }
	return parts[left..right].string()
}

pub fn (d TerminalDisplay) copy_text(first int, start int, last int, end int) !string {
	s := d.state
	if s.stopped || first < 0 || start < 0 || last < first || last >= s.drawn.len || end < -1 {
		return error(store_refused)
	}
	mut out := strings.new_builder(128)
	for i in first .. last + 1 {
		row := s.drawn[i]
		part := display_slice(row.text, if i == first { start } else { 0 }, if i == last {
			end
		} else {
			-1
		})!
		step := contracts.display_join(row.wrapped, i == last)
		if step == 1 {
			out.write_string(part)
		} else {
			mut chars := part.runes()
			for chars.len > 0 && text_space(chars.last()) { chars.delete_last() }
			out.write_string(chars.string())
			if step == 2 { out.write_u8(10) }
		}
	}
	return out.str()
}
