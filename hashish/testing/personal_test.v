module testing

import hashish.internal.model
import hashish.internal.roomplugins
import json2
import os

fn pref_value(wire json2.Any) string {
	return model.render(wire, .canonical)
}

fn test_personal_sign_ins_push_only_their_own_commits_and_restart() ! {
	pin := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-choice.json').to_string())!.as_map()
	assert pin['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	steps := pin['shared']!.as_array()
	assert steps.len == 8
	key := 'pi.chrome.theme'
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{ preferences: true })!
	first := site.client('person', 'leo')!
	other := site.client('person', 'leo')!
	actor := site.client('person', 'pat')!
	worker := site.client('worker', 'leo')!
	reader := first.preference(key)!
	writer := other.preference(key)!
	pat := actor.preference(key)!
	assert first.principal()!.sign_in != other.principal()!.sign_in
	assert reader.current()!.as_map()['value']!.str() == 'system'
	for step in steps {
		row := step.as_map()
		write := row['write']!
		mut ok := true
		if row['kind']!.str() == 'worker' {
			if _ := worker.preference(key) {
				assert false
			} else {
				ok = false
			}
		} else if write is map[string]json2.Any {
			target := if row['person']!.str() == 'pat' { pat } else { writer }
			target.set(write['version']!.int(), write['value']!) or { ok = false }
		}
		assert ok == row['ok']!.bool()
		assert pref_value(reader.current()!) == pref_value(row['leo']!)
		assert pref_value(writer.current()!) == pref_value(row['leo']!)
		assert pref_value(pat.current()!) == pref_value(row['pat']!)
	}
	// A second member and another view of the same person do not
	// share a revision or leak across binding boundaries.
	lang := first.preference('pi.chrome.language')!
	lang.set(1, 'fr')!
	assert reader.current()!.as_map()['value']!.str() == 'dark'
	if _ := writer.held.call(0, {
		'person':  json2.Any('pat')
		'version': 1
		'value':   'light'
	}) {
		assert false
	}
	if _ := first.hold(preference_name, 1, preference_fingerprint(), {
		'key':    json2.Any(key)
		'person': 'pat'
	}) {
		assert false
	}
	assert reader.current()!.as_map()['value']!.str() == 'dark'
	assert pat.current()!.as_map()['value']!.str() == 'light'
	reader.close()!
	if _ := reader.current() {
		assert false
	}
	other.close()
	next := server.restart()!
	defer { next.close() or {} }
	if _ := pat.current() {
		assert false
	}
	if _ := writer.set(1, 'light') {
		assert false
	}
	fresh := next.loopback(ListenerOptions{ preferences: true })!
	reopened := fresh.client('person', 'leo')!
	assert reopened.preference(key)!.current()!.as_map()['value']!.str() == 'dark'
	assert reopened.preference('pi.chrome.language')!.current()!.as_map()['value']!.str() == 'fr'
	assert fresh.client('person', 'pat')!.preference(key)!.current()!.as_map()['value']!.str() == 'light'
	assert next.diagnostics().errors.len == 0
	next.close()!
	assert !os.exists(next.runtime.dirs.root)
	println('Matched eight pinned sign-in and sharing steps with four private clients, then recovered the saved values from SQLite.')
}

fn test_live_panel_rebinds_without_replaying_an_offline_write() ! {
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{ preferences: true })!
	leo := site.client('person', 'leo')!
	other := site.client('person', 'leo')!
	pat := site.client('person', 'pat')!
	key := 'pi.chrome.theme'
	id := model.sha(leo.principal()!.id)
	second := model.sha(pat.principal()!.id)
	panel := roomplugins.preference_panel()
	defer { panel.forget() }
	reader := leo.preference(key)!
	writer := other.preference(key)!
	assert panel.show(id, key, reader.current()!)!.str() == 'system'
	message := panel.prepare(id, key, 'dark')!.as_map()
	reader.set(message['version']!.int(), message['value']!)!
	assert panel.show(id, key, reader.current()!)!.str() == 'dark'
	reader.close()!
	assert panel.show(id, key, none)!.str() == 'dark'
	if _ := panel.prepare(id, key, 'system') { assert false }
	writer.set(1, 'light')!
	assert panel.show(id, key, none)!.str() == 'dark'
	again := leo.preference(key)!
	assert panel.show(id, key, again.current()!)!.str() == 'light'
	assert panel.show(second, key, none)!.str() == 'system'
	if _ := panel.prepare(id, key, 'dark') { assert false }
	private_row := pat.preference(key)!
	assert panel.show(second, key, private_row.current()!)!.str() == 'system'
	assert writer.current()!.as_map()['value']!.str() == 'light'
	private_row.close()!
	writer.close()!
	again.close()!
	println('A disconnected panel refused writes, reloaded the new setting and cleared it on account change.')
}

fn test_preferences_require_opt_in_and_a_valid_declaration() ! {
	off := test_server(Options{})!
	defer { off.close() or {} }
	mut fake := &PreferenceHub{ server: off }
	if _ := off.loopback(ListenerOptions{ objects: [preference_object(mut fake)] }) {
		assert false
	}
	plain := off.loopback(ListenerOptions{})!.client('person', 'leo')!
	if _ := plain.preference('pi.chrome.theme') {
		assert false
	}
	on := test_server(Options{})!
	defer { on.close() or {} }
	client := on.loopback(ListenerOptions{ preferences: true })!.client('person', 'leo')!
	if _ := client.preference('../pi.chrome.theme') {
		assert false
	}
	missing := client.preference('example.unregistered')!
	assert missing.current()!.as_map()['version']!.int() == 0
	if _ := missing.set(1, 'private') {
		assert false
	}
	missing.close()!
	detail := client.preference('pi.transcript.detail')!
	if _ := detail.set(1, 5) {
		assert false
	}
	detail.set(1, 4)!
	assert detail.current()!.as_map()['value']!.int() == 4
	detail.close()!
	assert client.preference('pi.transcript.detail')!.current()!.as_map()['value']!.int() == 4
}
