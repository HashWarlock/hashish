module roomplugins

import hashish.internal.contracts
import hashish.internal.model { strings_any }
import json2

// These are the implemented interactive surfaces. Adding an item requires
// a server-side feature check, a UI and a corresponding catalog entry.
const preference_names = ['pi.search', 'pi.context', 'pi.markdown-documents']

fn preference_name(name string) bool {
	return name in preference_names
}

fn preference_consistent(values map[string]bool) bool {
	return contracts.plugin_preference_pair(values['pi.search'] or { true }, values['pi.context'] or { true })
}

struct PreferenceChange {
	also     []string
	switches map[string]bool
}

// Plan with the whole pinned dependency graph. An unsupported companion
// requires a deliberate port. Never write a subset of a larger proposal.
fn preference_transition(stored map[string]bool, names []string, on bool) !PreferenceChange {
	if !preference_consistent(stored) || !stored.keys().all(preference_name(it))
		|| names.len !in 1 .. 129 || !names.all(preference_name(it)) {
		return error('Invalid plugin selection')
	}
	catalog := bundled()!
	mut targets := []string{}
	for name in names {
		if name !in targets { targets << name }
	}
	proposed := preview(catalog.plugins, Plan{
		base:     catalog.base
		switches: stored
		plugins:  targets
		on:       on
	})
	if proposed.problems.len != 0 || !proposed.also.all(preference_name(it)) {
		return error('Unsupported plugin selection')
	}
	mut switches := stored.clone()
	for name in targets { switches[name] = on }
	for name in proposed.also { switches[name] = on }
	if !preference_consistent(switches) { return error('Inconsistent plugin selection') }
	return PreferenceChange{proposed.also, switches}
}

fn (p Policy) preference_report(product string, record PreferenceRecord, skills map[string]string, status string,
	also []string) json2.Any {
	mut states := []json2.Any{}
	for name in preference_names {
		grant := match name {
			'pi.search' { 'vroom.read' }
			'pi.context' { 'vroom.context' }
			else { 'vroom.write' }
		}
		state := p.selected(name, record.switches)
		available := status != 'unavailable' && grant in skills
		source := if status == 'unavailable' { 'unavailable' } else { state.source }
		on := status != 'unavailable' && p.accessible(name, record.switches, true)
		states << json2.Any({
			'name':      json2.Any(name)
			'on':        on
			'source':    source
			'available': available
		})
	}
	return json2.Any({
		'product':  json2.Any(product)
		'revision': record.revision
		'states':   states
		'status':   status
		'also':     strings_any(also)
		'applied':  status == 'saved'
	})
}

pub fn (p Policy) preference_inventory(root string, product string, user string, skills map[string]string) !json2.Any {
	record := read_preferences(root, product, user)!
	return p.preference_report(product, record, skills, 'inventory', [])
}

// Never make the entire map unavailable due to a private preference error.
// The affected controls stay off until a fresh read succeeds.
pub fn unavailable_preferences(product string) json2.Any {
	return Policy{}.preference_report(product, PreferenceRecord{}, map[string]string{}, 'unavailable', [])
}

pub fn (s Settings) change_preferences(root string, product string, user string, skills map[string]string, expected int,
	names []string, on bool, save bool) !json2.Any {
	s.cell.gate.lock()
	defer { s.cell.gate.unlock() }
	p := s.cell.active
	record := read_preferences(root, product, user)!
	if record.revision != expected { return error(preference_conflict) }
	change := preference_transition(record.switches, names, on)!
	if !p.writable(names, change) { return error('Plugin selection is locked') }
	if contracts.plugin_commit(save, contracts.plugin_revision(record.revision, expected),
		preference_consistent(change.switches), change.also.len) {
		// The store checks the revision again within its write transaction.
		saved := write_preferences(root, product, user, expected, change.switches)!
		return p.preference_report(product, saved, skills, 'saved', [])
	}
	if save && change.also.len == 0 { return error(preference_conflict) }
	status := if change.also.len == 0 { 'consistent' } else { 'needsCompanions' }
	return p.preference_report(product, record, skills, status, change.also)
}

pub fn (p Policy) feature_enabled(root string, product string, user string, name string, granted bool) !bool {
	if !granted || !preference_name(name) { return false }
	state := read_preferences(root, product, user)!
	return contracts.plugin_feature(granted, p.accessible(name, state.switches, granted))
}
