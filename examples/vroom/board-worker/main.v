module main

import crypto.sha256
import hashish
import json2
import os
import rand
import time

// One authenticated session. A production broker supplies these routes
// from the product catalog and enforces its live workspace grants.
struct Registry {
mut:
	all       map[string]hashish.VroomBoardDestination
	read_only bool
}

fn main() {
	run() or {
		eprintln('Board worker example failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-tools-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	actor := hashish.VroomBoardAgent{ product: 'billing', session: rand.uuid_v4(), principal: 'sha256:' + sha256.hexhash('session agent') }
	mut registry := &Registry{}
	defer {
		for _, dest in registry.all { dest.host.close() }
	}
	broker := hashish.VroomBoardWorkerHost{
		locate:  fn [actor, mut registry] (who hashish.VroomBoardAgent, id string) !hashish.VroomBoardDestination {
			if who != actor { return error('No session') }
			return registry.all[id] or { return error('No board') }
		}
		reserve: fn [root, actor, mut registry] (who hashish.VroomBoardAgent, workspace string, title string) !hashish.VroomBoardDestination {
			if who != actor || actor.session != workspace || title != 'Checkout' || registry.read_only {
				return error('No permission')
			}
			scope := hashish.VroomBoardScope{ product: actor.product, room: workspace, board: rand.uuid_v4(), principal: actor.principal, session: actor.session, kind: 'agent' }
			h := hashish.vroom_board_host(root, scope, fn [scope, mut registry] (asked hashish.VroomBoardScope, where string) hashish.VroomBoardAuthority {
				if where != scope.room { return hashish.VroomBoardAuthority{} }
				if asked == reviewer(scope) {
					return hashish.VroomBoardAuthority{
						kind:         hashish.vroom_board_kind
						generation:   1
						role:         'viewer'
						visible:      true
						send:         true
						session:      where
						title:        'Checkout'
						display_name: 'Ann'
					}
				}
				if asked != scope { return hashish.VroomBoardAuthority{} }
				return hashish.VroomBoardAuthority{
					kind:       hashish.vroom_board_kind
					generation: if registry.read_only {
						i64(2)
					} else {
						i64(1)
					}
					role:       if registry.read_only { 'viewer' } else { 'editor' }
					visible:    true
				}
			}, fn () i64 { return time.now().unix_milli() })!
			dest := hashish.VroomBoardDestination{ host: h, home: workspace, workspace: workspace, board: scope.board }
			registry.all[scope.board] = dest
			return dest
		}
	}
	w := hashish.vroom_board_worker(root, actor, broker)!
	made := w.call('pi__canvas__board__make', {
		'name': json2.Any('Checkout')
	})!
	id := made.structured_output.as_map()['board']!
	items := json2.decode[json2.Any]('[{"kind":"rect","x":10,"y":40,"w":220,"h":80,"color":"blue","fill":"tint"},{"kind":"text","x":28,"y":64,"text":"Gateway","size":28}]')!
	args := json2.Any({
		'board': id
		'items': items
	})
	w.call('pi__canvas__board__draw', args)!
	view := w.call('pi__canvas__board__view', {
		'board': id
	})!
	assert view.output.len == 2 && view.replay_safe
	assert view.structured_output.as_map()['items']!.as_array().len == 2
	println('Checkout board saved. Two items with a PNG preview.')
	registry.read_only = true
	if _ := w.call('pi__canvas__board__draw', args) { return error('Unexpected write access') }
	assert w.call('pi__canvas__board__read', {
		'board': id
	})!.structured_output.as_map()['items']!.as_array().len == 2
	ref := w.mention(id.str(), 512, 0)!
	assert ref.as_map()['content']!.as_array().len == 1
	println('Viewer access applied. Drawing refused. Text reference available.')
	dest := registry.all[id.str()] or { return error('No board') }
	review(root, actor, dest)!
}

fn reviewer(scope hashish.VroomBoardScope) hashish.VroomBoardScope {
	return hashish.VroomBoardScope{
		product:   scope.product
		room:      scope.room
		board:     scope.board
		kind:      'person'
		principal: 'sha256:' + sha256.hexhash('Ann')
	}
}

fn review(root string, actor hashish.VroomBoardAgent, dest hashish.VroomBoardDestination) ! {
	ann := reviewer(hashish.VroomBoardScope{ product: actor.product, room: actor.session, board: dest.board })
	hold := dest.host.hold(ann, actor.session, false)!
	defer { hold.release() }
	p := hold.prepare(json2.decode[json2.Any]('{"region":{"x":10,"y":40,"w":220,"h":80},"note":"Review the gateway","requestId":"q1"}')!)!
	local := hashish.VroomTurnHost{
		model:     'local'
		version:   1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate:  fn (req json2.Any) !json2.Any {
			msgs := (req.as_map()['messages']!).as_array()
			assert msgs.len == 1
			blocks := (msgs[0].as_map()['content']!).as_array()
			assert blocks.len == 2 && blocks[0].json_str().contains('Contributor')
			assert blocks[1].json_str().contains('<note>Review the gateway</note>')
			return {
				'answer': json2.Any('Review received')
			}
		}
	}
	queue := hashish.open_vroom_turns(root, actor.session, 'create', actor.product, local, [])!
	key := hashish.vroom_board_send_typed(p, queue)!
	queue.close()
	reopened := hashish.open_vroom_turns(root, actor.session, 'write', actor.product, local, [])!
	defer { reopened.close() }
	assert hashish.vroom_board_send_typed(p, reopened)! == key
	record := hashish.vroom_board_entry(p, reopened)!
	assert record.as_map()['kind']!.str() == 'pi.canvas.send'
	assert !record.json_str().contains(ann.principal)
	reopened.step()!
	assert reopened.step()! is json2.Null
	assert reopened.answer(key)!.json_str().contains('Review received')
	println('One private review survived a restart and retry. The sender stayed pseudonymous.')
}
