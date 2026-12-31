module roomterminal

// Pi terminals/call-line.ts and tool-cards.tsx (MIT, docs/vroom/PI-LICENSE).
// Supply a call from the authorized transcript. The line and the body
// are plain text for that reader. Never log them or dispatch them as input.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.security
import json2
import strconv

pub struct CardDiagnostic {
pub:
	severity string
	message  string
}

pub struct CardCall {
pub:
	tool        string
	args        string
	details     string
	subject     string
	output      string
	status      string
	nested      bool
	reason      string
	diagnostics []CardDiagnostic
}

pub struct TerminalCard {
pub:
	line        string
	verb        string
	body        string
	failed      bool
	status      string
	standalone  bool
	terminal    string
	title       string
	label       string
	description string
}

fn call_object(value string) map[string]json2.Any {
	if value == '' || value.len > 65536 { return {} }
	item := model.parse_json(value) or { return {} }
	if item is map[string]json2.Any { return item }
	return {}
}

fn window_text(value json2.Any, allow_name bool) string {
	if value is string { return if allow_name { value } else { '?' } }
	match value {
		int, i64, u64, f64 {
			n := value.f64()
			if n < -9007199254740991.0 || n > 9007199254740991.0 { return '?' }
			if n == f64(i64(n)) { return i64(n).str() }
			if allow_name { return strconv.f64_to_str_l(n) }
		}
		else {}
	}
	return '?'
}

fn card_prefix(args map[string]json2.Any, name string, before string) string {
	item := model.field(args, name)
	if item is string { return before + item }
	return ''
}

fn call_keys(args map[string]json2.Any) string {
	keys := model.field(args, 'keys')
	if keys !is []json2.Any { return '' }
	mut visible := []string{}
	for key in keys {
		if key is string {
			if key == '' || key.contains('"') || key.runes().any(text_space(it)) {
				visible << model.encode(json2.Any(key))
			} else {
				visible << key
			}
		}
	}
	return visible.join(' ')
}

fn (c CardCall) summary(tool string) !string {
	args := call_object(c.args)
	window := window_text(model.field(args, 'window'), true)
	pattern := model.field(args, 'match')
	until := if pattern is string { ' until /' + pattern + '/' } else { '' }
	return match tool {
		'open' {
			'open' + card_prefix(args, 'name', ' ') + card_prefix(args, 'command', ': ') + until
		}
		'send' { 'send ' + window + ': ' + call_keys(args) + until }
		'read' { 'read ' + window + until }
		'capture', 'close' { tool + ' ' + window }
		'list' { 'list' }
		else { return error(store_refused) }
	}
}

fn card_target(data string) (string, string) {
	obj := call_object(data)
	key := model.str_field(obj, 'terminal')
	window := window_text(model.field(obj, 'window'), false)
	if obj.len != 2 || !valid_terminal_id(key) || window == '?' { return '', '' }
	return key, window
}

fn (c CardCall) content(failed bool) !string {
	if c.output.len > 1048576 || c.reason.len > 1048576 || c.diagnostics.len > 1024 {
		return error(store_refused)
	}
	mut errors := []string{}
	mut size := 0
	if c.output == '' && failed && !c.nested {
		for item in c.diagnostics {
			if item.severity == 'error' {
				if item.message.len > 1048576 - size { return error(store_refused) }
				errors << item.message
				size += item.message.len
			}
		}
	}
	return match contracts.card_body(c.nested, c.output != '', failed, errors.len > 0, c.reason != '') {
		1 { c.output }
		2 { errors.join('\n') }
		3 { c.reason }
		else { '' }
	}
}

pub fn (t TerminalMessages) card(c CardCall, side bool) !TerminalCard {
	tool := c.tool.trim_string_left('pi__terminals__tools__')
	line := c.summary(tool)!
	failed := c.status in ['error', 'interrupted']
	body := c.content(failed)!
	for value in [line, body] {
		if !security.outcome_matches('noCredentials', json2.Any(json2.null), value) {
			return error(store_refused)
		}
	}
	linked := tool == 'open'
	base := TerminalCard{
		line:       line
		verb:       t.text('cardTerminal', line)!
		body:       body
		failed:     failed
		status:     if failed { t.text('statusError')! } else { '' }
		standalone: linked
	}
	id, num := card_target(c.details)
	fallback, other := card_target(c.subject)
	source := contracts.card_source(linked, side, id != '', fallback != '')
	if source == 0 { return base }
	title := t.text('cardTerminalTitle', if source == 1 { num } else { other })!
	return TerminalCard{
		...base
		terminal:    if source == 1 { id } else { fallback }
		title:       title
		label:       t.text('cardOpen', title)!
		description: t.text('itemOpened')!
	}
}
