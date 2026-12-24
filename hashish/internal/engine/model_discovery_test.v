module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.model { Graph, Node, digest, encode, field, sha, str_field, string_list }
import hashish.internal.vroom
import json2
import os
import time

fn discovery_harness(extra int) Harness {
	mut skills := {
		'find':        Skill{ description: 'Locate inventory', steps: ['context.query'] }
		'item':        Skill{ description: 'Inspect specific product', steps: ['context.get'] }
		'tool_search': Skill{ description: 'Shadow declaration', steps: ['context.query'] }
		'private':     Skill{ description: 'Inspect cases', steps: ['case.get'] }
		'unsafe':      Skill{ description: 'Authorization: Bearer private-value', steps: ['context.query'] }
		'system':      Skill{ description: 'Locate reports', steps: ['context.query'], backend: 'external' }
		'composite':   Skill{ steps: ['context.get', 'context.build'] }
		'publish':     Skill{ steps: ['vroom.write'] }
	}
	for i in 0 .. extra {
		skills['find_' + i.str()] = Skill{ description: 'Locate inventory receipts', steps: ['context.query'] }
	}
	return Harness{
		broker: Broker{
			master:     'master'
			product_id: 'shop'
			pin:        sha('policy')
			agents:     {'master': []string{}, 'reader': skills.keys()}
			skills:     skills
		}
		graph:  Graph{
			digest: sha('inventory')
			nodes:  [Node{
				id:    'product:shop'
				title: 'Inventory'
				hash:  sha('shop')
				kind:  'product'
				data:  json2.Any({'title': json2.Any('Inventory')})
			}]
		}
	}
}

fn discovery_input(h Harness) !map[string]json2.Any {
	catalog := h.discovery_catalog('reader')
	packet := vroom.discovery_packet(h.graph, {
		'product':  json2.Any('shop')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}, 32768, [], search_declaration(), h.graph.digest, 4, catalog.hash)!
	return {'context': packet, 'requestId': json2.Any('initial')}
}

fn discovery_proposal(index int, name string, args string) map[string]json2.Any {
	return {
		'id':        json2.Any('call_' + index.str())
		'name':      name
		'arguments': args
		'requestId': 'next_' + index.str()
		'replay':    'safe'
	}
}

fn discovery_names(input map[string]json2.Any) []string {
	return field(field(input, 'context').as_map(), 'modelTools').as_array().map(str_field(it.as_map(), 'name'))
}

fn test_discovery_never_offers_unusable_descriptions() {
	for text in ['', '  ', 'bad\x7f', 'bad\x01', 'é'.repeat(2049), [u8(255)].bytestr()] {
		assert !valid_read_description(text)
	}
	assert valid_read_description('é'.repeat(2048))
	assert valid_read_description('hello\nworld\t!\r')
	h := discovery_harness(0)
	mut skills := h.broker.skills.clone()
	skills['find'] = Skill{ description: 'x'.repeat(4097), steps: ['context.query'] }
	review := Harness{ ...h, broker: Broker{ ...h.broker, skills: skills } }
	assert review.discovery_catalog('reader').tools.map(it.name) == ['item']
}

