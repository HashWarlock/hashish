module discussion

import hashish.internal.model { Graph, Node, field, sha, str_field }
import json2
import os
import rand

fn sample_graph(product string, version string) Graph {
	return Graph{
		nodes: [
			Node{ id: 'product:' + product, kind: 'product', hash: sha(product) },
			Node{ id: 'data:Orders', kind: 'data', hash: sha(version) },
		]
	}
}

fn author(user string) string {
	return 'team@' + sha(user)
}

fn comment(text string) map[string]json2.Any {
	return {
		'target':  json2.Any('data:Orders')
		'hash':    sha('v1')
		'message': text
	}
}

fn review(id string, verdict string) map[string]json2.Any {
	return {
		'id':      json2.Any(id)
		'verdict': verdict
	}
}

fn denied(root string, actor string, tool string, args map[string]json2.Any, graph Graph) {
	append(root, 'shop', actor, tool, args, graph) or { return }
	assert false, 'Unexpectedly allowed ${tool}'
}

fn test_acceptance_is_independent_bound_to_the_source_and_revoked_on_drift() ! {
	root := os.join_path(os.temp_dir(), 'hs-discussion-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	graph := sample_graph('shop', 'v1')
	assert list(root, 'shop', graph)!.len == 0
	assert !os.exists(root)
	alice := author('alice')
	bob := author('bob')
	text := "Preserve the buyer's history.\n💡"
	mut args := comment(text)
	id := rand.uuid_v4()
	args['id'] = id
	receipt := append(root, 'shop', alice, 'map.comment', args, graph)!.as_map()
	assert receipt.len == 2 && str_field(receipt, 'id') == id && str_field(receipt, 'status') == 'pending'
	append(root, 'shop', alice, 'map.comment', args, graph)!
	denied(root, bob, 'map.comment', args, graph)
	args['message'] = 'Override'
	denied(root, alice, 'map.comment', args, graph)
	pending := list(root, 'shop', graph)!
	assert pending.len == 1
	assert context('shop', pending)!.nodes.len == 0
	denied(root, 'admin@' + sha('alice'), 'map.review', review(id, 'accept'), graph)
	denied(root, bob, 'map.review', review(id, 'maybe'), graph)
	changed := sample_graph('shop', 'v2')
	denied(root, bob, 'map.review', review(id, 'accept'), changed)
	result := append(root, 'shop', bob, 'map.review', review(id, 'accept'), graph)!.as_map()
	assert str_field(result, 'status') == 'accepted'
	denied(root, author('carl'), 'map.review', review(id, 'reject'), graph)
	rows := list(root, 'shop', graph)!
	record := rows[0].as_map()
	assert str_field(record, 'actor') == alice && str_field(record, 'reviewer') == bob
	assert str_field(record, 'reviewedAt').ends_with('Z') && str_field(record, 'at').ends_with('Z')
	projected := context('shop', rows)!
	assert projected.nodes.map(it.id) == ['comment:' + id]
	data := projected.nodes[0].data.as_map()
	assert str_field(data, 'message') == text && str_field(data, 'trust') == 'untrusted'
	assert 'actor' !in data && 'reviewer' !in data
	assert projected.edges.any(it.relation == 'commentsOn' && it.to == 'data:Orders')
	assert projected.edges.any(it.relation == 'discusses' && it.from == 'product:shop')
	stale := list(root, 'shop', changed)!
	assert field(stale[0].as_map(), 'stale').bool()
	assert context('shop', stale)!.nodes.len == 0
	assert list(root, 'other', sample_graph('other', 'v1'))!.len == 0
	if _ := context('other', rows) {
		assert false, 'Cross-product context'
	}
}

fn test_replies_are_one_level_scoped_and_reviewed_separately() ! {
	root := os.join_path(os.temp_dir(), 'hs-threads-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	graph := sample_graph('shop', 'v1')
	alice := author('alice')
	bob := author('bob')
	start := append(root, 'shop', alice, 'map.comment', comment('Concern'), graph)!
	parent := str_field(start.as_map(), 'id')
	mut reply := comment('Answer')
	reply['replyTo'] = parent
	posted := append(root, 'shop', bob, 'map.comment', reply, graph)!
	child := str_field(posted.as_map(), 'id')
	if _ := append(root, 'other', bob, 'map.comment', reply, sample_graph('other', 'v1')) {
		assert false, 'Cross-product reply'
	}
	reply['hash'] = sha('v2')
	denied(root, bob, 'map.comment', reply, sample_graph('shop', 'v2'))
	reply['target'] = 'product:shop'
	reply['hash'] = sha('shop')
	denied(root, bob, 'map.comment', reply, graph)
	mut nested := comment('Nested')
	nested['replyTo'] = child
	denied(root, alice, 'map.comment', nested, graph)
	nested['replyTo'] = rand.uuid_v4()
	denied(root, alice, 'map.comment', nested, graph)
	append(root, 'shop', bob, 'map.review', review(parent, 'reject'), graph)!
	append(root, 'shop', alice, 'map.review', review(child, 'accept'), graph)!
	rows := list(root, 'shop', graph)!
	assert rows.len == 2 && str_field(rows[1].as_map(), 'replyTo') == parent
	assert str_field(rows[0].as_map(), 'status') == 'rejected'
	assert context('shop', rows)!.nodes.map(it.id) == ['comment:' + child]
}

fn test_bad_requests_leave_no_state() {
	root := os.join_path(os.temp_dir(), 'hs-bad-discussion-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut graph := sample_graph('shop', 'v1')
	graph.nodes << Node{ id: 'case:A', kind: 'case', hash: sha('v1') }
	alice := author('alice')
	for actor in ['', 'team', 'team@unknown', '@' + sha('a'), 'admin@' + alice] {
		denied(root, actor, 'map.comment', comment('ok'), graph)
	}
	for text in ['', ' \t', 'x\x00', 'Bearer abc', '\xff', '💡'.repeat(1025)] {
		denied(root, alice, 'map.comment', comment(text), graph)
	}
	mut orphan := comment('orphan')
	orphan['replyTo'] = rand.uuid_v4()
	denied(root, alice, 'map.comment', orphan, graph)
	for key, value in {
		'target':  'case:A'
		'id':      'invalid'
		'replyTo': ''
		'hash':    sha('stale')
		'actor':   alice
		'status':  'accepted'
	} {
		mut bad := comment('ok')
		bad[key] = value
		denied(root, alice, 'map.comment', bad, graph)
	}
	assert !os.exists(root)
}

fn competing_review(root string, id string, verdict string) string {
	append(root, 'shop', author(verdict), 'map.review', review(id, verdict), sample_graph('shop', 'v1')) or {
		return err.msg()
	}
	return 'won'
}

fn test_only_one_review_commits() ! {
	root := os.join_path(os.temp_dir(), 'hs-race-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	graph := sample_graph('shop', 'v1')
	posted := append(root, 'shop', author('alice'), 'map.comment', comment('a'.repeat(4096)), graph)!
	id := str_field(posted.as_map(), 'id')
	a := spawn competing_review(root, id, 'accept')
	b := spawn competing_review(root, id, 'reject')
	results := [a.wait(), b.wait()]
	assert results.count(it == 'won') == 1
	assert results.count(it == 'Comment already reviewed') == 1
	rows := list(root, 'shop', graph)!
	assert rows.len == 1
	winner := if results[0] == 'won' { 'accept' } else { 'reject' }
	assert str_field(rows[0].as_map(), 'reviewer') == author(winner)
}
