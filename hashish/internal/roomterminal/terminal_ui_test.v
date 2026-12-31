module roomterminal

import json2
import os

struct UiText {
	locale string
	key    string
	values []string
	text   string
}

struct UiCall {
	input    CardCall
	side     bool
	expected TerminalCard
}

struct UiMenu {
	input    TerminalSide
	scheme   string
	expected []TerminalCommand
	cols     int
	rows     int
}

struct UiItem {
	id          string
	group       string
	name        string
	session     string
	label       string
	full        string
	state       string
	kill        string
	title       string
	explanation string
}

struct UiList {
	empty string
	items []UiItem
}

struct UiPanel {
	input    KeptSnapshot
	expected UiList
}

struct TerminalUiTrace {
	revision string
	examples []UiText
	cards    []UiCall
	menus    []UiMenu
	panels   []UiPanel
}

struct UiPaint {
	cards     []TerminalCard
	menus     [][]TerminalCommand
	panels    []KeptView
	questions []KeptView
}

fn terminal_ui_trace() !TerminalUiTrace {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-ui.json').to_string()
	trace := json2.decode[TerminalUiTrace](data)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

fn test_pi_terminal_languages() ! {
	trace := terminal_ui_trace()!
	mut t := terminal_messages('en', [])!
	mut seen := map[string]bool{}
	for e in trace.examples {
		if t.locale != e.locale { t = terminal_messages(e.locale, [])! }
		assert t.locale == e.locale
		seen[t.locale] = true
		got := t.text(e.key, ...e.values)!
		assert got == e.text, e.locale + '/' + e.key + ': ' + got + ' vs ' + e.text
	}
	assert seen.len == 8 && trace.examples.len == 926
	assert terminal_messages('zh-TW', [])!.locale == 'zh-Hant'
	assert terminal_messages('unknown', ['de-AT'])!.locale == 'de'
	assert terminal_messages('unknown', [])!.locale == 'en'
	if _ := t.text('unknown') {
		assert false
	}
	if _ := t.text('cardTerminals', '-1', 'first') {
		assert false
	}
	if _ := t.text('cardTerminals', '1', 'invalid') {
		assert false
	}
	if _ := t.text('kill', 'not a number') {
		assert false
	}
	if _ := t.text('numbered', 'missing') {
		assert false
	}
	println('PASS 926 Pi text comparisons for 98 terminal messages in eight languages, fallback and invalid arguments')
}

fn test_pi_terminal_ui() ! {
	trace := terminal_ui_trace()!
	t := terminal_messages('en', [])!
	mut cards := []TerminalCard{}
	mut menus := [][]TerminalCommand{}
	mut panels := []KeptView{}
	mut questions := []KeptView{}
	for i, sample in trace.cards {
		card := t.card(sample.input, sample.side)!
		assert card == sample.expected, 'card ' + i.str() + ' ' + card.str()
		cards << card
	}
	assert cards.len == 25
	for m in trace.menus {
		mut p := TerminalPane{}
		p.visit_terminal('selected')!
		v := p.screen_visit()!
		menu := p.side_commands(v, m.input, t)!
		assert menu == m.expected
		menus << menu
		assert p.open_side(v)!.terminal == 'selected'
		if m.cols > 0 {
			start := p.start_side(v, m.input, m.scheme)!
			assert start.cols == m.cols && start.rows == m.rows && start.scheme == m.scheme
			assert start.machine == m.input.machine && start.folder == m.input.folder
			done := p.finish_side(start, m.input, true, 't9')!
			assert done.kind == 'push' && done.terminal == 't9'
			assert p.finish_side(start, m.input, true, 't9')!.kind == 'ignore'
		} else {
			if _ := p.start_side(v, m.input, m.scheme) {
				assert false
			}
		}
	}
	assert menus.len == 6
	for sample in trace.panels {
		mut panel := KeptPanel{}
		view := panel.kept_view(sample.input, t)!
		assert view.items.len == sample.expected.items.len && view.empty == sample.expected.empty
		panels << view
		for i, item in view.items {
			e := sample.expected.items[i]
			assert item == KeptItem{e.id, e.group, e.name, e.session, e.label, e.full, e.state, e.kill}
			if item.kill == '' {
				if _ := panel.ask_kept(sample.input, item.id) {
					assert false
				}
				continue
			}
			panel.ask_kept(sample.input, item.id)!
			question := panel.kept_view(sample.input, t)!
			assert question.asking == e.id && question.title == e.title && question.explanation == e.explanation
			assert question.ticket != ''
			assert panel.confirm_kept(question.ticket, sample.input)! == e.id
			if _ := panel.confirm_kept(question.ticket, sample.input) {
				assert false
			}
			questions << question
		}
	}
	assert panels.len == 5 && questions.len == 7
	if os.getenv('HASHISH_TERMINAL_UI') == '1' {
		println('UI ' + json2.encode(UiPaint{cards, menus, panels, questions}, escape_unicode: false))
	}
	println('PASS 25 Pi cards, six command scopes, five machine lists, seven one-use confirmations')
}

fn test_terminal_command_revocation() ! {
	mut pane := TerminalPane{}
	pane.visit_terminal('')!
	v := pane.screen_visit()!
	t := terminal_messages('fr', [])!
	scope := TerminalSide{true, 'dev', '/app', [TerminalAccess{'dev', 'use'}], 1}
	assert pane.side_commands(v, scope, t)![1].title == t.text('newTerminal')!
	for change in [TerminalSide{ ...scope, epoch: 2 }, TerminalSide{ ...scope, folder: '/other' },
		TerminalSide{ ...scope, held: false }, TerminalSide{ ...scope, machines: [] },
		TerminalSide{true, 'other', '/app', [TerminalAccess{'other', 'use'}], 1}] {
		request := pane.start_side(v, scope, 'dark')!
		if _ := pane.start_side(v, scope, 'dark') {
			assert false
		}
		assert pane.finish_side(request, change, true, 'old')!.kind == 'ignore'
	}
	request := pane.start_side(v, scope, 'dark')!
	pane.visit_terminal('')!
	assert pane.side_commands(v, scope, t)!.len == 0
	if _ := pane.open_side(v) {
		assert false
	}
	assert pane.finish_side(request, scope, true, 'old')!.kind == 'ignore'
	assert t.card(CardCall{ tool: 'pi__terminals__tools__read', args: '{"window":5}' }, false)!.line == 'read 5'
	if _ := t.card(CardCall{ tool: 'other' }, true) {
		assert false
	}
	println('PASS side command revocation, location changes, duplicate starts and stale visits')
}

fn test_kept_confirmation_lifetime() ! {
	mut panel := KeptPanel{}
	t := terminal_messages('en', [])!
	r := KeptProgram{ id: 'k', name: 'Job', session: 's', session_name: 'Private', archived: true, started: 4 }
	s := KeptSnapshot{ machine: 'dev', epoch: 1, editable: true, programs: [r] }
	panel.ask_kept(s, 'k')!
	first := panel.kept_view(s, t)!
	assert !json2.encode(first).contains('Private') && first.items[0].session == ''
	renamed := panel.kept_view(KeptSnapshot{ ...s, programs: [KeptProgram{ ...r, name: 'Next' }] }, t)!
	assert renamed.title == 'Kill Next?' && renamed.ticket == first.ticket
	panel.cancel_kept()
	if _ := panel.confirm_kept(first.ticket, s) {
		assert false
	}
	for next in [KeptSnapshot{ ...s, editable: false }, KeptSnapshot{ ...s, epoch: 2 },
		KeptSnapshot{ ...s, programs: [] }, KeptSnapshot{ ...s, machine: 'other' },
		KeptSnapshot{ ...s, programs: [KeptProgram{ ...r, started: 5 }] },
		KeptSnapshot{ ...s, programs: [KeptProgram{ ...r, session: 'other' }] }] {
		panel.ask_kept(s, 'k')!
		token := panel.kept_view(s, t)!.ticket
		if _ := panel.confirm_kept(token, next) {
			assert false
		}
		panel.ask_kept(s, 'k')!
		assert panel.kept_view(next, t)!.ticket == ''
		assert panel.kept_view(s, t)!.asking == ''
	}
	panel.ask_kept(s, 'k')!
	if _ := panel.kept_view(KeptSnapshot{ ...s, programs: [r, r] }, t) {
		assert false
	}
	assert panel.kept_view(s, t)!.ticket == ''
	println('PASS hidden owner redaction, rename, cancel, reuse, removal and permission loss')
}
