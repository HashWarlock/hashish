module knowledge

import hashish.internal.contracts
import hashish.internal.model { digest, str_field, strings_any }
import json2

const facets = ['product', 'stage', 'topic', 'intent', 'status', 'owner', 'outcome']

struct Entry {
	path     string
	parts    []string
	row      map[string]json2.Any
	revision string
}

// Each tree node covers a half-open interval in the sorted entries.
// Its label contains the whole path up to the next branch or leaf.
struct Node {
	label    []string
	children []Node
	lo       int
	hi       int
	hash     string
}

// Canonical JSON arrays frame label boundaries, ordered child hashes and
// domain tags. These digests are independent of the catalog hash format.
fn build(entries []Entry, lo int, hi int, depth int) Node {
	if lo == hi {
		return Node{ hash: digest(strings_any(['map-empty-v1'])) }
	}
	first := entries[lo].parts
	last := entries[hi - 1].parts
	mut split := depth
	for split < first.len && first[split] == last[split] {
		split++
	}
	label := first[depth..split].clone()
	if hi - lo == 1 {
		hash := digest(strings_any(['map-leaf-v1', label.join('/'), entries[lo].revision]))
		return Node{label, [], lo, hi, hash}
	}
	mut children := []Node{}
	mut fields := ['map-branch-v1', label.join('/')]
	mut start := lo
	for start < hi {
		mut end := start + 1
		for end < hi && entries[end].parts[split] == entries[start].parts[split] {
			end++
		}
		child := build(entries, start, end, split)
		children << child
		fields << child.hash
		start = end
	}
	return Node{label, children, lo, hi, digest(strings_any(fields))}
}

// Prefixes can stop inside a compressed label, but only at a segment boundary.
fn (n Node) span(prefix []string) (int, int) {
	for i, part in n.label {
		if i >= prefix.len { break }
		if part != prefix[i] { return 0, 0 }
	}
	if prefix.len <= n.label.len { return n.lo, n.hi }
	tail := prefix[n.label.len..]
	for child in n.children {
		if child.label[0] == tail[0] { return child.span(tail) }
	}
	return 0, 0
}

struct Index {
	entries  []Entry
	root     Node
	postings map[string]map[int]bool
}

fn index_cases(rows []json2.Any) !Index {
	mut seen := map[string]bool{}
	mut entries := []Entry{cap: rows.len}
	for item in rows {
		if item !is map[string]json2.Any { return error('Expected a map case') }
		row := item.as_map()
		for name in facets {
			value := row[name] or { json2.Any('') }
			if name in ['owner', 'outcome'] && value is string && value == '' { continue }
			if value !is string || !valid_facet(name, value.str()) {
				return error('Invalid map case ' + name)
			}
		}
		id := str_field(row, 'id')
		if !valid_segment(id, 128) { return error('Invalid map case ID') }
		parts := ['v1', segment(str_field(row, 'stage')), str_field(row, 'topic'),
			str_field(row, 'intent'), segment(str_field(row, 'product')), segment(id)]
		// Identity remains unique even when a record is reclassified.
		identity := parts[4..].join('/')
		if identity in seen { return error('Duplicate map case identity') }
		seen[identity] = true
		entries << Entry{parts.join('/'), parts, row, digest(item)}
	}
	entries.sort(a.path < b.path)
	mut postings := map[string]map[int]bool{}
	for i, entry in entries {
		for name in facets {
			value := str_field(entry.row, name)
			if value != '' { postings[name + '=' + value][i] = true }
		}
	}
	return Index{entries, build(entries, 0, entries.len, 0), postings}
}

// Start with the smaller of the prefix interval and shortest posting.
// Any filter can be used on its own, including a non-leading facet.
fn (idx Index) lookup(q Query) []int {
	lo, hi := idx.root.span(q.prefix)
	if hi <= lo { return []int{} }
	mut size := hi - lo
	mut narrow := ''
	for key in q.keys {
		if key !in idx.postings { return []int{} }
		if idx.postings[key].len < size {
			narrow = key
			size = idx.postings[key].len
		}
	}
	candidates := if narrow != '' {
		idx.postings[narrow].keys()
	} else {
		[]int{len: size, init: lo + index}
	}
	mut matches := []int{}
	for i in candidates {
		mut hits := 0
		for key in q.keys {
			if i in idx.postings[key] { hits++ }
		}
		if contracts.knowledge_candidate(idx.entries.len, lo, hi, i, q.keys.len, hits)
			&& (q.text == '' || contains_text(idx.entries[i].row, q.text)) {
			matches << i
		}
	}
	if narrow != '' { matches.sort() }
	return matches
}

// Only supply the caller's authorized snapshot. The root covers all and
// only those case revisions, independently of the active search filters.
pub fn search(rows []json2.Any, filters map[string]json2.Any) !json2.Any {
	q := parse_query(filters)!
	idx := index_cases(rows)!
	matches := idx.lookup(q)
	take, truncated := contracts.knowledge_page(matches.len)
	mut items := []json2.Any{cap: take}
	for i in matches[..take] {
		entry := idx.entries[i]
		mut row := entry.row.clone()
		row['fingerprint'] = entry.parts[..4].join('/')
		row['path'] = entry.path
		row['revision'] = entry.revision
		items << json2.Any(row)
	}
	return {
		'root':      json2.Any(idx.root.hash)
		'total':     rows.len
		'matched':   matches.len
		'items':     items
		'truncated': truncated
	}
}
