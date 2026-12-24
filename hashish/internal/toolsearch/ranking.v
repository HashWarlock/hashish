module toolsearch

import encoding.utf8
import math

struct Query {
	normalized string
mut:
	ids map[string]int
	// Script runs requiring substring lookup in addition to exact words.
	unspaced []string
}

fn search_query(text string) !Query {
	mut q := Query{ normalized: normalize_name(text) }
	for word in tokenize(text) {
		if word in q.ids { continue }
		if q.ids.len >= max_query_terms { return error('Too many tool search terms') }
		q.ids[word] = q.ids.len
		if word[0] >= 0x80 && script(utf8.get_rune(word, 0)) != 0 {
			q.unspaced << word
		}
	}
	return q
}

struct TermHit {
mut:
	count   int
	in_name bool
}

// Index only query terms. All text words still count toward BM25 length.
fn index_terms(words []string, q Query, in_name bool, mut terms []TermHit) {
	for word in words {
		if id := q.ids[word] {
			if in_name {
				terms[id].in_name = true
			} else {
				terms[id].count++
			}
		}
		if word[0] < 0x80 { continue }
		for part in q.unspaced {
			if word.len <= part.len || !word.contains(part) { continue }
			id := q.ids[part]
			if in_name {
				terms[id].in_name = true
			} else {
				terms[id].count += word.count(part)
			}
		}
	}
}

struct Document {
	terms       []TermHit
	length      int
	local_match bool
	exact       bool
}

fn index_document(name string, text string, q Query) Document {
	normalized := normalize_name(name)
	named := tokenize(name)
	local := if name.contains('__') { tokenize(name.all_after_last('__')) } else { named }
	words := tokenize(text)
	mut terms := []TermHit{len: q.ids.len}
	index_terms(named, q, true, mut terms)
	index_terms(words, q, false, mut terms)
	return Document{
		terms:       terms
		length:      words.len
		local_match: local.len > 0 && local.all(it in q.ids)
		exact:       normalized == q.normalized || normalized.ends_with('__' + q.normalized)
	}
}

struct Match {
	index   int
	exact   bool
	covered int
	score   f64
}

// Retain the original declaration order for equal scores on every platform.
fn better(a &Match, b &Match) int {
	if a.exact != b.exact { return if a.exact { -1 } else { 1 } }
	if a.covered != b.covered { return b.covered - a.covered }
	if a.score != b.score { return if a.score > b.score { -1 } else { 1 } }
	return a.index - b.index
}

// Pi Durable passes an empty namespace list. Only a document's description
// and parameters contribute to BM25 length. A name match is worth three.
fn rank(tools []Tool, query string, limit int) ![]int {
	q := search_query(query)!
	if q.ids.len == 0 || tools.len == 0 { return []int{} }
	mut frequency := []int{len: q.ids.len}
	mut docs := []Document{cap: tools.len}
	mut total := 0
	mut bytes := 0
	mut seen := map[string]bool{}
	for tool in tools {
		if tool.name.len == 0 || tool.name.len > max_name_bytes || !utf8.validate_str(tool.name)
			|| tool.name in seen {
			return error('Invalid or duplicate tool name')
		}
		seen[tool.name] = true
		text, size := search_text(tool)!
		bytes += size + tool.name.len
		if bytes > max_catalog_bytes { return error('Tool search text exceeds the catalog limit') }
		doc := index_document(tool.name, text, q)
		total += doc.length
		for i, hit in doc.terms {
			if hit.in_name || hit.count > 0 { frequency[i]++ }
		}
		docs << doc
	}

	avg := if total == 0 { 1.0 } else { f64(total) / docs.len }
	mut idf := []f64{cap: frequency.len}
	mut bonus := 0.0
	for count in frequency {
		weight := math.log(1.0 + (docs.len - count + 0.5) / (count + 0.5))
		idf << weight
		bonus += weight
	}
	mut matches := []Match{}
	for i, doc in docs {
		norm := 1.2 * (1.0 - 0.75 + (0.75 * doc.length) / avg)
		mut score := 0.0
		mut covered := 0
		for j, term in doc.terms {
			if !term.in_name && term.count == 0 { continue }
			covered++
			weight := if term.in_name { 3.0 } else { 0.0 }
			score += idf[j] * (weight + term.count * 2.2 / (term.count + norm))
		}
		if covered == 0 { continue }
		if doc.local_match { score += bonus }
		matches << Match{i, doc.exact, covered, score}
	}
	matches.sort_with_compare(better)
	return matches[..int_min(matches.len, limit)].map(it.index)
}
