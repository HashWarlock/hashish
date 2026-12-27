module main

import hashish
import json2
import os

// The parent kills this host inside each creation phase and just after
// publication. A fresh process can only see an absent or a complete room.
fn recover_conversations() ! {
	host := hashish.VroomConversationHost{
		authorize: fn (_ string, _ string) bool { return true }
		created:   [
			hashish.VroomConversationHook{
				name:  'product'
				apply: fn (draft json2.Any) !json2.Any {
					room := draft.as_map()['conversation']!.as_map()
					agent := draft.as_map()['documents']!.as_map()['pi.agent']!.as_map()
					if 'parent' in room {
						if agent['instructions']!.str() != 'Invoices' {
							return error('Wrong fork point')
						}
						mark('fork-created')
					} else {
						if agent.len != 0 { return error('Unexpected inheritance') }
						mark('root-created')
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
	s := hashish.open_vroom_conversations(os.args[1], 'billing', os.args[2], 'demo', host)!
	defer { s.close() }
	mode := os.args[2]
	id := s.root(hashish.VroomConversationOptions{
		agent: {
			'instructions': json2.Any('Invoices')
		}
		init:  fn (draft json2.Any) !json2.Any {
			docs := draft.as_map()['documents']!.as_map()
			if docs['vroom.metadata']!.as_map()['product']!.str() != 'Billing'
				|| docs['pi.agent']!.as_map()['instructions']!.str() != 'Invoices' {
				return error('Unexpected root draft')
			}
			mark('root-init')
			return json2.null
		}
	})!
	if mode == 'create' { mark('root-saved') }
	saved := s.snapshot(id)!.as_map()
	seq := saved['sequence']!.i64()
	println('revision-' + seq.str())
	mut at := i64(0)
	if seq == 2 {
		at = s.append(id, 'April')!
		s.configure(id, {
			'instructions': json2.Any('Refunds')
		})!
	} else {
		if seq !in [4, 5] { return error('Unexpected revision') }
		at = s.context(id)!.as_map()['entries']!.as_array()[0].as_map()['id']!.i64()
	}
	mut child := at + 1
	if seq != 5 {
		child = s.fork(id, at, hashish.VroomConversationOptions{
			agent: {
				'instructions': json2.Any('Receipts')
			}
			init:  fn (draft json2.Any) !json2.Any {
				docs := draft.as_map()['documents']!.as_map()
				if docs['pi.agent']!.as_map()['instructions']!.str() != 'Receipts' {
					return error('Unexpected fork draft')
				}
				mark('fork-init')
				return {
					'metadata': json2.Any({
						'product': json2.Any('Reports')
					})
				}
			}
		})!
		mark('fork-saved')
	}
	parent := s.snapshot(id)!.as_map()
	fork := s.snapshot(child)!.as_map()
	if fork['sequence']!.int() != 5 || parent['agent']!.as_map()['instructions']!.str() != 'Refunds'
		|| fork['agent']!.as_map()['instructions']!.str() != 'Receipts'
		|| fork['documents']!.as_map()['vroom.metadata']!.as_map()['product']!.str() != 'Reports' {
		return error('Incomplete publication')
	}
	println('complete')
}
