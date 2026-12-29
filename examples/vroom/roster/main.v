module main

import context
import hashish.testing
import json2

// This example uses two test hosts and a synthetic directory. It runs
// offline. The second host must reacquire every sign-in and roster handle.
fn run_demo() ! {
	ctx := context.background()
	plugin := testing.people_plugin(testing.PeopleConfig{
		user:       'Alex'
		workspaces: ['billing']
	})!
	first := testing.test_server(testing.Options{ plugins: [plugin] })!
	defer { first.close() or {} }
	store := first.things_store(ctx)!
	scope := testing.RosterScope{ plugin: 'demo.teams', provider: 'staff', scope: 'finance' }
	source := store.connect_roster(scope, ctx)!
	people := source.sync_people([testing.RosterPerson{ subject: 'p1', name: 'Sam' }], '', ctx)!
	sam := people[0].person
	rows := [testing.RosterGroup{ subject: 'review', name: 'Reviewers', members: ['p1'] }]
	source.sync_groups(rows, ctx)!
	source.verify(ctx)!

	owner := store.owner(ctx)!
	admin := 'Bearer ' + first.token('person', owner.person)!
	group := scope.group_id('review')!
	party := json2.encode({
		'kind':  'group'
		'group': group
	})
	store.share(admin, testing.ShareRow{ party: party }, testing.ShareChoice{
		kind: 'rung'
		role: 'viewer'
	}, ctx)!
	reader := 'Bearer ' + first.token('person', sam)!
	view := store.hold_group(reader, group, ctx)!
	info := view.poll(ctx)!.state
	if info.members.len != 1 || info.members[0].person != sam || info.can_change {
		return error('Unexpected group access')
	}
	println('Reviewers | Sam has ${store.role_at(reader, 'billing', ctx)!.role} access.')

	first.crash()!
	second := first.restart()!
	defer { second.close() or {} }
	reopened := second.things_store(ctx)!
	fresh := 'Bearer ' + second.token('person', sam)!
	if reopened.role_at(fresh, 'billing', ctx)!.role != 'none' {
		return error('Recovered an unverified membership')
	}
	println('Restart   | Access suspended pending roster verification.')
	rebound := reopened.connect_roster(scope, ctx)!
	rebound.sync_groups(rows, ctx)!
	rebound.verify(ctx)!
	println('Billing   | Restored ${reopened.role_at(fresh, 'billing', ctx)!.role} access from the saved grant.')
}

fn main() {
	run_demo() or { panic(err) }
}
