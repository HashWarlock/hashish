module roomboard

// Pi canvas/contract.ts and store.ts. See docs/vroom/PI-LICENSE.
// Validate every submitted object, including IDs the store already knows.
// Callers cannot supply an author, a stacking position or a board address.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import math

const invalid = 'Invalid board request'
const unavailable = 'Board unavailable'
const conflict = 'Board revision changed'
const placement_keys = ['x', 'y', 'w', 'h', 'rotation']
const style_keys = ['color', 'stroke', 'fill']

fn item_id(value json2.Any) !string {
	if value !is string { return error(invalid) }
	if value.len == 0 || value.len > 256 || !utf8.validate_str(value)
		|| value.str().contains('\x00') || value.str().runes().len > 64 {
		return error(invalid)
	}
	return value
}

fn words(value json2.Any) !int {
	if value !is string { return error(invalid) }
	if value.len == 0 || value.len > 8000 || !utf8.validate_str(value) {
		return error(invalid)
	}
	n := value.str().runes().len
	if n > 2000 { return error(invalid) }
	return n
}

fn number(value json2.Any, lo f64, hi f64) !f64 {
	match value {
		i8, i16, i32, int, i64, u8, u16, u32, u64, f32, f64 {
			n := value.f64()
			if !math.is_finite(n) || n < lo || n > hi { return error(invalid) }
			return n
		}
		else { return error(invalid) }
	}
}

fn box_value(key string, value json2.Any) !f64 {
	return match key {
		'x', 'y', 'x1', 'y1', 'x2', 'y2' { number(value, -1000000, 1000000)! }
		'w', 'h', 'width' { number(value, 0, 2000000)! }
		'rotation' { number(value, -2 * math.pi, 2 * math.pi)! }
		else { return error(invalid) }
	}
}

fn box(data map[string]json2.Any) !dashboard.BoardRect {
	return dashboard.BoardRect{
		x:        box_value('x', field(data, 'x'))!
		y:        box_value('y', field(data, 'y'))!
		w:        box_value('w', field(data, 'w'))!
		h:        box_value('h', field(data, 'h'))!
		rotation: box_value('rotation', field(data, 'rotation'))!
	}
}

fn look(key string, value json2.Any) ! {
	if value !is string { return error(invalid) }
	ok := match key {
		'color' { value in ['ink', 'gray', 'red', 'orange', 'yellow', 'green', 'blue', 'violet'] }
		'stroke' { value in ['thin', 'medium', 'thick'] }
		'fill' { value in ['none', 'tint', 'solid'] }
		else { false }
	}
	if !ok { return error(invalid) }
}

fn body_cost(raw json2.Any) !(int, int) {
	if raw !is map[string]json2.Any { return error(invalid) }
	value := raw.as_map()
	match str_field(value, 'kind') {
		'rect', 'ellipse' {
			if value.len != 1 { return error(invalid) }
		}
		'pencil' {
			coords := field(value, 'points')
			if value.len != 2 { return error(invalid) }
			if coords !is []json2.Any { return error(invalid) }
			n := contracts.board_stroke(coords.as_array().len)
			if n < 0 { return error(invalid) }
			for v in coords { number(v, 0, 1)! }
			return n, 0
		}
		'line' {
			if value.len != 6 || str_field(value, 'arrow') !in ['none', 'end', 'both'] {
				return error(invalid)
			}
			for key in ['x1', 'y1', 'x2', 'y2'] { number(field(value, key), 0, 1)! }
		}
		'text' {
			if value.len != 3 { return error(invalid) }
			number(field(value, 'size'), 4, 400)!
			return 0, words(field(value, 'text'))!
		}
		else { return error(invalid) }
	}
	return 0, 0
}

fn validate_item(data map[string]json2.Any) !(int, int) {
	if data.len != 8 { return error(invalid) }
	item_id(field(data, 'id'))!
	box(data)!
	style := field(data, 'style')
	if style !is map[string]json2.Any { return error(invalid) }
	if style.as_map().len != 3 { return error(invalid) }
	for key in style_keys { look(key, field(style, key))! }
	return body_cost(field(data, 'body'))!
}

fn validate_patch(data map[string]json2.Any) ! {
	item_id(field(data, 'item'))!
	for key, value in data {
		if key == 'item' { continue }
		if key in placement_keys {
			box_value(key, value)!
		} else if key in style_keys {
			look(key, value)!
		} else if key == 'text' {
			words(value)!
		} else {
			return error(invalid)
		}
	}
}

struct Request {
	id   string
	data map[string]json2.Any
}

fn request(op int, value json2.Any) !Request {
	if op == 3 || op == 4 { return Request{ id: item_id(value)! } }
	if value !is map[string]json2.Any { return error(invalid) }
	if op == 1 {
		validate_item(value)!
		return Request{str_field(value, 'id'), value}
	}
	if op != 2 { return error(invalid) }
	validate_patch(value)!
	return Request{str_field(value, 'item'), value}
}

fn patched(original map[string]json2.Any, patch map[string]json2.Any) !(map[string]json2.Any, map[string]json2.Any) {
	mut next := original.clone()
	mut previous := {
		'item': field(patch, 'item')
	}
	mut style := field(original, 'style').as_map().clone()
	mut body := field(original, 'body').as_map().clone()
	for key, value in patch {
		if key in placement_keys {
			previous[key] = field(original, key)
			next[key] = value
		} else if key in style_keys {
			previous[key] = field(style, key)
			style[key] = value
		} else if key == 'text' {
			if str_field(body, 'kind') != 'text' { return error('notText') }
			previous[key] = field(body, key)
			body[key] = value
		}
	}
	next['style'] = style
	next['body'] = body
	return next, previous
}

struct Row {
	id     string
	z      i64
	author string
	data   string
	points int
	chars  int
}

fn (row Row) content() !map[string]json2.Any {
	raw := parse_json(row.data)!
	if raw !is map[string]json2.Any { return error(unavailable) }
	points, chars := validate_item(raw)!
	if str_field(raw, 'id') != row.id || points != row.points || chars != row.chars {
		return error(unavailable)
	}
	return raw
}

fn (row Row) expose() !json2.Any {
	mut data := row.content()!
	data['z'] = row.z
	author := parse_json(row.author)!
	if author !is map[string]json2.Any || !valid_author(author) { return error(unavailable) }
	data['author'] = author
	return data
}

fn make_row(id string, z i64, author string, data map[string]json2.Any) !Row {
	points, chars := validate_item(data)!
	return Row{id, z, author, encode(data), points, chars}
}
