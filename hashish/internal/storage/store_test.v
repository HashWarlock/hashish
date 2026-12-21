module storage

import hashish.internal.model { Edge, Graph, Node, digest, field, node_value, parse_json, str_field }
import json2
import os
import rand

fn store_path() string {
	return os.join_path(os.temp_dir(), 'hashstack-store-${rand.uuid_v4()}.sqlite')
}

fn store_fixture() !Graph {
	mut nodes := [
		Node{
			id:    'product:cafe'
			kind:  'product'
			title: 'Café'
			data:  parse_json('{"aliases":["Cafe Central"]}')!
		},
		Node{
			id:    'doc:sad'
			kind:  'doc'
			title: 'Design'
			data:  parse_json('{"chapters":["Orders","Café checkout workflow"]}')!
		},
		Node{
			id:    'api:orders'
			kind:  'api'
			title: 'Orders'
			data:  parse_json('{"method":"POST"}')!
		},
	]
	for i, mut node in nodes {
		node.hash = 'sha256:abcdef01' + i.str().repeat(56)
		node.source = 'catalog.json'
	}
	return Graph{
		nodes:  nodes
		edges:  [Edge{ from: 'product:cafe', relation: 'documents', to: 'doc:sad' },
			Edge{ from: 'doc:sad', relation: 'describes', to: 'api:orders' }]
		digest: 'abc'
	}
}

fn test_store_exact_and_ambiguous_lookups() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	graph := store_fixture()!
	write_index(path, graph)!
	db := read_index(path)!
	defer { db.close() }
	assert db.digest == 'abc'
	for id in ['doc:sad', graph.nodes[1].hash, 'ABCDEF011', 'sha256:abcdef011'] {
		assert digest(db.get(id)!) == digest(node_value(graph.nodes[1]))
		assert str_field(db.search(id, '', 10)!.as_array()[0].as_map(), 'id') == 'doc:sad'
	}
	assert db.get('abcdef0')! is json2.Null
	assert db.get('missing')! is json2.Null
	assert db.search('abcdef01', '', 10)!.as_array().len == 3
	db.get('abcdef01') or {
		assert err.msg().contains('Ambiguous')
		return
	}
	assert false
}

fn test_detached_snapshot_keeps_fts_and_releases_the_source_file() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	write_index(path, store_fixture()!)!
	mut db := detached_snapshot(path)!
	defer { db.close() }
	os.rm(path)!
	rows := db.query('SELECT id FROM terms WHERE terms MATCH ?', ['checkout'])!
	assert rows == [['doc:sad']]
	db.exec('DELETE FROM nodes') or {
		assert err.msg().to_lower().contains('readonly')
		return
	}
	assert false
}

fn test_store_exact_id_wins_over_ambiguous_hash_prefix() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	mut graph := store_fixture()!
	graph.nodes << Node{ ...graph.nodes[0], id: 'abcdef01' }
	write_index(path, graph)!
	db := read_index(path)!
	defer { db.close() }
	assert str_field(db.get('abcdef01')!.as_map(), 'id') == 'abcdef01'
	hits := db.search('abcdef01', '', 2)!.as_array()
	assert hits.len == 2
	assert str_field(hits[0].as_map(), 'id') == 'abcdef01'
}

fn test_store_fts_ranking_and_literal_bound_parameters() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	write_index(path, store_fixture()!)!
	db := read_index(path)!
	defer { db.close() }
	hits := db.search('ord', '', 10)!.as_array()
	assert hits.map(str_field(it.as_map(), 'id')) == ['api:orders', 'doc:sad']
	assert db.search('ord', '', 1)!.as_array().len == 1
	for query in ['cafe "check"*', 'Café check', 'Café check'] {
		doc := db.search(query, 'doc', 10)!.as_array()[0].as_map()
		assert str_field(doc, 'id') == 'doc:sad'
		assert str_field(doc, 'snippet').contains('checkout workflow')
		assert 'data' !in doc
	}
	assert db.search('cafe OR banana', '', 10)!.as_array().len == 0
	assert db.search('*:()%', '', 10)!.as_array().len == 0
	assert db.search('orders', "api' OR 1=1 --", 10)!.as_array().len == 0
	for limit in [0, 101] {
		db.search('ord', '', limit) or {
			assert err.msg().contains('limit')
			continue
		}
		assert false
	}
}

fn test_store_neighbor_direction_and_shape() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	graph := store_fixture()!
	write_index(path, graph)!
	db := read_index(path)!
	defer { db.close() }
	links := db.neighbors(graph.nodes[1].hash)!.as_array()
	assert links.len == 2
	assert links.map(str_field(it.as_map(), 'direction')) == ['in', 'out']
	assert links.map(str_field(it.as_map(), 'relation')) == ['documents', 'describes']
	peers := links.map(field(it.as_map(), 'node').as_map())
	assert peers.map(str_field(it, 'id')) == ['product:cafe', 'api:orders']
	assert 'data' !in peers[0]
	assert db.neighbors('missing')!.as_array().len == 0
}

fn test_store_stable_ties_and_duplicate_hashes() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	source := store_fixture()!.nodes[0]
	mut graph := Graph{ digest: 'abc' }
	for i in 0 .. 12 {
		graph.nodes << Node{ ...source, id: 'copy-${99 - i}' }
	}
	write_index(path, graph)!
	db := read_index(path)!
	defer { db.close() }
	hits := db.search('central', '', 10)!.as_array()
	assert hits.len == 10
	assert str_field(hits[0].as_map(), 'id') == 'copy-88'
	db.get(source.hash) or {
		assert err.msg().contains('Ambiguous')
		return
	}
	assert false
}

fn test_store_failed_write_rolls_back_and_reader_cannot_modify() ! {
	path := store_path()
	defer { os.rm(path) or {} }
	if index := read_index(path) {
		index.close()
		assert false
	}
	assert !os.exists(path)
	mut graph := store_fixture()!
	graph.edges << Edge{ from: 'doc:sad', relation: 'references', to: 'missing' }
	mut rejected := false
	write_index(path, graph) or {
		assert err.msg().to_lower().contains('foreign key')
		rejected = true
	}
	assert rejected
	write_index(path, store_fixture()!)!
	db := read_index(path)!
	defer { db.close() }
	db.db.exec('DELETE FROM nodes') or {
		assert err.msg().to_lower().contains('readonly')
		db.close()
		db.get('doc:sad') or {
			assert err.msg().contains('closed')
			return
		}
	}
	assert false
}

fn test_word_categories_include_recent_cjk_and_combining_marks() {
	assert index_terms('𮯰 भारत; हिन्दी! A1') == '"𮯰"* AND "भारत"* AND "हिन्दी"* AND "A1"*'
	assert index_terms(':# 💡 *') == ''
}
