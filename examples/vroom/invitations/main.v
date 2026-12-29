module main

import context
import hashish.testing
import json2

// A private, synthetic workspace. Nothing is sent to another person.
// Sign-ins and link fragments stay in the test process.
fn run_demo() ! {
	ctx := context.background()
	fixture := testing.people_plugin(testing.PeopleConfig{
		user:       'Ann'
		workspaces: [
			'billing',
			'inventory',
		]
	})!
	first := testing.test_server(testing.Options{ plugins: [fixture] })!
	defer { first.close() or {} }
	store := first.things_store(ctx)!
	ann := store.owner(ctx)!.person
	sam := store.person('Sam', ['inventory'], 'editor', ctx)!.person
	admin := 'Bearer ' + first.token('person', ann)!
	user := 'Bearer ' + first.token('person', sam)!
	offer := store.invite(admin, 'billing', testing.InviteOffer{ role: 'viewer' }, ctx)!
	fragment := offer.url.all_after('#')
	if store.role_at(user, 'billing', ctx)!.role != 'none' {
		return error('Expected a private workspace')
	}
	result := json2.decode[map[string]json2.Any](store.join_invite(user, fragment, ctx)!)!
	if result['kind']! != json2.Any('joined') || store.role_at(user, 'billing', ctx)!.role != 'viewer' {
		return error('Join failed')
	}
	println('Billing   | Sam joined as Viewer.')
	first.crash()!
	next := first.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	reader := 'Bearer ' + next.token('person', sam)!
	retry := json2.decode[map[string]json2.Any](reopened.join_invite(reader, fragment, ctx)!)!
	if retry['kind']! != json2.Any('refused') || reopened.role_at(reader, 'billing', ctx)!.role != 'viewer' {
		return error('Unexpected access after restart')
	}
	println('Restart   | Viewer access restored. Link reuse denied.')
	reopened.revoke_invite('Bearer ' + next.token('person', ann)!, 'billing', offer.invite, true, ctx)!
	if reopened.role_at(reader, 'billing', ctx)!.role != 'none' || reopened.role_at(reader, 'inventory', ctx)!.role != 'editor' {
		return error('Unexpected access after revocation')
	}
	println('Revoke    | Billing access removed. Inventory Editor access retained.')
}

fn main() {
	run_demo() or { panic(err) }
}
