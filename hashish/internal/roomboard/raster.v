module roomboard

// Pi canvas/raster.ts, see docs/vroom/PI-LICENSE. Keep RGB generation in
// V and independent of a desktop toolkit, system font or network service.
import hashish.internal.dashboard
import hashish.internal.model { field, str_field }
import json2
import math

pub struct Picture {
pub:
	width  int
	height int
	pixels []u8
	left   int
}

struct Pt {
	x f64
	y f64
}

struct RGB {
	r int
	g int
	b int
}

struct Paint {
	w int
	h int
mut:
	bytes   []u8
	work    int
	visits  int
	stopped bool
}

const work_limit = 40000000

fn colour(name string) RGB {
	return match name {
		'gray' { RGB{110, 119, 129} }
		'red' { RGB{207, 34, 46} }
		'orange' { RGB{188, 76, 0} }
		'yellow' { RGB{191, 135, 0} }
		'green' { RGB{26, 127, 55} }
		'blue' { RGB{9, 105, 218} }
		'violet' { RGB{130, 80, 223} }
		else { RGB{31, 35, 40} }
	}
}

// Pi's JS renderer rounds each product to binary64 before adding it.
// A fused multiply-add can change an edge pixel by one. Keep the rounding
// points local to the rasterizer even on targets with hardware FMA.
@[inline]
fn blend_channel(background u8, ink int, alpha f64) u8 {
	volatile behind := background * (1 - alpha)
	volatile front := ink * alpha
	return u8(int(behind + front + 0.5))
}

// Coordinates have already passed the finite frame and item bounds.
// Scale the two components as Math.hypot does and round before adding 1.
@[inline]
fn pixel_distance(x f64, y f64) f64 {
	ax, ay := math.abs(x), math.abs(y)
	longest := math.max(ax, ay)
	if longest == 0 { return 0 }
	ratio := math.min(ax, ay) / longest
	volatile square := ratio * ratio
	return longest * math.sqrt(1 + square)
}

@[inline]
fn (mut c Paint) blend(x int, y int, tone RGB, a f64) {
	c.work++
	i := (y * c.w + x) * 3
	c.bytes[i] = blend_channel(c.bytes[i], tone.r, a)
	c.bytes[i + 1] = blend_channel(c.bytes[i + 1], tone.g, a)
	c.bytes[i + 2] = blend_channel(c.bytes[i + 2], tone.b, a)
}

// A single huge stroke can cross the per-item stop. Bound that overrun,
// including candidate pixels that have no coverage.
fn (mut c Paint) stop() bool {
	if c.work > 43000000 || c.visits > 180000000 { c.stopped = true }
	return c.stopped
}

fn (mut c Paint) segment(a Pt, b Pt, radius f64, tone RGB) {
	if c.stop() { return }
	reach := radius + 1
	top := int(math.max(0.0, math.floor(math.min(a.y, b.y) - reach)))
	bottom := int(math.min(f64(c.h - 1), math.ceil(math.max(a.y, b.y) + reach)))
	dx, dy := b.x - a.x, b.y - a.y
	length := dx * dx + dy * dy
	lo, hi := math.min(a.x, b.x) - reach, math.max(a.x, b.x) + reach
	slope := math.abs(dy) >= 1e-9
	half := if slope { reach * pixel_distance(dx, dy) / math.abs(dy) } else { 0.0 }
	for y := top; y <= bottom; y++ {
		py := y + 0.5 - a.y
		mut left, mut right := lo, hi
		if slope {
			mid := a.x + (py / dy) * dx
			left = math.max(lo, mid - half)
			right = math.min(hi, mid + half)
		}
		if left >= c.w || right < -1 { continue }
		start := int(math.max(0.0, math.floor(left)))
		end := int(math.min(f64(c.w - 1), math.ceil(right)))
		if end < start { continue }
		c.visits += end - start + 1
		if c.stop() { return }
		for x := start; x <= end; x++ {
			px := x + 0.5 - a.x
			t := if length == 0 { 0.0 } else { math.clamp((px * dx + py * dy) / length, 0.0, 1.0) }
			volatile projected_x := t * dx
			volatile projected_y := t * dy
			distance := pixel_distance(px - projected_x, py - projected_y)
			cover := math.min(1.0, radius + 0.5 - distance)
			if cover > 0 { c.blend(x, y, tone, cover) }
		}
	}
}

