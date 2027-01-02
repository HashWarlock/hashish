module roomregistry

// Native command keys. See docs/vroom/PI-LICENSE. Input is supplied by an
// explicitly focused host. No event listener, history or logging is installed.
import encoding.html
import encoding.utf8
import hashish.internal.contracts
import unicode

const shortcut_error = 'Invalid Vroom shortcut'
const key_modifiers = ['mod', 'ctrl', 'alt', 'shift', 'super']
const function_keys = ['f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11', 'f12']
const named_keys = {
	'Escape':     'escape'
	'Enter':      'enter'
	'Tab':        'tab'
	' ':          'space'
	'Backspace':  'backspace'
	'Delete':     'delete'
	'Insert':     'insert'
	'Home':       'home'
	'End':        'end'
	'PageUp':     'pageUp'
	'PageDown':   'pageDown'
	'ArrowUp':    'up'
	'ArrowDown':  'down'
	'ArrowLeft':  'left'
	'ArrowRight': 'right'
}
const key_places = {
	'Backquote':      '`'
	'Minus':          '-'
	'Equal':          '='
	'BracketLeft':    '['
	'BracketRight':   ']'
	'Backslash':      '\\'
	'Semicolon':      ';'
	'Quote':          "'"
	'Comma':          ','
	'Period':         '.'
	'Slash':          '/'
	'NumpadAdd':      '='
	'NumpadSubtract': '-'
}
const key_caps = {
	'space':    'Space'
	'insert':   'Insert'
	'home':     'Home'
	'end':      'End'
	'pageUp':   'PgUp'
	'pageDown': 'PgDn'
	'up':       '↑'
	'down':     '↓'
	'left':     '←'
	'right':    '→'
	'escape':   'Esc'
}

pub struct ShortcutPress {
pub:
	key       string
	code      string
	meta      bool
	ctrl      bool
	alt       bool
	shift     bool
	composing bool
	prevented bool
	at_ms     i64
}

pub struct ShortcutRecording {
pub:
	kind    string
	text    string
	pending bool
	at_ms   i64
}

struct KeyStep {
	primary   bool
	ctrl      bool
	alt       bool
	shift     bool
	super_key bool
	name      string
	code      string
}

fn physical_code(code string) bool {
	return code.len in 1 .. 129 && code[0].is_letter() && code.bytes().all(it.is_alnum())
}

fn key_place(code string) string {
	if code.len == 4 && code.starts_with('Key') && code[3] >= 65 && code[3] <= 90 {
		return code[3..].to_lower()
	}
	if code.len == 6 && code.starts_with('Digit') && code[5].is_digit() { return code[5..] }
	return key_places[code]
}

fn key_step(part string) !KeyStep {
	pieces := part.split('+')
	if pieces.len > 6 { return error(shortcut_error) }
	mut held := []string{}
	for item in pieces[..pieces.len - 1] {
		modifier := item.to_lower()
		if modifier !in key_modifiers || modifier in held { return error(shortcut_error) }
		held << modifier
	}
	cap := pieces.last()
	mut name := cap.to_lower()
	mut code := ''
	if cap.len > 2 && cap.starts_with('[') && cap.ends_with(']') {
		code = cap[1..cap.len - 1]
		if !physical_code(code) { return error(shortcut_error) }
		name = ''
	} else if name == 'pageup' || name == 'pagedown' {
		name = if name == 'pageup' { 'pageUp' } else { 'pageDown' }
	} else if !(name.len == 1 && (name[0].is_alnum() || "`-=[]\\;',./".contains_u8(name[0])))
		&& name !in function_keys && name !in named_keys.values() {
		return error(shortcut_error)
	}
	return KeyStep{'mod' in held, 'ctrl' in held, 'alt' in held, 'shift' in held, 'super' in held, name, code}
}

fn shortcut_steps(raw string) ![]KeyStep {
	if raw.len !in 1 .. 129 || !utf8.validate_str(raw) || raw.contains_u8(0) {
		return error(shortcut_error)
	}
	mut parts := []KeyStep{}
	mut word := []rune{}
	for c in raw.runes() {
		if c == 0xfeff || (c != 0x85 && unicode.is_space(c)) {
			if word.len > 0 {
				parts << key_step(word.string())!
				word.clear()
			}
		} else {
			word << c
		}
	}
	if word.len > 0 { parts << key_step(word.string())! }
	if parts.len !in 1 .. 3 { return error(shortcut_error) }
	return parts
}

fn valid_binding(raw string) bool {
	shortcut_steps(raw) or { return false }
	return true
}

fn (s KeyStep) text() string {
	mut words := []string{}
	if s.primary { words << 'mod' }
	if s.ctrl { words << 'ctrl' }
	if s.alt { words << 'alt' }
	if s.shift { words << 'shift' }
	if s.super_key { words << 'super' }
	words << if s.name == '' { '[' + s.code + ']' } else { s.name }
	return words.join('+')
}

