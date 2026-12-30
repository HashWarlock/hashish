module main

// All identities, session handles and grants come from a trusted host.
// This example uses a private, synthetic product and removes it on exit.
import crypto.sha256
import hashish
import os
import rand

fn main() {
	run() or {
		eprintln('Context check failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-context-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	editor := 'sha256:' + sha256.hexhash('editor')
	worker := 'sha256:' + sha256.hexhash(session)
	grant := fn [session, editor, worker] (q hashish.VroomToolCheck) hashish.VroomToolAccess {
		s := q.scope
		allowed := s.room == session && s.product == 'billing' && s.principal == if s.agent {
			worker
		} else {
			editor
		}
		return hashish.VroomToolAccess{ live: allowed, approved: allowed, role: 'editor', nearest: 'here' }
	}
	scope := hashish.VroomToolScope{editor, 'billing', session, hashish.vroom_context_family, 'here', false}
	settings := hashish.vroom_tool_family(root, scope, grant, none)!
	mut draft := hashish.vroom_context_form(settings, none)!
	draft.count(1)!
	draft.submit()!
	agent := hashish.vroom_tool_family(root, hashish.VroomToolScope{ ...scope, agent: true, principal: worker }, grant, none)!
	host := hashish.VroomConversationHost{
		authorize: fn [session] (action string, target string) bool {
			return (action == 'session' && target == session) || action in ['create', 'read', 'append']
		}
	}
	first := hashish.open_vroom_conversations(root, session, 'create', 'demo', host)!
	room := first.root(hashish.VroomConversationOptions{})!
	first.append(room, 'Invoice draft')!
	record := first.append(room, 'Invoice approved')!
	first.close()
	source := hashish.open_vroom_conversations(root, session, 'write', 'demo', host)!
	defer { source.close() }
	index := hashish.open_vroom_search(root, 'billing', 'startup',
		fn [worker, session, room] (who string, product string, name string, id i64, action string) hashish.VroomSearchAccess {
			return hashish.VroomSearchAccess{
				allowed: who == worker && product == 'billing'
					&& name == session && id == room && action == 'history'
				main:    true
			}
		})!
	defer { index.close() }
	w := index.attach(hashish.VroomSearchIdentity{worker, 'worker', session}, source, room)!
	// Simulate a registry warming up. A known-disabled index can pass
	// none to vroom_context_tools and receive immediate read guidance.
	mut checks := 0
	tools := hashish.vroom_context_tools_waiting(agent.offer()!, source, room, fn [w, mut checks] () ?hashish.VroomHistoryWorker {
		checks++
		if checks == 1 { return none }
		return w
	}, fn () bool { return false })!
	hits := tools.search('{"query":"invoice"}')!.as_map()['structuredOutput']!.as_map()['hits']!.as_array()
	if hits.len != 1 || hits[0].as_map()['entry']!.i64() != record {
		return error('Unexpected result')
	}
	println('Billing  |  Reopened history and found the latest invoice')
	result := tools.read('{"mode":"items","entries":[' + record.str() + ']}')!
	println(result.as_map()['output']!.as_array()[0].as_map()['text']!.str())
	settings.switch_tool('read', false)!
	if _ := tools.read('{"mode":"range","from":1}') { return error('Stale read') }
	println('Billing  |  Reader disabled for the active agent')
}