fn (mut c Paint) poly(points []Pt, radius f64, tone RGB) {
	if points.len == 1 { c.segment(points[0], points[0], radius, tone) }
	for i := 1; i < points.len; i++ {
		c.segment(points[i - 1], points[i], radius, tone)
		if c.stopped { return }
	}
}

fn (mut c Paint) fill(points []Pt, tone RGB, alpha f64) {
	mut top, mut bottom := c.h, -1
	for p in points {
		if p.y < top { top = int(math.floor(p.y)) }
		if p.y > bottom { bottom = int(math.ceil(p.y)) }
	}
	if top < 0 { top = 0 }
	if bottom >= c.h { bottom = c.h - 1 }
	mut crossings := []f64{cap: points.len}
	for y := top; y <= bottom; y++ {
		mid := y + 0.5
		crossings.clear()
		for i, a in points {
			b := points[(i + 1) % points.len]
			if (a.y <= mid) != (b.y <= mid) {
				crossings << a.x + (mid - a.y) / (b.y - a.y) * (b.x - a.x)
			}
		}
		crossings.sort()
		for i := 0; i + 1 < crossings.len; i += 2 {
			start := int(math.max(0.0, math.ceil(crossings[i] - 0.5)))
			end := int(math.min(f64(c.w - 1), math.floor(crossings[i + 1] - 0.5)))
			for x := start; x <= end; x++ { c.blend(x, y, tone, alpha) }
		}
	}
}

fn wrapped(text string, width f64) []string {
	space := advance(' ')
	mut lines := []string{}
	for paragraph in text.split('\n') {
		mut words_on_line := []string{}
		mut used := 0
		for word in paragraph.split(' ') {
			n := advance(word)
			if words_on_line.len > 0 && f64(used + space + n) / font_em > width {
				lines << words_on_line.join(' ')
				words_on_line.clear()
				used = 0
			}
			if words_on_line.len == 0 && word == '' { continue }
			if words_on_line.len > 0 { used += space }
			used += n
			words_on_line << word
		}
		lines << words_on_line.join(' ')
	}
	return lines
}

fn (mut c Paint) label(text string, origin Pt, size f64, angle f64, tone RGB, row int) {
	unit := size / font_em
	cs, sn := math.cos(angle), math.sin(angle)
	radius := math.max(0.5, size / 22)
	mut pen := 0
	for ch in text.runes() {
		g := glyph_for(ch)
		for stroke in g.strokes {
			mut points := []Pt{cap: stroke.len}
			for point in stroke {
				x := (pen + point[0]) * unit
				y := (row * font_line + point[1]) * unit
				points << Pt{origin.x + x * cs - y * sn, origin.y + x * sn + y * cs}
			}
			c.poly(points, radius, tone)
			if c.stopped { return }
		}
		pen += g.advance
	}
}

fn (mut c Paint) grid(r dashboard.BoardRect, scale f64) {
	grid_ink := RGB{234, 238, 242}
	label_ink := RGB{140, 149, 159}
	mut step := 500000
	for n in [10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000, 100000, 200000] {
		if n * scale >= 60 {
			step = n
			break
		}
	}
	for x := int(math.ceil(r.x / step)) * step; x <= r.x + r.w; x += step {
		px := (x - r.x) * scale
		c.segment(Pt{px, 0}, Pt{px, f64(c.h)}, 0.5, grid_ink)
		c.label(x.str(), Pt{px + 3, 2}, 11, 0, label_ink, 0)
	}
	for y := int(math.ceil(r.y / step)) * step; y <= r.y + r.h; y += step {
		py := (y - r.y) * scale
		c.segment(Pt{0, py}, Pt{f64(c.w), py}, 0.5, grid_ink)
		c.label(y.str(), Pt{3, py + 2}, 11, 0, label_ink, 0)
	}
}

struct Project {
	r     dashboard.BoardRect
	frame dashboard.BoardRect
	scale f64
	cx    f64
	cy    f64
	cs    f64
	sn    f64
}

fn (p Project) at(u f64, v f64) Pt {
	dx := p.r.x + u * p.r.w - p.cx
	dy := p.r.y + v * p.r.h - p.cy
	return Pt{(p.cx + dx * p.cs - dy * p.sn - p.frame.x) * p.scale, (p.cy + dx * p.sn + dy * p.cs - p.frame.y) * p.scale}
}

