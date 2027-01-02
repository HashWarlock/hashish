module testing

import hashish.internal.model
import hashish.internal.roomplugins
import hashish.internal.roomregistry
import json2
import os
import time

fn test_command_keys_live_roles_drop_ins_and_private_preference_restart() ! {
	server := test_server(Options{})!
	defer { server.close() or {} }
	lost := chan bool{cap: 1}
	admin := server.runtime.dirs.home
	objects := server.command_keys(admin, fn [lost] (actor Actor) KeyPermission {
		return KeyPermission{actor.id != 'removed', actor.id == 'anna' && lost.len == 0, 1,
			time.now().unix_milli() + 60000}
	})!
	site := server.loopback(ListenerOptions{objects: objects, preferences: true})!
	owner := site.client('person', 'anna')!
	member := site.client('person', 'leo')!
	guest := site.client('person', 'removed')!
	worker := site.client('worker', 'anna')!
	if _ := member.command_keys_file() { assert false } else { assert err.msg() == 'forbidden' }
	if _ := guest.command_keys() { assert false }
	if _ := worker.command_keys() { assert false }
	if _ := worker.command_keys_file() { assert false }
	if _ := member.hold(status_object, 1, keys_fingerprint(status_object), {'person': json2.Any('anna')}) {
		assert false
	}
	settings := member.command_keys()!
	status := owner.command_keys_file()!
	assert settings.current()!.as_map()['admin']!.as_map().len == 0
	path := os.join_path(server.runtime.dirs.config, 'keybindings.json')
	os.write_file(path, '{"open":{"add":[{"key":"mod+t","args":"fixture-only"}]}}')!
	shared := settings.current()!
	assert model.encode(shared).contains('fixture-only')
	assert !model.encode(shared).contains('keybindings.json')
	assert !model.encode(status.current()!).contains('fixture-only')
	assert model.encode(status.current()!).contains('mod+t (with args)')
	os.write_file(path, '[]')!
	assert model.encode(settings.current()!) == model.encode(shared)
	assert status.current()!.as_map()['layers']!.as_map()['pi']!.as_map()['kept']!.bool()
	os.rm(path)!
	assert settings.current()!.as_map()['keys']!.as_map().len == 0
	lost <- true
	if _ := status.current() { assert false }
	if _ := owner.command_keys_file() { assert false }
	assert settings.current()!.as_map().len == 2
	settings.close()!
	// The shared layer never saves a write to the person's preference.
	key := roomplugins.commands_key
	own := member.preference(key)!
	other := owner.preference(key)!
	assert model.encode(own.current()!.as_map()['value']!) == '{}'
	input := roomregistry.read_key_entries('{}')!.edit(.add, 'open', 'mod+k s', '{"tab":"private-tab"}')!
	own.set(1, model.parse_json(input.export_json()!)!)!
	assert model.encode(own.current()!).contains('private-tab')
	assert !model.encode(other.current()!).contains('private-tab')
	if _ := own.set(1, model.parse_json('{"open":{"add":["mod+nope"]}}')!) { assert false }
	assert model.encode(own.current()!).contains('private-tab')
	assert key !in roomplugins.page_preferences(server.runtime.dirs.data, model.sha('leo'))!
	assert server.diagnostics().errors.len == 0
	next := server.restart()!
	defer { next.close() or {} }
	if _ := own.current() { assert false }
	fresh := next.loopback(ListenerOptions{preferences:true})!
	assert model.encode(fresh.client('person', 'leo')!.preference(key)!.current()!).contains('private-tab')
	assert !model.encode(fresh.client('person','anna')!.preference(key)!.current()!).contains('private-tab')
	assert next.diagnostics().errors.len == 0
}