fn test_model_search_replays_only_its_own_ordered_declarations() ! {
	h := discovery_harness(0)
	catalog := h.discovery_catalog('reader')
	assert string_list(catalog.review().as_map(), 'names') == ['find', 'item']
	assert h.discovery_catalog('master').tools.map(it.name) == ['find', 'item']
	assert h.discovery_catalog('unknown').hash == ''
	assert discovery_harness(30).discovery_catalog('reader').hash == ''
	initial := discovery_input(h)!
	assert discovery_names(initial) == ['tool_search']
	assert !encode(initial).contains('Locate inventory')
	find := discovery_proposal(1, 'tool_search', '{"query":"locate","limit":1}')
	read := discovery_proposal(2, 'find', '{"query":"inventory"}')
	if _ := h.catalog_step('reader', initial, read) { assert false }
	first := h.catalog_step('reader', initial, find)!
	assert discovery_names(first) == ['tool_search', 'find']
	assert discovery_names(initial) == ['tool_search']
	assert !encode(first).contains('Inspect specific product')
	second := h.catalog_step('reader', first, read)!
	assert encode(second).contains('Inventory')
	assert discovery_names(second) == discovery_names(first)
	miss := discovery_proposal(3, 'tool_search', '{"query":"locate"}')
	third := h.catalog_step('reader', second, miss)!
	assert encode(third).contains('No matching tools found.')
	last := discovery_proposal(4, 'tool_search', '{"query":"inspect"}')
	final := h.catalog_step('reader', third, last)!
	assert discovery_names(final) == ['tool_search', 'find', 'item']
	assert !encode(final).contains('private-value')
	assert !encode(final).contains('Shadow declaration')
	mut turn := initial.clone()
	for index, intent in [find, read, miss, last] {
		expected := [first, second, third, final][index]
		record := {
			'intent': json2.Any(intent)
			'digest': json2.Any(digest(field(expected, 'context')))
		}
		turn = h.replay_catalog_read('reader', turn, record)!
		assert digest(turn) == digest(expected)
	}
	if _ := h.catalog_step('reader', final, discovery_proposal(5, 'find', '{"query":"inventory"}')) {
		assert false
	}
	assert catalog.hash == h.discovery_catalog('reader').hash
}

fn test_model_search_denies_unreviewed_or_forged_declarations_and_invalid_queries() ! {
	h := discovery_harness(0)
	initial := discovery_input(h)!
	search := discovery_proposal(1, 'tool_search', '{"query":"locate"}')
	second := h.catalog_step('reader', initial, search)!
	revoked := Harness{ ...h, broker: h.broker.restrict(['item']) }
	assert revoked.discovery_catalog('reader').tools.map(it.name) == ['item']
	if _ := revoked.catalog_step('reader', initial, search) { assert false }
	if _ := h.catalog_step('master', initial, search) { assert false }
	if _ := h.catalog_step('reader', second, discovery_proposal(2, 'item', '{"id":"product:shop"}')) {
		assert false
	}
	other := h.catalog_step('reader', initial, discovery_proposal(2, 'tool_search', '{"query":"inspect"}'))!
	for key in ['modelTools', 'toolResults'] {
		mut forged := field(second, 'context').as_map().clone()
		forged[key] = field(field(other, 'context').as_map(), key)
		if _ := h.discovery_catalog('reader').selection(forged) { assert false, key }
	}
	for args in ['{}', '{"query":""}', '{"query":"   "}', '{"query":"a","extra":1}',
		'{"query":"a","limit":0}', '{"query":"a","limit":9}', '{"query":"a","limit":true}',
		'{"query":"a","limit":"2"}', '{"query":"a","limit":2.0}', r'{"query":"a\nb"}',
		'{"query":"' + 'é'.repeat(251) + '"}'] {
		if _ := h.catalog_step('reader', initial, discovery_proposal(1, 'tool_search', args)) {
			assert false, args
		}
	}
}

fn test_discovery_expansion_timing() ! {
	if os.getenv('HASHISH_MODEL_DISCOVERY_BENCH') != '1' { return }
	h := discovery_harness(29)
	input := discovery_input(h)!
	intent := discovery_proposal(1, 'tool_search', '{"query":"receipts"}')
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	mut size := 0
	mut expected := ''
	mut timer := time.new_stopwatch()
	for i in 0 .. warmup + samples {
		timer.restart()
		next := h.catalog_step('reader', input, intent)!
		elapsed := timer.elapsed().nanoseconds()
		assert discovery_names(next).len == 9
		if i == 0 {
			size = encode(field(next, 'context')).len
			expected = digest(next)
		}
		assert digest(next) == expected
		if i >= warmup { ns << elapsed }
	}
	assert ns.len == samples && ns.all(it > 0) && size > 0 && size <= 32768
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'eligible': json2.Any(31)
		'loaded':   8
		'bytes':    size
		'warmup':   warmup
		'samples':  samples
		'ns':       json2.Any(ns.map(json2.Any(it)))
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
	}))
}
