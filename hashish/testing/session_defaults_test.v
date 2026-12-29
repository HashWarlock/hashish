module testing

import json2

struct FolderSpelling {
	folder string
	valid  bool
}

struct PinnedSessionDefaults {
	revision string
	spelling []FolderSpelling
	defaults []SessionDefaults
	writes   []AgentModel
}

fn pinned_settings() !PinnedSessionDefaults {
	pin := json2.decode[PinnedSessionDefaults]($embed_file('testdata/pi-session-defaults.json').to_string(),
		strict: true
	)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.spelling.len == 29 && pin.defaults.len == 10 && pin.writes.len == 3
	return pin
}

fn test_fixture_start_locations_match_pi_and_survive_reopen() ! {
	pin := pinned_settings()!
	server := test_server(Options{ plugins: [test_model_provider()] })!
	defer { server.close() or {} }
	for row in pin.spelling {
		location := SessionLocation{'desk', row.folder}
		assert location.valid() == row.valid, row.folder
		if !row.valid {
			if h := test_harness(server, HarnessOptions{ location: location }) {
				h.close()!
				assert false
			}
		}
	}
	assert !SessionLocation{'', '/work'}.valid()
	assert !SessionLocation{'desk', '/' + 'a'.repeat(4096)}.valid()
	assert SessionLocation{'desk', '/' + 'a'.repeat(4095)}.valid()
	for want in pin.defaults {
		h := test_harness(server, HarnessOptions{ location: want.location })!
		assert h.session == h.workspace
		assert h.session_defaults()! == want
		if _ := server.agent_location(h, 0, none) { assert false }
		h.restart()!
		assert h.session_defaults()! == want
		h.close()!
		if _ := h.session_defaults() { assert false }
	}
	println('Session starts | 29 folder spellings and 10 initial settings match Pi before and after restart')
}

fn test_owner_changes_cannot_leak_over_wrong_worker_or_stale_settings() ! {
	pin := pinned_settings()!
	server := test_server(Options{ plugins: [test_model_provider()] })!
	defer { server.close() or {} }
	other := test_server(Options{ plugins: [test_model_provider()] })!
	defer { other.close() or {} }
	h := test_harness(server, HarnessOptions{ follow_agent: true })!
	defer { h.close() or {} }
	if _ := h.session_defaults() { assert false }
	if _ := server.agent_model(h, 0, pin.writes[0]) { assert false }
	frame := AgentFrame{ main: '1', model: 'faux-1', choices: [ConversationChoice{ conversation: '2', model: 'faux-1' }] }
	assert server.publish_agent(h, 0, frame)! == 1
	assert h.session_defaults()! == pin.defaults[0]
	if _ := other.agent_model(h, 1, pin.writes[1]) { assert false }
	if _ := other.agent_location(h, 1, pin.defaults[1].location) { assert false }
	if _ := server.agent_location(h, 1, SessionLocation{'desk', '/work/..'}) { assert false }
	for invalid in [
		AgentModel{'external', 'faux-1', 'off'},
		AgentModel{'model', 'missing', 'off'},
		AgentModel{'model', 'faux-1', 'high'},
		AgentModel{'model', 'faux-thinking', 'other'},
	] {
		if _ := server.agent_model(h, 1, invalid) { assert false }
	}
	assert server.agent_model(h, 1, pin.writes[0])! == 2
	assert server.agent_location(h, 2, pin.defaults[2].location)! == 3
	assert h.session_defaults()! == pin.defaults[2]
	if _ := server.agent_model(h, 2, pin.writes[1]) { assert false }
	assert server.agent_model(h, 3, pin.writes[1])! == 4
	changed := SessionDefaults{ ...pin.defaults[2], model: pin.writes[1] }
	assert h.session_defaults()! == changed
	assert h.agent_settings()!.conversations['2']!.model == 'faux-1'
	h.respond(['Reviewed'])!
	if _ := h.ask('blocked') { assert false }
	h.restart()!
	assert h.session_defaults()! == changed
	if _ := h.ask('still blocked') { assert false }
	assert server.agent_model(h, 4, pin.writes[2])! == 5
	assert h.ask('review')! == 'Reviewed'
	assert server.agent_location(h, 5, none)! == 6
	assert h.session_defaults()! == pin.defaults[0]
	assert server.end_agent(h, 6)! == 7
	assert h.session_defaults()!.ended
	if _ := server.agent_location(h, 7, pin.defaults[1].location) { assert false }
	if _ := server.agent_model(h, 7, pin.writes[0]) { assert false }
	assert server.publish_agent(h, 7, frame)! == 8
	if _ := server.agent_model(h, 8, pin.writes[1]) { assert false }
	h.restart()!
	assert h.session_defaults()! == pin.defaults[0]
	println('Model settings | 3 Pi writes, separate conversations, owner checks, stale edits and restart passed')
}
