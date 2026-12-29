module roomplugins

import hashish.internal.storage
import json2
import os
import rand

struct AddressFixture {
	revision string
	other    []string
	steps    []AddressStep
}

struct AddressStep {
	add     []string
	remove  []string
	refused bool
	hosts   []string
	others  []string
	origin  string
}

fn address_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-address-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn admin_address(_ bool) AddressGrant {
	return AddressGrant{'admin', true, true}
}

fn test_pinned_store_atomic_change_and_projections_after_reopen() ! {
	pin := json2.decode[AddressFixture]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-address.json').to_string(), strict: true)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	root := address_dir()!
	defer { os.rmdir_all(root) or {} }
	mut refused := 0
	for i, step in pin.steps {
		a := public_addresses(root, pin.other, admin_address)!
		delta := AddressChange{step.add, step.remove}
		if result := a.change(delta) {
			assert !step.refused, 'step ${i} accepted'
			assert result == step.hosts
		} else {
			assert step.refused, 'step ${i} rejected'
			refused++
		}
		reopened := public_addresses(root, pin.other, admin_address)!
		assert reopened.view()! == AddressView{step.hosts, step.others, step.origin}
		for name in step.hosts { assert reopened.admits(name) }
		for name in pin.other { assert reopened.admits(name) }
		for name in step.remove {
			assert reopened.admits(name) == (name in step.hosts || name in pin.other)
		}
	}
	assert pin.steps.len == 37 && refused == 23
	println('Reopened 37 address snapshots and matched 23 refused changes.')
}

fn test_address_role_denial_change_during_commit_and_damage() ! {
	root := address_dir()!
	defer { os.rmdir_all(root) or {} }
	admin := public_addresses(root, [], admin_address)!
	admin.change(AddressChange{add: ['one.example']})!
	for role in ['viewer','participant','editor','unknown'] {
		reader := public_addresses(root, [], fn [role] (_ bool) AddressGrant {
			return AddressGrant{role, true, true}
		})!
		if value := reader.view() {
			assert role != 'unknown' && value.hosts == ['one.example']
		} else { assert role == 'unknown' }
		if _ := reader.change(AddressChange{add: ['two.example']}) { assert false }
	}
	mut checks := &AddressLease{}
	late := public_addresses(root, [], fn [mut checks] (_ bool) AddressGrant {
		checks.calls++
		return AddressGrant{'admin', checks.calls % 2 == 1, true}
	})!
	if _ := late.view() { assert false }
	if _ := late.change(AddressChange{add: ['two.example'], remove: ['one.example']}) { assert false }
	assert checks.calls == 4
	assert admin.view()!.hosts == ['one.example']
	mut db := storage.private_sqlite_writer(root, address_db)!
	db.exec('UPDATE public_address SET hosts=\'["two.example","two.example"]\'')!
	db.close()
	assert !admin.admits('two.example')
	if _ := admin.view() { assert false }
	if _ := admin.change(AddressChange{}) { assert false }
}

struct AddressLease {
mut:
	calls int
}

fn address_add(a Addresses, host string) bool {
	a.change(AddressChange{add: [host, 'same.example']}) or { return false }
	return true
}

fn test_concurrent_address_changes_survive_in_either_order() ! {
	root := address_dir()!
	defer { os.rmdir_all(root) or {} }
	a := public_addresses(root, [], admin_address)!
	a.change(AddressChange{})!
	first := spawn address_add(a, 'a.example')
	second := spawn address_add(a, 'b.example')
	one := first.wait()
	two := second.wait()
	assert one && two
	assert a.view()!.hosts.sorted() == ['a.example','b.example','same.example']
}
