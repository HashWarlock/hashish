module roomterminal

// Roam terminals/keyboard-input.ts and typed-change.ts (MIT, docs/vroom/PI-LICENSE).
// The UI supplies the field after each edit, including IME corrections.
import encoding.utf8
import hashish.internal.contracts

pub struct TerminalEvent {
pub:
	kind        string
	key         string
	code        string
	value       string
	input_type  string
	start       int // selection offsets in UTF-16 units
	end         int
	key_code    int
	ctrl        bool
	alt         bool
	shift       bool
	meta        bool
	apple       bool
	command     bool
	composing   bool
	focused     bool
	application bool
	bracketed   bool
}

pub struct TerminalInputResult {
pub:
	handled bool // suppress the field's default action
	clear   bool // reset its value and cursor
	sent    int
}

struct KeyboardEdit {
	handled bool
	clear   bool
	data    []u8
}

struct TerminalKeyboard {
mut:
	typed     string
	composing bool
	ctrl      bool
	alt       bool
}

fn (mut k TerminalKeyboard) take() (bool, bool) {
	ctrl, alt := k.ctrl, k.alt
	k.ctrl, k.alt = false, false
	return ctrl, alt
}

fn (mut k TerminalKeyboard) key(key string, ctrl bool, alt bool, shift bool, app bool,
	row bool) KeyboardEdit {
	data := terminal_key_bytes(key, ctrl, alt, shift, app)
	if !row && data.len == 0 { return KeyboardEdit{} }
	k.typed = ''
	return KeyboardEdit{ handled: true, clear: true, data: data.bytes() }
}

// Return the number of scalars after a collapsed UTF-16 cursor. A
// selection within a surrogate pair cannot name an edit boundary.
fn terminal_suffix(text string, at int) int {
	mut units := 0
	mut count := 0
	for ch in text.runes() {
		if units >= at { count++ }
		if ch > 0xffff {
			if units + 1 == at { return -1 }
			units++
		}
		units++
	}
	return if at < 0 || at > units { -1 } else { count }
}

fn (mut k TerminalKeyboard) change(value string) !KeyboardEdit {
	before := k.typed.runes()
	after := value.runes()
	mut same := 0
	mut units := 0
	for i, ch in after {
		if (ch < 32 && ch !in [`\n`, `\r`, `\t`]) || (ch >= 127 && ch <= 159) {
			return error(terminal_unavailable)
		}
		units += if ch > 0xffff { 2 } else { 1 }
		if i == same && i < before.len && before[i] == ch { same++ }
	}
	deleted := before.len - same
	inserted := after[same..].string().replace('\r\n', '\r').replace('\n', '\r')
	mut encoded := ''
	if inserted.len > 0 {
		ctrl, alt := k.take()
		if (ctrl || alt) && inserted.runes().len == 1 {
			encoded = terminal_key_bytes(inserted, ctrl, alt, false, false)
		}
	}
	payload := if encoded.len > 0 { encoded } else { inserted }
	if !contracts.terminal_repeat(deleted, 1, payload.len) { return error(terminal_unavailable) }
	clear := contracts.terminal_clear(encoded.len > 0, inserted.contains('\r'), k.composing, units)
	k.typed = if clear { '' } else { value }
	return KeyboardEdit{ clear: clear, data: ('\x7f'.repeat(deleted) + payload).bytes() }
}

fn (mut k TerminalKeyboard) edit(e TerminalEvent) !KeyboardEdit {
	if e.value.len > 65536 || e.key.len > 64 || e.code.len > 64 || e.input_type.len > 64
		|| !utf8.validate_str(e.value) || !utf8.validate_str(e.key) {
		return error(terminal_unavailable)
	}
	match e.kind {
		'focus' {
			k.typed = ''
			return KeyboardEdit{ clear: true }
		}
		'modifiers' { k.ctrl, k.alt = e.ctrl, e.alt }
		'compositionstart' { k.composing = true }
		'input', 'compositionend' {
			if e.kind == 'compositionend' { k.composing = false }
			return k.change(e.value)!
		}
		'paste' {
			if e.bracketed && e.value.len > 65524 { return error(terminal_unavailable) }
			k.typed = ''
			return KeyboardEdit{ handled: true, clear: true, data: terminal_paste(e.value, e.bracketed) }
		}
		'caret' {
			if e.focused && !k.composing && e.value == k.typed && e.start == e.end {
				left := terminal_suffix(e.value, e.end)
				if left <= 0 { return KeyboardEdit{} }
				move := terminal_key_bytes('ArrowLeft', false, false, false, e.application)
				if !contracts.terminal_repeat(left, move.len, 0) {
					return error(terminal_unavailable)
				}
				k.typed = ''
				return KeyboardEdit{ clear: true, data: move.repeat(left).bytes() }
			}
		}
		'key' { return k.key(e.key, e.ctrl, e.alt, e.shift, e.application, true) }
		'keydown' {
			ime := e.composing || e.key_code == 229 || e.key in ['Dead', 'Unidentified']
			shortcut := e.meta || (e.ctrl && e.shift && e.code in ['KeyC', 'KeyV'])
			modifier := e.key in ['Shift', 'Control', 'Alt', 'Meta', 'CapsLock', 'AltGraph']
			named := e.key.len > 0 && (e.key.runes().len > 1 || e.key.runes()[0] > 0xffff)
			ctrl := e.ctrl || k.ctrl
			alt := (e.alt && (!e.apple || named)) || k.alt
			route := contracts.terminal_key_event(ime, shortcut, modifier, named, ctrl, alt, e.command)
			if route != 0 { k.take() }
			if route == 2 { return k.key(e.key, ctrl, alt, e.shift, e.application, false) }
		}
		'beforeinput' {
			match e.input_type {
				'insertLineBreak', 'insertParagraph' {
					ctrl, alt := k.take()
					return k.key('Enter', ctrl, alt, false, false, true)
				}
				'deleteContentBackward' {
					if e.start == 0 && e.end == 0 {
						return k.key('Backspace', false, false, false, false, true)
					}
				}
				'historyUndo', 'historyRedo' { return KeyboardEdit{ handled: true } }
				else {}
			}
		}
		else { return error(terminal_unavailable) }
	}
	return KeyboardEdit{}
}
