module roomregistry

import json2
import time

const principal = 'sha256:' + 'a'.repeat(64)
const room = '00000000-0000-0000-0000-000000000001'

fn approve(_ Check) Grant {
	return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
}

fn test_reload() ! {
	r := open(principal, 'billing', room, .server_commands, approve)!
	owner := Owner{'tools', ''}
	first := r.register(owner, [Item{ key: 'run', reference: 'first' }])!
	second := first.replace([Item{ key: 'run', reference: 'second' }])!
	first.remove()!
	assert r.read()!.entries[0].item.reference == 'second'
	second.remove()!
	assert r.read()!.entries.len == 0
	r.close()!
}

struct Input {
	plugin      string
	object_type string
	items       []Item
}

struct Expected {
	entries    []string
	conflicts  []Conflict
	busy       i64
	connection string
}

struct Scenario {
	kind  Kind
	rows  []Input
	steps []Expected
}

struct Binding {
	text  string
	valid bool
}

struct Reference {
	revision string
	effects  []string
	bindings []Binding
	tests    []Scenario
}

fn reference() !Reference {
	text := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-facets.json').to_string()
	return json2.decode[Reference](text)!
}

fn compare(r Registry, expected Expected) ! {
	view := r.read()!
	mut entries := []string{}
	for entry in view.entries {
		entries << [entry.owner.plugin, entry.owner.object_type, entry.item.key, entry.item.reference].join('|')
	}
	assert entries == expected.entries, r.core.scope.kind.str()
	assert view.conflicts == expected.conflicts, r.core.scope.kind.str()
	assert view.busy == expected.busy
	assert view.connection == expected.connection
}

fn test_pinned_lifetimes() ! {
	pi := reference()!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.tests.len == 29
	assert pi.bindings.len == 36
	for key in pi.bindings {
		assert valid_binding(key.text) == key.valid, key.text
	}
	count := registry_snapshots(pi.tests)!
	assert count == 245
	println('Matched ${count} snapshots for ${pi.tests.len} registries and ${pi.bindings.len} default shortcuts.')
}

struct PreferenceRegistries {
	revision string
	registries []Scenario
}

fn test_preference_registries_and_conflict_handover() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-contracts.json').to_string()
	pi := json2.decode[PreferenceRegistries](text)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.registries.map(it.kind) == [Kind.preference_views, .preference_sections, .profile_rows]
	assert registry_snapshots(pi.registries)! == 21
	assert valid_items(.preference_views, [Item{ key: 'x'.repeat(256), reference: 'row' }])
	assert !valid_items(.preference_views, [Item{ key: 'x'.repeat(257), reference: 'row' }])
	println('Matched 21 preference, settings and profile registration snapshots.')
}

fn registry_snapshots(tests []Scenario) !int {
	mut count := 0
	mut names := []Kind{}
	for scenario in tests {
		assert scenario.kind !in names
		names << scenario.kind
		r := open(principal, 'billing', room, scenario.kind, approve)!
		mut tickets := []Registration{}
		assert scenario.steps.len == 1 + 2 * scenario.rows.len
		compare(r, scenario.steps[0])!
		for i, input in scenario.rows {
			tickets << r.register(Owner{input.plugin, input.object_type}, input.items)!
			compare(r, scenario.steps[i + 1])!
		}
		for i in 0 .. scenario.rows.len {
			ticket := tickets.pop()
			ticket.remove()!
			compare(r, scenario.steps[i + 1 + scenario.rows.len])!
		}
		count += scenario.steps.len
		r.close()!
	}
	return count
}

@[heap]
struct Trace {
mut:
	events []string
}

fn test_hook_order_failures_and_repeated_close() ! {
	r := open(principal, 'billing', room, .link_opened, approve)!
	defer { r.close() or {} }
	for id in ['d', 'c', 'b', 'a'] { r.register(Owner{id, ''}, [Item{ reference: id }])! }
	mut trace := &Trace{}
	link := r.open_link(fn [mut trace] (entry Entry) !Hook {
		id := entry.owner.plugin
		trace.events << 'open ' + id
		if id == 'b' { return error('start b') }
		if id == 'c' { return Hook{} }
		return Hook{
			end: fn [mut trace, id] () ! {
				trace.events << 'end ' + id
				if id == 'a' { return error('stop a') }
			}
		}
	})!
	assert link.failed == [Owner{'b', ''}]
	assert link.close() == [Owner{'a', ''}]
	assert link.close().len == 0
	assert trace.events == reference()!.effects
}

