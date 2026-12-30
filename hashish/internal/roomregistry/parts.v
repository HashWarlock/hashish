module roomregistry

// Session and composer composition from Pi (MIT, docs/vroom/PI-LICENSE).
// The reference names a native host binding. Only data enters Chord.
import hashish.internal.contracts
import json2

pub struct Control {
pub:
	slot         string
	placement    string
	opens        string
	tabs         string
	keep_mounted bool
	character    string
	position     string
	spaces       int // 0 for absent or false, -1 for true, positive for a limit
}

pub struct PartReport {
pub:
	message string
	plugins []string
}

pub struct PartLayout {
pub mut:
	header  []string
	side    []string
	menu    []string
	reports []PartReport
}

fn valid_control(kind Kind, c Control) bool {
	if kind !in [.session_parts, .composer_parts] { return c == Control{} }
	if kind == .session_parts {
		if c.slot == 'header' { return c == Control{ slot: 'header' } }
		return c.slot == 'side' && c.placement in ['', 'beside', 'below', 'grouped']
			&& c.opens in ['', 'open', 'menu'] && c.tabs in ['', 'one', 'each']
			&& c.character == '' && c.position == '' && c.spaces == 0
	}
	if c.slot in ['controls', 'footer', 'below', 'attach'] {
		return c == Control{ slot: c.slot }
	}
	return c.slot == 'suggestions' && c.character.len in 1 .. 5 && c.character.runes().len == 1
		&& c.character.runes()[0] > 32 && c.character.runes()[0] != 127
		&& c.character.runes().string() == c.character && c.position in ['', 'word-start', 'start']
		&& c.spaces >= -1 && c.placement == '' && c.opens == '' && c.tabs == '' && !c.keep_mounted
}

// Resolve defaults before approval so every later check sees the very
// same descriptor as the native implementation.
fn prepared_items(kind Kind, items []Item) []Item {
	mut result := []Item{cap: items.len}
	if kind !in [.session_parts, .composer_parts] { return copy_items(items) }
	for item in items {
		c := item.control
		if c.slot == 'side' {
			result << Item{ ...item, keys: item.keys.clone(), control: Control{
				...c
				placement: if c.placement == '' { 'beside' } else { c.placement }
				opens: if c.opens == '' { 'menu' } else { c.opens }
				tabs: if c.tabs == '' { 'one' } else { c.tabs }
			} }
		} else if c.slot == 'suggestions' && c.position == '' {
			result << Item{ ...item, keys: item.keys.clone(), control: Control{ ...c, position: 'word-start' } }
		} else { result << Item{ ...item, keys: item.keys.clone() } }
	}
	return result
}

fn (mut view View) report_part(first Entry, other Entry, message string) {
	view.conflict(other.item.key, first, other)
	view.parts.reports << PartReport{message, [first.owner.plugin, other.owner.plugin]}
}

fn (mut view View) controls(kind Kind, rows []Entry) {
	mut owners := map[string]Entry{}
	mut unique := []Entry{cap: rows.len}
	for row in rows {
		key := row.item.key
		if contracts.transcript_conflict(key in owners, false, false, false) == 1 {
			view.report_part(owners[key], row, '"${key}" is contributed twice')
			continue
		}
		owners[key] = row
		unique << row
	}
	mut triggers := map[string]Entry{}
	for row in unique {
		key := row.item.key
		c := row.item.control
		if c.slot == 'suggestions' {
			if first := triggers[c.character] {
				old := first.item.control
				if contracts.transcript_conflict(false, true, old.position == c.position,
					old.spaces == c.spaces) == 2 {
					view.report_part(first, row, 'composer part ${key} triggers on "${c.character}" as ${first.item.key} does, otherwise')
					continue
				}
			} else {
				triggers[c.character] = row
			}
		}
		view.entries << row
		if c.slot == 'header' { view.parts.header << key }
		if c.slot == 'side' { view.parts.side << key }
		if contracts.transcript_menu(kind == .session_parts, c.slot == 'side', c.opens == 'menu') {
			view.parts.menu << key
		}
	}
}

// Require an exact current winner. The normal invocation path rechecks
// authorization before the callback and before releasing its result.
pub fn (r Registry) control(entry Entry, run fn (Entry) !json2.Any) !json2.Any {
	kind := r.core.scope.kind
	view := r.read()!
	if !contracts.transcript_control(kind == .session_parts, kind == .composer_parts,
		entry.ticket > 0, view.entries.any(it == entry)) {
		return error(refused)
	}
	return r.invoke_entry(entry, run)
}
