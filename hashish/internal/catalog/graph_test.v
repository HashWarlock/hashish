module catalog

import hashish.internal.model { field, parse_json }
import hashish.internal.storage { read_object }
import os
import rand

fn test_dispatch_matches_the_pre_migration_snapshot() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut c := load_catalog(root)!
	graph := build_graph(root, mut c.product, c.standards)!
	assert graph.nodes.len == 33
	assert graph.edges.len == 49
	assert graph.digest == 'sha256:8f5ba88a474dbc5bbf483a825cb6f31e7253dab860b05d1ebfbf52a6c3367161'
}

// Exercise UTF-16 ordering, raw binary hashes, repeated references and
// disambiguation when an API and an MCP use the same display name.
fn test_graph_legacy_digest_and_explicit_links() ! {
	root := os.join_path(os.temp_dir(), 'hashstack-graph-${rand.uuid_v4()}')
	os.mkdir_all(os.join_path(root, 'docs', 'decisions'))!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'docs', 'shop.md'), '# Shop design\r\n[[unknown]][[data:😀]][[data:😀]]\n')!
	os.write_file_array(os.join_path(root, 'docs', 'shop.pdf'), [u8(0x23), 0, 0x80, 0x3a])!
	os.write_file(os.join_path(root, 'docs', 'decisions', 'adr-0900-😀.MD'), '# Decision\n[[product:shop]]')!
	base := read_object(os.join_path(@VMODROOT, 'defaults', 'product.json'))!
	seed := parse_json(r'{
  "meta":{"id":"shop"},
  "identity":{"name":"Shop"},
  "documents":{"sad":"docs/shop.md","tad":"","networkDiagram":"","other":["docs/shop.pdf"]},
  "components":[{"name":"Old","kind":"repository","repoUrl":"","description":"","language":"V",
    "visibility":"","lastPush":null,"archived":true,"matchedBy":"name"}],
  "dataObjects":[{"name":"\ue000","description":"private use"},{"name":"😀","description":"emoji"}],
  "apis":{"consumes":[{"name":"Desk","protocol":"HTTPS","contract":"","description":""}]},
  "mcps":{"consumes":[{"name":"Desk","protocol":"MCP","contract":"https://example.org/tools","description":""}]},
  "integrations":[
    {"source":"shop","target":"Depot","targetId":"depot","via":"Desk","direction":"outbound","purpose":"fetch"},
    {"source":"shop","target":"Depot","targetId":"depot","via":"mcp:consumes:Desk","direction":"outbound","purpose":"fetch"}
  ]
}')!
	mut product := merge_seed(base, seed.as_map())!
	standards := parse_json('{"philosophy":[],"apply":[],"rules":{},"traits":{}}')!
	graph := build_graph(root, mut product, standards.as_map())!
	assert graph.nodes.len == 15
	assert graph.edges.len == 18
	assert graph.edges.filter(it.relation == 'via').map(it.to) == ['mcp:consumes:Desk']
	assert graph.edges.filter(it.relation == 'references').map(it.to) == [
		'product:shop',
		'data:😀',
	]
	quality := field(product, 'quality').as_map()
	assert field(quality, 'warnings').as_array().map(it.str()) == [
		'Archived component: Old',
		'Missing contract: api:consumes:Desk',
		'Unknown reference in docs/shop.md: unknown',
		'Unresolved or ambiguous integration via: Desk',
	]
	// Captured by running Hashstack e79528f against this fixture.
	assert graph.digest == 'sha256:342564b5105fa6a50e9b7a3f1f4e3f81a1d3f2c2e166886c1f38bca39a417138'
}

fn test_graph_rejects_credentials_and_nonlocal_files() {
	for file in ['https://user:secret@example.org/docs', 'https://:secret@example.org/docs', 'https://',
		'http://example.org/docs', 'docs/../product.json'] {
		read_document('.', file) or {
			assert !err.msg().contains('secret')
			continue
		}
		assert false, 'document should have been rejected'
	}
}
