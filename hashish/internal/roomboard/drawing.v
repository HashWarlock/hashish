module roomboard

// Board coordinates in, normalized geometry out. See Pi canvas/drawn.ts,
// raster.ts and tool-calls.ts, and docs/vroom/PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model { field, parse_json, str_field }
import json2
import math
import rand

fn rounded(x f64, factor f64) f64 {
	v := math.floor(x * factor + 0.5) / factor
	return if v == 0 { 0.0 } else { v }
}

fn normalize(values []json2.Any) !(dashboard.BoardRect, []json2.Any) {
	if contracts.board_stroke(values.len) < 0 { return error(invalid) }
	mut right, mut bottom := -1e6, -1e6
	mut left, mut top := 1e6, 1e6
	mut points := []f64{cap: values.len}
	for i := 0; i < values.len; i += 2 {
		x := number(values[i], -1e6, 1e6)!
		y := number(values[i + 1], -1e6, 1e6)!
		left = math.min(left, x)
		right = math.max(right, x)
		top = math.min(top, y)
		bottom = math.max(bottom, y)
		points << x
		points << y
	}
	w, h := right - left, bottom - top
	mut result := []json2.Any{cap: values.len}
	for i, v in points {
		length := if i % 2 == 0 { w } else { h }
		start := if i % 2 == 0 { left } else { top }
		result << json2.Any(if length == 0 { 0.0 } else { rounded((v - start) / length, 10000) })
	}
	return dashboard.BoardRect{left, top, w, h, 0}, result
}

fn new_item(input json2.Any, id string) !json2.Any {
	if input !is map[string]json2.Any { return error(invalid) }
	d := input.as_map()
	kind := str_field(d, 'kind')
	keys := match kind {
		'rect', 'ellipse' { placement_keys }
		'line' { ['x1', 'y1', 'x2', 'y2', 'arrow'] }
		'pencil' { ['points'] }
		'text' { ['x', 'y', 'rotation', 'size', 'width', 'text'] }
		else { return error(invalid) }
	}
	for key, _ in d {
		if key != 'kind' && key !in keys && key !in style_keys { return error(invalid) }
	}
	mut style := {
		'color':  json2.Any('ink')
		'stroke': 'medium'
		'fill':   'none'
	}
	for key in style_keys {
		if key in d { style[key] = field(d, key) }
	}
	mut r := dashboard.BoardRect{}
	mut body := {
		'kind': json2.Any(kind)
	}
	if kind in ['pencil', 'line'] {
		mut values := []json2.Any{}
		if kind == 'pencil' {
			raw := field(d, 'points')
			if raw !is []json2.Any { return error(invalid) }
			values = raw.as_array()
		} else {
			for key in ['x1', 'y1', 'x2', 'y2'] { values << field(d, key) }
		}
		frame, points := normalize(values)!
		r = frame
		if kind == 'line' {
			for i, key in ['x1', 'y1', 'x2', 'y2'] { body[key] = points[i] }
			body['arrow'] = d['arrow'] or { json2.Any('none') }
		} else {
			body['points'] = points
		}
	} else {
		x := box_value('x', field(d, 'x'))!
		y := box_value('y', field(d, 'y'))!
		angle := box_value('rotation', d['rotation'] or { json2.Any(0) })!
		if kind == 'text' {
			value := field(d, 'text')
			words(value)!
			size := number(d['size'] or { json2.Any(24) }, 4, 400)!
			mut width := ?f64(none)
			if 'width' in d { width = box_value('width', field(d, 'width'))! }
			w, h := measure(value.str(), size, width)
			r = dashboard.BoardRect{x, y, w, h, angle}
			body['text'] = value
			body['size'] = size
		} else {
			r = dashboard.BoardRect{x, y, box_value('w', field(d, 'w'))!, box_value('h', field(d, 'h'))!, angle}
		}
	}
	item := {
		'id':       json2.Any(id)
		'x':        r.x
		'y':        r.y
		'w':        r.w
		'h':        r.h
		'rotation': r.rotation
		'style':    style
		'body':     body
	}
	validate_item(item)!
	return item
}

// Keep the returned ID when retrying a write.
pub fn draw(input json2.Any) !json2.Any {
	return new_item(input, rand.uuid_v7())!
}

// Produce the compact item view supplied to an authorized reader.
pub fn shown(item json2.Any) !json2.Any {
	if item !is map[string]json2.Any { return error(invalid) }
	mut data := item.as_map().clone()
	author := field(data, 'author')
	if author !is map[string]json2.Any { return error(invalid) }
	if !valid_author(author) { return error(invalid) }
	number(field(data, 'z'), 0, 9007199254740991)!
	data.delete('z')
	data.delete('author')
	points, _ := validate_item(data)!
	body := field(data, 'body').as_map()
	kind := str_field(body, 'kind')
	mut result := field(data, 'style').as_map().clone()
	result['id'] = field(data, 'id')
	result['by'] = author
	result['kind'] = kind
	for key in placement_keys {
		result[key] = rounded(field(data, key).f64(), if key == 'rotation' { 1000.0 } else { 10.0 })
	}
	match kind {
		'pencil' { result['points'] = points }
		'line' { result['arrow'] = field(body, 'arrow') }
		'text' {
			result['text'] = field(body, 'text')
			result['size'] = field(body, 'size')
		}
		else {}
	}
	return result
}

pub fn region(items []json2.Any) !dashboard.BoardRect {
	if items.len == 0 { return dashboard.BoardRect{0, 0, 800, 600, 0} }
	if items.len > 5000 { return error(invalid) }
	mut frames := []dashboard.BoardRect{}
	for item in items { frames << box(item.as_map())! }
	b := dashboard.board_bounds(frames)!
	margin := math.max(40.0, 0.05 * math.max(b.w, b.h))
	x := math.clamp(b.x - margin, -1e6, 1e6)
	y := math.clamp(b.y - margin, -1e6, 1e6)
	return dashboard.BoardRect{x, y, math.max(0.0, math.clamp(b.x + b.w + margin, -1e6, 1e6) - x), math.max(0.0, math.clamp(b.y + b.h + margin, -1e6, 1e6) - y), 0}
}

// Display hints for transcripts. They never confer access.
pub fn card_count(args json2.Any) ?int {
	d := args.as_map()
	if str_field(d, 'kind') != 'object' { return none }
	val := field(d, 'value').as_map()
	items := field(val, 'items')
	a := if items is json2.Null { field(val, 'changes') } else { items }
	if a !is []json2.Any { return none }
	return a.as_array().len
}

pub fn card_board(call json2.Any) ?string {
	d := call.as_map()
	kept := field(field(d, 'subject').as_map(), 'board')
	if kept is string { return kept }
	answer := str_field(d, 'output')
	if answer.len == 0 || answer.len > 65536 { return none }
	parsed := parse_json(answer) or { return none }
	made := field(parsed.as_map(), 'board')
	if made is string { return made }
	return none
}
