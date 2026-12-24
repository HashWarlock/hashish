module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.context
import hashish.internal.model { Graph, Node, digest, encode, field, sha, str_field }
import hashish.internal.vroom
import json2

fn read_harness() Harness {
	return Harness{
		broker: Broker{
			master: 'master'
			agents: {
				'master': []string{}
				'reader': ['find', 'item', 'report', 'cases', 'write', 'external', 'combo', 'dot.name']
			}
			skills: {
				'find':       Skill{ steps: ['context.query'] }
				'item':       Skill{ steps: ['context.get'] }
				'report':     Skill{ steps: ['context.build'] }
				'cases':      Skill{ steps: ['case.get'] }
				'write':      Skill{ steps: ['vroom.write'] }
				'external':   Skill{ steps: ['context.query'], backend: 'source' }
				'combo':      Skill{ steps: ['catalog.compare', 'context.build'] }
				'dot.name':   Skill{ steps: ['context.get'] }
				'unselected': Skill{ steps: ['context.get'] }
			}
		}
		graph:  Graph{
			digest: sha('inventory')
			nodes:  [Node{
				id:    'product:shop'
				title: 'Inventory'
				hash:  sha('shop')
				kind:  'product'
				data:  json2.Any({
					'title': json2.Any('Inventory')
				})
			}]
		}
	}
}

fn test_model_catalog_continuation_revalidates_offer_grant_arguments_and_digest() ! {
	h := read_harness()
	for name in h.broker.skills.keys() {
		assert h.can_offer_read('reader', name) == (name in ['find', 'item', 'report'])
	}
	for alias in ['find', 'item', 'report'] {
		raw := if alias == 'item' { '{"id":"product:shop"}' } else { '{"query":"inventory"}' }
		offer := json2.Any({
			'name': json2.Any(alias)
		})
		packet := vroom.read_packet(h.graph, {
			'product':  json2.Any('shop')
			'revision': 1
			'pins':     json2.Any([]json2.Any{})
			'entries':  json2.Any([]json2.Any{})
		}, 32768, [], [offer], h.graph.digest)!.as_map()
		mut call := {
			'name':      json2.Any(alias)
			'id':        'provider_1'
			'arguments': raw
			'replay':    'safe'
			'requestId': 'second'
		}
		step, args := h.catalog_call('reader', packet, call)!
		value := context.context_tool(h.graph, step, args)!
		continuation := vroom.with_tool_result(packet, call, encode(value))!
		assert encode(continuation).len == field(continuation.as_map(), 'bytes').int()
		assert 'toolResult' !in packet
		assert str_field(field(continuation.as_map(), 'toolResult').as_map(), 'output').contains('Inventory')
		input := {
			'requestId': json2.Any('first')
			'context':   json2.Any(packet)
		}
		mut task := {
			'toolIntent':       json2.Any(call)
			'toolOutputDigest': json2.Any(digest(continuation))
		}
		host := Host{ actor: 'reader' }
		next := h.catalog_continuation(host, '', task, input)!
		assert str_field(next, 'requestId') == 'second' && digest(field(next, 'context')) == digest(continuation)
		task['toolOutputDigest'] = sha('changed')
		if _ := h.catalog_continuation(host, '', task, input) {
			assert false
		}
		if _, _ := h.catalog_call('revoked', packet, call) {
			assert false
		}
		for key, injected in {
			'name':      'unselected'
			'replay':    'unsafe'
			'arguments': '{"query":"inventory","extra":true}'
		} {
			mut invalid := call.clone()
			invalid[key] = injected
			if _, _ := h.catalog_call('master', packet, invalid) {
				assert false
			}
		}
		mut different := packet.clone()
		different['catalogDigest'] = sha('another')
		if _, _ := h.catalog_call('reader', different, call) {
			assert false
		}
		if _ := vroom.with_tool_result(packet, call, 'x'.repeat(16385)) {
			assert false
		}
		if _ := vroom.with_tool_result(packet, call, '"'.repeat(16384)) {
			assert false
		}
		if _ := vroom.with_tool_result(continuation.as_map(), call, 'again') {
			assert false
		}
	}
}

fn test_catalog_pages_and_snippets_never_bypass_complete_source_scan() ! {
	h := Harness{
		graph: Graph{
			nodes: [Node{
				id:   'product:shop'
				data: json2.Any({
					'password': json2.Any('synthetic')
				})
			}]
		}
	}
	page := json2.Any({
		'id':    json2.Any('product:shop')
		'chunk': 'synthetic'
	})
	if _ := h.check_read_sources('context.get', page) {
		assert false
	}
	if _ := h.check_read_sources('context.query', [page]) {
		assert false
	}
	if _ := h.check_read_sources('context.build', {
		'evidence': json2.Any([page])
	}) {
		assert false
	}
	if _ := h.check_read_sources('context.get', {
		'id': json2.Any('absent')
	}) {
		assert false
	}
}
