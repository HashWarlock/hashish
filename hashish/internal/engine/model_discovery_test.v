module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.contracts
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
	return discovery_with_saved(h, [])!
}

fn discovery_with_saved(h Harness, names []string) !map[string]json2.Any {
	catalog := h.discovery_catalog('reader')
	saved := catalog.saved_selection(names.map(json2.Any({'name': json2.Any(it)})))
	packet := vroom.discovery_packet(h.graph, {
		'product':  json2.Any('shop')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}, 32768, [], catalog.declarations(saved), h.graph.digest, 4, catalog.scope(saved))!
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
	assert string_list(catalog.review([]).as_map(), 'names') == ['find', 'item']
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

fn test_combined_discovery_review_binds_visible_saved_order() ! {
	h := discovery_harness(0)
	catalog := h.discovery_catalog('reader')
	names := ['private', 'item', 'missing', 'tool_search', 'find', 'unsafe', 'item']
	tools := names.map(json2.Any({'name': json2.Any(it)}))
	review := catalog.review(tools).as_map()
	combined := field(review, 'withSaved').as_map()
	assert string_list(combined, 'names') == ['item', 'find']
	assert str_field(review, 'digest') == catalog.hash
	assert str_field(combined, 'digest') != catalog.hash
	assert 'withSaved' !in catalog.review(tools[..1]).as_map()
	input := discovery_with_saved(h, names)!
	assert discovery_names(input) == ['tool_search', 'item', 'find']
	packet := field(input, 'context').as_map()
	assert field(packet, 'initialToolCount').int() == 2
	assert str_field(packet, 'toolSearchDigest') == str_field(combined, 'digest')
	assert catalog.selection(packet)!.add == ['item', 'find']
	if _ := catalog.selection({}) { assert false }
	if _ := catalog.selection({'toolSearchDigest': json2.Any(catalog.hash)}) { assert false }
	for label in ['missing', 'unsafe', 'private-value', 'includeSavedTools', 'withSaved'] {
		assert !encode(packet).contains(label)
	}
	// Lists, declaration bodies and scope are inseparable. Reordering
	// two accessible names must invalidate the combined approval.
	permuted := discovery_with_saved(h, ['find', 'item'])!
	other := field(permuted, 'context').as_map()
	for key in ['modelTools', 'toolSearchDigest'] {
		mut edited := packet.clone()
		edited[key] = field(other, key)
		if _ := catalog.selection(edited) { assert false, key }
	}
	for value in ['null','true','0','1','3','32','"2"','-1','1.5','4294967298','{}','[]'] {
		mut forged := packet.clone()
		forged['initialToolCount'] = model.parse_json(value)!
		if _ := catalog.selection(forged) { assert false, value }
	}
	mut swapped := field(input, 'context').as_map().clone()
	swapped['toolSearchDigest'] = catalog.hash.clone()
	if _ := catalog.selection(swapped) { assert false }
	swapped.delete('initialToolCount')
	if _ := catalog.selection(swapped) { assert false }
	revoked := Harness{ ...h, broker: h.broker.restrict(['item']) }
	if _ := revoked.discovery_catalog('reader').selection(packet) { assert false }
	assert discovery_names(discovery_with_saved(revoked, names)!) == ['tool_search','item']
}

fn test_combined_discovery_read_search_replay_and_budget() ! {
	h := discovery_harness(0)
	input := discovery_with_saved(h, ['find'])!
	assert discovery_names(input) == ['tool_search', 'find']
	steps := [discovery_proposal(1, 'find', '{"query":"inventory"}'),
		discovery_proposal(2, 'tool_search', '{"query":"locate"}'),
		discovery_proposal(3, 'tool_search', '{"query":"inspect","limit":1}'),
		discovery_proposal(4, 'item', '{"id":"product:shop"}')]
	if _ := h.catalog_step('reader', input, steps.last()) { assert false }
	mut current := input.clone()
	mut replay := input.clone()
	for i, intent in steps {
		next := h.catalog_step('reader', current, intent)!
		expected := if i < 2 { ['tool_search','find'] } else { ['tool_search','find','item'] }
		assert discovery_names(next) == expected
		if i == 1 { assert encode(next).contains('No matching tools found.') }
		receipt := {
			'intent': json2.Any(intent)
			'digest': json2.Any(digest(field(next, 'context')))
		}
		replay = h.replay_catalog_read('reader', replay, receipt)!
		assert digest(next) == digest(replay)
		current = next.clone()
	}
	if _ := h.catalog_step('reader', current, discovery_proposal(5, 'find', '{"query":"inventory"}')) {
		assert false
	}
	mut forged := field(current, 'context').as_map().clone()
	mut rows := field(forged, 'toolResults').as_array().clone()
	rows[0], rows[3] = rows[3], rows[0]
	forged['toolResults'] = rows
	if _ := model.read_result_ids(forged, 4) { assert false }
}

fn test_combined_offer_contract_bounds() {
	for n in [min_int,-1,0,1,8,30,31,32,63,64,max_int] {
		for count in [min_int,-1,0,1,2,8,31,32,33,63,64,max_int] {
			assert contracts.discovered_read(n, count) == (n in 1 .. 32 && count >= n && count <= 63)
			for combined in [false, true] {
				for first in [false, true] {
					valid := n in 0 .. 32 && (n != 0) == combined && count > n && count <= 32
						&& (!first || count == n + 1)
					assert contracts.discovery_prefix(combined, n, count, first) == valid
				}
			}
		}
	}
}

fn test_combined_discovery_timing() ! {
	if os.getenv('HASHISH_COMBINED_BENCH') != '1' { return }
	h := discovery_harness(29)
	saved := ['find','find_0','find_1','find_2','find_3','find_4','find_5','find_6']
	input := discovery_with_saved(h, saved)!
	read := discovery_proposal(1, 'find', '{"query":"inventory"}')
	search := discovery_proposal(2, 'tool_search', '{"query":"receipts"}')
	mut ns := []i64{}
	mut size := 0
	mut expected := ''
	mut timer := time.new_stopwatch()
	for i in 0 .. 110 {
		timer.restart()
		used := h.catalog_step('reader', input, read)!
		found := h.catalog_step('reader', used, search)!
		elapsed := timer.elapsed().nanoseconds()
		names := discovery_names(found)
		assert names.len == 17 && names[1..9] == saved && names[9..].all(it !in saved)
		if i == 0 {
			size = encode(field(found, 'context')).len
			expected = digest(found)
		}
		assert digest(found) == expected
		if i >= 10 { ns << elapsed }
	}
	assert ns.len == 100 && ns.all(it > 0) && size > 0 && size <= 32768
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'eligible': json2.Any(31)
		'saved':    8
		'added':    8
		'bytes':    size
		'warmup':   10
		'samples':  100
		'ns':       json2.Any(ns.map(json2.Any(it)))
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
	}))
}
