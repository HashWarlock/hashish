module main

import context
import hashish.testing
import json2

// Only test data. The owner invites a reviewer to a board from a child
// workspace. No URL, token or participant ID leaves this process.
fn run_demo() ! {
	ctx := context.background()
	plugin := testing.people_plugin(testing.PeopleConfig{
		user:       'Ann'
		workspaces: ['billing', 'review', 'inventory']
		parents:    {
			'review': 'billing'
		}
	})!
	host := testing.test_server(testing.Options{ plugins: [plugin] })!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	who := t.person('Sam', ['inventory'], 'editor', ctx)!.person
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	sam := 'Bearer ' + host.token('person', who)!
	item := json2.decode[string](t.call('make', '{"kind":"test.board","workspace":"billing","name":"Release plan","input":{},"by":{"kind":"plugin","plugin":"test.plans"}}',
		ctx)!)!
	panel := host.hold_workspace(owner, 'review', ctx)!
	host.reload_people(ctx)!
	link := panel.invite(testing.InviteOffer{ role: 'viewer', target: item }, ctx)!
	store := host.things_store(ctx)!
	result := json2.decode[map[string]json2.Any](store.join_invite(sam, link.url.all_after('#'), ctx)!)!
	if result['workspace']! != json2.Any('billing') || result['thing']! != json2.Any(item)
		|| store.role_on(sam, 'billing', item, ctx)!.role != 'viewer'
		|| store.role_at(sam, 'billing', ctx)!.role != 'none' {
		return error('Unexpected grant')
	}
	println('Billing   | Sam can view the release plan only.')
	store.call('setArchived', '{"parent":"pi","workspace":"billing","archived":true}', ctx)!
	if _ := store.role_on(sam, 'billing', item, ctx) {
		return error('Archived board still visible')
	}
	println('Archive   | The plan is unavailable.')
	store.call('setArchived', '{"parent":"pi","workspace":"billing","archived":false}', ctx)!
	if store.role_on(sam, 'billing', item, ctx)!.role != 'viewer' { return error('Restore failed') }
	store.revoke_invite(owner, 'review', link.invite, true, ctx)!
	if store.role_on(sam, 'billing', item, ctx)!.role != 'none'
		|| store.role_at(sam, 'inventory', ctx)!.role != 'editor' {
		return error('Unexpected access')
	}
	println('Revoke    | Plan access removed. Inventory Editor access retained.')
}

fn main() {
	run_demo() or { panic(err) }
}
