module roomterminal

import hashish.internal.model
import json2
import math
import os
import time

struct ColorSuite {
	name  string
	count int
}

struct ColorCurve {
	index  int
	dark   bool
	l      f64
	values []f64
}

struct HslExample {
	h     f64
	s     f64
	l     f64
	value int
}

struct LchExample {
	h     f64
	l     f64
	c     f64
	value int
}

struct InverseColor {
	rgb   int
	h     f64
	s     f64
	l     f64
	lab   f64
	c     f64
	angle f64
}

struct ComputedExample {
	text  string
	value int
}

struct ColorPage {
	fg         int
	bg         int
	colors     TerminalPalette
	relaxation f64
	contrast   []f64
}

struct GhostChange {
	full    bool
	changed []ScreenRow
}

struct GhostSequence {
	cols   int
	rows   int
	series []GhostChange
}

struct ColorTraces {
	revision string
	suites   []ColorSuite
	families []ColorFamily
	curves   []ColorCurve
	hsl      []HslExample
	lch      []LchExample
	inverse  []InverseColor
	css      []ComputedExample
	pages    []ColorPage
	frames   []GhostSequence
}

fn color_traces() !ColorTraces {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-colors.json').to_string()
	trace := json2.decode[ColorTraces](data, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.suites.map(it.count) == [5, 3, 17, 6, 4]
	return trace
}

fn test_perceptual_color_conversions() ! {
	source := color_traces()!
	assert source.families.len == 7 && source.curves.len == 98
	for i, f in source.families {
		assert color_families[i] == f
	}
	relax := [0.0, 0.25, 1.0, 1.5, 2.0]
	for sample in source.curves {
		for i, expected in sample.values {
			value := level_at(sample.index, sample.dark, sample.l, relax[i]) or { -1.0 }
			assert math.abs(value - expected) < 1e-8
		}
	}
	assert source.hsl.len == 72 && source.lch.len == 36 && source.inverse.len == 15
	for x in source.hsl {
		assert from_hsl(x.h, x.s, x.l) == x.value, x.str()
	}
	for x in source.lch {
		assert from_lch(x.l, x.c, x.h) == x.value, x.str()
	}
	for x in source.inverse {
		lab := perceptual(x.rgb)
		actual := color_source(x.rgb)
		assert math.abs(lab.x - x.lab) < 1e-8
		assert math.abs(actual.h - x.h) < 1e-5 && math.abs(actual.s - x.s) < 1e-5 && math.abs(actual.l - x.l) < 1e-5
		assert math.abs(actual.chroma - x.c) < 1e-8
		// The polar angle at zero chroma is undefined.
		if x.c >= 1e-9 {
			assert math.abs(polar_hue(lab.y, lab.z) - x.angle) < 1e-5
		}
	}
	assert source.css.len == 25
	for x in source.css {
		assert terminal_color(x.text) == x.value, x.text
	}
	for invalid in ['rgb(4 NaN 0)', 'color(srgb 1)', 'rgb(1e999 0 0)', 'rgb(1 2 3);', 'oklch(0.2 x 0)',
		'a'.repeat(513)] {
		assert terminal_color(invalid) == 0
	}
	println('PASS seven families, 490 contrast targets, 123 color conversions and 25 computed CSS colors')
}

fn test_reference_colors_and_readability() ! {
	source := color_traces()!
	assert source.pages.len == 67
	mut fixed := []int{}
	for i, sample in source.pages {
		original := page_palette(sample.fg, sample.bg)!
		assert original == sample.colors, 'page ' + i.str()
		assert solve_colors(sample.bg, original.scheme == 'dark')!.relaxation == sample.relaxation
		for j, base in [sample.bg, original.selection] {
			assert math.abs(text_contrast(original.foreground, base) - sample.contrast[j]) < 1e-9
		}
		safe := terminal_palette(sample.fg, sample.bg)!
		assert safe.background == sample.bg && safe.cursor == safe.foreground && safe.ansi == original.ansi
		assert readable_on(safe.foreground, safe.background, safe.selection)
		if safe != original {
			assert !readable_on(original.foreground, original.background, original.selection)
			fixed << sample.bg
		}
	}
	assert fixed == [0x707070, 0x747474, 0x757575, 0x767676]
	for value in [-1, 16777216, 2147483647] {
		if _ := terminal_palette(value, 0) {
			assert false
		}
		if _ := terminal_palette(0, value) {
			assert false
		}
	}
	println('PASS 67 Pi palettes, 1072 ANSI entries, four gray backgrounds corrected to meet 4.5 on both surfaces')
}

fn test_256_gray_backgrounds_and_colored_surfaces() ! {
	for i in 0 .. 256 {
		for fg in [0, 0xf6f6f6, 0xd9a620, i * 65793] {
			p := terminal_palette(fg, i * 65793)!
			assert p.ansi.len == 16 && readable_on(p.foreground, p.background, p.selection)
		}
	}
	for r in 0 .. 8 {
		for g in 0 .. 8 {
			for b in 0 .. 8 {
				bg := ((r * 36) << 16) | ((g * 36) << 8) | (b * 36)
				p := terminal_palette(0xd9a620, bg)!
				assert p.background == bg && readable_on(p.foreground, p.background, p.selection)
			}
		}
	}
	println('PASS contrast on 1024 gray and 512 colored page combinations')
}

fn color_display(mut pane TerminalPane) !TerminalDisplay {
	pane.visit_terminal('colors')!
	visit := pane.screen_visit()!
	pane.observe_screens(visit, 1, [ToolWindow{ terminal: 'colors' }], [], 0)!
	return pane.bind_display(visit, 'colors')!
}

fn test_ghostty_cells_draw_in_the_v_display() ! {
	traces := color_traces()!
	assert traces.frames.len == 4
	for i, sequence in traces.frames {
		mut pane := TerminalPane{}
		d := color_display(mut pane)!
		for j, change in sequence.series {
			step := d.draw(ScreenFrame{
				sequence: j + 1
				full:     change.full
				cols:     sequence.cols
				rows:     sequence.rows
				box:      ScreenBox{ width: 300, height: 160 }
				changed:  change.changed
			}, 10 + j)!
			if i == 0 {
				assert d.copy_text(0, 0, 0, -1)!.starts_with('abcd中e')
				spans := step.patches[0].spans
				assert spans.any(it.styles['color'] == '#010203')
				assert spans.any(it.styles['background'] == '#040506')
			} else if i == 1 {
				assert d.copy_text(0, 0, 0, -1)!.contains('a' + '\u0301'.repeat(64))
			} else if i == 2 {
				assert step.patches[0].spans.any(it.styles['background'] == '#070809')
			} else {
				if j == 1 {
					assert step.patches.len == 0
				}
				if j == 2 {
					assert step.patches.len == 1 && step.patches[0].y == 1
					assert d.copy_text(1, 0, 1, -1)!.starts_with('twice')
				}
			}
		}
		pane.retire()
	}
	println('PASS seven Ghostty frames with true color, wide cells, combining marks, background erase and delta rows')
}

struct ColorTranscript {
	palettes []TerminalPalette
	themes   []TerminalTheme
}

fn test_theme_replies_are_scoped_and_monotone() ! {
	mut themes := []TerminalTheme{}
	mut pane := TerminalPane{}
	d := color_display(mut pane)!
	stream := d.stream()
	if _ := d.theme(stream, 0, '', '') {
		assert false
	}
	if _ := d.theme('other', 1, '', '') {
		assert false
	}
	if _ := d.theme(stream, 1, 'x'.repeat(513), '') {
		assert false
	}
	for i, pair in [['rgb(22 22 20)', 'rgb(246 245 242)'], ['rgb(250 249 244)', 'rgb(16 16 15)'],
		['rgb(23 47 37)', 'rgb(237 241 233)'], ['rgb(250 249 244)', 'rgb(16 16 15)']] {
		reply := d.theme(stream, i + 1, pair[0], pair[1])!
		assert reply.palette.scheme == if i % 2 == 0 { 'light' } else { 'dark' }
		themes << reply
		if _ := d.theme(stream, i + 1, '', '') {
			assert false
		}
	}
	if os.getenv('HASHISH_TERMINAL_COLORS') == '1' {
		mut result := []TerminalPalette{}
		for sample in color_traces()!.pages {
			result << terminal_palette(sample.fg, sample.bg)!
		}
		println('COLORS ' + json2.encode(ColorTranscript{result, themes}))
	}
	assert d.state.sequence == 0
	pane.retire()
	if _ := d.theme(stream, 5, '', '') {
		assert false
	}
	println('PASS separate theme and output sequences, stale observation, retired display and dashboard colors')
}

@[heap]
struct ThemeDevice {
mut:
	allowed   bool = true
	listening bool
	writes    []string
	calls     int
	revoke    bool
}

fn test_live_theme_changes_require_machine_use() ! {
	mut f := &ThemeDevice{}
	p := terminal_program(TerminalMachine{
		product:   'catalog'
		room:      '11111111-1111-4111-8111-111111111111'
		terminal:  '22222222-2222-4222-8222-222222222222'
		authorize: fn [mut f] (t TerminalTarget) TerminalGrant {
			return TerminalGrant{true, f.allowed && t.principal == model.sha('use'), 9007199254740991}
		}
		apply:     fn (_ TerminalStep) ![]u8 { return []u8{} }
		write:     fn [mut f] (b []u8) ! { f.writes << b.bytestr() }
		snapshot:  fn () ![]u8 { return []u8{} }
		resize:    fn (_ int, _ int) ! {}
		finish:    fn (_ bool) {}
	})!
	defer { p.release() }
	feed := p.connect(0, 0, 80, 24)!
	apply := fn [mut f] (palette TerminalPalette) !bool {
		assert palette.ansi.len == 16
		f.calls++
		if f.revoke { f.allowed = false }
		return f.listening
	}
	guest := p.watch(model.sha('reader'))!
	user := p.watch(model.sha('use'))!
	assert p.palette()!.scheme == 'dark'
	assert !guest.set_page(0, 0xffffff, apply)! && f.calls == 0
	assert user.set_page(0, 0xffffff, apply)! && f.writes.len == 0
	f.listening = true
	assert user.set_page(0, 0xffffff, apply)! && f.writes.len == 0
	assert user.set_page(0xffffff, 0, apply)!
	assert user.set_page(0, 0xffffff, apply)!
	assert f.writes == ['\x1b[?997;1n', '\x1b[?997;2n']
	feed.detach()!
	assert user.set_page(0xffffff, 0, apply)! && f.writes.len == 2
	p.connect(0, 0, 80, 24)!
	assert f.writes.len == 2 && p.palette()!.scheme == 'dark'
	f.revoke = true
	assert !user.set_page(0, 0xffffff, apply)!
	assert f.writes.len == 2
	f.allowed = true
	assert !user.set_page(0xffffff, 0, apply)!
	println('PASS Use grant, mode 2031, unchanged scheme, reconnect, no buffered notices and in-flight revocation')
}

fn test_terminal_palette_cost() ! {
	if os.getenv('HASHISH_PALETTE_BENCH') != '1' { return }
	fixture := color_traces()!
	mut values := []i64{}
	for run in 0 .. 11 {
		for sample in fixture.pages {
			sw := time.new_stopwatch()
			value := terminal_palette(sample.fg, sample.bg)!
			elapsed := sw.elapsed().nanoseconds()
			assert value.ansi.len == 16
			if run != 0 { values << elapsed }
		}
	}
	values.sort()
	println('palette_ns n=' + values.len.str() + ' median=' + values[334].str() + ' p95=' + values[636].str() + ' max=' + values.last().str())
}
