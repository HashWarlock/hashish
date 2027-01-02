module main

// Native host. In an application these identities and grants come from
// the signed-in product session, never from a search request.
import crypto.sha256
import hashish
import os
import rand
import time

struct Timer {
mut:
	delay  int
	action ?fn ()
}

fn main() {
	run() or {
		eprintln('Message delivery failed')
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
	mut timer := &Timer{}
	host.schedule_recovery(fn [mut timer] (ms int, action fn ()) {
		timer.delay = ms
		timer.action = action
	})!
	host.attach(hashish.VroomSearchIdentity{ principal: worker, kind: 'worker', session: session }, source, room)!
	entry := source.append(room, 'Invoice review approved')!
	// A GUI schedules the callback on its owner loop. This single-step
	// example waits only if the index reported a transient failure.
	if action := timer.action {
		time.sleep(timer.delay * time.millisecond)
		action()
	}
	client := host.person(hashish.VroomSearchIdentity{ principal: person, kind: 'person' })!
	client.register(fn [room, session, entry] (s string, r i64, id i64) ! {
		if s != session || r != room || id != entry { return error('Unexpected entry') }
		println('Opened the original invoice decision')
	})!
	action := client.message_action('invoice') or { return error('Command unavailable') }
	println(action.title)
	mut panel := client.messages()
	old := panel.input('pending')!
	delayed := panel.run(old)
	current := panel.input(action.query)!
	// Advance the logical clock by the requested debounce interval.
	if current.debounce_ms != 200 { return error('Unexpected delay') }
	reply := panel.run(current)
	if !panel.settle(reply) || panel.settle(delayed) { return error('Unexpected response') }
	visible := panel.view()
	if visible.hits.len != 1 || visible.phase != 'ready' { return error('Expected one match') }
	hit := visible.hits[0]
	for part in hit.excerpt(action.query, false)! {
		if part.strong { println(hit.label() + '  |  ' + part.text + ' matched') }
	}
	panel.open(hit.id)!
	if host.recovery().unresolved != 0 {
		return error('Index pending')
	}
	println('No pending writes')
}