fn (mut c Paint) arrow(a Pt, b Pt, radius f64, tone RGB) {
	length := math.max(8.0, radius * 5)
	angle := math.atan2(b.y - a.y, b.x - a.x)
	for side in [-1, 1] {
		wing := angle + math.pi - side * (math.pi / 7)
		c.segment(b, Pt{b.x + length * math.cos(wing), b.y + length * math.sin(wing)}, radius, tone)
	}
}

fn (mut c Paint) item(d map[string]json2.Any, r dashboard.BoardRect, frame dashboard.BoardRect, scale f64) {
	style := field(d, 'style').as_map()
	body := field(d, 'body').as_map()
	kind := str_field(body, 'kind')
	tone := colour(str_field(style, 'color'))
	width := match str_field(style, 'stroke') {
		'thin' { 2 }
		'thick' { 8 }
		else { 4 }
	}
	radius := math.max(0.6, width * scale / 2)
	p := Project{r, frame, scale, r.x + r.w / 2, r.y + r.h / 2, math.cos(r.rotation), math.sin(r.rotation)}
	match kind {
		'pencil' {
			values := field(body, 'points').as_array()
			mut points := []Pt{cap: values.len / 2}
			for i := 0; i < values.len; i += 2 {
				points << p.at(values[i].f64(), values[i + 1].f64())
			}
			c.poly(points, radius, tone)
		}
		'rect', 'ellipse' {
			mut points := []Pt{cap: 65}
			if kind == 'rect' {
				points = [p.at(0, 0), p.at(1, 0), p.at(1, 1), p.at(0, 1)]
			} else {
				for i in 0 .. 64 {
					a := f64(i) / 64 * 2 * math.pi
					points << p.at(0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a))
				}
			}
			fill := str_field(style, 'fill')
			if fill != 'none' { c.fill(points, tone, if fill == 'tint' { 0.18 } else { 1.0 }) }
			first := points[0]
			points << first
			c.poly(points, radius, tone)
		}
		'line' {
			a := p.at(field(body, 'x1').f64(), field(body, 'y1').f64())
			b := p.at(field(body, 'x2').f64(), field(body, 'y2').f64())
			c.segment(a, b, radius, tone)
			ends := str_field(body, 'arrow')
			if ends != 'none' { c.arrow(a, b, radius, tone) }
			if ends == 'both' { c.arrow(b, a, radius, tone) }
		}
		'text' {
			size := field(body, 'size').f64()
			lines := wrapped(str_field(body, 'text'), if r.w > 0 { r.w / size } else { math.inf(1) })
			for i, line in lines { c.label(line, p.at(0, 0), size * scale, r.rotation, tone, i) }
		}
		else {}
	}
}

fn picture_scale(frame dashboard.BoardRect) !f64 {
	if frame.rotation != 0 || ![frame.x, frame.y, frame.w, frame.h].all(math.is_finite(it))
		|| math.abs(frame.x) > 1e6 || math.abs(frame.y) > 1e6 || frame.w < 0 || frame.h < 0 || frame.w > 2e6 || frame.h > 2e6 {
		return error(invalid)
	}
	return math.min(2.0, 1600.0 / math.max(1.0, math.max(frame.w, frame.h)))
}

// An explicit frame may use a smaller scale than the default fit.
pub fn render(items []json2.Any, frame dashboard.BoardRect, scale f64) !Picture {
	max_scale := picture_scale(frame)!
	if items.len > 5000 || !math.is_finite(scale) || scale <= 0 || scale > max_scale {
		return error(invalid)
	}
	w := int(math.max(1.0, math.floor(frame.w * scale + 0.5)))
	h := int(math.max(1.0, math.floor(frame.h * scale + 0.5)))
	mut c := Paint{ w: w, h: h, bytes: []u8{len: w * h * 3, init: 255} }
	c.grid(frame, scale)
	mut left := 0
	mut strokes, mut chars := 0, 0
	for i, row in items {
		if c.work > work_limit || c.stopped {
			left = items.len - i
			break
		}
		if row !is map[string]json2.Any { return error(invalid) }
		mut data := row.as_map().clone()
		data.delete('author')
		data.delete('z')
		n, m := validate_item(data)!
		strokes += n
		chars += m
		if strokes > 200000 || chars > 500000 { return error(invalid) }
		r := box(data)!
		if r.meets(frame)! { c.item(data, r, frame, scale) }
		if c.stopped {
			left = items.len - i
			break
		}
	}
	return Picture{w, h, c.bytes, left}
}

pub fn picture(items []json2.Any) !Picture {
	frame := region(items)!
	return render(items, frame, picture_scale(frame)!)!
}
