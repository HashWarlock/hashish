module chord

import encoding.hex
import json2

struct TerminalThemeFixture {
	revision  string
	themes    map[string]Theme
	styles    []ThemePair
	listeners []ThemeLog
	traces    []ThemeTrace
	bounds    []ThemeBound
	seed      int
	changes   []ThemeChange
}

struct ThemePair {
	depth string
	id    string
	role  string
	text  string
	fg    string
	bg    string
}

struct ThemeLog {
	depth string
	log   []string
}

struct ThemeTrace {
	mode    ThemeMode
	initial []string
	start   []string
	steps   []ThemeStep
}

struct ThemeStep {
	kind   string
	mode   ThemeMode
	themes []string
	pick   ThemePick
	writes []string
}

struct ThemeBound {
	word    string
	count   int
	allowed bool
}

struct ThemeChange {
	id    string
	value ThemePick
	reads []ThemeRead
	size  int
}

struct ThemeRead {
	principal string
	pick      ThemePick
}

struct ThemeWrites {
mut:
	names []string
}

fn depth_for_fixture(depth string) ColorDepth {
	assert depth in ['truecolor', '256']
	return if depth == 'truecolor' { ColorDepth.truecolor } else { ColorDepth.palette256 }
}

fn test_pinned_terminal_theme_styles_choices_and_followers() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-terminal-theme.json').to_string()
	data := json2.decode[TerminalThemeFixture](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.styles.len == 210
	for pair in data.styles {
		ui := terminal_theme(data.themes[pair.id], depth_for_fixture(pair.depth))
		text := hex.decode(pair.text)!.bytestr()
		assert hex.encode(ui.fg(pair.role, text).bytes()) == pair.fg
		assert hex.encode(ui.bg(pair.role, text).bytes()) == pair.bg
	}
	assert data.listeners.len == 2
	for entry in data.listeners {
		mut ui := terminal_theme(data.themes['night'], depth_for_fixture(entry.depth))
		mut log := &ThemeWrites{}
		a := ui.on_change(fn [mut log, ui] () {
			log.names << 'a ' + ui.theme().name
		})!
		b := ui.on_change(fn [mut log, ui] () {
			log.names << 'b ' + ui.theme().name
		})!
		for i, id in data.themes.keys() {
			if i == 2 {
				ui.remove(a)
				ui.remove(a)
			}
			if i == 4 { ui.remove(b) }
			ui.set(data.themes[id])
		}
		assert log.names == entry.log
	}
	assert data.traces.len == 14
	mut events := 0
	mut writes := 0
	for i, trace in data.traces {
		mut log := &ThemeWrites{}
		mut follower := follow_active_theme(trace.mode, fn [mut log] (theme Theme) {
			log.names << theme.name
		})
		follower.set_registry(trace.initial.map(data.themes[it]))
		assert log.names == trace.start
		writes += log.names.len
		for j, step in trace.steps {
			events++
			log.names.clear()
			match step.kind {
				'pick' { follower.set_pick(step.pick)! }
				'registry' { follower.set_registry(step.themes.map(data.themes[it])) }
				'mode' { follower.set_mode(step.mode) }
				'stop' { follower.stop() }
				else {
					assert false
				}
			}
			assert log.names == step.writes, 'Trace ' + i.str() + ' step ' + j.str()
			writes += log.names.len
		}
	}
	assert events == 116 && writes == 100
	assert data.bounds.len == 48
	for sample in data.bounds {
		id := hex.decode(sample.word)!.bytestr().repeat(sample.count)
		assert valid_theme_pick(ThemePick{ dark: id }) == sample.allowed
		assert valid_theme_pick(ThemePick{ light: id }) == sample.allowed
	}
	assert data.seed == max_theme_choices - 1
	mut choices := ThemeChoices{}
	for i in 0 .. data.seed {
		choices.choose(i.str(), ThemePick{ dark: 'night' })!
	}
	mut reads := 0
	for change in data.changes {
		choices.choose(change.id, change.value)!
		assert choices.picks.len == change.size
		for item in change.reads {
			assert choices.pick(item.principal) == item.pick, item.principal
			reads++
		}
	}
	assert reads == 117
}

fn test_terminal_theme_bindings_ignore_removed_subscriptions() ! {
	mut log := &ThemeWrites{}
	mut theme := terminal_theme(fallback_theme(.dark), .truecolor)
	theme.on_change(fn [mut theme, mut log] () {
		log.names << 'first'
		theme.remove(2)
		theme.on_change(fn [mut log] () {
			log.names << 'later'
		}) or { panic('Unexpected subscription limit') }
	})!
	theme.on_change(fn [mut log] () {
		log.names << 'removed'
	})!
	theme.set(theme.theme())
	theme.set(theme.theme())
	assert log.names == ['first', 'first', 'later']
	for _ in theme.listeners.len .. max_bridge_subscriptions {
		theme.on_change(fn () {})!
	}
	if _ := theme.on_change(fn () {}) {
		assert false
	}
	theme.remove(1)
	theme.on_change(fn () {})!
}

fn test_terminal_choice_validation_is_atomic_and_closed() ! {
	first := theme_choice(json2.Any({
		'dark':  json2.Any(json2.null)
		'light': ''
	}))!
	assert first == ThemePick{ light: '' }
	assert first != ThemePick{}
	for value in [json2.Any(true), json2.Any({
		'dark': json2.Any('night')
	}), json2.Any({
		'dark':  json2.Any('night')
		'light': json2.null
		'bad':   0
	}), json2.Any({
		'dark':  json2.Any(false)
		'light': json2.null
	}), json2.Any({
		'dark':  json2.Any('')
		'other': ''
	}), json2.Any({
		'dark':  json2.Any('')
		'light': '🙂'.repeat(129)
	})] {
		if _ := theme_choice(value) {
			assert false
		}
	}
	mut store := ThemeChoices{}
	store.choose('ada', first)!
	for id in [[u8(0xff)].bytestr(), 'z'.repeat(129), '🙂'.repeat(129)] {
		if _ := store.choose('ada', ThemePick{ dark: id }) {
			assert false
		}
	}
	assert store.pick('ada') == first
	assert store.pick('guest') == ThemePick{}
	if _ := store.choose('a'.repeat(4097), first) {
		assert false
	}
	assert store.picks.len == 1
}

fn test_follower_rejects_out_of_order_or_invalid_choice_without_consuming_start() ! {
	mut log := &ThemeWrites{}
	mut ui := terminal_theme(fallback_theme(.light), .truecolor)
	ui.on_change(fn [ui, mut log] () {
		log.names << ui.theme().id
	})!
	mut follower := follow_active_theme(.dark, fn [mut ui] (theme Theme) {
		ui.set(theme)
	})
	if _ := follower.set_pick(ThemePick{}) {
		assert false
	}
	follower.set_registry([Theme{ id: 'night', mode: .dark }])
	if _ := follower.set_pick(ThemePick{ light: 'x'.repeat(129) }) {
		assert false
	}
	follower.set_pick(ThemePick{})!
	assert log.names == ['chord.dark', 'night']
	follower.set_pick(ThemePick{})!
	follower.stop()
	follower.stop()
	follower.set_registry([])
	follower.set_mode(.light)
	follower.set_pick(ThemePick{ light: 'paper' })!
	assert log.names == ['chord.dark', 'night', 'night']
}
