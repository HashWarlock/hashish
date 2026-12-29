module roomplugins

// Pi apps/roam/plugins/preferences/contract.web.ts (MIT, docs/vroom/PI-LICENSE).
// Each mounted setting keeps its own last observation. A temporary loss
// of the provider permits display only. Authorization is still a server
// decision, and the host must clear the panel on sign-out or revocation.
import hashish.internal.contracts
import hashish.internal.model { field, valid_principal }
import hashish.internal.schema { schema_integer }
import json2
import sync

@[heap]
struct PanelState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	person        string
	last_key      string
	last_value    json2.Any = json2.null
	connected_key string
}

@[noinit]
pub struct PreferencePanel {
	state &PanelState
}

pub fn preference_panel() PreferencePanel {
	return PreferencePanel{&PanelState{}}
}

fn (mut s PanelState) clear() {
	s.person = ''
	s.last_key = ''
	s.last_value = json2.null
	s.connected_key = ''
}

// Clear all aliases, including the ability to prepare a write.
pub fn (p PreferencePanel) forget() {
	mut s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.clear()
}

// Supply a host-bound principal, a registered key and either the current
// {version,value} from the provider or none during a transient disconnect.
pub fn (p PreferencePanel) show(principal string, key string, current ?json2.Any) !json2.Any {
	mut s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.connected_key = ''
	if principal != s.person { s.clear() }
	declaration := personal_lookup(key, personal_definitions())
	source := contracts.personal_display(valid_principal(principal), declaration != none,
		current != none, principal == s.person, key == s.last_key)
	if source < 0 {
		s.clear()
		return error(personal_invalid)
	}
	d := declaration or { return error(personal_invalid) }
	if source == 0 { return d.fallback }
	if source == 1 { return s.last_value }
	wire := current or { return error(personal_invalid) }
	fields := wire.as_map()
	if wire !is map[string]json2.Any || fields.len != 2 || 'version' !in fields || 'value' !in fields {
		s.clear()
		return error(personal_invalid)
	}
	version, outside := schema_integer(field(fields, 'version'))
	s.person = principal
	s.connected_key = key
	s.last_key = key
	s.last_value = d.wire(if outside == 0 { version } else { i64(0) }, field(fields, 'value'))
	return s.last_value
}

// A successful preparation does not change the displayed value or save
// anything. Only the authenticated provider may accept the request.
pub fn (p PreferencePanel) prepare(principal string, key string, next json2.Any) !json2.Any {
	s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	d := personal_lookup(key, personal_definitions()) or { return error(personal_invalid) }
	if !contracts.personal_submission(s.connected_key != '', principal == s.person,
		key == s.connected_key, d.accepts(next)) {
		return error(personal_invalid)
	}
	return {
		'version': json2.Any(d.version)
		'value':   next
	}
}