@[heap]
struct Policy {
mut:
	member    bool = true
	active    bool = true
	read      bool = true
	invoke    bool = true
	version   i64  = 1
	expires   i64  = 4102444800000
	deny      string
	callbacks int
}

fn (mut policy Policy) registry(kind Kind) !Registry {
	return open(principal, 'billing', room, kind, fn [mut policy] (q Check) Grant {
		if q.principal != principal || q.product != 'billing' || q.room != room { return Grant{} }
		approved := match q.action {
			'read' { policy.read }
			'register' {
				q.owner.plugin != policy.deny && !q.items.any(it.reference == 'untrusted')
			}
			'invoke' { policy.invoke && q.items.len == 1 }
			else { false }
		}
		return Grant{policy.member, policy.active, approved, policy.version, policy.expires}
	})!
}

fn test_denials_and_lost_membership() ! {
	mut policy := &Policy{}
	r := policy.registry(.commands)!
	defer { r.close() or {} }
	owner := Owner{'inventory', ''}
	item := Item{ key: 'review', reference: 'inventory', keys: ['mod+r'] }
	ticket := r.register(owner, [item])!
	if _ := r.register(owner, [item]) {
		assert false
	}
	if _ := ticket.replace([Item{ ...item, reference: 'untrusted' }]) {
		assert false
	}
	assert r.read()!.entries[0].item == item
	policy.read = false
	if _ := r.read() {
		assert false
	}
	policy.read = true
	policy.invoke = false
	if _ := r.command('review', fn [mut policy] (_ Entry) !json2.Any {
		policy.callbacks++
		return 'never'
	}) {
		assert false
	}
	assert policy.callbacks == 0
	policy.invoke = true
	if _ := r.command('review', fn [mut policy] (entry Entry) !json2.Any {
		policy.callbacks++
		policy.member = false
		return entry.item.reference
	}) {
		assert false
	}
	assert policy.callbacks == 1
	policy.member = true
	policy.version++
	assert r.read()!.entries.len == 0
	policy.version--
	assert r.read()!.entries.len == 0
	fresh := r.register(owner, [item])!
	ticket.remove()!
	if _ := ticket.replace([item]) {
		assert false
	}
	assert r.read()!.entries.len == 1
	policy.deny = 'inventory'
	assert r.read()!.entries.len == 0
	policy.deny = ''
	if _ := fresh.replace([item]) {
		assert false
	}
	policy.expires = time.now().unix_milli()
	if _ := r.register(owner, [item]) {
		assert false
	}
	if _ := r.read() {
		assert false
	}
}

fn test_replacement_during_call_and_detached_keys() ! {
	mut policy := &Policy{}
	r := policy.registry(.commands)!
	owner := Owner{'tools', 'view'}
	mut keys := ['mod+k']
	item := Item{ key: 'run', reference: 'a', keys: keys }
	first := r.register(owner, [item])!
	keys[0] = 'mod+d'
	view := r.read()!
	mut copied := view.entries[0].item.keys.clone()
	copied[0] = 'mod+s'
	assert r.read()!.entries[0].item.keys == ['mod+k']
	if _ := r.command('run', fn [first] (entry Entry) !json2.Any {
		first.replace([Item{ ...entry.item, reference: 'b' }])!
		return 'private previous result'
	}) {
		assert false
	}
	assert r.command('run', fn (entry Entry) !json2.Any { return entry.item.reference })!.str() == 'b'
	if _ := r.command('run', fn (_ Entry) !json2.Any { return error('private details') }) {
		assert false
	} else {
		assert err.msg() == refused
	}
	r.close()!
	if _ := r.read() {
		assert false
	}
	if _ := first.replace([item]) {
		assert false
	}
}

