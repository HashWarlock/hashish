module context

import hashish.internal.contracts
import hashish.internal.model { Edge, Graph, Node, edge_value, encode, field, key_order, node_value, render, sorted_keys, str_field }
import hashish.internal.schema { catalog_blank, schema_type }
import hashish.internal.storage { index_body }
import json2

fn context_int(args map[string]json2.Any, key string, min int, max int, fallback int) !int {
	value := args[key] or { return fallback }
	if !schema_type(value, 'integer') || value.f64() < min || value.f64() > max {
		return error('${key} must be an integer from ${min} to ${max}')
	}
	return value.int()
}

// Byte offsets let a caller reconstruct the original UTF-8 JSON by concatenating
// pages. A full hash can be used instead of an ID to detect changes mid-read.
fn context_boundary(text string, offset int) int {
	mut pos := int_min(text.len, offset)
	for pos > 0 && pos < text.len && text[pos] & 0xc0 == 0x80 {
		pos--
	}
	return pos
}

fn context_label(node Node) map[string]json2.Any {
	mut label := {
		'id':     json2.Any(node.id)
		'kind':   node.kind
		'title':  node.title
		'source': node.source
		'hash':   node.hash
	}
	if node.kind == 'comment' { label['trust'] = 'untrusted' }
	return label
}

fn context_page(graph Graph, args map[string]json2.Any) !json2.Any {
	id := str_field(args, 'id')
	if catalog_blank(id) {
		return error('id must be a nonblank string')
	}
	limit := context_int(args, 'limit', 4, 16384, 4096)!
	for node in graph.nodes {
		if node.id != id && node.hash != id {
			continue
		}
		data := render(node.data, .canonical)
		start := context_int(args, 'offset', 0, data.len, 0)!
		if context_boundary(data, start) != start {
			return error('offset must be a UTF-8 boundary')
		}
		end := context_boundary(data, contracts.context_page_end(start, data.len, limit))
		mut page := context_label(node)
		page['offset'] = start
		page['totalBytes'] = data.len
		page['chunk'] = data[start..end]
		if end < data.len {
			page['nextOffset'] = end
		}
		return page
	}
	return error('Context node not found')
}

struct ContextHit {
	id   string
	rank int
	via  Edge
}

fn context_order(a &ContextHit, b &ContextHit) int {
	if a.rank == b.rank { return key_order(&a.id, &b.id) }
	return a.rank - b.rank
}

// Rank exact addresses first, then titles, then literal terms in the body.
// Matching runs on the merged view, including nodes outside the SQLite index.
fn context_matches(graph Graph, query string, terms []string, kind string) []ContextHit {
	mut hits := []ContextHit{}
	for n in graph.nodes {
		if kind != '' && n.kind != kind {
			continue
		}
		if n.id == query || n.hash == query {
			return [ContextHit{ id: n.id }]
		}
		label := (n.id + ' ' + n.title).to_lower()
		if terms.all(label.contains(it)) {
			hits << ContextHit{
				id:   n.id
				rank: if n.title.to_lower() == query.to_lower() {
					0
				} else {
					1
				}
			}
			continue
		}
		body := index_body(n.data).to_lower()
		if terms.all(label.contains(it) || body.contains(it)) {
			hits << ContextHit{ id: n.id, rank: 2 }
		}
	}
	hits.sort_with_compare(context_order)
	return hits
}

// Walk incoming and outgoing edges in breadth-first order. Resolve ties by
// peer ID and keep only the first path, including through cycles.
fn context_expand(graph Graph, mut hits []ContextHit, depth int, limit int) {
	if hits.len == 0 || hits.len >= limit || depth == 0 {
		return
	}
	mut visited := map[string]bool{}
	mut links := map[string][]Edge{}
	for hit in hits {
		visited[hit.id] = true
	}
	for edge in graph.edges {
		links[edge.from] << edge
		links[edge.to] << edge
	}
	mut first := 0
	for _ in 0 .. depth {
		end := hits.len
		for i in first .. end {
			id := hits[i].id
			mut peers := map[string]Edge{}
			for edge in links[id] {
				key := if id == edge.from { edge.to } else { edge.from }
				if key in visited { continue }
				other := peers[key]
				if key !in peers || edge.relation < other.relation
					|| (edge.relation == other.relation && edge.from < other.from) {
					peers[key] = edge
				}
			}
			for peer in sorted_keys(peers.keys()) {
				hits << ContextHit{ id: peer, via: peers[peer] }
				visited[peer] = true
			}
		}
		first = end
		if first == hits.len || hits.len >= limit {
			break
		}
	}
}

fn context_summary(node Node, terms []string) map[string]json2.Any {
	mut summary := context_label(node)
	body := index_body(node.data)
	lower := body.to_lower()
	mut at := 0
	for term in terms {
		if pos := lower.index(term) {
			at = pos
			break
		}
	}
	// Unicode case mapping can change byte lengths. Use a rune count in that case.
	if at > 0 && lower.len != body.len {
		at = body.runes()[..lower[..at].runes().len].string().len
	}
	start := context_boundary(body, int_max(0, at - 64))
	end := context_boundary(body, contracts.context_page_end(start, body.len, 256))
	summary['snippet'] = body[start..end]
	return summary
}

