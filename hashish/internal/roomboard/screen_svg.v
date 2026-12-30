module roomboard

// Render validated items in paint order (Pi canvas/items-svg.tsx).
// Only validated palette keys and numbers enter the drawing attributes.
// User-controlled words and item IDs are escaped at the HTML boundary.
import encoding.html
import hashish.internal.dashboard
import hashish.internal.model { field, str_field }
import json2
import math
import strings

fn svg_number(n f64) string {
	if n == 0 { return '0' }
	if f64(i64(n)) == n { return i64(n).str() }
	return n.str()
}

fn line_wings(x f64, y f64, ex f64, ey f64, size f64) string {
	a := math.atan2(ey - y, ex - x) + math.pi
	left, right := a + math.pi / 7, a - math.pi / 7
	return 'M${svg_number(ex + size * math.cos(left))} ${svg_number(ey + size * math.sin(left))} L${svg_number(ex)} ${svg_number(ey)} L${svg_number(ex + size * math.cos(right))} ${svg_number(ey + size * math.sin(right))}'
}

fn path_at(r dashboard.BoardRect, path []f64, i int) (f64, f64) {
	return r.x + path[i] * r.w, r.y + path[i + 1] * r.h
}

fn smooth_line(r dashboard.BoardRect, path []f64) string {
	x, y := path_at(r, path, 0)
	mut out := strings.new_builder(path.len * 10)
	out.write_string('M${svg_number(x)} ${svg_number(y)}')
	for i := 2; i < path.len - 2; i += 2 {
		cx, cy := path_at(r, path, i)
		nx, ny := path_at(r, path, i + 2)
		out.write_string(' Q${svg_number(cx)} ${svg_number(cy)} ${svg_number((cx + nx) / 2)} ${svg_number((cy + ny) / 2)}')
	}
	ex, ey := path_at(r, path, path.len - 2)
	out.write_string(' L${svg_number(ex)} ${svg_number(ey)}')
	return out.str()
}

fn item_svg(m map[string]json2.Any) !string {
	shape := screen_shape(m)!
	r := shape.box
	id := html.escape(str_field(m, 'id'))
	style := field(m, 'style').as_map()
	body := field(m, 'body').as_map()
	color := str_field(style, 'color')
	width := match str_field(style, 'stroke') {
		'thin' { 2 }
		'thick' { 8 }
		else { 4 }
	}
	cx, cy := svg_number(r.x + r.w / 2), svg_number(r.y + r.h / 2)
	w, h := svg_number(r.w), svg_number(r.h)
	x, y := svg_number(r.x), svg_number(r.y)
	turn := if r.rotation == 0 {
		''
	} else {
		' transform="rotate(${svg_number(r.rotation * 180 / math.pi)} ${cx} ${cy})"'
	}
	common := 'data-item="${id}" class="vb-${color}"${turn}'
	paint := 'stroke="currentColor" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round"'
	fill := match str_field(style, 'fill') {
		'tint' { 'fill="currentColor" fill-opacity=".18"' }
		'solid' { 'fill="currentColor"' }
		else { 'fill="none"' }
	}
	match shape.kind {
		'text' {
			size := field(body, 'size').f64()
			text := html.escape(str_field(body, 'text'))
			return '<foreignObject ${common} x="${x}" y="${y}" width="${svg_number(math.max(r.w, 1.0) * 1.3 + size)}" height="${svg_number(math.max(r.h, 1.4 * size))}" overflow="visible"><div class="vb-words" style="font-size:${svg_number(size)}px">${text}</div></foreignObject>'
		}
		'rect' {
			return '<rect ${common} ${paint} ${fill} x="${x}" y="${y}" width="${w}" height="${h}"/>'
		}
		'ellipse' {
			return '<ellipse ${common} ${paint} ${fill} cx="${cx}" cy="${cy}" rx="${svg_number(r.w / 2)}" ry="${svg_number(r.h / 2)}"/>'
		}
		'pencil' {
			return '<path ${common} ${paint} fill="none" d="${smooth_line(r, shape.path)}"/>'
		}
		'line' {
			x1, y1 := path_at(r, shape.path, 0)
			x2, y2 := path_at(r, shape.path, 2)
			length := math.max(10.0, f64(width * 4))
			arrow := str_field(body, 'arrow')
			mut d := 'M${svg_number(x1)} ${svg_number(y1)} L${svg_number(x2)} ${svg_number(y2)}'
			if arrow != 'none' { d += ' ' + line_wings(x1, y1, x2, y2, length) }
			if arrow == 'both' { d += ' ' + line_wings(x2, y2, x1, y1, length) }
			return '<path ${common} ${paint} fill="none" d="${d}"/>'
		}
		else { return error(invalid) }
	}
}

fn (s Screen) people(views []json2.Any) string {
	mut out := strings.new_builder(128)
	mut seen := map[string]bool{}
	mut first := ''
	for value in views {
		view := value.as_map()
		key, own := s.peer(view)
		if key in seen { continue }
		seen[key] = true
		raw := str_field(view, 'name')
		name := if raw == '' { 'Agent' } else { html.escape(raw) }
		if own {
			first = '<li><span>${name} (you)</span></li>'
		} else {
			out.write_string('<li><button type="button" data-canvas-present="${key}" aria-label="Follow ${name}" aria-pressed="${key == s.state.follow}">${name}</button></li>')
		}
	}
	return first + out.str()
}

fn (s Screen) project() !json2.Any {
	g := s.grant(1)!
	p := s.state
	rows := s.hold.items()!
	views := s.present(rows, g.draw)!
	mut editor := json2.Any(json2.null)
	mut hidden := ''
	c := p.camera
	if text := p.editor {
		if text.shared != none { hidden = text.id }
		editor = json2.Any({
			'id':     json2.Any(text.id)
			'shared': text.shared != none
			'text':   text.text
			'x':      (text.x - c.x) * c.zoom
			'y':      (text.y - c.y) * c.zoom
			'size':   text.size * c.zoom
			'color':  text.color
		})
	}
	mut svg := strings.new_builder(512)
	for item in rows.items {
		m := item.as_map()
		if str_field(m, 'id') == hidden { continue }
		svg.write_string(item_svg(m)!)
	}
	history := s.hold.b.state.history
	allow_undo := g.draw && history.done.len > 0
	allow_redo := g.draw && history.undone.len > 0
	view := json2.Any({
		'tab':          json2.Any(s.tab)
		'serial':       p.serial
		'revision':     rows.revision
		'items':        svg.str()
		'count':        rows.items.len
		'people':       s.people(views)
		'camera':       {
			'x':    board_numeric(c.x)
			'y':    board_numeric(c.y)
			'zoom': board_numeric(c.zoom)
		}
		'editor':       editor
		'tool':         if g.draw { screen_tools[p.tool - 1] } else { 'hand' }
		'color':        p.color
		'stroke':       p.stroke
		'draw':         g.draw
		'wipe':         g.wipe
		'undo':         allow_undo
		'redo':         allow_redo
		'confirmation': if g.wipe { p.confirm } else { '' }
	})
	now := s.grant(1)!
	if now != g { return error(unavailable) }
	return view
}
