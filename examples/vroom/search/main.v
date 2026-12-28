module main

// Native host. In an application these identities and grants come from
// the signed-in product session, never from a search request.
import crypto.sha256
import hashish
import os
import rand

fn main() {
	run() or {
		eprintln('Search failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-search-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	person := 'sha256:' + sha256.hexhash('reader')
	worker := 'sha256:' + sha256.hexhash('billing-worker')
	source := hashish.open_vroom_conversations(root, session, 'create', 'demo', hashish.VroomConversationHost{
		authorize: fn [session] (action string, target string) bool {
			return (action == 'session' && target == session) || action in ['create', 'read', 'append']
		}
	})!
	defer { source.close() }
	room := source.root(hashish.VroomConversationOptions{})!
	host := hashish.open_vroom_search(root, 'billing', 'startup',
		fn [session, person, worker, room] (who string, product string, name string, id i64, action string) hashish.VroomSearchAccess {
			allowed := (who == worker && action == 'history' && name == session && id == room)
				|| (who == person && (action == 'search' || (action == 'read' && name == session)))
			return hashish.VroomSearchAccess{ allowed: product == 'billing' && allowed, title: 'Billing' }
		})!
	defer { host.close() }
	history := host.attach(hashish.VroomSearchIdentity{ principal: worker, kind: 'worker', session: session }, source, room)!
	entry := source.append(room, 'Invoice review approved')!
	found := history.search('invo*', 0, 5)!
	if found.hits.len != 1 || found.hits[0].entry != entry { return error('Missing commit') }
	println('Billing  |  ' + found.hits[0].snippet)
	history.close()
	source.close()
	view := host.person(hashish.VroomSearchIdentity{ principal: person, kind: 'person' })!
	view.register(fn [session, room, entry] (selected string, conversation i64, id i64) ! {
		if selected != session || room != conversation || entry != id {
			return error('Unexpected result')
		}
		println('Billing  |  Opened the original entry')
	})!
	hits := view.search('invoice', 1)!
	if hits.len != 1 { return error('Missing result') }
	view.open(hits[0].id)!
	view.unregister()
	if view.commands().len != 0 { return error('Stale command') }
}
