module roomplugins

import hashish.internal.contracts
import hashish.internal.model { field, str_field, strings_any }
import json2
import sync

// One cell per service, shared by its portfolio and existing browser
// connections. Readers keep an immutable snapshot. A save and an apply
// cannot interleave between checking the locks and writing the database.
pub struct Settings {
	cell &SelectionCell = &SelectionCell{}
}

struct SelectionCell {
	gate &sync.Mutex = sync.new_mutex()
mut:
	active Policy
}

pub fn settings(initial Policy) Settings {
	return Settings{cell: &SelectionCell{active: initial}}
}

pub fn (s Settings) snapshot() Policy {
	s.cell.gate.lock()
	defer { s.cell.gate.unlock() }
	return s.cell.active
}

pub fn (s Settings) replace(candidate Policy, authorized bool) bool {
	mut cell := s.cell
	cell.gate.lock()
	defer { cell.gate.unlock() }
	changed := candidate.locks != cell.active.locks || candidate.issues != cell.active.issues
		|| candidate.waiting != cell.active.waiting
	if !contracts.apply_swap(authorized, candidate.device == cell.active.device, changed) {
		return false
	}
	cell.active = candidate
	return true
}

fn (p Policy) selected(name string, stored map[string]bool) State {
	if locked := p.locks[name] { return locked }
	if value := stored[name] { return State{name: name, on: value, source: 'app'} }
	return State{name: name, on: true, source: 'default'}
}

fn (p Policy) accessible(name string, stored map[string]bool, granted bool) bool {
	return contracts.policy_access(granted, p.selected(name, stored).on, name == 'pi.context',
		p.selected('pi.search', stored).on)
}

// The grouped layout is a workspace surface. A file or device policy
// can withdraw it independently of access to the basic dashboard.
pub fn (p Policy) grouped_panes(granted bool) bool {
	return p.accessible('pi.layout', map[string]bool{}, granted)
}

fn (p Policy) writable(names []string, change PreferenceChange) bool {
	locked := names.any(it in p.locks) || change.also.any(it in p.locks)
	compatible := !names.any(it in ['pi.search', 'pi.context']) ||
		contracts.plugin_preference_pair(p.selected('pi.search', change.switches).on,
			p.selected('pi.context', change.switches).on)
	return contracts.policy_write(locked, compatible, preference_consistent(change.switches))
}

// The CLI receives an already-authorized interactive inventory. Show the
// selection for all pinned manifests, with explicit origins for the
// switch layer. No local paths or user-provided names appear in reports.
pub fn (p Policy) describe(inventory json2.Any) !json2.Any {
	catalog := bundled()!
	mut rows := []json2.Any{}
	mut issues := []json2.Any{}
	app := field(inventory.as_map(), 'states').as_array()
	for plugin in catalog.plugins {
		mut state := State{name: plugin.name, on: plugin.default_on, source: 'default'}
		if forced := p.locks[plugin.name] {
			state = forced
		} else {
			for item in app {
				row := item.as_map()
				if str_field(row, 'name') == plugin.name && str_field(row, 'source') == 'app' {
					state = State{name: plugin.name, on: field(row, 'on').bool(), source: 'app'}
				}
			}
		}
		origin := match state.source {
			'admin' { '/plugins/required' }
			'denied' { '/plugins/deny' }
			'file' { if state.on { '/plugins/on' } else { '/plugins/off' } }
			'required_by' { state.parent }
			else { state.source }
		}
		rows << json2.Any({
			'name':        json2.Any(state.name)
			'on':          state.on
			'source':      state.source
			'origin':      origin
			'interactive': preference_name(state.name)
		})
	}
	for issue in p.issues {
		issues << json2.Any({'at': json2.Any(issue.at), 'text': issue.text})
	}
	return json2.Any({
		'product':  field(inventory.as_map(), 'product')
		'revision': field(inventory.as_map(), 'revision')
		'states':   rows
		'rejected': issues
		'waiting': strings_any(p.waiting)
	})
}
