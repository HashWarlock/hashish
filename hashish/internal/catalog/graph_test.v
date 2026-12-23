module catalog

import hashish.internal.model { field, parse_json }
import hashish.internal.storage { read_object }
import json2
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

fn test_collaboration_adds_separate_comment_targets_without_changing_existing_hashes() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut c := load_catalog(root)!
	base := build_graph(root, mut c.product, c.standards)!
	c.product['collaboration'] = parse_json('{"chats":[]}')!
	assert build_graph(root, mut c.product, c.standards)!.digest == base.digest
	c.product['collaboration'] = parse_json('{"chats":[{"name":"Room","provider":"Teams","url":"https://teams.microsoft.com/l/channel/19%3Aid@thread.tacv2/Name"}]}')!
	assert build_graph(root, mut c.product, c.standards)!.nodes.len == base.nodes.len + 1
	c.product['collaboration'] = parse_json('{
		"chats":[{"name":"Tracking","provider":"Slack","url":"https://app.slack.com/client/T1/C2"}],
		"designSpaces":[{"name":"Tracking","provider":"Figma","url":"https://design.example.org:8443/file/Sketch%201","description":"Parcel journey"}]
	}')!
	graph := build_graph(root, mut c.product, c.standards)!
	assert graph.digest != base.digest
	assert graph.nodes.len == base.nodes.len + 2
	assert graph.edges.len == base.edges.len + 2
	assert graph.nodes.filter(it.kind == 'product')[0].hash == base.nodes.filter(it.kind == 'product')[0].hash
	for group, kind in {'chats': 'chat', 'designSpaces': 'designSpace'} {
		target := graph.nodes.filter(it.kind == kind)[0]
		assert target.id == kind + ':Tracking'
		assert target.title == 'Tracking'
		assert target.source == 'product.json#/collaboration/' + group + '/0'
		assert target.data == field(field(c.product, 'collaboration').as_map(), group).as_array()[0]
		assert graph.edges.any(it.from == 'product:dispatch' && it.relation == group && it.to == target.id)
	}
}

fn test_collaboration_rejects_invalid_links_without_echoing_them() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut c := load_catalog(root)!
	for short in ['', 'https', 'https:/', 'https://', 'https:///'] { assert !valid_space_link(short) }
	for link in ['http://chat.example.org/room', 'javascript:alert(1)', 'https://', 'https://:123',
		'https://chat.example.org/' + 'a'.repeat(2048),
		'https://chat.example.org:70000/channel', 'https://chat.example.org\\@elsewhere.com',
		'https://user:private-key@example.org', 'https://chat.example.org/?token=private-key',
		'https://chat.example.org/#private-key', 'https://chat.example.org/path%0a',
		'https://chat.example.org/%3ftoken%3dprivate-key', 'https://chat.example.org/%ZZ'] {
		c.product['collaboration'] = parse_json('{"chats":[{"name":"Desk","provider":"Chat","url":' +
			json2.encode(link) + '}]}')!
		build_graph(root, mut c.product, c.standards) or {
			assert err.msg().contains('collaboration/chats/0/url')
			assert !err.msg().contains('private-key')
			continue
		}
		assert false, 'Accepted unsafe link: ' + link
	}
}

fn test_collaboration_requires_named_links_and_rejects_duplicate_targets() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut c := load_catalog(root)!
	for entry in ['{"name":" ","provider":"Chat","url":"https://chat.example.org"}',
		'{"name":"Desk","provider":"","url":"https://chat.example.org"}',
		'{"name":"Desk","provider":"Chat"}',
		'{"name":"Desk","provider":"Chat","url":"https://chat.example.org","token":"private-key"}',
		'{"name":"Desk","provider":"Chat","url":"https://chat.example.org/a"},
		 {"name":"Desk","provider":"Chat","url":"https://chat.example.org/b"}'] {
		c.product['collaboration'] = parse_json('{"chats":[' + entry + ']}')!
		build_graph(root, mut c.product, c.standards) or {
			assert err.msg().contains('collaboration/chats') || err.msg() == 'Duplicate graph ID: chat:Desk'
			continue
		}
		assert false, 'Invalid chat entries accepted'
	}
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

fn test_document_links_keep_public_parameters_and_reject_credential_parameters() ! {
	base := 'https://docs.example.org/manual'
	for suffix in ['?lang=en&page=2#auth', '?q=access_token#api-keys', '?zoom=100%25',
		'#design/roles?view=compact', '/guide%20v1#section-4'] {
		link := base + suffix
		assert read_document('.', link)!['url']!.str() == link
	}
	for suffix in ['?access_token=private-value', '?page=2&%61PI%5FKey=private-value',
		'#id%5Ftoken=private-value', '#/callback?client%2Dsecret=private-value',
		'?github%5ftoken=private-value', '#HASHSTACK_NEO4J_PASSWORD=private-value',
		'?redirect=%2Freturn%3Ftoken%3Dprivate-value', '#access_token%3Dprivate-value',
		'?X-Amz-Signature=private-value', '?view=1&sig=private-value'] {
		read_document('.', base + suffix) or {
			assert err.msg() == 'Do not put credentials in document links'
			continue
		}
		assert false, 'Credential-bearing link reached the catalog'
	}
}
