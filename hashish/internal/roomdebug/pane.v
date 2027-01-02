module roomdebug

// A V host mounts one pane per authorized view. It serves the CSS locally,
// authenticates each request, checks CSRF and sends Cache-Control: no-store.
// The button value is a one-view command, never an authorization credential.
import encoding.html
import hashish.internal.model { field, pretty, str_field }
import json2
import sync

const pane_sections = ['overview', 'trace', 'prompt', 'context', 'tasks', 'data']

@[heap; noinit]
pub struct Pane {
	reader Reader
mut:
	timeline &Timeline
	panel    &EntryPanel
	gate     sync.Mutex
	busy     bool
	closed   bool
	page     u64
	actions  map[string]string
	section  string = 'overview'
	selected i64
}

pub fn (r Reader) pane() &Pane {
	return &Pane{ reader: r, timeline: r.timeline(), panel: r.panel() }
}

pub fn (p &Pane) stylesheet() string {
	return $embed_file('pane.css').to_string()
}

pub fn (mut p Pane) close() {
	p.gate.lock()
	p.closed = true
	p.actions.clear()
	p.gate.unlock()
	p.timeline.close()
	p.panel.hide()
}

struct Page {
	number u64
mut:
	actions  map[string]string
	selected i64
	section  string
}

fn (mut form Page) button(action string, label string, state string) string {
	token := form.number.str() + '-' + form.actions.len.str()
	form.actions[token] = action
	return '<button name="info" type="submit" value="' + token + '"' + state + '>' + html.escape(label) + '</button>'
}

fn figure(label string, value i64) string {
	return '<div><dt>' + html.escape(label) + '</dt><dd>' + value.str() + '</dd></div>'
}

fn record_block(label string, value json2.Any) string {
	return '<h3>' + html.escape(label) + '</h3><pre>' + html.escape(pretty(value)) + '</pre>'
}

fn (mut form Page) pick(id i64, text string) string {
	if id == 0 { return '<strong>' + html.escape(text) + '</strong>' }
	state := ' aria-pressed="' + (form.selected == id).str() + '"'
	return form.button('select-' + id.str(), text, state)
}

fn span_label(row map[string]json2.Any) !string {
	kind := str_field(row, 'kind')
	if kind == 'marker' {
		marker := obj(row, 'marker')!
		if str_field(marker, 'kind') == 'prompt' { return prompt_change(field(marker, 'message'))! }
		return str_field(marker, 'kind').capitalize()
	}
	message := obj(row, 'message')!
	name := match kind {
		'model' { str_field(message, 'model') }
		'tool' { str_field(message, 'tool') }
		'waiting' { str_field(obj(row, 'call')!, 'name') }
		else { '' }
	}
	return [kind.capitalize(), name, if field(row, 'error').bool() { 'Error' } else { '' }].filter(it != '').join(' · ')
}

fn (mut form Page) runs(trace map[string]json2.Any, more bool, raw json2.Any) !string {
	mut items := []string{}
	if more { items << form.button('earlier', 'Load earlier', '') }
	runs := list(trace, 'runs')!
	totals := obj(trace, 'totals')!
	items << '<dl>' + figure('Runs', runs.len) + figure('Model calls', field(totals, 'modelCalls').i64()) +
		figure('Tool calls', field(totals, 'toolCalls').i64()) + figure('Errors', field(totals, 'errors').i64()) + '</dl>'
	if runs.len == 0 { items << '<p>No entries yet.</p>' }
	mut selected := json2.Any(json2.null)
	mut run_summary := ''
	for value in runs {
		run := value.as_map()
		id := field(run, 'entry').i64()
		items << '<article><small>' + if id > 0 { 'Entry ' + id.str() } else { 'Session' } + '</small>'
		input := str_field(run, 'input')
		items << form.pick(id, if input == '' { 'Session activity' } else { input })
		if id == form.selected && id != 0 {
			selected = field(run, 'totals')
			sums := selected.as_map()
			run_summary = '<h3>Run summary</h3><dl class="vsi-summary">' +
				figure('Input tokens', field(sums, 'input').i64()) + figure('Output tokens', field(sums, 'output').i64()) +
				figure('Cache reads', field(sums, 'cacheRead').i64()) + figure('Cache writes', field(sums, 'cacheWrite').i64()) + '</dl>'
		}
		for span in list(run, 'spans')! {
			row := span.as_map()
			entry := field(row, 'entry').i64()
			items << form.pick(entry, span_label(row)!)
			if entry == form.selected {
				selected = span
				run_summary = ''
			}
		}
		items << '</article>'
	}
	mut body := '<div class="vsi-trace"><div>' + items.join('') + '</div><aside aria-label="Entry detail">'
	if selected is json2.Null {
		body += '<h3>Entry detail</h3><p>Select a run or call to inspect it.</p>'
	} else {
		body += '<h3>Entry ' + form.selected.str() + '</h3>'
		if raw is json2.Null {
			body += form.button('show', 'Show entry', ' aria-expanded="false"')
			body += if run_summary != '' { run_summary } else { record_block('Summary', selected) }
		} else {
			body += form.button('hide', 'Hide entry', ' aria-expanded="true"')
			body += record_block('Record', raw)
		}
	}
	return body + '</aside></div>'
}

