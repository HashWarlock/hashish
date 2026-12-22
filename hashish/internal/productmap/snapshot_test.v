module productmap

import hashish.internal.model { Graph, Node, digest, encode, field, str_field, string_list, strings_any }
import json2

fn sample_product(id string) map[string]json2.Any {
	return {
		'meta':     json2.Any({
			'id': json2.Any(id)
		})
		'identity': json2.Any({
			'name':        json2.Any('Parcel service')
			'description': 'Track parcels'
		})
		'people':   json2.Any({
			'productOwner': json2.Any({
				'name': json2.Any('Asha Li')
			})
		})
	}
}

fn open_case(id string) Node {
	return Node{
		id:   'case:' + id
		kind: 'case'
		data: {
			'id':          json2.Any(id)
			'status':      'open'
			'stage':       'operations'
			'description': 'Review delivery exception'
		}
	}
}

fn observation(id string, links []string) Node {
	return Node{
		id:   'memory:' + id
		kind: 'memory'
		data: {
			'id':       json2.Any(id)
			'links':    strings_any(links)
			'evidence': 'Receipt ' + id
		}
	}
}

fn view(id string, history []Node) json2.Any {
	return snapshot(sample_product(id), Graph{}, Graph{ nodes: history }, [], 'asha',
		['case.get', 'map.view'])
}

fn index_of(parts []json2.Any, filters map[string]json2.Any) !map[string]json2.Any {
	return field(portfolio(parts, filters)!.as_map(), 'index').as_map()
}

fn test_snapshot_projects_catalog_and_keeps_discussion_separate_from_cases() ! {
	raw := json2.Any({
		'contact': json2.Any('private-contact')
	})
	catalog := Graph{
		nodes:  [Node{'component:queue', 'component', 'Queue', raw, 'product.json', digest(raw)}]
		digest: digest(raw)
	}
	comments := [json2.Any({
		'product': json2.Any('dispatch')
		'message': 'Investigate duplicate scans'
		'status':  'accepted'
	})]
	product := sample_product('dispatch')
	public := snapshot(product, catalog, Graph{}, comments, 'sam', ['map.view'])
	card := field(public.as_map(), 'product').as_map()
	assert str_field(card, 'id') == 'dispatch'
	assert str_field(card, 'name') == 'Parcel service'
	assert str_field(card, 'description') == 'Track parcels'
	assert str_field(card, 'owner') == 'Asha Li'
	assert str_field(card, 'user') == 'sam'
	assert string_list(card, 'permissions') == ['map.view']
	assert str_field(card, 'catalogDigest') == catalog.digest
	assert str_field(card, 'discussionDigest') == digest(comments)
	assert field(card, 'comments').as_array() == comments
	nodes := field(card, 'nodes').as_array()
	assert nodes.len == 1
	node := nodes[0].as_map()
	assert str_field(node, 'id') == 'component:queue'
	assert str_field(node, 'title') == 'Queue'
	assert str_field(node, 'source') == 'product.json'
	assert str_field(node, 'kind') == 'component'
	assert str_field(node, 'hash') == digest(raw)
	assert 'data' !in node && !encode(public).contains('private-contact')
	assert field(public.as_map(), 'rows').as_array().len == 0
	assert field(index_of([public], {})!, 'total').int() == 0
	history := Graph{ nodes: [open_case('delivery-1')] }
	permissions := ['map.view', 'case.get']
	before := snapshot(product, catalog, history, [], 'sam', permissions)
	after := snapshot(product, catalog, history, comments, 'sam', permissions)
	assert str_field(field(before.as_map(), 'product').as_map(), 'discussionDigest') != digest(comments)
	assert index_of([before], {})! == index_of([after], {})!
	assert field(index_of([after], {
		'query': json2.Any('duplicate scans')
	})!, 'matched').int() == 0
}

fn test_history_attaches_only_linked_evidence_and_preserves_legacy_cases() ! {
	legacy := open_case('older')
	mut current := open_case('now')
	mut record := current.data.as_map().clone()
	record['topic'] = 'routing'
	record['intent'] = 'reduce-delay'
	record['outcome'] = 'Resolve within one hour'
	record['messageLog'] = [json2.Any({
		'message': json2.Any('Awaiting escalation')
	})]
	current.data = record
	first := observation('alpha', ['case:now', 'component:queue'])
	shared := observation('beta', ['case:older', 'case:now'])
	part := view('dispatch', [first, legacy, current, shared, observation('orphan', ['case:now2'])])
	rows := field(part.as_map(), 'rows').as_array()
	assert rows.len == 2
	older, newer := rows[0].as_map(), rows[1].as_map()
	assert str_field(older, 'topic') == 'unclassified'
	assert str_field(older, 'intent') == 'unclassified'
	assert str_field(newer, 'product') == 'dispatch'
	assert str_field(newer, 'title') == 'Review delivery exception'
	assert str_field(newer, 'owner') == 'Asha Li'
	assert str_field(newer, 'outcome') == 'Resolve within one hour'
	assert field(older, 'observations').as_array() == [shared.data]
	assert field(newer, 'observations').as_array() == [first.data, shared.data]
	assert 'topic' !in legacy.data.as_map() && 'observations' !in current.data.as_map()
	assert !encode(rows).contains('orphan')
	for query in ['receipt alpha', 'awaiting escalation'] {
		index := index_of([part], {
			'query': json2.Any(query)
		})!
		assert field(index, 'matched').int() == 1
		item := field(index, 'items').as_array()[0].as_map()
		assert str_field(item, 'path') == 'v1/operations/routing/reduce-delay/dispatch/now'
		assert str_field(item, 'revision') == digest(rows[1])
	}
}

fn test_portfolio_scopes_local_case_ids_and_rejects_ambiguous_products() ! {
	cases := [open_case('same-id')]
	parts := [view('returns', cases), view('dispatch', cases)]
	result := portfolio(parts, {})!.as_map()
	assert field(result, 'products').as_array().map(str_field(it.as_map(), 'id')) == [
		'returns',
		'dispatch',
	]
	index := field(result, 'index').as_map()
	assert index == index_of(parts.reverse(), {})!
	items := field(index, 'items').as_array()
	assert items.map(str_field(it.as_map(), 'product')) == ['dispatch', 'returns']
	assert str_field(items[0].as_map(), 'path') != str_field(items[1].as_map(), 'path')
	for conflict in [parts[0], view('', [])] {
		if _ := portfolio([parts[0], conflict], {}) {
			assert false
		}
	}
}

fn test_portfolio_combines_full_histories_before_filtering_and_limiting() ! {
	mut many := []Node{}
	for i in 0 .. 500 { many << open_case('A-' + i.str()) }
	many << open_case('Z-last')
	parts := [view('dispatch', many), view('returns', [open_case('Z-last')])]
	all := index_of(parts, {})!
	assert field(all, 'total').int() == 502
	assert field(all, 'matched').int() == 502
	assert field(all, 'items').as_array().len == 500
	assert field(all, 'truncated').bool()
	filtered := index_of(parts, {
		'query':   json2.Any('z-last')
		'product': 'dispatch'
	})!
	assert field(filtered, 'total').int() == 502
	assert field(filtered, 'matched').int() == 1
	assert !field(filtered, 'truncated').bool()
	assert str_field(filtered, 'root') == str_field(all, 'root')
	item := field(filtered, 'items').as_array()[0].as_map()
	assert str_field(item, 'product') == 'dispatch'
	assert str_field(item, 'id') == 'Z-last'
}
