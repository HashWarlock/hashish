module roomcontext

// A host opens a direct handoff only in response to the person's request.
// It never places this control in the tools available to scripts.
import encoding.utf8
import hashish.internal.schema
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field }
import hashish.internal.roomplugins
import json2

const refused = 'Context tools unavailable'
const note_required = 'Pass { text } with a non-blank string of at most 100,000 characters.'
const handing_off = 'Handing off: a new context starts with your text.'
const guidance = 'After a compaction or handoff, earlier details may be out of context but are still stored. In Code Mode, discover the context tools with api("pi__context__tools"). Search and read the original entries you need; don\'t guess from the summary.'

fn text_units(text string) int {
	mut units := 0
	for c in text.runes() { units += if c > 0xffff { 2 } else { 1 } }
	return units
}

pub fn history_section(code_mode bool, names []string) string {
	return if contracts.history_guidance(code_mode, roomplugins.context_search in names, roomplugins.context_read in names) {
		guidance
	} else {
		''
	}
}

fn handoff_note(args json2.Any) !string {
	if args !is map[string]json2.Any || args.as_map().len != 1 { return error(note_required) }
	value := field(args.as_map(), 'text')
	if value !is string { return error(note_required) }
	if value.len > 400000 || !utf8.validate_str(value) {
		return error(note_required)
	}
	nonblank := !schema.catalog_blank(value)
	if !contracts.history_handoff(true, true, true, nonblank, text_units(value)) {
		return error(note_required)
	}
	return value
}

pub fn handoff(offer roomplugins.ToolOffer, requested fn () bool) !durable.TurnTool {
	offer.context_scope()!
	offer.check('handoff')!
	return durable.TurnTool{
		name:        'handoff'
		binding:     offer.binding()
		version:     1
		handoff:     true
		replay_safe: true
		available:   fn [offer, requested] () bool {
			offer.check('handoff') or { return false }
			return requested()
		}
		accept:      fn (args json2.Any) bool {
			handoff_note(args) or { return false }
			return true
		}
		execute:     fn [offer, requested] (_ string, args json2.Any) !json2.Any {
			text := handoff_note(args)!
			offer.check('handoff')!
			if !contracts.history_handoff(true, requested(), true, true, text_units(text)) {
				return error(refused)
			}
			offer.check('handoff')!
			return {
				'text':    json2.Any(handing_off)
				'handoff': text
			}
		}
	}
}

// Cards contain no arguments, handoff note or tool output. Completed and
// failed attempts have the same neutral label.
pub fn card(name string, running bool) !json2.Any {
	kind, verb := match name {
		roomplugins.context_search {
			'search', if running {
				'Searching conversation history'
			} else {
				'Searched conversation history'
			}
		}
		roomplugins.context_read {
			'read', if running {
				'Reading conversation history'
			} else {
				'Read conversation history'
			}
		}
		'handoff' { 'agent', if running { 'Handing off context' } else { 'Context handoff' } }
		else { return error(refused) }
	}
	return {
		'kind': json2.Any(kind)
		'verb': verb
	}
}
