module productmap

import hashish.internal.model { Edge, Graph, Node, encode, field, parse_json, str_field, string_list }

fn test_map_profile_and_records_only_project_authorized_fields() ! {
	mut product := sample_product('dispatch')
	product['classification'] = parse_json('{"portfolio":"Freight","lifecycle":"Prototype","vendor":"excluded"}')!
	product['approver'] = parse_json('{"id":"excluded","name":"Mina"}')!
	product['stack'] = 'v-cli'
	catalog := Graph{
		nodes: [
			Node{ id: 'component:worker', kind: 'component', data: parse_json('{"kind":"worker","language":"V","description":"Queue reader","archived":true,"repoUrl":"excluded"}')! },
			Node{ id: 'chat:ops', kind: 'chat', data: parse_json('{"provider":"Slack","url":"https://example.org/ops","description":"Status updates","token":"excluded"}')! },
			Node{ id: 'designSpace:desk', kind: 'designSpace', data: parse_json('{"provider":"Figma","url":"https://example.org/desk"}')! },
			Node{ id: 'trait:api', kind: 'trait', data: parse_json('{"rules":["api-contract"]}')! },
			Node{ id: 'document:SAD', kind: 'document', data: parse_json('{"content":"excluded"}')! },
			Node{ id: 'document:contract', kind: 'document' },
		]
		edges: [
			Edge{'product:dispatch', 'sad', 'document:SAD'},
			Edge{'product:other', 'tad', 'document:contract'},
			Edge{'api:read', 'contract', 'document:contract'},
		]
	}
	for readable in [false, true] {
		permissions := if readable { ['map.view', 'context.get'] } else { ['map.view'] }
		result := snapshot(product, catalog, Graph{}, [], 'sam', permissions).as_map()
		card := field(result, 'product').as_map()
		info := field(card, 'profile').as_map()
		assert str_field(info, 'approver') == 'Mina'
		records := field(card, 'nodes').as_array().map(it.as_map())
		assert str_field(records[4], 'designRole') == 'sad'
		assert 'designRole' !in records[5]
		assert !encode(result).contains('excluded')
		if readable {
			assert str_field(info, 'portfolio') == 'Freight'
			assert str_field(info, 'stack') == 'v-cli'
			assert str_field(records[0], 'language') == 'V'
			assert field(records[0], 'archived').bool()
			assert str_field(records[1], 'provider') == 'Slack'
			assert str_field(records[2], 'url') == 'https://example.org/desk'
			assert string_list(records[3], 'rules') == ['api-contract']
		} else {
			assert 'portfolio' !in info
			assert 'description' !in records[0]
			assert 'url' !in records[1] && 'url' !in records[2]
			assert 'rules' !in records[3]
		}
	}
}