fn (mut p Pane) content(mut form Page, action string) !string {
	if action != 'show' { p.panel.hide() }
	if action in pane_sections {
		form.section = action
		form.selected = 0
	}
	match form.section {
		'overview' {
			row := p.reader.overview()!.as_map()
			return '<dl>' + figure('Conversation', p.reader.room) + figure('Tasks', field(row, 'tasks').i64()) +
				figure('Submissions', field(row, 'submissions').i64()) + '</dl>' + record_block('Usage', field(row, 'usage'))
		}
		'trace' {
			if action.starts_with('select-') {
				form.selected = action.all_after('select-').i64()
				p.panel.select_entry(form.selected)!
			}
			snapshot := if action == 'earlier' {
				p.timeline.earlier()!
			} else {
				p.timeline.refresh()!
			}
			data := snapshot.as_map()
			raw := if action == 'show' { p.panel.show()! } else { json2.Any(json2.null) }
			return form.runs(obj(data, 'trace')!, field(data, 'more').bool(), raw)!
		}
		'prompt', 'context' {
			row := p.reader.conversation()!.as_map()
			return record_block(if form.section == 'prompt' {
				'Prompt in effect'
			} else {
				'Model context'
			},
				field(row, form.section))
		}
		'tasks' {
			tasks := p.reader.tasks()!
			return if tasks.len == 0 {
				'<p>No tasks in this conversation.</p>'
			} else {
				record_block('Tasks', tasks)
			}
		}
		'data' { return record_block('Conversation activity', p.reader.inspect()!) }
		else { return error(unavailable) }
	}
}

// Render the first view with an empty command, then accept only values
// offered on the last successful page. A stale Show can never reopen data.
pub fn (mut p Pane) render(command string) !string {
	p.gate.lock()
	if p.busy || p.closed || (p.page == 0 && command != '') || (p.page > 0 && command !in p.actions) {
		p.gate.unlock()
		return error(unavailable)
	}
	action := p.actions[command] or { 'overview' }
	p.busy = true
	p.actions.clear()
	p.page++
	mut form := Page{ number: p.page, selected: p.selected, section: p.section }
	p.gate.unlock()
	mut ok := false
	defer {
		p.gate.lock()
		p.busy = false
		p.gate.unlock()
		if !ok { p.close() }
	}
	body := p.content(mut form, action) or { return error(unavailable) }
	refresh := form.button('refresh', 'Refresh', '')
	mut tabs := []string{}
	for name in pane_sections {
		state := if name == form.section { ' aria-current="page"' } else { '' }
		tabs << form.button(name, name.capitalize(), state)
	}
	result := '<form class="vsi" method="post" aria-label="Session Info" autocomplete="off">' +
		'<header><div><small>Vroom</small><h2>Session Info</h2></div>' + refresh + '</header>' +
		'<nav aria-label="Session sections">' + tabs.join('') + '</nav>' +
		'<section aria-label="' + form.section.capitalize() + '">' + body + '</section></form>'
	if !p.reader.active() { return error(unavailable) }
	p.gate.lock()
	if p.closed {
		p.gate.unlock()
		return error(unavailable)
	}
	p.actions = form.actions.move()
	p.section = form.section
	p.selected = form.selected
	ok = true
	p.gate.unlock()
	return result
}