fn (s KeyStep) caps(apple bool) []string {
	mut words := []string{}
	if s.ctrl || (!apple && s.primary) { words << if apple { '⌃' } else { 'Ctrl' } }
	if s.alt { words << if apple { '⌥' } else { 'Alt' } }
	if s.shift { words << if apple { '⇧' } else { 'Shift' } }
	if s.super_key || (apple && s.primary) { words << if apple { '⌘' } else { 'Super' } }
	name := if s.name != '' { s.name } else { key_place(s.code) }
	words << match name {
		'' { s.code }
		'enter' {
			if apple { '↩' } else { 'Enter' }
		}
		'tab' {
			if apple { '⇥' } else { 'Tab' }
		}
		'backspace' {
			if apple { '⌫' } else { 'Backspace' }
		}
		'delete' {
			if apple { '⌦' } else { 'Delete' }
		}
		else { key_caps[name] or { name.to_upper() } }
	}
	return words
}

fn (s KeyStep) label(apple bool) string {
	return s.caps(apple).join(if apple { '' } else { '+' })
}

// The accessible text of the grouped caps stays identical to the
// shortcut label. Pass a CSS class token, never a markup fragment.
pub fn shortcut_caps(raw string, apple bool, class_name string) !string {
	if class_name.len > 128 || !class_name.bytes().all(it.is_alnum() || it in [45, 95]) {
		return error(shortcut_error)
	}
	class := if class_name == '' { '' } else { ' class="' + class_name + '"' }
	mut groups := []string{}
	for step in shortcut_steps(raw)! {
		caps := step.caps(apple).map('<kbd' + class + '>' + html.escape(it) + '</kbd>')
		groups << '<span data-key-step="">' + caps.join(if apple { '' } else { '+' }) + '</span>'
	}
	return '<span data-key-caps=""' + class + '>' + groups.join(' ') + '</span>'
}

pub fn shortcut_label(raw string, apple bool) !string {
	steps := shortcut_steps(raw)!
	return steps.map(it.label(apple)).join(' ')
}

pub fn shortcut_text(raw string) !string {
	steps := shortcut_steps(raw)!
	return steps.map(it.text()).join(' ')
}

fn (p ShortcutPress) blocked() bool {
	return p.prevented || p.composing || p.at_ms < 0 || p.key.len > 128 || p.code.len > 128
		|| !utf8.validate_str(p.key) || p.key.contains_u8(0) || p.key in ['Meta', 'Control', 'Alt',
		'AltGraph', 'Shift', 'CapsLock', 'Fn', 'FnLock', 'OS', 'Super', 'Hyper']
}

fn (p ShortcutPress) step(apple bool) KeyStep {
	lower := p.key.to_lower()
	name := if (lower.len == 1 && lower[0].is_alnum()) || (lower in function_keys && p.key.starts_with('F')) {
		lower
	} else {
		named_keys[p.key] or { key_place(p.code) }
	}
	return KeyStep{if apple { p.meta } else { p.ctrl }, apple && p.ctrl, p.alt, p.shift, !apple && p.meta, name, if name == '' {
		p.code
	} else {
		''
	}}
}

fn (s KeyStep) matches(p ShortcutPress, apple bool) bool {
	if (s.super_key || (apple && s.primary)) != p.meta || (s.ctrl || (!apple && s.primary)) != p.ctrl
		|| s.alt != p.alt || s.shift != p.shift {
		return false
	}
	return if s.code != '' { s.code == p.code } else { s.name == p.step(apple).name }
}

// A leave result leaves the caller's field unchanged. Only a recorded result
// replaces it. Construct a fresh recording whenever focus or ownership changes.
pub fn record_shortcut(previous ShortcutRecording, p ShortcutPress, apple bool) !ShortcutRecording {
	if p.blocked() { return ShortcutRecording{ kind: 'leave' } }
	if previous.pending {
		if previous.at_ms < 0 { return error(shortcut_error) }
		prior := shortcut_steps(previous.text)!
		if prior.len != 1 || prior[0].text() != previous.text { return error(shortcut_error) }
	}
	s := p.step(apple)
	plain := !p.meta && !p.ctrl && !p.alt && s.name !in function_keys
	elapsed := if previous.pending { p.at_ms - previous.at_ms } else { i64(0) }
	action := contracts.shortcut_record(false, s.name == 'tab', s.name == 'escape', s.name == 'enter',
		plain, p.shift, previous.pending, elapsed)
	if action < 3 { return ShortcutRecording{ kind: ['leave', 'cancel', 'commit'][action] } }
	if s.name == '' && !physical_code(s.code) { return error(shortcut_error) }
	text := if action == 4 { previous.text + ' ' + s.text() } else { s.text() }
	if text.len > 128 { return error(shortcut_error) }
	return ShortcutRecording{'recorded', text, action == 3, if action == 3 {
		p.at_ms
	} else {
		i64(0)
	}}
}