fn test_hook_revoked_while_opening() ! {
	mut policy := &Policy{}
	r := policy.registry(.link_opened)!
	defer { r.close() or {} }
	owner := Owner{'metrics', ''}
	r.register(owner, [Item{ reference: 'trace' }])!
	link := r.open_link(fn [mut policy] (_ Entry) !Hook {
		policy.active = false
		return Hook{ end: fn [mut policy] () ! { policy.callbacks++ } }
	})!
	assert link.failed == [owner]
	assert policy.callbacks == 1
	assert link.close().len == 0
	assert policy.callbacks == 1
}

fn test_limits_and_runtime_ownership() ! {
	if _ := open('unknown', 'billing', room, .worker_busy, approve) {
		assert false
	}
	if _ := open(principal, '../x', room, .worker_busy, approve) {
		assert false
	}
	if _ := open(principal, 'billing', '', .worker_busy, approve) {
		assert false
	}
	owner := Owner{'plugin', ''}
	for kind in [Kind.server_runtime, .worker_runtime] {
		r := open(principal, 'billing', room, kind, approve)!
		if _ := r.register(owner, [Item{ reference: 'other' }]) {
			assert false
		}
		assert r.read()!.entries[0].owner.plugin == 'pi'
		r.close()!
	}
	busy := open(principal, 'billing', room, .worker_busy, approve)!
	defer { busy.close() or {} }
	if _ := busy.register(owner, [Item{ count: -1 }]) {
		assert false
	}
	busy.register(owner, [Item{ count: 9007199254740991 }])!
	extra := busy.register(Owner{'another', ''}, [Item{ count: 1 }])!
	if _ := busy.read() {
		assert false
	}
	extra.remove()!
	assert busy.read()!.busy == 9007199254740991
	commands := open(principal, 'billing', room, .commands, approve)!
	defer { commands.close() or {} }
	row := Item{ key: 'run', reference: 'native' }
	if _ := commands.register(Owner{'alias\x00', ''}, [row]) {
		assert false
	}
	if _ := commands.register(Owner{'test', 'bad type'}, [row]) {
		assert false
	}
	if _ := commands.register(owner, []Item{len: 65, init: row}) {
		assert false
	}
	if _ := commands.register(owner, [Item{ ...row, replaces: true }]) {
		assert false
	}
	if _ := commands.register(owner, [Item{ ...row, key: '' }]) {
		assert false
	}
	if _ := commands.register(owner, [Item{ ...row, reference: 'bad\nname' }]) {
		assert false
	}
	if _ := commands.register(owner, [Item{ ...row, keys: []string{len: 33, init: 'a'} }]) {
		assert false
	}
	assert commands.read()!.entries.len == 0
}

fn test_registration_cost() ! {
	mut install := []i64{}
	mut read := []i64{}
	mut promote := []i64{}
	mut close := []i64{}
	for round in 0 .. 33 {
		mut watch := time.new_stopwatch()
		r := open(principal, 'billing', room, .commands, approve)!
		mut tickets := []Registration{}
		for index in 0 .. 24 {
			plugin := 'team-' + (24 - index).str()
			tickets << r.register(Owner{plugin, ''}, [
				Item{ key: 'review', reference: plugin, keys: ['mod+r'] },
				Item{ key: plugin, reference: plugin },
			])!
		}
		t1 := watch.elapsed().nanoseconds()
		before := r.read()!
		t2 := watch.elapsed().nanoseconds()
		tickets.last().remove()!
		after := r.read()!
		t3 := watch.elapsed().nanoseconds()
		r.close()!
		t4 := watch.elapsed().nanoseconds()
		assert before.entries.len == 25 && before.conflicts.len == 23
		assert before.entries[0].owner.plugin == 'team-1'
		assert after.entries.len == 24 && after.conflicts.len == 22
		assert after.entries[0].owner.plugin == 'team-10'
		if round < 3 { continue }
		install << t1
		read << t2 - t1
		promote << t3 - t2
		close << t4 - t3
	}
	println(json2.encode({
		'install': install
		'read':    read
		'promote': promote
		'close':   close
	}))
}
