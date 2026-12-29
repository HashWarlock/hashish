module main

import hashish
import json2

const user = 'sha256:' + 'a'.repeat(64)
const room = '00000000-0000-0000-0000-000000000001'

// A synthetic host permits only these two inventory implementations.
// Use authenticated membership and the current broker grant in a real host.
fn allow(q hashish.VroomRegistryCheck) hashish.VroomRegistryGrant {
	if q.principal != user || q.product != 'billing' || q.room != room
		|| q.kind != .server_commands {
		return hashish.VroomRegistryGrant{}
	}
	read := q.action == 'read'
	run := q.action in ['register', 'invoke'] && q.owner.plugin in ['inventory', 'platform']
		&& q.owner.object_type == '' && q.items.len == 1 && q.items[0].key == 'review'
		&& q.items[0].reference == q.owner.plugin
	return hashish.VroomRegistryGrant{
		member:     true
		active:     true
		approved:   read || run
		generation: 1
		expires_ms: 4102444800000
	}
}

fn review(entry hashish.VroomRegistryEntry) !json2.Any {
	return match entry.item.reference {
		'inventory' { json2.Any('Inventory reviewed the release.') }
		'platform' { json2.Any('Platform reviewed the release.') }
		else { error('Unknown handler') }
	}
}

fn main() {
	commands := hashish.open_vroom_registry(user, 'billing', room, .server_commands, allow)!
	defer { commands.close() or {} }
	commands.register(hashish.VroomRegistryOwner{ plugin: 'platform' },
		[hashish.VroomRegistryItem{ key: 'review', reference: 'platform' }])!
	primary := commands.register(hashish.VroomRegistryOwner{ plugin: 'inventory' },
		[hashish.VroomRegistryItem{ key: 'review', reference: 'inventory' }])!
	conflict := commands.read()!.conflicts[0]
	println('Review   |  ' + conflict.plugins.join(' before '))
	println('Billing  |  ' + commands.command('review', review)!.str())
	primary.remove()!
	println('Billing  |  ' + commands.command('review', review)!.str())
}