// Reserve up to a third of the packet for a stable prefix of active rules.
// Trimming a prompt never removes a rule from enforcement by the broker.
fn context_packet(nodes map[string]Node, hits []ContextHit, query string, terms []string, limit int, budget int) !json2.Any {
	mut rules := []json2.Any{}
	mut rule_count := 0
	mut left := budget / 3
	for id in sorted_keys(nodes.keys()) {
		node := nodes[id]
		if node.kind != 'rule' {
			continue
		}
		rule_count++
		entry := node_value(node)
		remaining := contracts.context_reserve(left, encode(entry).len, true)
		if remaining >= 0 {
			rules << entry
			left = remaining
		}
	}
	mut evidence := []json2.Any{}
	mut packet := {
		'rules':        json2.Any(rules)
		'omittedRules': json2.Any(rule_count - rules.len)
		'query':        json2.Any(query)
		'evidence':     json2.Any(evidence)
		'omitted':      json2.Any(hits.len)
	}
	// Include JSON escaping, separators and the largest possible omission count.
	left = contracts.context_reserve(budget, encode(packet).len, false)
	if left < 0 {
		return error('Query exceeds the context budget')
	}
	for hit in hits[..int_min(hits.len, limit)] {
		node := nodes[hit.id] or { continue }
		mut item := context_label(node)
		if hit.via.relation != '' {
			item['via'] = edge_value(hit.via)
		}
		// Try full data, a snippet, then the label alone. Commit one charge
		// only after a representation fits.
		mut remaining := -1
		if encode(node.data).len <= 1024 {
			item['data'] = node.data
			remaining = contracts.context_reserve(left, encode(item).len, true)
		}
		if remaining < 0 {
			item.delete('data')
			item['snippet'] = field(context_summary(node, terms), 'snippet')
			remaining = contracts.context_reserve(left, encode(item).len, true)
		}
		if remaining < 0 {
			item.delete('snippet')
			remaining = contracts.context_reserve(left, encode(item).len, true)
		}
		if remaining >= 0 {
			left = remaining
			evidence << json2.Any(item)
		}
	}
	packet['evidence'] = evidence
	packet['omitted'] = hits.len - evidence.len
	return packet
}

pub fn context_tool(graph Graph, tool string, args map[string]json2.Any) !json2.Any {
	keys := match tool {
		'context.get' { ['id', 'limit', 'offset'] }
		'context.query' { ['query', 'kind', 'limit'] }
		'context.build' { ['query', 'kind', 'limit', 'depth', 'budgetBytes'] }
		else { return error('Unknown context tool') }
	}
	for key, _ in args {
		if key !in keys { return error('Unknown argument: ' + key) }
	}
	if tool == 'context.get' {
		return context_page(graph, args)!
	}
	query := str_field(args, 'query')
	kind := str_field(args, 'kind')
	if catalog_blank(query) || query.len > 512 {
		return error('query must be a nonblank string up to 512 bytes')
	}
	if 'kind' in args && catalog_blank(kind) {
		return error('kind must be a nonblank string')
	}
	limit := context_int(args, 'limit', 1, 50, 10)!
	terms := query.to_lower().fields()
	mut hits := context_matches(graph, query, terms, kind)
	mut nodes := map[string]Node{}
	for node in graph.nodes {
		nodes[node.id] = node
	}
	if tool == 'context.query' {
		return hits[..int_min(hits.len, limit)].map(json2.Any(context_summary(nodes[it.id], terms)))
	}
	depth := context_int(args, 'depth', 0, 3, 1)!
	budget := context_int(args, 'budgetBytes', 1024, 65536, 8192)!
	context_expand(graph, mut hits, depth, limit)
	return context_packet(nodes, hits, query, terms, limit, budget)!
}

// Build from exact, already authorized addresses. Free-text matching here
// could silently replace a missing pin with unrelated evidence.
pub fn anchored_packet(graph Graph, ids []string, budget int) !json2.Any {
	if budget < 1024 || budget > 65536 { return error('Invalid context budget') }
	mut nodes := map[string]Node{}
	mut selected := map[string]bool{}
	mut hits := []ContextHit{}
	for node in graph.nodes {
		nodes[node.id] = node
	}
	for id in ids {
		if id !in nodes { return error('Missing context anchor') }
		if id in selected { continue }
		selected[id] = true
		hits << ContextHit{ id: id }
	}
	// Only comments projected through independent review reach this view.
	for node in graph.nodes {
		if node.kind == 'comment' && str_field(node.data.as_map(), 'target') in selected {
			hits << ContextHit{ id: node.id }
		}
	}
	return context_packet(nodes, hits, '', [], hits.len, budget)!
}
