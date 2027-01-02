module roomterminal

// Pi terminals/row-drawing.ts and ghostty.ts (MIT, docs/vroom/PI-LICENSE).
// Only validated numbers and fixed labels contribute to styles. Terminal
// text is always a distinct text node. A wide glyph has a zero-width tail.
import encoding.utf8
import hashish.internal.contracts
import strings

pub struct ScreenCell {
pub:
	text  string
	width int = 1
	fg    int = -1
	bg    int = -1
	flags int
}

pub struct ScreenRow {
pub:
	y       int
	cells   []ScreenCell
	wrapped bool
}

struct CellLook {
	fg     string
	bg     string
	styles int
}

struct PaintedRow {
	present bool
	width   f64
	cells   []ScreenCell
	text    string
	hits    []bool
	bytes   int
	wrapped bool
}

// Rectangles within U+2580..U+259F, in eighths of one cell.
// Four digits per rectangle give its left, top, right and bottom.
const block_rects = [
	'0084',
	'0788',
	'0688',
	'0588',
	'0488',
	'0388',
	'0288',
	'0188',
	'0088',
	'0078',
	'0068',
	'0058',
	'0048',
	'0038',
	'0028',
	'0018',
	'4088',
	'',
	'',
	'',
	'0081',
	'7088',
	'0448',
	'4488',
	'0044',
	'00484488',
	'00444488',
	'00840448',
	'00844488',
	'4084',
	'40840448',
	'40880448',
]

fn display_color(value int) string {
	if value < 0 { return '' }
	return '#${value:06x}'
}

fn (c ScreenCell) look() CellLook {
	fg, bg := display_color(c.fg), display_color(c.bg)
	flags := c.flags & 287
	if c.flags & 32 == 0 { return CellLook{fg, bg, flags} }
	return CellLook{if bg == '' { 'var(--term-bg)' } else { bg }, if fg == '' {
		'var(--term-fg)'
	} else {
		fg
	}, flags}
}

fn (c ScreenCell) content() string {
	if c.flags & 64 != 0 || c.text == '' { return ' ' }
	return c.text
}

fn (r ScreenRow) validate(columns int) !int {
	if r.cells.len > columns { return error(store_refused) }
	mut bytes := 0
	mut tail := false
	for i, c in r.cells {
		width := contracts.display_span(tail, c.width, i + 1 == r.cells.len)
		if width < 0 || c.flags !in 0 .. 512 || c.fg < -1 || c.fg > 0xffffff
			|| c.bg < -1 || c.bg > 0xffffff || c.text.len > 256 || !utf8.validate_str(c.text) {
			return error(store_refused)
		}
		for b in c.text {
			if b < 32 || b == 127 { return error(store_refused) }
		}
		if c.text.contains('\xc2') && c.text.runes().any(it >= 128 && it <= 159) {
			return error(store_refused)
		}
		tail = width == 2
		bytes += c.text.len
	}
	return bytes
}

// Chromium preserves the spelling of numbers in gradients with CSS
// variables. Keep zero and integral dimensions in the source spelling.
fn screen_decimal(value f64) string {
	if value == f64(int(value)) { return int(value).str() }
	return value.str()
}

fn block_style(index int, look CellLook, width f64) string {
	color := if look.fg == '' { 'var(--term-fg)' } else { look.fg }
	mut layers := []string{cap: 3}
	if index in 17 .. 20 {
		shade := 'color-mix(in srgb, ${color} ${(index - 16) * 25}%, transparent)'
		layers << 'linear-gradient(${shade}, ${shade})'
	} else {
		rect := block_rects[index]
		for k := 0; k < rect.len; k += 4 {
			x := f64(rect[k] - 48) * width / 8
			y := f64(rect[k + 1] - 48) / 8
			w := f64(rect[k + 2] - rect[k]) * width / 8
			h := f64(rect[k + 3] - rect[k + 1]) / 8
			layers << 'linear-gradient(${color}, ${color}) ${screen_decimal(x)}px calc(var(--cell-height) * ${screen_decimal(y)}) / ${screen_decimal(w)}px calc(var(--cell-height) * ${screen_decimal(h)}) no-repeat'
		}
	}
	if look.bg != '' { layers << look.bg }
	return layers.join(', ')
}

// The canvas creates spans with textContent and individual style
// properties. No terminal output, including a command's text, is HTML.
pub struct ScreenSpan {
pub:
	class_name string
	text       string
	styles     map[string]string
}

fn (look CellLook) css() map[string]string {
	mut styles := map[string]string{}
	if look.fg != '' { styles['color'] = look.fg }
	if look.bg != '' { styles['background'] = look.bg }
	if look.styles & 1 != 0 { styles['font-weight'] = 'bold' }
	if look.styles & 2 != 0 { styles['font-style'] = 'italic' }
	if look.styles & 4 != 0 { styles['opacity'] = '0.6' }
	mut lines := []string{}
	if look.styles & 8 != 0 { lines << 'underline' }
	if look.styles & 16 != 0 { lines << 'line-through' }
	if look.styles & 256 != 0 { lines << 'overline' }
	if lines.len > 0 { styles['text-decoration'] = lines.join(' ') }
	return styles
}

fn (r ScreenRow) paint(width f64, bytes int) (PaintedRow, []ScreenSpan) {
	mut out := []ScreenSpan{}
	mut text := strings.new_builder(r.cells.len)
	mut hits := []bool{cap: r.cells.len}
	mut run := strings.new_builder(r.cells.len)
	mut current := CellLook{}
	for cell in r.cells {
		if cell.width == 0 { continue }
		label := cell.content()
		look := cell.look()
		ascii := cell.width == 1 && label.len == 1 && label[0] < 127
		if run.len > 0 && (!ascii || current != look) {
			out << ScreenSpan{'', run.str(), current.css()}
		}
		if ascii {
			current = look
			run.write_u8(label[0])
			hits << (label != ' ')
			text.write_u8(label[0])
			continue
		}
		pixels := width * cell.width
		size := '${screen_decimal(pixels)}px'
		chars := label.runes()
		block := chars.len == 1 && chars[0] >= 0x2580 && chars[0] <= 0x259f
		ink := !block && chars.any(!text_space(it))
		for _ in 0 .. cell.width { hits << ink }
		if block {
			out << ScreenSpan{'cell block', '', {
				'width':      size
				'background': block_style(int(chars[0]) - 0x2580, look, pixels)
			}}
		} else {
			text.write_string(label)
			mut css := look.css()
			css['width'] = size
			out << ScreenSpan{'cell', label, css}
		}
	}
	if run.len > 0 { out << ScreenSpan{'', run.str(), current.css()} }
	return PaintedRow{true, width, r.cells.clone(), text.str(), hits, bytes, r.wrapped}, out
}
