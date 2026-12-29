module dashboard

import hashish.internal.contracts

// Supply the engine's ordered global catalog, including the visibility
// and source of each contribution. Empty cell id denotes the provider slot.
pub struct HomeItem {
pub:
	id string
	kind string
	defaults bool
	admitted bool
	hidden bool
	provider bool
	managed bool // also true for an MCP server with unresolved source
}

pub struct HomeFloor {
pub:
	columns int
	cells []string
	providers []string
}

pub fn home_floor(items []HomeItem) !HomeFloor {
	if items.len > 4096 { return error('Home catalog too large') }
	mut plugins := map[string]bool{}
	mut ids := map[string]bool{}
	mut providers := []string{}
	for item in items {
		if !item.admitted || item.hidden { continue }
		if item.id.len !in 1 .. 257 || item.id.contains('\x00') || item.id in ids
			|| item.kind.len > 256 || !item.kind.contains('.') || item.kind.starts_with('.')
			|| item.kind.ends_with('.') || item.kind.contains('\x00') {
			return error('Invalid Home contribution')
		}
		ids[item.id] = true
		if item.provider {
			plugins[item.kind.all_before_last('.')] = true
			providers << item.id
		}
	}
	mut defaults := ''
	mut rest := []string{}
	for row in items {
		if !contracts.home_item(row.admitted, row.hidden, row.provider, row.kind == 'pi.radius.account',
			row.kind.all_before_last('.') in plugins, row.managed) { continue }
		if row.defaults && defaults == '' { defaults = row.id } else { rest << row.id }
	}
	count := rest.len + 1 + int(defaults != '')
	columns := if (7 - count % 7) % 7 < (6 - count % 6) % 6 { 7 } else { 6 }
	slot := if count < columns { count - 1 } else { columns - 1 }
	at := if defaults == '' { -1 } else { contracts.home_defaults(count,columns) }
	mut cells := []string{cap: count}
	mut next := 0
	for i in 0 .. count {
		if i == slot { cells << '' }
		else if i == at { cells << defaults }
		else { cells << rest[next]; next++ }
	}
	return HomeFloor{columns, cells, providers}
}

const coding_steps = ['things','provider','machine','defaults','tools','agents','skills','places',
	'session','agent','make','anywhere']

pub enum TourFact {
	loading
	missing
	present
}

pub struct TourFacts {
pub:
	provider TourFact
	model TourFact
	session TourFact
	agent TourFact
}

pub struct TourStep {
pub:
	id string
	state string
	previous string
	next string
	blocked_by string
	waiting bool
	thing bool
	talks bool
}

pub struct TourRoute {
pub:
	start bool
	step string
}

pub fn tour_route(parts []string) !TourRoute {
	if parts.len == 0 { return TourRoute{start:true} }
	if parts.len > 2 || parts[0] != 'coding' || (parts.len == 2 && parts[1] !in coding_steps) {
		return error('Unknown tour location')
	}
	return TourRoute{step: if parts.len == 2 { parts[1] } else { '' }}
}

pub fn (r TourRoute) segments() ![]string {
	if r.start && r.step == '' { return []string{} }
	if !r.start && r.step == '' { return ['coding'] }
	if !r.start && r.step in coding_steps { return ['coding',r.step] }
	return error('Unknown tour location')
}

fn (f TourFacts) fact(step string) TourFact {
	return match step {
		'provider' { f.provider }
		'defaults' { f.model }
		'session' { f.session }
		'agent' { f.agent }
		else { TourFact.present }
	}
}

fn (f TourFacts) state(step string, current string) string {
	if step in ['machine','tools','agents','skills'] { return 'set-up' }
	if step !in ['make','anywhere'] {
		match f.fact(step) {
			.loading { return 'loading' }
			.present { return 'done' }
			.missing {}
		}
	}
	if step in ['agent','make','anywhere'] {
		if f.session == .loading { return 'loading' }
		if f.session == .missing { return 'not-yet' }
	}
	return if step == current { 'now' } else { 'open' }
}

// Until the first unresolved prerequisite is known, no later gate may
// redirect the user. The current step's own Next gate is independent.
pub fn tour_steps(current string, facts TourFacts) ![]TourStep {
	if current !in coding_steps { return error('Unknown tour step') }
	mut result := []TourStep{}
	mut blocked := ''
	mut reading := false
	for i, step in coding_steps {
		second := if step == 'provider' { facts.model } else { TourFact.present }
		gate := contracts.tour_gate(int(facts.fact(step)), int(second))
		result << TourStep{
			id: step
			state: facts.state(step, current)
			previous: if i > 0 { coding_steps[i-1] } else { '' }
			next: if i+1 < coding_steps.len { coding_steps[i+1] } else { '' }
			blocked_by: blocked
			waiting: gate != 2
			thing: step in ['provider','machine','defaults','tools','agents','skills','agent']
			talks: step in ['make','anywhere']
		}
		if blocked == '' && !reading {
			if gate == 0 { reading = true }
			if gate == 1 { blocked = step }
		}
	}
	return result
}
