module roomplugins

// Pi apps/roam/plugins/preferences/choice.tsx (MIT, docs/vroom/PI-LICENSE).
// One instance per mounted row and person. Answers never mutate the
// displayed value. Only an authoritative observation can do that.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.schema { schema_integer }
import json2
import sync

@[heap]
struct ChoiceRow {
	gate    &sync.Mutex = sync.new_mutex()
	options map[string]json2.Any
	text    bool
mut:
	value     json2.Any = json2.null
	connected bool
	picked    string
	serial    i64
	pending   map[i64]bool
	refusal   string
}

@[noinit]
pub struct PreferenceChoice {
	row &ChoiceRow
}

@[noinit]
pub struct PreferencePick {
	row &ChoiceRow
	id  i64
pub:
	value json2.Any
}

pub struct ChoiceView {
pub:
	value     json2.Any
	connected bool
	pending   int
	refusal   string
}

fn option_text(value json2.Any, text bool) !string {
	if text {
		if value !is string { return error(personal_invalid) }
		label := value.str()
		if label.len > 4096 || label.contains_u8(0) || !utf8.validate_str(label) {
			return error(personal_invalid)
		}
		return label
	}
	n, bad := schema_integer(value)
	if bad != 0 || n < -9007199254740991 || n > 9007199254740991 { return error(personal_invalid) }
	return n.str()
}

// Native Vroom menus accept text (including "") or safe integer
// values. A null selection means the placeholder, never a menu item.
pub fn preference_choice(options []json2.Any, initial json2.Any) !PreferenceChoice {
	if options.len < 1 || options.len > 256 { return error(personal_invalid) }
	text := options[0] is string
	mut table := map[string]json2.Any{}
	for item in options {
		key := option_text(item, text)!
		if key in table { return error(personal_invalid) }
		table[key] = item
	}
	if initial !is json2.Null { option_text(initial, text)! }
	return PreferenceChoice{&ChoiceRow{ options: table, text: text, value: initial, connected: true }}
}

pub fn (choice PreferenceChoice) view() ChoiceView {
	row := choice.row
	row.gate.lock()
	defer { row.gate.unlock() }
	return ChoiceView{row.value, row.connected, row.pending.len, row.refusal}
}

// A transient disconnect keeps the last known value but cannot save.
// Create a fresh row when the person or preference key changes.
pub fn (choice PreferenceChoice) observe(connected bool, current json2.Any) ! {
	mut row := choice.row
	if connected && current !is json2.Null { option_text(current, row.text)! }
	row.gate.lock()
	defer { row.gate.unlock() }
	row.connected = connected
	if connected { row.value = current }
}

pub fn (choice PreferenceChoice) pick(text string) ?PreferencePick {
	mut row := choice.row
	row.gate.lock()
	defer { row.gate.unlock() }
	shown := row.value !is json2.Null && (option_text(row.value, row.text) or { return none }) == text
	change := contracts.preference_change(row.pending.len, shown, row.picked == text)
	ticket := contracts.preference_pick(row.connected, text in row.options, change, row.pending.len, row.serial)
	if ticket == 0 { return none }
	next := row.options[text] or { return none }
	row.serial = ticket
	row.pending[ticket] = true
	row.picked = text
	row.refusal = ''
	return PreferencePick{row, ticket, next}
}

// Return false for a foreign or already settled request. The public
// refusal is empty on success. Earlier completions retire silently.
pub fn (choice PreferenceChoice) settle(pick PreferencePick, refusal string) bool {
	mut row := choice.row
	row.gate.lock()
	defer { row.gate.unlock() }
	action := contracts.preference_answer(row == pick.row, pick.id in row.pending, pick.id, row.serial)
	if action == 0 { return false }
	row.pending.delete(pick.id)
	if action == 2 {
		row.refusal = if refusal.len <= 1024 && utf8.validate_str(refusal) && !refusal.contains_u8(0) {
			refusal
		} else {
			'Could not save preference.'
		}
	}
	return true
}
