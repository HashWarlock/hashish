module roomboard

// Pi canvas/stroke-font.ts. See docs/vroom/PI-LICENSE.
// The Hershey Fonts were originally created by Dr. A. V. Hershey while working at the U. S. National Bureau of
// Standards. The format of the font data in this distribution was originally created by James Hurt, Cognition, Inc.,
// 900 Technology Park Drive, Billerica, MA 01821. font.json includes the 95 printable ASCII simplex Roman glyphs
// from futural.jhf, plus a lookup for characters whose canonical decomposition starts with printable ASCII.
import hashish.internal.model { field, parse_json }

const font_em = 32
const font_line = 40
const font_baseline = 21
const font = load_font()

pub struct Glyph {
pub:
	advance int
	strokes [][][]int
}

struct Font {
	ascii []Glyph
	bases map[rune]int
}

fn load_font() Font {
	text := $embed_file('@VMODROOT/hashish/internal/roomboard/font.json').to_string()
	data := (parse_json(text) or { panic('Invalid embedded stroke font') }).as_map()
	mut bases := map[rune]int{}
	for k, v in field(data, 'byBase').as_map() {
		for c in v.str().runes() { bases[c] = int(k[0]) - 32 }
	}
	mut ascii := []Glyph{}
	for row in field(data, 'raw').as_array() {
		s := row.str()
		assert s.len >= 2 && s.len % 2 == 0
		mut strokes := [][][]int{}
		mut points := [][]int{}
		for i := 2; i < s.len; i += 2 {
			if s[i] == 32 && s[i + 1] == 82 {
				if points.len > 0 { strokes << points }
				points = [][]int{}
			} else {
				points << [int(s[i]) - int(s[0]), int(s[i + 1]) - 82 + font_baseline - 9]
			}
		}
		if points.len > 0 { strokes << points }
		ascii << Glyph{int(s[1]) - int(s[0]), strokes}
	}
	assert ascii.len == 95
	ascii << Glyph{16, [[[-6, -10], [6, -10], [6, 9], [-6, 9], [-6, -10]]]}
	return Font{ascii, bases}
}

fn glyph_for(ch rune) Glyph {
	pos := if ch >= 32 && ch <= 126 { int(ch) - 32 } else { font.bases[ch] or { 95 } }
	return font.ascii[pos]
}

pub fn glyph(ch rune) Glyph {
	g := glyph_for(ch)
	return Glyph{g.advance, g.strokes.map(it.map(it.clone()))}
}

fn advance(text string) int {
	mut total := 0
	for ch in text.runes() { total += glyph_for(ch).advance }
	return total
}

fn measure(text string, size f64, width ?f64) (f64, f64) {
	mut lines := 0
	mut widest := 0
	for paragraph in text.split('\n') {
		lines++
		if w := width {
			mut used := 0
			for word in paragraph.split(' ') {
				add := advance(' ' + word)
				if used > 0 && (used + add) * size / font_em > w {
					lines++
					used = 0
				}
				used += add
			}
		} else {
			n := advance(paragraph)
			if n > widest { widest = n }
		}
	}
	return width or { if widest * size / font_em < 1 { 1.0 } else { widest * size / font_em } }, lines * font_line * size / font_em
}
