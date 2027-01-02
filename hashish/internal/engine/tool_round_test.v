module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.context as productcontext
import hashish.internal.model { Graph, Node, digest, encode, field, sha, str_field }
import hashish.internal.vroom
import json2
import os
import time

fn read_harness() Harness {
	return Harness{
		broker: Broker{
			master: 'master'
			agents: {
				'master': []string{}
				'reader': ['find', 'item', 'report', 'cases', 'write', 'external', 'combo', 'dot.name']
			}
			skills: {
				'find':       Skill{ description: 'Catalog query', steps: ['context.query'] }
				'item':       Skill{ description: 'Catalog get', steps: ['context.get'] }
				'report':     Skill{ description: 'Catalog build', steps: ['context.build'] }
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
		plan := h.catalog_call('reader', packet, call)!
		value := productcontext.context_tool(h.graph, plan.step, plan.args)!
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
		mut phase := RoomPhase{ lease_until: 42 }
		next := h.catalog_continuation(host, '', task, input, mut phase)!
		assert phase.lease_until == 42
		assert str_field(next, 'requestId') == 'second' && digest(field(next, 'context')) == digest(continuation)
		task['toolOutputDigest'] = sha('changed')
		if _ := h.catalog_continuation(host, '', task, input, mut phase) {
			assert false
		}
		if _ := h.catalog_call('revoked', packet, call) {
			assert false
		}
		for key, injected in {
			'name':      'unselected'
			'replay':    'unsafe'
			'arguments': '{"query":"inventory","extra":true}'
		} {
			mut invalid := call.clone()
			invalid[key] = injected
			if _ := h.catalog_call('master', packet, invalid) {
				assert false
			}
		}
		mut different := packet.clone()
		different['catalogDigest'] = sha('another')
		if _ := h.catalog_call('reader', different, call) {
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

fn test_replay_catalog_chain_rechecks_each_offer_and_reconstructs_the_exact_prefix() ! {
	h := read_harness()
	offers := [json2.Any({'name': json2.Any('find')}), json2.Any({'name': json2.Any('item')})]
	room := {
		'product':  json2.Any('shop')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}
	packet := vroom.read_packet_limit(h.graph, room, 32768, [], offers, h.graph.digest, 2)!
	legacy := vroom.read_packet(h.graph, room, 32768, [], offers, h.graph.digest)!
	assert str_field(packet.as_map(), 'digest') != str_field(legacy.as_map(), 'digest')
	assert digest(legacy) == digest(vroom.read_packet_limit(h.graph, room, 32768, [], offers,
		h.graph.digest, 1)!)
	input := {'context': packet, 'requestId': json2.Any('first')}
	find := {
		'name':      json2.Any('find')
		'id':        'call_1'
		'arguments': '{"query":"inventory"}'
		'replay':    'safe'
		'requestId': 'second'
	}
	get := {
		'name':      json2.Any('item')
		'id':        'call_2'
		'arguments': '{"id":"product:shop"}'
		'replay':    'safe'
		'requestId': 'third'
	}
	second := h.catalog_step('reader', input, find)!
	third := h.catalog_step('reader', second, get)!
	old := field(second, 'context').as_map()
	assert field(old, 'toolResults').as_array().len == 1
	assert 'toolResults' !in packet.as_map()
	assert 'toolResult' !in old
	assert field(field(third, 'context').as_map(), 'toolResults').as_array().len == 2
	one := {'intent': json2.Any(find), 'digest': json2.Any(digest(old))}
	two := {'intent': json2.Any(get), 'digest': json2.Any(digest(field(third, 'context')))}
	resumed := h.replay_catalog_read('reader', input, one)!
	assert digest(resumed) == digest(second)
	assert digest(h.replay_catalog_read('reader', resumed, two)!) == digest(third)
	if _ := h.replay_catalog_read('revoked', input, one) { assert false }
	if _ := h.replay_catalog_read('reader', input, two) { assert false }
	if _ := h.replay_catalog_read('reader', resumed, one) { assert false }
	mut duplicate := get.clone()
	duplicate['id'] = 'call_1'
	if _ := h.catalog_step('reader', second, duplicate) { assert false }
	mut over := get.clone()
	over['id'] = 'call_3'
	if _ := h.catalog_step('reader', third, over) { assert false }
	almost := vroom.with_tool_result(packet.as_map(), find, 'x'.repeat(16384))!
	if _ := vroom.with_tool_result(almost.as_map(), get, 'y'.repeat(16384)) { assert false }
}

// A fresh query against this fixture returns Inventory. Only an exact
// projection can preserve the distinct text of the committed result.
fn test_restore_catalog_results_uses_the_bound_output_without_reexecuting_a_query() ! {
	h := read_harness()
	offers := [json2.Any({'name': json2.Any('find')})]
	room := {
		'product':  json2.Any('shop')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}
	for limit in [1, 4] {
		packet := vroom.read_packet_limit(h.graph, room, 32768, [], offers, h.graph.digest, limit)!
		input := {'context': packet, 'requestId': json2.Any('initial')}
		mut task := {
			'retainToolResults': json2.Any(true)
			'toolRequestId':     'initial'
		}
		mut current := packet
		mut history := []json2.Any{}
		mut outputs := []json2.Any{}
		for i in 0 .. limit {
			call := {
				'name':      json2.Any('find')
				'id':        'read_${i}'
				'arguments': '{"query":"inventory"}'
				'replay':    'safe'
				'requestId': 'follow_${i}'
			}
			output := '[{"id":"product:shop","title":"recorded-${i}"}]'
			current = vroom.with_tool_result(current.as_map(), call, output)!
			outputs << json2.Any(output)
			task['toolOutputs'] = outputs.clone()
			task['toolIntent'] = call
			task['toolOutputDigest'] = digest(current)
			if history.len > 0 { task['toolHistory'] = history.clone() }
			turn, projection := h.restore_reads('reader', input, task, false)!
			assert field(turn, 'context') == current
			assert projection.hashes.len == i + 1
			assert str_field(turn, 'requestId') == 'follow_${i}'
			assert projection.hashes.last() == digest(current)
			history << json2.Any({'intent':json2.Any(call), 'digest':digest(current)})
		}
		if os.getenv('HASHISH_RETAINED_BENCH') == '1' { measure_retained_reads(h, input, task, current, limit)! }
		if _, _ := h.restore_reads('revoked', input, task, true) { assert false }
		mut tampered := outputs.clone()
		tampered[0] = json2.Any('[]')
		task['toolOutputs'] = tampered
		if _, _ := h.restore_reads('reader', input, task, false) { assert false }
		tampered[0] = json2.Any('[{"id":"unknown"}]')
		task['toolOutputs'] = tampered
		if _, _ := h.restore_reads('reader', input, task, true) { assert false }
	}
}

// Measure only reauthorization and reconstruction on a loaded graph.
// Database, lease, session and provider latency are separate workloads.
fn measure_retained_reads(h Harness, input map[string]json2.Any, task map[string]json2.Any,
	expected json2.Any, pairs int) ! {
	mut ns := []i64{cap: 100}
	mut timer := time.new_stopwatch()
	for i in 0 .. 110 {
		timer.restart()
		turn, projection := h.restore_reads('reader', input, task, false)!
		elapsed := timer.elapsed().nanoseconds()
		assert projection.hashes.len == pairs && field(turn, 'context') == expected
		if i >= 10 { ns << elapsed }
	}
	assert ns.len == 100 && ns.all(it > 0)
	mut ordered := ns.clone()
	ordered.sort()
	println(json2.encode({
		'pairs':   json2.Any(pairs)
		'bytes':   encode(expected).len
		'warmup':  10
		'samples': 100
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ordered[49]
		'p95Ns':   ordered[94]
		'p99Ns':   ordered[98]
	}))
}
