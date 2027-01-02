module roomboard

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model { field, str_field }
import json2
import math
import rand

struct Sample {
	x f64
	y f64
}

fn screen_samples(value json2.Any) ![]Sample {
	if value !is []json2.Any { return error(invalid) }
	if value.len == 0 || value.len > 32768 || value.len % 2 != 0 {
		return error(invalid)
	}
	mut out := []Sample{cap: value.len / 2}
	for i := 0; i < value.len; i += 2 {
		out << Sample{number(value[i], -1e6, 1e6)!, number(value[i + 1], -1e6, 1e6)!}
	}
	return out
}

fn (p &ViewState) strokes(points []Sample) ![]json2.Any {
	mut items := []json2.Any{}
	mut at := 0
	for at < points.len {
		count := contracts.board_page_segment(points.len - at)
		if count == 0 { return error(invalid) }
		mut values := []json2.Any{cap: 2 * count}
		for point in points[at..at + count] {
			values << board_numeric(point.x)
			values << board_numeric(point.y)
		}
		if count == 1 { values << values.clone() }
		items << draw({
			'kind':   json2.Any('pencil')
			'color':  p.color
			'stroke': p.stroke
			'points': values
		})!
		if at + count == points.len { break }
		at += count - 1
	}
	return items
}

fn screen_shape(m map[string]json2.Any) !dashboard.BoardShape {
	body := field(m, 'body').as_map()
	kind := str_field(body, 'kind')
	mut path := []f64{}
	if kind == 'line' {
		for k in ['x1', 'y1', 'x2', 'y2'] { path << field(body, k).f64() }
	} else if kind == 'pencil' {
		for point in field(body, 'points').as_array() { path << point.f64() }
	}
	return dashboard.BoardShape{box(m)!, kind, str_field(field(m, 'style').as_map(), 'fill') != 'none', path}
}

fn (s Screen) gesture(mode int, d map[string]json2.Any, rows Page) ! {
	mut p := s.state
	raw := screen_samples(field(d, 'points'))!
	start := raw[0]
	last := raw.last()
	if mode == 1 {
		p.camera = p.camera.pan(last.x - start.x, last.y - start.y)!
		return
	}
	if mode == 5 {
		other := screen_samples(field(d, 'second'))!
		a, b := other[0], other.last()
		before := math.hypot(start.x - a.x, start.y - a.y)
		after := math.hypot(last.x - b.x, last.y - b.y)
		if before < 0.001 || after < 0.001 { return error(invalid) }
		x, y := (start.x + a.x) / 2, (start.y + a.y) / 2
		p.camera = p.camera.zoom_at(after / before, x, y)!.pan((last.x + b.x) / 2 - x, (last.y + b.y) / 2 - y)!
		return
	}
	if p.editor != none {
		s.write_label('finish', map[string]json2.Any{}, rows.revision)!
		return
	}
	mut points := []Sample{cap: raw.len}
	for point in raw {
		x, y := p.camera.point(point.x, point.y)!
		if math.abs(x) > 1e6 || math.abs(y) > 1e6 { return error(invalid) }
		if mode == 2 && points.len > 0 && math.hypot(x - points.last().x, y - points.last().y) * p.camera.zoom < 2 {
			continue
		}
		points << Sample{x, y}
	}
	if mode == 2 {
		items := p.strokes(points)!
		for item in items { s.hold.motion(agent_sketch(item)) or { continue } }
		mut committed := false
		defer {
			for item in items {
				s.hold.motion({
					'kind': json2.Any(if committed { 'end' } else { 'cancel' })
					'item': field(item.as_map(), 'id')
				}) or { continue }
			}
		}
		s.hold.b.edit_at('add', items, rows.revision, s.epoch)!
		committed = true
		return
	}
	tolerance := 6.0 / p.camera.zoom
	if mode == 3 {
		at := points[0]
		mut hit := map[string]json2.Any{}
		for i := rows.items.len - 1; i >= 0; i-- {
			m := rows.items[i].as_map()
			if screen_shape(m)!.touches(at.x, at.y, tolerance)! {
				hit = m.clone()
				break
			}
		}
		body := field(hit, 'body').as_map()
		opening := contracts.board_page_text(s.grant(4)!.draw, str_field(body, 'kind') == 'text', s.hold.live())
		if opening == 0 { return error(unavailable) }
		if opening == 2 {
			id := str_field(hit, 'id')
			v := s.hold.text_open(id)!
			row := v.snapshot()!
			p.editor = Writing{ id: id, x: field(hit, 'x').f64(), y: field(hit, 'y').f64(), size: field(body, 'size').f64(), color: str_field(field(hit, 'style').as_map(), 'color'), text: row.text, shared: v }
		} else {
			p.editor = Writing{ id: rand.uuid_v7(), x: at.x, y: at.y, color: p.color }
		}
		return
	}
	// Bound worst-case work even on a fully populated board. Refuse the
	// entire erase rather than committing a truncated gesture.
	mut hits := []json2.Any{}
	mut budget := i64(16000000)
	for item in rows.items {
		m := item.as_map()
		shape := screen_shape(m)!
		for point in points {
			budget -= 1 + shape.path.len / 2
			if budget < 0 { return error(invalid) }
			if shape.touches(point.x, point.y, tolerance)! {
				hits << field(m, 'id')
				break
			}
		}
	}
	if hits.len > 0 { s.hold.b.edit_at('erase', hits, rows.revision, s.epoch)! }
}

fn (label Writing) draft() !json2.Any {
	return new_item({
		'kind':  json2.Any('text')
		'text':  label.text
		'x':     label.x
		'y':     label.y
		'size':  label.size
		'color': label.color
	}, label.id)!
}

fn (s Screen) write_label(action string, d map[string]json2.Any, revision i64) ! {
	mut p := s.state
	mut label := p.editor or { return error(invalid) }
	if action == 'type' || 'text' in d {
		value := field(d, 'text')
		if value !is string { return error(invalid) }
		if value.len > 8000 || value.contains('\x00') || !utf8.validate_str(value) || value.runes().len > 2000 {
			return error(invalid)
		}
		label.text = value
		p.editor = label
		if action == 'type' {
			if label.text != '' { s.hold.motion(agent_sketch(label.draft()!)) or {} }
			return
		}
	}
	if view := label.shared {
		if label.text != view.state.base {
			if label.text == '' {
				head := view.head(view.state.next)!
				if head.word != view.state.base { return error(conflict) }
				s.hold.b.edit_at('erase', [json2.Any(label.id)], head.revision, s.epoch)!
			} else {
				before, after := view.state.base.runes(), label.text.runes()
				mut first, mut last := 0, 0
				for first < before.len && first < after.len && before[first] == after[first] {
					first++
				}
				for last < before.len - first && last < after.len - first && before[before.len - 1 - last] == after[after.len - 1 - last] {
					last++
				}
				view.splice(view.state.next, first, before.len - first - last, after[first..after.len - last].string())!
			}
		}
	} else if label.text != '' {
		s.hold.b.edit_at('add', [label.draft()!], revision, s.epoch)!
	}
	s.hold.motion({
		'kind': json2.Any('end')
		'item': label.id
	}) or {}
	p.dismiss()
}
