module main

// Branch a Billing review at an earlier message after changing the agent.
import hashish
import json2
import os
import rand

fn host() hashish.VroomConversationHost {
	return hashish.VroomConversationHost{
		authorize: fn (action string, target string) bool {
			return (action == 'session' && target == 'billing')
				|| (action == 'hook' && target in ['product', 'init'])
				|| (action == 'extension' && target == 'billing')
				|| (action == 'tool' && target == 'review')
				|| action in ['read', 'append', 'configure', 'create', 'fork']
		}
		installed: [
			hashish.VroomAgentExtension{
				name:  'billing'
				tools: [hashish.VroomAgentTool{ name: 'review' }]
			},
		]
		created:   [
			hashish.VroomConversationHook{
				name:  'product'
				apply: fn (draft json2.Any) !json2.Any {
					docs := draft.as_map()['documents']!.as_map()
					for key in ['pi.live', 'pi.inbox', 'pi.usage', 'pi.provider', 'pi.agent'] {
						if key !in docs { return error('Missing document') }
					}
					return {
						'metadata': json2.Any({
							'product': json2.Any('Billing')
						})
					}
				}
			},
		]
	}
}

fn main() {
	run() or {
		eprintln('Conversation failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-conversations-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	session := hashish.open_vroom_conversations(root, 'billing', 'create', 'demo', host())!
	defer { session.close() }
	room := session.root(hashish.VroomConversationOptions{
		agent: {
			'instructions': json2.Any('Review invoices')
		}
		init:  fn (draft json2.Any) !json2.Any {
			docs := draft.as_map()['documents']!.as_map()
			if docs['pi.agent']!.as_map()['instructions']!.str() != 'Review invoices'
				|| docs['vroom.metadata']!.as_map()['product']!.str() != 'Billing' {
				return error('Unexpected draft')
			}
			return json2.null
		}
	})!
	entry := session.append(room, 'Check April invoices')!
	session.configure(room, {
		'instructions': json2.Any('Review refunds')
	})!
	session.close()
	reopened := hashish.open_vroom_conversations(root, 'billing', 'write', 'demo', host())!
	defer { reopened.close() }
	fork := reopened.fork(room, entry, hashish.VroomConversationOptions{})!
	saved := reopened.snapshot(fork)!.as_map()['agent']!.as_map()
	current := reopened.snapshot(room)!.as_map()['agent']!.as_map()
	if saved['instructions']!.str() != 'Review invoices' || current['instructions']!.str() != 'Review refunds'
		|| saved['tools']!.as_array().map(it.str()) != ['review'] {
		return error('Wrong agent')
	}
	println('Billing fork restored the saved agent.')
}
