module productmap

import hashish.internal.knowledge
import hashish.internal.model { Graph, digest, field, str_field, string_list, strings_any }
import json2

// The caller supplies a case graph only after checking case.get. Keep
// conversation bodies out of the knowledge index, even after a review.
pub fn snapshot(product map[string]json2.Any, catalog Graph, history Graph, comments []json2.Any,
	user string, permissions []string) json2.Any {
	id := str_field(field(product, 'meta').as_map(), 'id')
	identity := field(product, 'identity').as_map()
	owner := field(field(product, 'people').as_map(), 'productOwner').as_map()
	mut nodes := []json2.Any{}
	for node in catalog.nodes {
		nodes << json2.Any({
			'id':     json2.Any(node.id)
			'title':  node.title
			'kind':   node.kind
			'source': node.source
			'hash':   node.hash
		})
	}
	mut observations := map[string][]json2.Any{}
	for node in history.nodes {
		if node.kind != 'memory' { continue }
		for link in string_list(node.data.as_map(), 'links') {
			if link.starts_with('case:') { observations[link] << node.data }
		}
	}
	mut rows := []json2.Any{}
	for node in history.nodes {
		if node.kind != 'case' { continue }
		mut row := node.data.as_map().clone()
		row['product'] = id
		row['title'] = field(row, 'description')
		row['owner'] = str_field(owner, 'name')
		row['observations'] = observations[node.id] or { []json2.Any{} }
		if 'topic' !in row {
			row['topic'] = 'unclassified'
			row['intent'] = 'unclassified'
		}
		rows << json2.Any(row)
	}
	return {
		'product': json2.Any({
			'id':               json2.Any(id)
			'name':             str_field(identity, 'name')
			'description':      str_field(identity, 'description')
			'owner':            str_field(owner, 'name')
			'nodes':            json2.Any(nodes)
			'catalogDigest':    catalog.digest
			'discussionDigest': digest(comments)
			'comments':         json2.Any(comments)
			'permissions':      json2.Any(strings_any(permissions))
			'user':             user
		})
		'rows':    json2.Any(rows)
	}
}

// Compute one scoped root before filtering or limiting results. Never merge
// truncated local searches. Reject ambiguous stable product identifiers.
pub fn portfolio(snapshots []json2.Any, filters map[string]json2.Any) !json2.Any {
	mut products := []json2.Any{}
	mut rows := []json2.Any{}
	mut seen := map[string]bool{}
	for part in snapshots {
		product := field(part.as_map(), 'product')
		id := str_field(product.as_map(), 'id')
		if id == '' || id in seen { return error('Missing or duplicate product ID') }
		seen[id] = true
		products << product
		for row in field(part.as_map(), 'rows').as_array() {
			if str_field(row.as_map(), 'product') != id {
				return error('Mismatched product in case index')
			}
			rows << row
		}
	}
	return {
		'products': json2.Any(products)
		'index':    knowledge.search(rows, filters)!
	}
}
