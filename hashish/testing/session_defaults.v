module testing

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model

// A stored machine spelling. Only an explicit SessionMachines adapter
// can place a typed path or create a session scratch directory.
pub struct SessionLocation {
pub:
	machine string
	folder  string
}

pub struct AgentModel {
pub:
	provider string
	model    string
	thinking string
}

pub struct SessionDefaults {
pub:
	known    bool
	ended    bool
	main     string
	model    AgentModel
	location ?SessionLocation
}

fn placed_segments(parts []string) bool {
	return parts.all(it !in ['', '.', '..'])
}

// Check the same joined spelling on every OS, including a share's
// required trailing slash at its root. Never normalize an invalid input.
fn (l SessionLocation) valid() bool {
	path := l.folder
	if !label(l.machine) || path.len !in 1 .. 4097 || path.contains_u8(0) || !utf8.validate_str(path) {
		return false
	}
	if path[0] == `/` {
		return path == '/' || placed_segments(path[1..].split('/'))
	}
	if path.contains('/') { return false }
	if path.len >= 3 && path[0].is_letter() && path[1..3] == ':\\' {
		return path.len == 3 || placed_segments(path[3..].split('\\'))
	}
	if !path.starts_with('\\\\') { return false }
	parts := path[2..].split('\\')
	if parts.len < 3 || parts[0] == '?' || !placed_segments(parts[..2]) { return false }
	return (parts.len == 3 && parts[2] == '') || placed_segments(parts[2..])
}

// Read a detached snapshot. A followed worker must first observe the
// owner’s settings. An ended worker reports its last choices as ended.
pub fn (h Harness) session_defaults() !SessionDefaults {
	w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	if w.closing || w.flight != none || !w.server.live() { return error(unavailable) }
	if !w.agent.enabled {
		return SessionDefaults{true, false, '1', AgentModel{'model', 'faux-1', 'off'}, w.agent.place}
	}
	s := w.agent.current.settings
	if !s.known { return error(unavailable) }
	return SessionDefaults{true, s.ended, s.main, AgentModel{'model', s.model, w.agent.current.thinking}, w.agent.place}
}

// Only the test model provider may be selected here. The scripted
// fixture cannot run a thinking model. A switch away from faux-1 blocks
// requests until the owner restores a supported choice.
pub fn (s Host) agent_model(h Harness, expected int, choice AgentModel) !int {
	valid := choice.provider == 'model' && model.valid_thinking_level(choice.thinking)
		&& (choice.model == 'faux-thinking' || (choice.model == 'faux-1' && choice.thinking == 'off'))
	return s.edit_defaults(h, expected, choice, none, valid)!
}

// A missing location clears the default. This grants no file access.
pub fn (s Host) agent_location(h Harness, expected int, location ?SessionLocation) !int {
	if place := location {
		if !place.valid() { return error(unavailable) }
	}
	return s.edit_defaults(h, expected, none, location, true)!
}

fn (s Host) edit_defaults(h Harness, expected int, choice ?AgentModel, location ?SessionLocation, valid bool) !int {
	mut w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	state := w.agent.current
	mode := contracts.fixture_agent_publish(s.instance.live(), s.instance.identity == w.server.identity,
		w.agent.enabled, state.settings.ended, w.closing || w.flight != none, w.agent.version, expected)
	if !contracts.fixture_agent_edit(mode, state.settings.known, valid) { return error(unavailable) }
	if selected := choice {
		w.agent.current = AgentSnapshot{
			...state
			thinking: selected.thinking
			settings: AgentSettings{ ...state.settings, model: selected.model }
		}
	} else {
		w.agent.place = location
	}
	w.agent.version++
	w.agent.signal()
	return w.agent.version
}
